import XCTest
import GameCore
import TicTacToe
@testable import Networking

// MARK: - Extra test games

/// Real-time game whose public view does NOT change on ticks (only on bumps), so a lost unreliable view is
/// never naturally superseded. Exercises the host's periodic refresh of unreliable views.
enum QuietRealtime: GameDefinition {
    typealias State = TallyGame.State
    typealias Action = TallyGame.Action
    struct PublicView: Codable, Equatable, Sendable { var counts: [Int] }
    typealias PrivateView = TallyGame.PrivateView

    static let info = GameInfo(id: "quiet-rt", title: "Quiet", tagline: "", rules: "", symbol: "star.fill",
                               categories: [.realtime], minPlayers: 1, maxPlayers: 4,
                               tickRate: 40, sendsViewsUnreliably: true)
    static func initialState(players: [PlayerInfo], seed: UInt64) -> State { TallyGame.initialState(players: players, seed: seed) }
    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] { try TallyGame.reduce(&state, input) }
    static func publicView(_ state: State) -> PublicView { PublicView(counts: state.counts) }
    static func privateView(_ state: State, for player: PlayerID) -> PrivateView { TallyGame.privateView(state, for: player) }
    static func result(_ state: State) -> GameResult? { TallyGame.result(state) }
}

/// A game with a tick rate chosen by the test (absurd values must not crash or spin the host).
enum WeirdRate: GameDefinition {
    typealias State = TallyGame.State
    typealias Action = TallyGame.Action
    typealias PublicView = TallyGame.PublicView
    typealias PrivateView = TallyGame.PrivateView
    nonisolated(unsafe) static var rate: Double = 1
    static var info: GameInfo {
        GameInfo(id: "weird-rate", title: "Weird", tagline: "", rules: "", symbol: "star.fill",
                 categories: [.realtime], minPlayers: 1, maxPlayers: 4, tickRate: rate, sendsViewsUnreliably: true)
    }
    static func initialState(players: [PlayerInfo], seed: UInt64) -> State { TallyGame.initialState(players: players, seed: seed) }
    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] { try TallyGame.reduce(&state, input) }
    static func publicView(_ state: State) -> PublicView { TallyGame.publicView(state) }
    static func privateView(_ state: State, for player: PlayerID) -> PrivateView { TallyGame.privateView(state, for: player) }
    static func result(_ state: State) -> GameResult? { TallyGame.result(state) }
}

/// Event-driven game that (wrongly) asks for unreliable views: with no tick stream a lost view could never heal,
/// so the host must send its views reliably.
enum UnreliableTurnBased: GameDefinition {
    typealias State = TallyGame.State
    typealias Action = TallyGame.Action
    typealias PublicView = TallyGame.PublicView
    typealias PrivateView = TallyGame.PrivateView
    static let info = GameInfo(id: "unreliable-tb", title: "UTB", tagline: "", rules: "", symbol: "star.fill",
                               categories: [.party], minPlayers: 1, maxPlayers: 4, sendsViewsUnreliably: true)
    static func initialState(players: [PlayerInfo], seed: UInt64) -> State { TallyGame.initialState(players: players, seed: seed) }
    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] { try TallyGame.reduce(&state, input) }
    static func publicView(_ state: State) -> PublicView { TallyGame.publicView(state) }
    static func privateView(_ state: State, for player: PlayerID) -> PrivateView { TallyGame.privateView(state, for: player) }
    static func result(_ state: State) -> GameResult? { TallyGame.result(state) }
}

#if os(iOS)
import SwiftUI
extension QuietRealtime: GameUI {
    @MainActor static func makeView(_ context: GameViewContext<QuietRealtime>) -> some View { Text("Quiet") }
}
extension WeirdRate: GameUI {
    @MainActor static func makeView(_ context: GameViewContext<WeirdRate>) -> some View { Text("Weird") }
}
extension UnreliableTurnBased: GameUI {
    @MainActor static func makeView(_ context: GameViewContext<UnreliableTurnBased>) -> some View { Text("UTB") }
}
#else
extension QuietRealtime: GameUI {}
extension WeirdRate: GameUI {}
extension UnreliableTurnBased: GameUI {}
#endif

