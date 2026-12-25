import XCTest
import GameCore
@testable import Networking

/// SharePlay transport: framing, ordering, chunking, host election and peer mapping, plus whole sessions over an
/// `InMemorySharePlayCall` (the GroupActivities glue itself only runs on a device).
@MainActor
final class SharePlayTransportTests: XCTestCase {
    let token = UUID()

    private func makeHost(_ call: InMemorySharePlayCall, name: String = "Ava") -> SharePlayTransport {
        SharePlayTransport(channel: call.addParticipant(), role: .host, displayName: name, hostToken: token, hostName: name)
    }

    private func makeClient(_ call: InMemorySharePlayCall, name: String, token: UUID? = nil) -> SharePlayTransport {
        SharePlayTransport(channel: call.addParticipant(), role: .client, displayName: name,
                           hostToken: token ?? self.token, hostName: "Ava")
    }

    private func player(_ name: String) -> PlayerInfo {
        PlayerInfo(id: PlayerID(name.lowercased()), name: name, colorIndex: 0)
    }

    // MARK: Framing

    func testFramesRoundTrip() async {
        let frames: [SharePlayFrame] = [
            .reliable(epoch: 0xDEADBEEF, seq: 7, first: true, last: false, payload: Data([1, 2, 3])),
            .reliable(epoch: 1, seq: UInt32.max, first: false, last: true, payload: Data()),
            .unreliable(Data("snapshot".utf8)),
            .hostAnnounce(token: token, link: 0xFEEDF00D),
            .hostQuery(token: token),
            .hostClaim(token: token, link: 5, term: 0, firm: false),
            .hostClaim(token: token, link: UInt32.max, term: 70_000, firm: true),
        ]
        for f in frames { XCTAssertEqual(SharePlayFrame.decode(f.encode()), f) }
        XCTAssertEqual(SharePlayFrame.unreliable(Data(count: 10)).encode().count, 10 + SharePlayFrame.unreliableHeaderSize)
        XCTAssertNil(SharePlayFrame.decode(Data()))
        XCTAssertNil(SharePlayFrame.decode(Data([0xA1])))
        XCTAssertNil(SharePlayFrame.decode(Data([0x7B, 1, 2])), "JSON or another format is rejected")
        XCTAssertNil(SharePlayFrame.decode(Data([0xA1, 1, 0, 0])), "truncated reliable header")
        XCTAssertNil(SharePlayFrame.decode(Data([0xA1, 3, 1, 2])), "short token")
        XCTAssertNil(SharePlayFrame.decode(SharePlayFrame.hostClaim(token: token, link: 5, term: 1, firm: true).encode().dropLast()))
        XCTAssertNil(SharePlayFrame.decode(Data([0xA1, 9])), "unknown kind")
        // Decoding a slice (non-zero startIndex) works too.
        let padded = Data([0, 0]) + SharePlayFrame.unreliable(Data([9])).encode()
        XCTAssertEqual(SharePlayFrame.decode(padded.dropFirst(2)), .unreliable(Data([9])))
    }

    func testLargeMessagesAreChunkedAndJoined() async {
        let payload = Data((0..<100_000).map { UInt8($0 % 251) })
        let frames = SharePlayFrame.reliableFrames(payload, epoch: 3, firstSeq: 10, chunk: 32 * 1024)
        XCTAssertEqual(frames.count, 4)
        var inbox = SharePlayInbox()
        var out: [Data] = []
        for case let .reliable(e, seq, first, last, chunk) in frames.reversed() {
            XCTAssertLessThanOrEqual(chunk.count, 32 * 1024)
            out += inbox.receive(epoch: e, seq: seq - 10, first: first, last: last, payload: chunk, now: 0)
        }
        XCTAssertEqual(out, [payload], "reordered chunks are joined in order")
        XCTAssertEqual(SharePlayFrame.reliableFrames(Data(), epoch: 1, firstSeq: 0, chunk: 8).count, 1, "empty message")
    }

    // MARK: Ordering

