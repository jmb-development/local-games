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

    func testRefusesAMissingPeerAndFlushesOnGoodbye() throws {
        let network = InMemoryNetwork()
        let a = network.addPeer(named: "a"), b = network.addPeer(named: "b"), c = network.addPeer(named: "c")
        network.connect(a, to: b)
        a.start(); b.start(); c.start()
        var got = 0
        b.onEvent = { if case .message = $0 { got += 1 } }
        let lagged = LaggedTransport(wrapping: a, settings: SimulatedLag.rough.settings!)
        XCTAssertThrowsError(try lagged.send(Data("x".utf8), to: [c.localPeer], mode: .reliable))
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
}