/// Adversarial tests added in review: boundaries, every-phase departures, re-entrancy, lossy real-time.
@MainActor
final class ReviewAdversarialTests: XCTestCase {

    // MARK: Timers from untrusted game code

    func testHugeScheduledTickDelayDoesNotCrashTheHost() async {
        let t = Table(clients: 1)
        t.host.selectGame("tally")
        XCTAssertTrue(t.host.startGame())
        let client = t.contexts(TallyGame.self)[1]
        client.send(.schedule(1e300))          // finite, JSON-encodable, but overflows Duration
        XCTAssertNotNil(t.host.debugPendingTick)
        await drain()
        client.send(.bump)
        XCTAssertEqual(client.publicView.counts, [0, 1], "host still alive and applying input")
        t.host.debugFireScheduledTick()
        XCTAssertEqual(client.publicView.ticks, 1)
    }

    func testAbsurdTickRatesAreClamped() async {
        // Tiny rate: interval overflows Duration unless clamped.
        WeirdRate.rate = 1e-300
        let slow = Table(clients: 0, games: [AnyGame(WeirdRate.self)])
        XCTAssertTrue(slow.host.startGame())
        await drain()
        slow.host.leave()

        // Infinite rate: interval 0 would spin the main actor.
        WeirdRate.rate = .infinity
        let fast = Table(clients: 1, games: [AnyGame(WeirdRate.self)])
        XCTAssertTrue(fast.host.startGame())
        let ctx = fast.contexts(WeirdRate.self)[0]
        try? await Task.sleep(for: .milliseconds(200))
        let ticks = ctx.publicView.ticks
        fast.host.leave()
        XCTAssertGreaterThan(ticks, 0)
        XCTAssertLessThan(ticks, 200, "tick rate must be capped (got \(ticks) ticks in 0.2 s)")
        WeirdRate.rate = 1
    }

    // MARK: Lossy real-time views

    func testLostUnreliablePrivateViewIsEventuallyResent() async {
        let t = Table(clients: 1)
        t.host.selectGame("fast-tally")
        XCTAssertTrue(t.host.startGame())
        let client = t.contexts(FastTally.self)[1]
        t.network.options.dropProbability = 1          // every unreliable view is lost…
        client.send(.bump)
        client.send(.bump)
        XCTAssertEqual(client.privateView.myCount, 0)
        t.network.options.dropProbability = 0          // …then the network recovers
        let healed = await waitUntil(timeout: 2) { client.privateView.myCount == 2 }
        XCTAssertTrue(healed, "a private view lost on the unreliable channel must be resent")
        t.host.leave()
    }

    func testLostUnreliablePublicViewThatStopsChangingIsEventuallyResent() async {
        let t = Table(clients: 1, games: [AnyGame(QuietRealtime.self)])
        XCTAssertTrue(t.host.startGame())
        let client = t.contexts(QuietRealtime.self)[1]
        t.network.options.dropProbability = 1
        client.send(.bump)
        t.network.options.dropProbability = 0
        let healed = await waitUntil(timeout: 2) { client.publicView.counts == [0, 1] }
        XCTAssertTrue(healed, "a public view lost on the unreliable channel must be resent")
        t.host.leave()
    }

    func testUnreliableRefreshDoesNotFloodWhenNothingChanges() async {
        let t = Table(clients: 1, games: [AnyGame(QuietRealtime.self)])
        XCTAssertTrue(t.host.startGame())
        try? await Task.sleep(for: .milliseconds(500))   // ~20 ticks at 40 Hz
        let sent = t.network.stats.unreliableSent
        t.host.leave()
        XCTAssertGreaterThan(sent, 0, "refreshes happen")
        XCTAssertLessThan(sent, 20, "but not on every tick when nothing changed (got \(sent))")
    }

    // MARK: Lobby / selection consistency

