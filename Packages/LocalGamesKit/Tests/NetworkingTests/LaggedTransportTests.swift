import XCTest
@testable import Networking

@MainActor
final class LaggedTransportTests: XCTestCase {
    func testHoldsBackSendsAndKeepsReliableOrder() async throws {
        let network = InMemoryNetwork()
        let a = network.addPeer(named: "a"), b = network.addPeer(named: "b")
        network.connect(a, to: b)
        a.start(); b.start()
        var got: [String] = []
        b.onEvent = { if case let .message(data, _) = $0 { got.append(String(decoding: data, as: UTF8.self)) } }
        let lagged = LaggedTransport(wrapping: a, settings: .init(latency: 0.05, jitter: 0.02, unreliableDrop: 0))
        for i in 0..<5 { try lagged.send(Data("\(i)".utf8), to: [b.localPeer], mode: .reliable) }
        XCTAssertTrue(got.isEmpty, "nothing arrives at once")
        XCTAssertEqual(lagged.heldBack, 5)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(got, ["0", "1", "2", "3", "4"], "reliable messages arrive late but in order")
        XCTAssertEqual(lagged.heldBack, 0)
    }

    func testRefusesAMissingPeerAndFlushesOnGoodbye() async throws {
        let network = InMemoryNetwork()
        let a = network.addPeer(named: "a"), b = network.addPeer(named: "b")
        network.connect(a, to: b)
        a.start(); b.start()
        var got = 0
        b.onEvent = { if case .message = $0 { got += 1 } }
        let lagged = LaggedTransport(wrapping: a, settings: SimulatedLag.rough.settings!)
        XCTAssertThrowsError(try lagged.send(Data("x".utf8), to: [PeerID("nobody")], mode: .reliable))
        try lagged.send(Data("bye".utf8), to: [b.localPeer], mode: .reliable)
        XCTAssertEqual(got, 0)
        lagged.stopAfterFlushing()
        XCTAssertEqual(got, 1, "a goodbye isn't lost to the made-up lag")
    }

    func testDropsSomeUnreliableMessages() async throws {
        let network = InMemoryNetwork()
        let a = network.addPeer(named: "a"), b = network.addPeer(named: "b")
        network.connect(a, to: b)
        a.start(); b.start()
        var got = 0
        b.onEvent = { if case .message = $0 { got += 1 } }
        let lagged = LaggedTransport(wrapping: a, settings: .init(latency: 0.01, jitter: 0, unreliableDrop: 0.5))
        for _ in 0..<200 { lagged.broadcast(Data("s".utf8), mode: .unreliable) }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertGreaterThan(got, 40)
        XCTAssertLessThan(got, 160)
        XCTAssertNil(SimulatedLag.off.settings)
    }

    // MARK: The link model

    func testPeerToPeerLinkStallsThenDeliversInABurst() async {
        let dt = 1.0 / 30
        XCTAssertEqual(SimulatedLag.peerToPeer.settings, .peerToPeer)
        var model = LinkModel(settings: .peerToPeer, seed: 3)
        var arrivals: [(sent: Double, at: Double)] = []
        for k in 0..<300 {
            let sent = Double(k) * dt
            if let at = model.deliveryTime(sentAt: sent, reliable: true) { arrivals.append((sent, at)) }
        }
        XCTAssertEqual(arrivals.count, 300, "reliable messages are never lost")
        let lateness = arrivals.map { $0.at - $0.sent }
        XCTAssertLessThan(lateness.sorted()[150], 0.03, "most messages are near instant")
        XCTAssertGreaterThan(lateness.max()!, 0.09, "some wait out a stall")
        XCTAssertLessThan(lateness.max()!, 0.25)
        XCTAssertEqual(arrivals.map(\.at), arrivals.map(\.at).sorted(), "a burst arrives in the order sent")
        // Over ten seconds, several stalls: gaps between arrivals well over a tick.
        let gaps = zip(arrivals.dropFirst(), arrivals).map { $0.at - $1.at }
        XCTAssertGreaterThanOrEqual(gaps.filter { $0 > 0.09 }.count, 6)
    }

    func testLossesComeInRuns() async {
        var model = LinkModel(settings: .init(latency: 0, jitter: 0, unreliableDrop: 0.05, dropRun: 0.5), seed: 5)
        let lost = (0..<20_000).map { model.deliveryTime(sentAt: Double($0) * 0.01, reliable: false) == nil }
        let share = Double(lost.filter { $0 }.count) / Double(lost.count)
        let afterLoss = zip(lost, lost.dropFirst()).filter(\.0)
        let runOn = Double(afterLoss.filter(\.1).count) / Double(afterLoss.count)
        XCTAssertGreaterThan(runOn, share * 4, "a loss makes the next one more likely")
    }

    func testTheSameSeedReplaysTheSameLink() async {
        var a = LinkModel(settings: .peerToPeer, seed: 11), b = LinkModel(settings: .peerToPeer, seed: 11)
        for k in 0..<200 {
            let t = Double(k) * 0.02
            XCTAssertEqual(a.deliveryTime(sentAt: t, reliable: false), b.deliveryTime(sentAt: t, reliable: false))
        }
    }

    func testStallsHoldBackLiveSendsToo() async throws {
        let network = InMemoryNetwork()
        let a = network.addPeer(named: "a"), b = network.addPeer(named: "b")
        network.connect(a, to: b)
        a.start(); b.start()
        var got = 0
        b.onEvent = { if case .message = $0 { got += 1 } }
        // A stall from the very start (0 s after "the previous one"), so long that a busy Mac's late wake-up is still in it.
        let settings = LaggedTransport.Settings(latency: 0, jitter: 0, unreliableDrop: 0, stallEvery: 0...0,
                                                stallLength: 1.5...1.5)
        let lagged = LaggedTransport(wrapping: a, settings: settings)
        for _ in 0..<3 { lagged.broadcast(Data("s".utf8), mode: .unreliable) }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(got, 0, "held during the stall")
        for _ in 0..<100 where got < 3 { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(got, 3, "then all at once")
    }
}
