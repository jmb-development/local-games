import XCTest
import GameCore
@testable import Networking

@MainActor
final class InMemoryNetworkTests: XCTestCase {
    func testStartedPeersAutoConnectAndDeliverSynchronously() async throws {
        let net = InMemoryNetwork(peerCount: 3)
        var events0: [TransportEvent] = [], events1: [TransportEvent] = []
        net[0].onEvent = { events0.append($0) }
        net[1].onEvent = { events1.append($0) }
        net[0].start()
        XCTAssertTrue(net[0].connectedPeers.isEmpty)
        net[1].start()
        XCTAssertEqual(events0, [.peerConnected(PeerID("peer2"))])
        XCTAssertEqual(events1, [.peerConnected(PeerID("peer1"))])
        net[2].start()
        XCTAssertEqual(net[2].connectedPeers, [PeerID("peer1"), PeerID("peer2")])

        try net[0].send(Data("hi".utf8), to: [net[1].localPeer], mode: .reliable)
        XCTAssertEqual(events1.last, .message(Data("hi".utf8), from: PeerID("peer1")))   // delivered inside send
        net[0].broadcast(Data("all".utf8), mode: .unreliable)
        XCTAssertEqual(events1.last, .message(Data("all".utf8), from: PeerID("peer1")))
        XCTAssertEqual(net.stats.reliableSent, 1)
        XCTAssertEqual(net.stats.unreliableSent, 2)
        XCTAssertEqual(net.stats.delivered, 3)
    }

    func testSendingToUnconnectedPeerThrowsAndSendsNothing() async {
        let net = InMemoryNetwork(peerCount: 3, options: .init(autoConnect: false))
        net.transports.forEach { $0.start() }
        XCTAssertThrowsError(try net[0].send(Data(), to: [net[1].localPeer], mode: .reliable)) {
            XCTAssertEqual($0 as? TransportError, .notConnected(PeerID("peer2")))
        }
        net.connect(net[0], to: net[1])
        XCTAssertThrowsError(try net[0].send(Data(), to: [net[1].localPeer, net[2].localPeer], mode: .reliable))
        XCTAssertEqual(net.stats.delivered, 0, "validation happens before any delivery")
        let stopped = net.addPeer(named: "late")
        XCTAssertThrowsError(try stopped.send(Data(), to: [], mode: .reliable)) {
            XCTAssertEqual($0 as? TransportError, .notStarted)
        }
    }

    func testConnectDisconnectAndStopEmitEvents() async {
        let net = InMemoryNetwork(peerCount: 3, options: .init(autoConnect: false))
        net.transports.forEach { $0.recordsEvents = true; $0.start() }
        net.connect(net[0], to: net[1])
        net.connect(net[0], to: net[1])   // idempotent
        net.connect(net[0], to: net[2])
        XCTAssertEqual(net[0].eventLog, [.peerConnected(PeerID("peer2")), .peerConnected(PeerID("peer3"))])
        net.disconnect(net[0], from: net[2])
        XCTAssertEqual(net[2].eventLog.last, .peerDisconnected(PeerID("peer1")))
        net.disconnect(net[0])
        XCTAssertEqual(net[1].eventLog.last, .peerDisconnected(PeerID("peer1")))
        XCTAssertTrue(net[0].connectedPeers.isEmpty)
        net.connect(net[1], to: net[2])
        net[1].stop()
        XCTAssertFalse(net[1].isStarted)
        XCTAssertEqual(net[2].eventLog.last, .peerDisconnected(PeerID("peer2")))
        net.connect(net[1], to: net[2])   // stopped transports can't link
        XCTAssertTrue(net[2].connectedPeers.isEmpty)
    }

    func testDropsAreSeededAndOnlyAffectUnreliable() async throws {
        func run(seed: UInt64) throws -> (Int, Int) {
            let net = InMemoryNetwork(peerCount: 2, options: .init(dropProbability: 0.5, seed: seed))
            var received = 0
            net[1].onEvent = { if case .message = $0 { received += 1 } }
            net.transports.forEach { $0.start() }
            for _ in 0..<200 { try net[0].send(Data([1]), to: [net[1].localPeer], mode: .unreliable) }
            for _ in 0..<50 { try net[0].send(Data([2]), to: [net[1].localPeer], mode: .reliable) }
            return (received, net.stats.dropped)
        }
        let a = try run(seed: 7), b = try run(seed: 7), c = try run(seed: 8)
        XCTAssertEqual(a.0, b.0, "same seed, same losses")
        XCTAssertEqual(a.0 + a.1, 250)
        XCTAssertGreaterThan(a.1, 50)
        XCTAssertLessThan(a.1, 150)
        XCTAssertNotEqual(a.1, c.1)
    }

    func testLatencyDeliversLaterAndKeepsReliableOrder() async throws {
        let net = InMemoryNetwork(peerCount: 2, options: .init(latency: 0.01))
        var got: [UInt8] = []
        net[1].onEvent = { if case let .message(d, _) = $0 { got.append(d[0]) } }
        net.transports.forEach { $0.start() }
        for i in 0..<20 { try net[0].send(Data([UInt8(i)]), to: [net[1].localPeer], mode: .reliable) }
        XCTAssertTrue(got.isEmpty, "nothing arrives synchronously with latency")
        XCTAssertEqual(net.inFlightCount, 20)
        await net.settle()
        XCTAssertEqual(got, (0..<20).map(UInt8.init))
        XCTAssertEqual(net.inFlightCount, 0)
    }

    func testJitterCanReorderUnreliableMessages() async throws {
        let net = InMemoryNetwork(peerCount: 2, options: .init(latency: 0.001, unreliableJitter: 0.03, seed: 3))
        var got: [UInt8] = []
        net[1].onEvent = { if case let .message(d, _) = $0 { got.append(d[0]) } }
        net.transports.forEach { $0.start() }
        for i in 0..<30 { try net[0].send(Data([UInt8(i)]), to: [net[1].localPeer], mode: .unreliable) }
        await net.settle()
        XCTAssertEqual(Set(got), Set((0..<30).map(UInt8.init)))
        XCTAssertNotEqual(got, (0..<30).map(UInt8.init), "jitter should reorder at least one pair")
    }

    func testMessagesInFlightAcrossADroppedLinkAreLost() async throws {
        let net = InMemoryNetwork(peerCount: 2, options: .init(latency: 0.01))
        var messages = 0
        net[1].onEvent = { if case .message = $0 { messages += 1 } }
        net.transports.forEach { $0.start() }
        try net[0].send(Data([1]), to: [net[1].localPeer], mode: .reliable)
        net.disconnect(net[0])
        net.connect(net[0], to: net[1])   // a new link must not resurrect the old message
        await net.settle()
        XCTAssertEqual(messages, 0)
    }

    func testTransportOutlivesNetworkFacade() async throws {
        var transports: [InMemoryTransport] = []
        do {
            let net = InMemoryNetwork(peerCount: 2)
            transports = net.transports
        }
        var got = 0
        transports[1].onEvent = { if case .message = $0 { got += 1 } }
        transports.forEach { $0.start() }
        // An optimized build may let go of `transports` right after its last use, before the message is counted.
        try withExtendedLifetime(transports) {
            try transports[0].send(Data([1]), to: [transports[1].localPeer], mode: .reliable)
            XCTAssertEqual(got, 1)
        }
    }
}