    func testInboxReordersDropsDuplicatesAndSkipsAStalledGap() async {
        var inbox = SharePlayInbox()
        func frame(_ seq: UInt32, _ byte: UInt8, now: TimeInterval = 0, first: Bool = true, last: Bool = true) -> [Data] {
            inbox.receive(epoch: 1, seq: seq, first: first, last: last, payload: Data([byte]), now: now)
        }
        XCTAssertEqual(frame(1, 11), [])
        XCTAssertEqual(frame(0, 10), [Data([10]), Data([11])])
        XCTAssertEqual(frame(0, 10), [], "duplicate")
        XCTAssertEqual(frame(1, 11), [], "duplicate")
        // seq 2 is lost; 3 and 4 wait for it, then the gap is skipped after the timeout.
        XCTAssertEqual(frame(3, 13, now: 5), [])
        XCTAssertEqual(frame(4, 14, now: 5.5), [])
        XCTAssertEqual(inbox.flushIfStalled(now: 6), [], "not yet")
        XCTAssertEqual(inbox.flushIfStalled(now: 6.6), [Data([13]), Data([14])])
        XCTAssertEqual(frame(2, 12), [], "a late frame from a skipped gap is dropped")
        XCTAssertEqual(frame(5, 15), [Data([15])])
        // A skipped gap resumes at the next message start, never mid-message.
        XCTAssertEqual(frame(7, 17, now: 10, first: false, last: true), [])
        XCTAssertEqual(frame(8, 18, now: 10), [])
        XCTAssertEqual(inbox.flushIfStalled(now: 20), [Data([18])])
        // A new epoch (the sender restarted) starts a fresh sequence.
        XCTAssertEqual(inbox.receive(epoch: 2, seq: 0, first: true, last: true, payload: Data([1]), now: 30), [Data([1])])
        XCTAssertEqual(inbox.expected, 1)
        XCTAssertEqual(inbox.receive(epoch: 1, seq: 9, first: true, last: true, payload: Data([9]), now: 31), [],
                       "a late frame from a replaced link is stale")
        XCTAssertEqual(inbox.epoch, 2)
        inbox.reset()   // the link dropped
        XCTAssertEqual(inbox.receive(epoch: 2, seq: 1, first: true, last: true, payload: Data([2]), now: 32), [])
        XCTAssertEqual(inbox.receive(epoch: 3, seq: 0, first: true, last: true, payload: Data([3]), now: 33), [Data([3])])
    }

    func testTransportReordersReliableMessagesAndFlushesStalledOnes() async throws {
        let call = InMemorySharePlayCall()
        let host = makeHost(call)
        let client = makeClient(call, name: "Ben")
        var got: [String] = []
        client.onEvent = { if case let .message(d, _) = $0 { got.append(String(decoding: d, as: UTF8.self)) } }
        host.start(); client.start()
        var clock: TimeInterval = 100
        client.now = { clock }
        let peer = try XCTUnwrap(host.connectedPeers.first)
        call.holdsMessages = true
        for word in ["one", "two", "three"] { try host.send(Data(word.utf8), to: [peer], mode: .reliable) }
        call.deliverHeld { $0.reversed() }
        XCTAssertEqual(got, ["one", "two", "three"])

        for word in ["four", "five", "six"] { try host.send(Data(word.utf8), to: [peer], mode: .reliable) }
        call.deliverHeld { Array($0.dropFirst()) }   // "four" is lost
        XCTAssertEqual(got.count, 3, "held behind the gap")
        clock += 1
        client.flushStalledFrames()
        XCTAssertEqual(got.count, 3, "still within the gap timeout")
        clock += SharePlayService.gapTimeout
        client.flushStalledFrames()
        XCTAssertEqual(got, ["one", "two", "three", "five", "six"])
    }

    // MARK: Host election and peers