    func testBlockedPlayAgainDoesNotDesyncTheSelection() async {
        let net = InMemoryNetwork(peerCount: 3)
        let people = testPlayers(3)
        let host = HostSession(transport: net[0], me: people[0], sessionName: "T", games: allTestGames)
        let a = ClientSession(transport: net[1], me: people[1], games: allTestGames)
        host.selectGame("tic-tac-toe")
        XCTAssertTrue(host.startGame(seed: 1))
        let late = ClientSession(transport: net[2], me: people[2], games: allTestGames)   // joins mid-match
        XCTAssertTrue(late.hasJoined)
        host.returnToLobby()
        XCTAssertTrue(host.startGame(seed: 1) == false, "3 players can't play tic-tac-toe")
        // Finish a 2-player match so we're on the game-over screen with 3 people in the lobby.
        late.leave()
        XCTAssertTrue(host.startGame(seed: 1))
        let late2 = ClientSession(transport: net.addPeer(named: "late2"), me: people[2], games: allTestGames)
        let sessions: [any PlaySession] = [host, a]
        let ctxs: [GameViewContext<TicTacToe>] = sessions.compactMap { $0.phase.runtime as? GameViewContext<TicTacToe> }
        for cell in [0, 3, 1, 4, 2] {
            let current = ctxs[0].publicView.currentPlayer!
            ctxs.first { $0.me == current }!.send(.place(cell))
        }
        XCTAssertEqual(host.phase.kind, .gameOver)
        host.selectGame("tally")                       // the host picks something else on the results screen
        XCTAssertEqual(a.lobby.selectedGameID, "tally")
        XCTAssertFalse(host.playAgain(), "tic-tac-toe again is blocked with 3 people")
        XCTAssertEqual(host.lobby.selectedGameID, a.lobby.selectedGameID, "host and clients agree on the selection")
        XCTAssertEqual(host.lobby.selectedGameID, late2.lobby.selectedGameID)
    }

    func testPlayAgainWithChangedSelectionPublishesIt() async {
        let t = Table(clients: 1)
        t.host.selectGame("tally")
        XCTAssertTrue(t.host.startGame())
        let ctx = t.contexts(TallyGame.self)[0]
        for _ in 0..<3 { ctx.send(.bump) }
        XCTAssertEqual(t.host.phase.kind, .gameOver)
        t.host.selectGame("tic-tac-toe")
        XCTAssertTrue(t.host.playAgain(seed: 3), "play again replays the finished game")
        XCTAssertEqual(t.host.phase.game?.id, "tally")
        XCTAssertEqual(t.clients[0].phase.game?.id, "tally")
        XCTAssertEqual(t.clients[0].lobby.selectedGameID, "tally")
    }

    func testSessionCapIsClampedSoColoursStayUnique() async {
        let n = 11
        let net = InMemoryNetwork(peerCount: n)
        let people = (0..<n).map { PlayerInfo(id: PlayerID("p\($0)"), name: "P\($0)", colorIndex: 0) }
        let host = HostSession(transport: net[0], me: people[0], sessionName: "Big", games: allTestGames, maxPlayers: 12)
        let clients = (1..<n).map { ClientSession(transport: net[$0], me: people[$0], games: allTestGames) }
        XCTAssertLessThanOrEqual(host.lobby.players.count, PlayerPalette.count)
        XCTAssertEqual(Set(host.lobby.players.map(\.colorIndex)).count, host.lobby.players.count, "colours are unique")
        XCTAssertTrue(clients.contains { $0.connectionError == "This game is full" })
    }

    // MARK: Leaving / removal in every phase

