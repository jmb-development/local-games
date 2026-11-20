import XCTest
import GameCore
import TicTacToe
@testable import Networking

@MainActor
final class SessionLobbyTests: XCTestCase {
    func testThreePlayersJoinWithDistinctColoursAndMirroredLobby() async {
        let t = Table(clients: 2)
        XCTAssertEqual(t.host.lobby.players.map(\.id), t.players.map(\.id))
        XCTAssertEqual(Set(t.host.lobby.players.map(\.colorIndex)).count, 3, "colours are unique")
        for c in t.clients {
            XCTAssertTrue(c.hasJoined)
            XCTAssertEqual(c.hostPeer, t.network[0].localPeer)
            XCTAssertEqual(c.lobby, t.host.lobby)
            XCTAssertEqual(c.me, t.host.lobby.player(c.me.id), "client adopts the host-assigned colour")
            XCTAssertEqual(c.phase, .lobby)
            XCTAssertFalse(c.isHost)
        }
        XCTAssertTrue(t.host.isHost)
        XCTAssertEqual(t.host.lobby.hostID, t.players[0].id)
        XCTAssertEqual(t.host.lobby.sessionName, "Test table")

        t.host.selectGame("tally")
        XCTAssertEqual(t.clients[1].lobby.selectedGameID, "tally")
        XCTAssertEqual(t.clients[1].selectedGame?.id, "tally")
        t.host.selectGame("no-such-game")
        XCTAssertEqual(t.host.lobby.selectedGameID, "tally", "unknown ids are ignored")
    }

    func testStartRefusedWithTooFewOrTooManyPlayers() async {
        let alone = Table(clients: 0)
        XCTAssertEqual(alone.host.startBlockedReason, "Choose a game to start")
        alone.host.selectGame("tic-tac-toe")
        XCTAssertFalse(alone.host.canStart)
        XCTAssertEqual(alone.host.startBlockedReason, "Waiting for 1 more player. Friends can join, or add a computer player.")
        XCTAssertFalse(alone.host.startGame())
        XCTAssertEqual(alone.host.phase, .lobby)

        let crowd = Table(clients: 2)
        crowd.host.selectGame("tic-tac-toe")
        XCTAssertEqual(crowd.host.startBlockedReason, "Tic-Tac-Toe is for up to 2 players. Remove someone or pick another game.")
        XCTAssertFalse(crowd.host.startGame())
        XCTAssertTrue(crowd.clients.allSatisfy { $0.phase == .lobby })
        crowd.clients[1].leave()
        XCTAssertTrue(crowd.host.canStart)
    }

    func testKickRemovesPlayerAndBlocksRejoinFromThatPeer() async throws {
        let t = Table(clients: 2)
        let victim = t.clients[1]
        t.host.kick(victim.me.id)
        XCTAssertEqual(victim.phase, .disconnected)
        XCTAssertEqual(victim.connectionError, "You were removed from the game")
        XCTAssertEqual(t.host.lobby.players.count, 2)
        XCTAssertEqual(t.clients[0].lobby.players.count, 2)
        XCTAssertTrue(t.clients[0].toasts.contains { $0.message == "\(victim.me.name) left" })
        XCTAssertTrue(t.host.toasts.contains { $0.message == "\(victim.me.name) was removed" })

        // The same peer trying again is turned away.
        let peer = t.network[2]
        peer.recordsEvents = true
        peer.onEvent = nil
        peer.start()
        try sendRaw(.hello(victim.me), from: peer, to: t.network[0].localPeer)
        XCTAssertEqual(t.host.lobby.players.count, 2)
        t.host.kick(t.host.me.id)   // the host can't kick itself
        XCTAssertEqual(t.host.lobby.players.count, 2)
    }

    func testClientLeavingLobbyIsRemovedAndBroadcast() async {
        let t = Table(clients: 2)
        t.clients[0].leave()
        XCTAssertEqual(t.clients[0].phase, .disconnected)
        XCTAssertNil(t.clients[0].connectionError, "a normal leave is not an error")
        XCTAssertEqual(t.host.lobby.players.map(\.id), [t.players[0].id, t.players[2].id])
        XCTAssertEqual(t.clients[1].lobby, t.host.lobby)
    }

    func testHostLeavingEndsSessionForEveryone() async {
        let t = Table(clients: 2)
        t.host.leave()
        XCTAssertEqual(t.host.phase, .disconnected)
        for c in t.clients {
            XCTAssertEqual(c.phase, .disconnected)
            XCTAssertEqual(c.connectionError, "The host ended the session")
        }
        XCTAssertFalse(t.host.startGame())
    }

    func testHostVanishingDisconnectsClients() async {
        let t = Table(clients: 1)
        t.network.disconnect(t.network[0])
        XCTAssertEqual(t.clients[0].phase, .disconnected)
        XCTAssertEqual(t.clients[0].connectionError, "Lost connection to the host")
    }

    func testVersionMismatchHelloIsTurnedAway() async throws {
        let t = Table(clients: 0)
        let stranger = t.network.addPeer(named: "old-app")
        stranger.recordsEvents = true
        stranger.start()
        let hello = try GameCoding.encode(WireEnvelope(.hello(PlayerInfo(id: PlayerID("x"), name: "X")), version: 0))
        try stranger.send(hello, to: [t.network[0].localPeer], mode: .reliable)
        guard case let .kicked(reason)? = messages(in: stranger).last else { return XCTFail("expected kicked") }
        XCTAssertTrue(reason.contains("different versions"))
        XCTAssertEqual(t.host.lobby.players.count, 1)
    }