    func testClientFindsTheHostAndSeesOnlyIt() async throws {
        let call = InMemorySharePlayCall()
        let host = makeHost(call)
        host.start()
        let ben = makeClient(call, name: "Ben")
        let cleo = makeClient(call, name: "Cleo")
        var benEvents: [TransportEvent] = []
        ben.onEvent = { benEvents.append($0) }
        ben.start(); cleo.start()
        XCTAssertEqual(ben.hostPeer, host.localPeer, "the host's PeerID is the same on every phone")
        XCTAssertEqual(cleo.hostPeer, host.localPeer)
        XCTAssertEqual(host.localPeer.displayName, "Ava")
        XCTAssertEqual(ben.connectedPeers, [host.localPeer], "clients don't see each other")
        XCTAssertEqual(host.connectedPeers.count, 2)
        XCTAssertTrue(host.connectedPeers.allSatisfy { $0.displayName == "Player" }, "names come from hello")
        XCTAssertEqual(benEvents, [.peerConnected(host.localPeer)])
        XCTAssertEqual(ben.localPeer.displayName, "Ben")
    }

    func testHostThatStartsAfterTheClientsIsFound() async {
        let call = InMemorySharePlayCall()
        let ben = makeClient(call, name: "Ben")
        let host = makeHost(call)
        ben.start()
        XCTAssertNil(ben.hostPeer)
        host.start()
        XCTAssertEqual(ben.hostPeer, host.localPeer, "the host announces itself to everyone already there")
    }

    func testOnlyTheTokenHolderCanClaimTheGame() async {
        let call = InMemorySharePlayCall()
        let impostor = SharePlayTransport(channel: call.addParticipant(), role: .host, displayName: "Eve",
                                          hostToken: UUID(), hostName: "Eve")
        impostor.start()
        let ben = makeClient(call, name: "Ben")
        ben.start()
        XCTAssertNil(ben.hostPeer, "an announcement for another token is ignored")
        XCTAssertTrue(ben.connectedPeers.isEmpty)
        let host = makeHost(call)
        host.start()
        XCTAssertEqual(ben.hostPeer, host.localPeer)
    }

    func testMessagesFromNonHostsAreIgnoredByClients() async throws {
        let call = InMemorySharePlayCall()
        let host = makeHost(call); host.start()
        let ben = makeClient(call, name: "Ben"); ben.start()
        let cleoChannel = call.addParticipant()
        let cleo = SharePlayTransport(channel: cleoChannel, role: .client, displayName: "Cleo", hostToken: token, hostName: "Ava")
        cleo.start()
        var benGot = 0
        ben.onEvent = { if case .message = $0 { benGot += 1 } }
        // Cleo forges frames straight at Ben's participant.
        let benID = call.channels[1].localParticipant
        cleoChannel.send(SharePlayFrame.unreliable(Data("x".utf8)).encode(), to: [benID], reliable: false) { _ in }
        cleoChannel.send(SharePlayFrame.hostAnnounce(token: token, link: 7).encode(), to: [benID], reliable: true) { _ in }
        XCTAssertEqual(benGot, 0)
        XCTAssertEqual(ben.hostPeer, host.localPeer, "a second announcement can't steal a present host")
    }

    func testParticipantsLeavingAndRejoiningDisconnectAndReconnect() async throws {
        let call = InMemorySharePlayCall()
        let host = makeHost(call); host.start()
        let benChannel = call.addParticipant()
        let ben = SharePlayTransport(channel: benChannel, role: .client, displayName: "Ben", hostToken: token, hostName: "Ava")
        var hostEvents: [TransportEvent] = []
        host.onEvent = { hostEvents.append($0) }
        ben.start()
        let benPeer = try XCTUnwrap(host.connectedPeers.first)
        ben.stop()
        XCTAssertTrue(benChannel.didLeave)
        XCTAssertFalse(benChannel.didEnd, "a client leaving doesn't end SharePlay")
        XCTAssertEqual(hostEvents, [.peerConnected(benPeer), .peerDisconnected(benPeer)])
        XCTAssertTrue(host.isRunning)

        // The same participant comes back with a restarted app (new transport, new epoch).
        let again = SharePlayTransport(channel: benChannel, role: .client, displayName: "Ben", hostToken: token, hostName: "Ava")
        var got: [Data] = []
        again.onEvent = { if case let .message(d, _) = $0 { got.append(d) } }
        again.start()
        XCTAssertEqual(host.connectedPeers, [benPeer])
        try host.send(Data([42]), to: [benPeer], mode: .reliable)
        XCTAssertEqual(got, [Data([42])], "the sequence restarted, nothing is held back")
    }