    func testClientLeavingOnGameOverScreenBlocksPlayAgain() async {
        let t = Table(clients: 1)
        t.host.selectGame("tic-tac-toe")
        t.host.startGame(seed: 1)
        let ctxs = t.contexts(TicTacToe.self)
        for cell in [0, 3, 1, 4, 2] {
            let current = ctxs[0].publicView.currentPlayer!
            ctxs.first { $0.me == current }!.send(.place(cell))
        }
        XCTAssertEqual(t.host.phase.kind, .gameOver)
        t.clients[0].leave()
        XCTAssertEqual(t.host.phase.kind, .gameOver, "the results stay up")
        XCTAssertEqual(t.host.lobby.players.count, 1)
        XCTAssertFalse(t.host.playAgain())
        XCTAssertEqual(t.host.startBlockedReason, "Waiting for 1 more player. Friends can join, or add a computer player.")
        t.host.returnToLobby()
        XCTAssertEqual(t.host.phase, .lobby)
    }

    func testKickingAnActivePlayerMidMatchForfeits() async {
        let t = Table(clients: 1)
        t.host.selectGame("tic-tac-toe")
        t.host.startGame(seed: 2)
        t.host.kick(t.clients[0].me.id)
        XCTAssertEqual(t.clients[0].phase, .disconnected)
        XCTAssertEqual(t.clients[0].connectionError, "You were removed from the game")
        XCTAssertEqual(t.host.phase.result?.winners, [t.host.me.id])
        XCTAssertFalse(t.host.lobby.isGameInProgress)
    }

    func testHostLeavingMidMatchStopsEverything() async {
        let t = Table(clients: 2)
        t.host.selectGame("fast-tally")
        t.host.startGame()
        let ticked = await waitUntil { (t.contexts(FastTally.self).last?.publicView.ticks ?? 0) >= 2 }
        XCTAssertTrue(ticked)
        t.host.leave()
        XCTAssertTrue(t.clients.allSatisfy { $0.phase == .disconnected && $0.connectionError == "The host ended the session" })
        let sent = t.network.stats.unreliableSent
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(t.network.stats.unreliableSent, sent, "tick loop stopped")
    }

    func testLateJoinerLeavingMidMatchDoesNotDisturbIt() async {
        let net = InMemoryNetwork(peerCount: 3)
        let people = testPlayers(3)
        let host = HostSession(transport: net[0], me: people[0], sessionName: "T", games: allTestGames)
        let a = ClientSession(transport: net[1], me: people[1], games: allTestGames)
        host.selectGame("tic-tac-toe")
        host.startGame(seed: 1)
        let late = ClientSession(transport: net[2], me: people[2], games: allTestGames)
        let before = (host.phase.runtime as! GameViewContext<TicTacToe>).publicView
        late.leave()
        XCTAssertEqual(host.phase.kind, .playing)
        XCTAssertEqual((a.phase.runtime as! GameViewContext<TicTacToe>).publicView, before)
        XCTAssertEqual(host.lobby.players.count, 2)
    }

    func testRejoiningWithSamePlayerIDMidMatchWaitsForNextRound() async {
        let t = Table(clients: 2)
        t.host.selectGame("tally")
        t.host.startGame()
        let ctx = t.contexts(TallyGame.self)[0]
        let leaver = t.clients[1].me
        t.clients[1].leave()
        XCTAssertEqual(ctx.publicView.left, [leaver.id])
        let back = ClientSession(transport: t.network.addPeer(named: "back"), me: leaver, games: allTestGames)
        XCTAssertTrue(back.hasJoined)
        XCTAssertEqual(back.phase, .lobby)
        XCTAssertTrue(back.lobby.isGameInProgress)
        // Its actions are not accepted in the running match.
        try? sendRaw(.action(GameCoding.encode(TallyGame.Action.bump), seq: 1), from: t.network.transports.last!,
                     to: t.network[0].localPeer)
        XCTAssertEqual(ctx.publicView.counts, [0, 0, 0])
    }

    // MARK: Re-entrancy

    func testHostLeavingFromInsideAnEffectCallback() async {
        let t = Table(clients: 2)
        t.host.selectGame("tally")
        t.host.startGame()
        let host = t.host
        host.onEffect = { _ in host.leave() }
        t.contexts(TallyGame.self)[1].send(.announce("bye"))
        XCTAssertEqual(host.phase, .disconnected)
        XCTAssertTrue(t.clients.allSatisfy { $0.phase == .disconnected })
    }