    func testClientSeesVersionMismatchFromHost() async throws {
        let net = InMemoryNetwork(peerCount: 2)
        let fakeHost = net[0]
        fakeHost.start()
        let client = ClientSession(transport: net[1], me: testPlayers(2)[1], games: allTestGames)
        try fakeHost.send(GameCoding.encode(WireEnvelope(.welcome(LobbyState(sessionName: "", hostID: PlayerID("h"), players: [])),
                                                         version: WireEnvelope.currentVersion + 1)),
                          to: [net[1].localPeer], mode: .reliable)
        XCTAssertEqual(client.phase, .disconnected)
        XCTAssertTrue(client.connectionError?.contains("different versions") == true)
    }

    func testDuplicatePlayerIDAndFullSessionAreRejected() async throws {
        let net = InMemoryNetwork(peerCount: 4)
        let people = testPlayers(3)
        let host = HostSession(transport: net[0], me: people[0], sessionName: "Tiny", games: allTestGames, maxPlayers: 2)
        let first = ClientSession(transport: net[1], me: people[1], games: allTestGames)
        let clone = ClientSession(transport: net[2], me: people[1], games: allTestGames)
        XCTAssertTrue(first.hasJoined)
        XCTAssertEqual(clone.phase, .disconnected)
        XCTAssertEqual(clone.connectionError, "You're already in this game on another device.")
        let late = ClientSession(transport: net[3], me: people[2], games: allTestGames)
        XCTAssertEqual(late.connectionError, "This game is full")
        XCTAssertEqual(host.lobby.players.count, 2)
    }

    func testRehelloUpdatesNameAndSanitisesInput() async throws {
        let t = Table(clients: 1)
        let peer = t.network[1]
        var renamed = t.clients[0].me
        renamed.name = "   "
        renamed.avatar = "\u{1F642}"
        try sendRaw(.hello(renamed), from: peer, to: t.network[0].localPeer)
        let stored = try XCTUnwrap(t.host.lobby.player(renamed.id))
        XCTAssertEqual(stored.name, "Player")
        XCTAssertEqual(stored.avatar, PlayerAvatar.fallback)
        XCTAssertEqual(t.host.lobby.players.count, 2)
    }

    func testMeshClientsIgnoreEachOther() async throws {
        // With autoConnect the clients are linked to each other too (like an MC mesh); they must not get confused.
        let t = Table(clients: 2)
        XCTAssertTrue(t.network[1].connectedPeers.contains(t.network[2].localPeer))
        try sendRaw(.kicked(reason: "spoof"), from: t.network[2], to: t.network[1].localPeer)
        try sendRaw(.lobby(LobbyState(sessionName: "fake", hostID: PlayerID("x"), players: [])),
                    from: t.network[2], to: t.network[1].localPeer)
        XCTAssertEqual(t.clients[0].phase, .lobby)
        XCTAssertEqual(t.clients[0].lobby.sessionName, "Test table")
    }

    func testExplicitHostThatDropsBeforeWelcomeFailsTheJoin() async {
        let net = InMemoryNetwork(peerCount: 2)
        net[0].start()
        let client = ClientSession(transport: net[1], me: testPlayers(2)[1], games: allTestGames, host: net[0].localPeer)
        XCTAssertFalse(client.hasJoined)
        net.disconnect(net[0])
        XCTAssertEqual(client.phase, .disconnected)
        XCTAssertEqual(client.connectionError, "Couldn't join the game")
    }

    func testPingMeasuresRoundTrips() async {
        let t = Table(clients: 2, options: .init(latency: 0.005))
        await t.network.settle()
        XCTAssertTrue(t.clients.allSatisfy(\.hasJoined))
        t.host.pingAll()
        t.clients[0].pingHost()
        await t.network.settle()
        XCTAssertEqual(Set(t.host.roundTripTimes.keys), Set(t.players.dropFirst().map(\.id)))
        XCTAssertGreaterThanOrEqual(t.host.roundTripTimes.values.min() ?? 0, 0.009)
        XCTAssertGreaterThanOrEqual(t.clients[0].hostRoundTrip ?? 0, 0.009)
    }

    func testToastsAreCappedAndDismissable() async {
        let t = Table(clients: 0)
        for i in 0..<6 { t.host.feedback.toast("t\(i)") }
        XCTAssertEqual(t.host.toasts.map(\.message), ["t2", "t3", "t4", "t5"])
        t.host.dismissToast(t.host.toasts[0].id)
        XCTAssertEqual(t.host.toasts.map(\.message), ["t3", "t4", "t5"])
    }

    func testPhaseEquality() async {
        let game = AnyGame(TicTacToe.self)
        let r1 = GameResult(standings: [], headline: "a")
        XCTAssertEqual(SessionPhase.lobby, .lobby)
        XCTAssertNotEqual(SessionPhase.lobby, .starting)
        XCTAssertEqual(SessionPhase.gameOver(game: game, result: r1), .gameOver(game: AnyGame(TicTacToe.self), result: r1))
        XCTAssertNotEqual(SessionPhase.gameOver(game: game, result: r1),
                          .gameOver(game: AnyGame(TallyGame.self), result: r1))
        XCTAssertEqual(SessionPhase.disconnected.kind, .disconnected)
        XCTAssertNil(SessionPhase.lobby.runtime)
    }
}