    /// Only the client sees the host drop and come back (a network blip on its side). The host keeps sending on
    /// its link; the client must keep accepting it, and its new hello must reach the host.
    func testOneSidedBlipSeenByTheClientKeepsBothDirectionsFlowing() async throws {
        let call = InMemorySharePlayCall()
        let hostChannel = call.addParticipant()
        let host = SharePlayTransport(channel: hostChannel, role: .host, displayName: "Ava", hostToken: token, hostName: "Ava")
        host.start()
        let benChannel = call.addParticipant()
        let ben = SharePlayTransport(channel: benChannel, role: .client, displayName: "Ben", hostToken: token, hostName: "Ava")
        var benGot: [Data] = [], benEvents: [TransportEvent] = []
        ben.onEvent = {
            benEvents.append($0)
            if case let .message(d, _) = $0 { benGot.append(d) }
        }
        var hostGot: [Data] = []
        host.onEvent = { if case let .message(d, _) = $0 { hostGot.append(d) } }
        ben.start()
        let benPeer = try XCTUnwrap(host.connectedPeers.first)
        try host.send(Data([1]), to: [benPeer], mode: .reliable)
        try ben.send(Data([1]), to: [host.localPeer], mode: .reliable)

        let everyone = call.channels.reduce(into: Set<UUID>()) { $0.insert($1.localParticipant) }
        benChannel.receive(.participantsChanged(everyone.subtracting([hostChannel.localParticipant])))
        benChannel.receive(.participantsChanged(everyone))
        XCTAssertEqual(ben.connectedPeers, [host.localPeer])
        XCTAssertEqual(benEvents.suffix(2), [.peerDisconnected(host.localPeer), .peerConnected(host.localPeer)])

        try host.send(Data([2]), to: [benPeer], mode: .reliable)
        try ben.send(Data([2]), to: [host.localPeer], mode: .reliable)
        XCTAssertEqual(benGot, [Data([1]), Data([2])], "the host's unchanged link is still accepted")
        XCTAssertEqual(hostGot, [Data([1]), Data([2])], "the client's new link is accepted")
    }

    /// Only the host sees the client drop and come back. The host forgets the peer, so the client has to relink
    /// (and say hello again) even though its own participant list never changed.
    func testOneSidedBlipSeenByTheHostRelinksTheClient() async throws {
        let call = InMemorySharePlayCall()
        let hostChannel = call.addParticipant()
        let host = SharePlayTransport(channel: hostChannel, role: .host, displayName: "Ava", hostToken: token, hostName: "Ava")
        host.start()
        let benChannel = call.addParticipant()
        let ben = SharePlayTransport(channel: benChannel, role: .client, displayName: "Ben", hostToken: token, hostName: "Ava")
        var benGot: [Data] = [], benEvents: [TransportEvent] = []
        ben.onEvent = {
            benEvents.append($0)
            if case let .message(d, _) = $0 { benGot.append(d) }
        }
        var hostGot: [Data] = []
        host.onEvent = { if case let .message(d, _) = $0 { hostGot.append(d) } }
        ben.start()
        let benPeer = try XCTUnwrap(host.connectedPeers.first)
        try host.send(Data([1]), to: [benPeer], mode: .reliable)
        try ben.send(Data([1]), to: [host.localPeer], mode: .reliable)
        XCTAssertEqual(benEvents.filter { $0 == .peerConnected(host.localPeer) }.count, 1,
                       "a repeated announcement on the same link doesn't relink")

        let everyone = call.channels.reduce(into: Set<UUID>()) { $0.insert($1.localParticipant) }
        hostChannel.receive(.participantsChanged(everyone.subtracting([benChannel.localParticipant])))
        hostChannel.receive(.participantsChanged(everyone))
        XCTAssertEqual(host.connectedPeers, [benPeer])
        XCTAssertEqual(benEvents.suffix(2), [.peerDisconnected(host.localPeer), .peerConnected(host.localPeer)],
                       "the client relinks so its session says hello again")

        try host.send(Data([2]), to: [benPeer], mode: .reliable)
        try ben.send(Data([2]), to: [host.localPeer], mode: .reliable)
        XCTAssertEqual(benGot, [Data([1]), Data([2])])
        XCTAssertEqual(hostGot, [Data([1]), Data([2])])
    }