    func testHostReturningToLobbyFromInsideAnEffectCallback() async {
        let t = Table(clients: 1)
        t.host.selectGame("tally")
        t.host.startGame()
        let host = t.host
        host.onEffect = { _ in host.returnToLobby() }
        t.contexts(TallyGame.self)[1].send(.announce("enough"))
        XCTAssertEqual(host.phase, .lobby)
        XCTAssertEqual(t.clients[0].phase, .lobby)
        XCTAssertFalse(t.clients[0].lobby.isGameInProgress)
    }

    func testClientLeavingFromInsideAnEffectCallback() async {
        let t = Table(clients: 2)
        t.host.selectGame("tally")
        t.host.startGame()
        let quitter = t.clients[0]
        quitter.onEffect = { _ in quitter.leave() }
        t.contexts(TallyGame.self)[2].send(.announce("hi"))
        XCTAssertEqual(quitter.phase, .disconnected)
        XCTAssertNil(quitter.connectionError)
        XCTAssertEqual(t.host.phase.kind, .playing)
        XCTAssertEqual(t.host.lobby.players.count, 2)
    }

    func testSerialPumpRunsNestedJobsInFIFOOrder() async {
        let pump = SerialPump()
        var order: [String] = []
        pump.perform {
            order.append("a")
            pump.perform {
                order.append("b")
                pump.perform { order.append("d") }
            }
            pump.perform { order.append("c") }
        }
        XCTAssertEqual(order, ["a", "b", "c", "d"])
        XCTAssertFalse(pump.hasPendingWork)
    }

    // MARK: Stale timers across matches

    func testScheduledTickFromPreviousMatchNeverFiresIntoTheNextOne() async {
        let t = Table(clients: 1)
        t.host.selectGame("tally")
        t.host.startGame()
        t.contexts(TallyGame.self)[1].send(.schedule(0.03))
        t.host.returnToLobby()
        t.host.startGame()
        let fresh = t.contexts(TallyGame.self)[1]
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(fresh.publicView.ticks, 0)
        XCTAssertNil(t.host.debugPendingTick)
    }

    // MARK: Protocol hygiene

    func testActionsSentInTheLobbyDoNotPoisonLaterSequenceNumbers() async throws {
        let t = Table(clients: 1)
        try sendRaw(.action(GameCoding.encode(TallyGame.Action.bump), seq: 50), from: t.network[1], to: t.network[0].localPeer)
        t.host.selectGame("tally")
        t.host.startGame()
        let ctx = t.contexts(TallyGame.self)[1]
        ctx.send(.bump)                     // client seq 1
        XCTAssertEqual(ctx.publicView.counts, [0, 1])
    }

    func testRehelloDuringMatchKeepsTheMatch() async throws {
        let t = Table(clients: 1)
        t.host.selectGame("tally")
        t.host.startGame()
        let ctx = t.contexts(TallyGame.self)[1]
        var me = t.clients[0].me
        me.name = "Renamed"
        try sendRaw(.hello(me), from: t.network[1], to: t.network[0].localPeer)
        XCTAssertTrue(t.clients[0].phase.runtime === ctx)
        XCTAssertEqual(t.clients[0].lobby.player(me.id)?.name, "Renamed")
        ctx.send(.bump)
        XCTAssertEqual(ctx.publicView.counts, [0, 1])
    }

    func testEnvelopeToleratesUnknownTopLevelFieldsAndRejectsMissingVersion() async throws {
        let extra = Data("{\"v\":\(WireEnvelope.currentVersion),\"body\":{\"ping\":{\"_0\":7}},\"trace\":\"x\"}".utf8)
        XCTAssertEqual(try WireCodec.decode(extra), .ping(7))
        XCTAssertThrowsError(try WireCodec.decode(Data("{\"body\":{\"ping\":{\"_0\":7}}}".utf8))) {
            XCTAssertTrue($0 is DecodingError)
        }
        XCTAssertThrowsError(try WireCodec.decode(Data())) { XCTAssertTrue($0 is DecodingError) }
    }