    func testUnreliableLimitRecoversAfterARunOfSuccessfulSends() async throws {
        let call = InMemorySharePlayCall()
        let host = makeHost(call); host.start()
        let ben = makeClient(call, name: "Ben"); ben.start()
        let peer = host.connectedPeers[0]
        call.unreliableSizeLimit = 600
        try host.send(Data(count: 1000), to: [peer], mode: .unreliable)   // a one-off failure
        XCTAssertEqual(host.unreliableLimit, SharePlayService.minUnreliableLimit)
        call.unreliableSizeLimit = nil
        for _ in 0..<(SharePlayService.unreliableRecoveryRun * 8) {
            try host.send(Data(count: 100), to: [peer], mode: .unreliable)
        }
        XCTAssertEqual(host.unreliableLimit, SharePlayService.defaultUnreliableLimit)
    }

    func testHostStopEndsSharePlayForEveryone() async {
        let call = InMemorySharePlayCall()
        let hostChannel = call.addParticipant()
        let host = SharePlayTransport(channel: hostChannel, role: .host, displayName: "Ava", hostToken: token, hostName: "Ava")
        host.start()
        let ben = makeClient(call, name: "Ben")
        var ended = 0
        ben.onEnded = { ended += 1 }
        var events: [TransportEvent] = []
        ben.onEvent = { events.append($0) }
        ben.start()
        host.stop()
        XCTAssertTrue(hostChannel.didEnd)
        XCTAssertEqual(ended, 1)
        XCTAssertTrue(ben.sessionEnded)
        XCTAssertFalse(ben.isRunning)
        XCTAssertEqual(events.last, .peerDisconnected(host.localPeer))
        XCTAssertThrowsError(try ben.send(Data(), to: [host.localPeer], mode: .reliable))
    }

    func testSendErrorsAndUnreliableSizing() async throws {
        let call = InMemorySharePlayCall()
        let host = makeHost(call)
        XCTAssertThrowsError(try host.send(Data(), to: [], mode: .reliable)) { XCTAssertEqual($0 as? TransportError, .notStarted) }
        host.start()
        let ben = makeClient(call, name: "Ben"); ben.start()
        let stranger = PeerID("Nobody#x")
        XCTAssertThrowsError(try host.send(Data(), to: [stranger], mode: .reliable)) {
            XCTAssertEqual($0 as? TransportError, .notConnected(stranger))
        }
        var got: [Data] = []
        ben.onEvent = { if case let .message(d, _) = $0 { got.append(d) } }
        let peer = host.connectedPeers[0]

        let small = Data(count: 100), big = Data(count: 5000)
        try host.send(small, to: [peer], mode: .unreliable)
        XCTAssertEqual(call.sentLog.last?.reliable, false)
        try host.send(big, to: [peer], mode: .unreliable)
        XCTAssertEqual(call.sentLog.last?.reliable, true, "too big for the unreliable channel: goes reliably")
        XCTAssertEqual(got, [small, big])

        call.unreliableSizeLimit = 1000
        try host.send(Data(count: 1500), to: [peer], mode: .unreliable)   // refused and lost
        XCTAssertEqual(host.unreliableLimit, 751)
        try host.send(Data(count: 900), to: [peer], mode: .unreliable)
        XCTAssertEqual(call.sentLog.last?.reliable, true, "the lowered limit sends it reliably")
        XCTAssertEqual(got.count, 3)
    }

    // MARK: Sessions over SharePlay

    func testWholeMatchOverSharePlay() async throws {
        let call = InMemorySharePlayCall()
        let ava = player("Ava"), ben = player("Ben"), cleo = player("Cleo")
        let host = HostSession(transport: makeHost(call), me: ava, sessionName: "Ava's game", games: allTestGames)
        let clients = [ClientSession(transport: makeClient(call, name: "Ben"), me: ben, games: allTestGames),
                       ClientSession(transport: makeClient(call, name: "Cleo"), me: cleo, games: allTestGames)]
        XCTAssertEqual(host.lobby.players.map(\.id), [ava.id, ben.id, cleo.id])
        XCTAssertTrue(clients.allSatisfy(\.hasJoined))
        XCTAssertEqual(clients[0].hostPeer?.displayName, "Ava")

        host.selectGame("tally")
        XCTAssertTrue(host.startGame(seed: 1))
        let ctx = try XCTUnwrap(clients[1].phase.runtime as? GameViewContext<TallyGame>)
        for _ in 0..<TallyGame.target { ctx.send(.bump) }
        XCTAssertEqual(host.phase.kind, .gameOver)
        XCTAssertEqual(clients[0].phase.kind, .gameOver)
        XCTAssertEqual(clients[0].phase.result?.standings.first?.playerID, cleo.id)

        // A late joiner lands in the lobby.
        let dev = player("Dev")
        let late = ClientSession(transport: makeClient(call, name: "Dev"), me: dev, games: allTestGames)
        XCTAssertTrue(late.hasJoined)
        XCTAssertEqual(host.lobby.players.count, 4)

        // The host ends it: everyone is told why and SharePlay ends.
        host.leave()
        XCTAssertEqual(clients[0].connectionError, "The host ended the session")
        XCTAssertEqual(late.phase, .disconnected)
    }

    func testBigViewsAndRealtimeViewsCrossSharePlay() async throws {
        let call = InMemorySharePlayCall()
        let ava = player("Ava"), ben = player("Ben")
        let host = HostSession(transport: makeHost(call), me: ava, sessionName: "Race", games: allTestGames)
        let client = ClientSession(transport: makeClient(call, name: "Ben"), me: ben, games: allTestGames)
        host.selectGame("fast-tally")
        XCTAssertTrue(host.startGame(seed: 2))
        let ctx = try XCTUnwrap(client.phase.runtime as? GameViewContext<FastTally>)
        ctx.send(.bump)
        let ticked = await waitUntil { ctx.publicView.ticks > 3 }
        XCTAssertTrue(ticked, "tick snapshots arrive")
        XCTAssertTrue(call.sentLog.contains { !$0.reliable }, "real-time views use the unreliable messenger")
        XCTAssertEqual(ctx.publicView.counts, [0, 1])
        host.leave()
    }

    func testClientLeavingFreesTheSeatAndTheCallEndingStopsEveryone() async {
        let call = InMemorySharePlayCall()
        let ava = player("Ava"), ben = player("Ben")
        let host = HostSession(transport: makeHost(call), me: ava, sessionName: "T", games: allTestGames)
        let client = ClientSession(transport: makeClient(call, name: "Ben"), me: ben, games: allTestGames)
        XCTAssertEqual(host.lobby.players.count, 2)
        client.leave()
        XCTAssertEqual(host.lobby.players.count, 1, "goodbye frees the seat at once")
        let ben2 = ClientSession(transport: makeClient(call, name: "Ben"), me: player("Bo"), games: allTestGames)
        XCTAssertTrue(ben2.hasJoined)
        var ended = false
        (host.transport as? SharePlayTransport)?.onEnded = { ended = true }
        call.endForEveryone()
        XCTAssertTrue(ended)
        XCTAssertFalse((host.transport as! SharePlayTransport).isRunning)
    }
}