    func testDiscoveryStringsAreClampedByUTF8Bytes() async {
        let family = String(repeating: "👨‍👩‍👧‍👦", count: 60)          // 60 Characters, 1500 UTF-8 bytes
        let clamped = MultipeerService.clamp(family, maxUTF8Bytes: 200)
        XCTAssertLessThanOrEqual(clamped.utf8.count, 200)
        XCTAssertTrue(family.hasPrefix(clamped), "never splits a character")
        XCTAssertEqual(MultipeerService.clamp("Ava", maxUTF8Bytes: 200), "Ava")
    }

    func testEventDrivenGameAskingForUnreliableViewsGetsReliableOnes() async {
        let t = Table(clients: 1, games: [AnyGame(UnreliableTurnBased.self)], options: .init(dropProbability: 1))
        XCTAssertTrue(t.host.startGame())
        let client = t.contexts(UnreliableTurnBased.self)[1]
        client.send(.bump)
        XCTAssertEqual(client.publicView.counts, [0, 1])
        XCTAssertEqual(client.privateView.myCount, 1)
        XCTAssertEqual(t.network.stats.unreliableSent, 0)
    }

    func testDuplicateHapticTargetsBuzzOnce() async {
        let t = Table(clients: 1)
        var clientEffects = 0, hostEffects = 0
        t.clients[0].onEffect = { _ in clientEffects += 1 }
        t.host.onEffect = { _ in hostEffects += 1 }
        t.host.selectGame("tally")
        t.host.startGame()
        let p1 = t.players[1].id, p0 = t.players[0].id
        t.contexts(TallyGame.self)[0].send(.buzz([p1, p1, p0, p0]))
        XCTAssertEqual(clientEffects, 1)
        XCTAssertEqual(hostEffects, 1)
    }

    func testUnansweredClientPingsAreBounded() async {
        let net = InMemoryNetwork(peerCount: 2)
        net[0].start()     // a "host" that never answers
        let client = ClientSession(transport: net[1], me: testPlayers(2)[1], games: allTestGames, host: net[0].localPeer)
        for _ in 0..<100 { client.pingHost() }
        XCTAssertLessThanOrEqual(client.debugPendingPingCount, 16)
    }

    func testRealtimeMatchOverLatentJitteryLossyNetworkConverges() async {
        let t = Table(clients: 3, options: .init(latency: 0.002, unreliableJitter: 0.006, dropProbability: 0.3, seed: 5))
        await t.network.settle()
        XCTAssertTrue(t.clients.allSatisfy(\.hasJoined))
        t.host.selectGame("fast-tally")
        XCTAssertTrue(t.host.startGame())
        await t.network.settle()
        let ctxs = t.contexts(FastTally.self)
        XCTAssertEqual(ctxs.count, 4)
        for c in ctxs.dropFirst() { c.send(.bump) }
        let bumped = await waitUntil(timeout: 3) { ctxs.allSatisfy { $0.publicView.counts == [0, 1, 1, 1] } }
        XCTAssertTrue(bumped, "everyone sees every bump despite loss: \(ctxs.map(\.publicView.counts))")
        ctxs[2].send(.bump)
        ctxs[2].send(.bump)
        let over = await waitUntil(timeout: 3) { t.sessions.allSatisfy { $0.phase.kind == .gameOver } }
        XCTAssertTrue(over)
        await t.network.settle()
        XCTAssertEqual(Set(t.sessions.compactMap(\.phase.result)).count, 1, "one result everywhere")
        // Seats follow the order hellos reached the host, which latency may shuffle.
        var expected = [0, 1, 1, 1]
        expected[ctxs[0].players.firstIndex { $0.id == ctxs[2].me }!] = 3
        XCTAssertTrue(ctxs.allSatisfy { $0.publicView.counts == expected }, "final views: \(ctxs.map(\.publicView.counts))")
        XCTAssertEqual(ctxs.map(\.privateView.myCount), [0, 1, 3, 1])
        XCTAssertGreaterThan(t.network.stats.dropped, 0)
    }
}
