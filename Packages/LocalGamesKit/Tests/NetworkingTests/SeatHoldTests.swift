import XCTest
import GameCore
import TicTacToe
@testable import Networking

/// A dropped player's seat is held for 90 s. A real-time match pauses meanwhile (no ticks, inputs ignored) and
/// every phone shows who it waits for; a turn-based match goes on. The game hears `.playerLeft` only when the hold
/// runs out or the host keeps playing without them. Every scenario runs on the local radio and with FaceTime lag.
@MainActor
final class SeatHoldTests: XCTestCase {
    private func fastState(_ t: LocalPlayTable) throws -> TallyGame.State {
        try GameCoding.decode(TallyGame.State.self, from: XCTUnwrap(t.host.debugStateData()))
    }

    func testSeatIsHeldForNinetySeconds() async throws {
        XCTAssertEqual(HostSession.defaultReconnectGrace, 90)
        for lag in localPlayLagProfiles {
            let t = LocalPlayTable(clients: 2, lag: lag)
            let started = await t.start("tally")
            XCTAssertTrue(started, "\(lag)")
            let away = t.players[1].id
            t.drop(client: 0)
            XCTAssertEqual(t.host.awayPlayers, [away], "\(lag)")
            let seen = await waitUntil(timeout: t.timeout) { t.clients[1].lobby.awayPlayerIDs == [away.rawValue] }
            XCTAssertTrue(seen, "\(lag): the other phones know who is away")

            t.clock.advance(by: 89)
            XCTAssertEqual(t.host.awayPlayers, [away], "\(lag): still held at 89 s")
            XCTAssertEqual(t.host.lobby.players.count, 3, "\(lag)")
            XCTAssertEqual(try t.tallyState().left, [], "\(lag): the game hasn't heard a thing")

            t.clock.advance(by: 1)
            XCTAssertTrue(t.host.awayPlayers.isEmpty, "\(lag): given up at 90 s")
            XCTAssertNil(t.host.lobby.player(away), "\(lag)")
            XCTAssertEqual(try t.tallyState().left, [away], "\(lag): now the game hears playerLeft")
            t.host.leave()
        }
    }

    func testRealtimeMatchPausesWhileSomeoneIsAwayAndResumesWhenTheyAreBack() async throws {
        for lag in localPlayLagProfiles {
            let t = LocalPlayTable(clients: 2, lag: lag)
            let started = await t.start("fast-tally")
            XCTAssertTrue(started, "\(lag)")
            let ticking = await waitUntil(timeout: t.timeout) { ((try? self.fastState(t).ticks) ?? 0) > 3 }
            XCTAssertTrue(ticking, "\(lag)")

            t.drop(client: 0)
            XCTAssertTrue(t.host.lobby.isMatchPaused, "\(lag)")
            XCTAssertTrue(t.host.debugClocksPaused, "\(lag)")
            let told = await waitUntil(timeout: t.timeout) { t.clients[1].lobby.isMatchPaused }
            XCTAssertTrue(told, "\(lag): every phone shows Waiting for …")
            let frozen = try fastState(t).ticks
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(try fastState(t).ticks, frozen, "\(lag): no ticks while someone is away")

            // Inputs are ignored while paused, the host's own and everyone else's.
            t.context(FastTally.self, t.host)?.send(.bump)
            t.context(FastTally.self, t.clients[1])?.send(.bump)
            try await Task.sleep(for: .milliseconds(lag == .off ? 50 : 400))
            XCTAssertEqual(try fastState(t).counts, [0, 0, 0], "\(lag): inputs ignored, not queued")

            t.reconnect(client: 0)
            let back = await waitUntil(timeout: t.timeout) {
                !t.host.lobby.isMatchPaused && !t.clients[1].lobby.isMatchPaused
                    && !t.clients[0].isReconnecting && t.clients[0].phase.kind == .playing
            }
            XCTAssertTrue(back, "\(lag): the pause ends when they're back")
            let resumed = await waitUntil(timeout: t.timeout) { ((try? self.fastState(t).ticks) ?? 0) > frozen }
            XCTAssertTrue(resumed, "\(lag): ticks resume")
            XCTAssertLessThan(try fastState(t).lastElapsed, HostSession.maxTickGap, "\(lag): no catch-up jump")
            XCTAssertEqual(try fastState(t).left, [], "\(lag)")
            t.context(FastTally.self, t.host)?.send(.bump)
            XCTAssertEqual(try fastState(t).counts[0], 1, "\(lag): inputs count again")
            t.host.leave()
        }
    }

    /// The match's computer players think on a clock that pauses with it: a play a bot saw begin keeps its
    /// game-time beat, instead of having the whole pause added (Spoon Ball's bot batter would swing 45 s late).
    func testTheBotsClockPausesWithTheMatch() async throws {
        let t = LocalPlayTable(clients: 2, lag: .off)
        let botBase = ManualBotClock()
        t.host.makeBotClock = { botBase }
        let started = await t.start("fast-tally")
        XCTAssertTrue(started)
        let clock = try XCTUnwrap(t.host.debugBotClock)
        botBase.advance(to: 3)
        XCTAssertFalse(clock.isPaused)
        XCTAssertEqual(clock.now, 3, accuracy: 1e-12)

        t.drop(client: 0)
        XCTAssertTrue(clock.isPaused)
        botBase.advance(by: 45)
        XCTAssertEqual(clock.now, 3, accuracy: 1e-12, "the bots' time stands still while someone is away")

        t.reconnect(client: 0)
        let back = await waitUntil(timeout: t.timeout) { !t.host.lobby.isMatchPaused }
        XCTAssertTrue(back)
        XCTAssertFalse(clock.isPaused)
        botBase.advance(by: 1)
        XCTAssertEqual(clock.now, 4, accuracy: 1e-12, "and carries on without the pause")

        t.host.enterBackground()
        XCTAssertTrue(clock.isPaused, "the host's app going away pauses them too")
        t.host.returnToForeground()
        XCTAssertFalse(clock.isPaused)
        t.host.leave()
    }

    /// Makes every game's own clock (`MatchTimeline`) read the table's manual clock, so a test can skip time.
    /// Returns the undo.
    private func gameTimeFollows(_ t: LocalPlayTable) -> () -> Void {
        let saved = MatchTimeline.uptime
        nonisolated(unsafe) let clock = t.clock
        MatchTimeline.uptime = { MainActor.assumeIsolated { clock.now } }
        return { MatchTimeline.uptime = saved }
    }

    /// Games that keep local times (Spoon Ball's pitch arrival) hear the pause, on the host's phone and on the
    /// phones that stayed, and their own clocks stand still for exactly as long as it lasted.
    func testEveryPhoneStillPlayingHearsThePauseAndHowLongItLasted() async throws {
        for lag in localPlayLagProfiles {
            let t = LocalPlayTable(clients: 2, lag: lag)
            let undo = gameTimeFollows(t)
            defer { undo() }
            let started = await t.start("fast-tally")
            XCTAssertTrue(started, "\(lag)")
            let host = try XCTUnwrap(t.context(FastTally.self, t.host))
            let stayed = try XCTUnwrap(t.context(FastTally.self, t.clients[1]))
            XCTAssertFalse(host.isPaused, "\(lag)")

            t.drop(client: 0)
            XCTAssertTrue(host.isPaused, "\(lag): the host's own game hears the pause at once")
            let told = await waitUntil(timeout: t.timeout) { stayed.isPaused }
            XCTAssertTrue(told, "\(lag): so does every phone still at the table")

            t.clock.advance(by: 30)
            XCTAssertEqual(host.resumeCount, 0, "\(lag)")
            t.reconnect(client: 0)
            let back = await waitUntil(timeout: t.timeout) {
                host.resumeCount == 1 && stayed.resumeCount == 1 && t.clients[0].phase.kind == .playing
            }
            XCTAssertTrue(back, "\(lag)")
            XCTAssertFalse(host.isPaused, "\(lag)")
            XCTAssertFalse(stayed.isPaused, "\(lag)")
            XCTAssertEqual(host.lastPauseSpan, 30, accuracy: 0.001, "\(lag)")
            XCTAssertEqual(stayed.lastPauseSpan, 30, accuracy: 0.001, "\(lag)")
            XCTAssertEqual(stayed.pausedTotal, 30, accuracy: 0.001, "\(lag)")
            let returned = try XCTUnwrap(t.context(FastTally.self, t.clients[0]))
            XCTAssertFalse(returned.isPaused, "\(lag): the phone that came back starts afresh from the resync")
            t.host.leave()
        }
    }

    /// The host's own game hears the time its app spent in the background as a pause, too.
    func testTheHostsOwnGameHearsItsTimeInTheBackgroundAsAPause() async throws {
        let t = LocalPlayTable(clients: 1, lag: .off)
        let undo = gameTimeFollows(t)
        defer { undo() }
        let started = await t.start("fast-tally")
        XCTAssertTrue(started)
        let host = try XCTUnwrap(t.context(FastTally.self, t.host))
        t.host.enterBackground()
        let paused = await waitUntil(timeout: t.timeout) { host.isPaused }
        XCTAssertTrue(paused)
        t.clock.advance(by: 12)
        t.host.returnToForeground()
        let resumed = await waitUntil(timeout: t.timeout) { host.resumeCount == 1 }
        XCTAssertTrue(resumed)
        XCTAssertEqual(host.lastPauseSpan, 12, accuracy: 0.001)
        t.host.leave()
    }

    /// A phone that resyncs in the middle of a pause (its own link blinked) counts the pause only from its fresh
    /// runtime: Ben drops, 10 s later Ava's phone resyncs, 20 s later Ben is back, and Ava's game was paused 20 s.
    func testAPhoneThatResyncsDuringAPauseCountsOnlyItsOwnPart() async throws {
        for lag in localPlayLagProfiles {
            let t = LocalPlayTable(clients: 2, lag: lag)
            let undo = gameTimeFollows(t)
            defer { undo() }
            let started = await t.start("fast-tally")
            XCTAssertTrue(started, "\(lag)")
            let ava = t.clients[1]
            let before = try XCTUnwrap(t.context(FastTally.self, ava))

            t.drop(client: 0)   // Ben
            let paused = await waitUntil(timeout: t.timeout) { before.isPaused }
            XCTAssertTrue(paused, "\(lag)")
            t.clock.advance(by: 10)
            t.drop(client: 1)   // Ava's link blinks
            t.reconnect(client: 1)
            let resynced = await waitUntil(timeout: t.timeout) {
                !ava.isReconnecting && ava.phase.kind == .playing
                    && (t.context(FastTally.self, ava).map { $0 !== before } ?? false)
            }
            XCTAssertTrue(resynced, "\(lag): a fresh runtime from the resync")
            let fresh = try XCTUnwrap(t.context(FastTally.self, ava))
            XCTAssertTrue(fresh.isPaused, "\(lag): still waiting for Ben")

            t.clock.advance(by: 20)
            t.reconnect(client: 0)
            let back = await waitUntil(timeout: t.timeout) { fresh.resumeCount == 1 }
            XCTAssertTrue(back, "\(lag)")
            XCTAssertEqual(fresh.lastPauseSpan, 20, accuracy: 0.001, "\(lag): not 30")
            t.host.leave()
        }
    }

    func testKeepPlayingWithoutThemGivesTheSeatUpAndResumes() async throws {
        for lag in localPlayLagProfiles {
            let t = LocalPlayTable(clients: 2, lag: lag)
            let started = await t.start("fast-tally")
            XCTAssertTrue(started, "\(lag)")
            let away = t.players[1].id
            t.drop(client: 0)
            XCTAssertTrue(t.host.lobby.isMatchPaused, "\(lag)")
            let frozen = try fastState(t).ticks

            t.host.continueWithoutAwayPlayers()
            XCTAssertTrue(t.host.awayPlayers.isEmpty, "\(lag)")
            XCTAssertFalse(t.host.lobby.isMatchPaused, "\(lag)")
            XCTAssertEqual(try fastState(t).left, [away], "\(lag): the game hears playerLeft, as when the hold runs out")
            let unpaused = await waitUntil(timeout: t.timeout) { !t.clients[1].lobby.isMatchPaused }
            XCTAssertTrue(unpaused, "\(lag)")
            let resumed = await waitUntil(timeout: t.timeout) { ((try? self.fastState(t).ticks) ?? 0) > frozen }
            XCTAssertTrue(resumed, "\(lag)")

            // Coming back afterwards (inside the phone's own 90 s wait): a seat in the lobby for the next round.
            t.clock.advance(by: 30)
            t.reconnect(client: 0)
            let inLobby = await waitUntil(timeout: t.timeout) {
                !t.clients[0].isReconnecting && t.clients[0].phase == .lobby
            }
            XCTAssertTrue(inLobby, "\(lag)")
            XCTAssertTrue(t.clients[0].lobby.isGameInProgress, "\(lag)")
            t.clock.advance(by: 120)
            XCTAssertEqual(try fastState(t).left, [away], "\(lag): told once, not again when the hold would have run out")
            t.host.leave()
        }
    }

    func testTurnBasedMatchGoesOnWhileSomeoneIsAway() async throws {
        for lag in localPlayLagProfiles {
            let t = LocalPlayTable(clients: 2, lag: lag)
            let started = await t.start("tally")
            XCTAssertTrue(started, "\(lag)")
            t.drop(client: 0)
            XCTAssertFalse(t.host.lobby.isMatchPaused, "\(lag): turn-based games never pause")
            XCTAssertFalse(t.host.debugClocksPaused, "\(lag)")
            t.context(TallyGame.self, t.host)?.send(.bump)
            t.context(TallyGame.self, t.clients[1])?.send(.bump)
            let moved = await waitUntil(timeout: t.timeout) {
                (try? t.tallyState().counts) == t.tally([0: 1, 2: 1])
            }
            XCTAssertTrue(moved, "\(lag): play goes on")
            t.reconnect(client: 0)
            let back = await waitUntil(timeout: t.timeout) {
                t.context(TallyGame.self, t.clients[0])?.publicView.counts == t.tally([0: 1, 2: 1])
            }
            XCTAssertTrue(back, "\(lag): back with everything that happened meanwhile")
            t.host.leave()
        }
    }

    func testTurnBasedMatchWaitsOnlyOnTheMissingPlayersTurn() async throws {
        for lag in localPlayLagProfiles {
            let t = LocalPlayTable(clients: 1, lag: lag)
            let started = await t.start("tic-tac-toe")
            XCTAssertTrue(started, "\(lag)")
            let hostCtx = try XCTUnwrap(t.context(TicTacToe.self, t.host))
            if hostCtx.publicView.currentPlayer == t.players[0].id {
                hostCtx.send(.place(4))   // the host goes first (seats are shuffled); then it's the client's turn
            }
            XCTAssertEqual(hostCtx.publicView.currentPlayer, t.players[1].id, "\(lag)")
            let marks = hostCtx.publicView.board.compactMap { $0 }.count
            t.drop(client: 0)
            hostCtx.send(.place(8))
            XCTAssertEqual(hostCtx.publicView.board.compactMap { $0 }.count, marks,
                           "\(lag): it's the missing player's turn, so the game waits")
            XCTAssertNotNil(hostCtx.lastError, "\(lag)")
            t.reconnect(client: 0)
            let back = await waitUntil(timeout: t.timeout) { t.context(TicTacToe.self, t.clients[0]) != nil }
            XCTAssertTrue(back, "\(lag)")
            t.context(TicTacToe.self, t.clients[0])?.send(.place(0))
            let played = await waitUntil(timeout: t.timeout) {
                hostCtx.publicView.board.compactMap { $0 }.count == marks + 1
            }
            XCTAssertTrue(played, "\(lag): their turn, taken when they're back")
            t.host.leave()
        }
    }

    func testKeepPlayingInATwoPlayerGameEndsItAndSaysWhoWins() async throws {
        for lag in localPlayLagProfiles {
            let t = LocalPlayTable(clients: 1, lag: lag)
            let started = await t.start("tic-tac-toe")
            XCTAssertTrue(started, "\(lag)")
            XCTAssertNil(t.host.continueWithoutAwayOutcome, "\(lag): nobody away")
            t.drop(client: 0)
            let outcome = try XCTUnwrap(t.host.continueWithoutAwayOutcome, "\(lag)")
            XCTAssertTrue(outcome.endsGame, "\(lag): one player can't go on in a two-player game")
            XCTAssertEqual(outcome.winners, [t.players[0].id], "\(lag): the host is the one left")

            t.host.continueWithoutAwayPlayers()
            XCTAssertEqual(t.host.phase.kind, .gameOver, "\(lag): the game ends, as the button said")
            guard case let .gameOver(_, result) = t.host.phase else { return XCTFail("\(lag)") }
            XCTAssertEqual(result.standings.first { $0.playerID == t.players[0].id }?.rank, 1, "\(lag)")
            XCTAssertNil(t.host.continueWithoutAwayOutcome, "\(lag)")
            t.host.leave()
        }
    }

    func testKeepPlayingWithEnoughPlayersLeftGoesOn() async throws {
        let t = LocalPlayTable(clients: 2, lag: .off)
        let started = await t.start("tally")
        XCTAssertTrue(started)
        t.drop(client: 0)
        let outcome = try XCTUnwrap(t.host.continueWithoutAwayOutcome)
        XCTAssertFalse(outcome.endsGame)
        XCTAssertEqual(outcome.winners, [])
        t.host.continueWithoutAwayPlayers()
        XCTAssertEqual(t.host.phase.kind, .playing)
        t.host.leave()
    }

    /// Keep playing does what the hold running out does (`playerLeftMatch`): the game's own ending when it has
    /// one, else the host ends a game left with too few to play at all, else play goes on.
    func testContinueOutcomeMatchesWhatTheHoldRunningOutWouldDo() async {
        let a = PlayerID("a"), b = PlayerID("b"), c = PlayerID("c")
        func outcome(_ remaining: [PlayerID], min: Int, game: GameResult? = nil) -> ContinueWithoutAwayOutcome {
            ContinueWithoutAwayOutcome(seats: [a, b, c], remaining: remaining, minPlayers: min, gameResult: game)
        }
        XCTAssertTrue(outcome([a], min: 2).endsGame)
        XCTAssertEqual(outcome([a], min: 2).winners, [a])
        XCTAssertEqual(outcome([a], min: 2).result?.headline, "Everyone else left")
        XCTAssertEqual(outcome([a], min: 2).result?.standings.map(\.rank), [1, 2, 2])
        XCTAssertFalse(outcome([a, b], min: 2).endsGame)
        XCTAssertFalse(outcome([a, b], min: 3).endsGame, "below the game's minimum it is the game's call, as on a hold")
        XCTAssertNil(outcome([a, b], min: 3).result)
        XCTAssertFalse(outcome([a], min: 1).endsGame, "solo-able games go on")
        XCTAssertTrue(outcome([], min: 1).endsGame)

        let own = GameResult(standings: [PlayerStanding(playerID: a, rank: 1), PlayerStanding(playerID: b, rank: 1),
                                         PlayerStanding(playerID: c, rank: 1)], headline: "It's a tie!")
        XCTAssertEqual(outcome([a, b], min: 3, game: own).result, own, "the game's own ending, headline and all")
        XCTAssertEqual(outcome([a, b], min: 3, game: own).winners, [a, b, c])
    }

    /// A game that plays on below its own minimum when someone leaves (as it would when the hold runs out) plays
    /// on when the host keeps playing without them; one that ends itself ends with exactly its own result.
    func testKeepPlayingFollowsTheGamesOwnEnding() async throws {
        let games = allTestGames + [AnyGame(TrioTally.self), AnyGame(TrioQuit.self)]
        let t = LocalPlayTable(clients: 2, lag: .off, games: games)
        let started = await t.start("trio-tally")
        XCTAssertTrue(started)
        t.drop(client: 0)
        let goesOn = try XCTUnwrap(t.host.continueWithoutAwayOutcome)
        XCTAssertFalse(goesOn.endsGame, "Trio Tally doesn't end itself, and two can still play")
        t.host.continueWithoutAwayPlayers()
        XCTAssertEqual(t.host.phase.kind, .playing)
        t.host.leave()

        let q = LocalPlayTable(clients: 2, lag: .off, games: games)
        let quitStarted = await q.start("trio-quit")
        XCTAssertTrue(quitStarted)
        q.drop(client: 0)
        let ends = try XCTUnwrap(q.host.continueWithoutAwayOutcome)
        XCTAssertTrue(ends.endsGame)
        XCTAssertEqual(ends.result?.headline, "Trio Quit: someone left")
        q.host.continueWithoutAwayPlayers()
        guard case let .gameOver(_, result) = q.host.phase else { return XCTFail("ended") }
        XCTAssertEqual(result, ends.result, "exactly what the confirmation showed")
        q.host.leave()
    }

    func testPauseFlagSurvivesTheWireAndOlderLobbiesDecode() async throws {
        var lobby = LobbyState(sessionName: "T", hostID: PlayerID("h"), players: [])
        lobby.isMatchPaused = true
        let data = try GameCoding.encode(lobby)
        XCTAssertTrue(try GameCoding.decode(LobbyState.self, from: data).isMatchPaused)
        let old = Data(#"{"sessionName":"T","hostID":"h","players":[],"maxPlayers":8,"isGameInProgress":true}"#.utf8)
        XCTAssertFalse(try GameCoding.decode(LobbyState.self, from: old).isMatchPaused)
    }
}

/// `TallyGame` that needs three players and ends on its own, with its own headline, when one leaves.
enum TrioQuit: GameDefinition {
    struct State: Codable, Sendable {
        var tally: TallyGame.State
        var leaver: PlayerID?
    }
    typealias Action = TallyGame.Action
    typealias PublicView = TallyGame.PublicView
    typealias PrivateView = TallyGame.PrivateView

    static let info = GameInfo(id: "trio-quit", title: "Trio Quit", tagline: "Three or nothing", rules: "Bump.",
                               symbol: "star.fill", categories: [.party], minPlayers: 3, maxPlayers: 4)
    static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        State(tally: TallyGame.initialState(players: players, seed: seed))
    }
    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        if case let .playerLeft(p) = input, state.leaver == nil { state.leaver = p }
        return try TallyGame.reduce(&state.tally, input)
    }
    static func publicView(_ state: State) -> PublicView { TallyGame.publicView(state.tally) }
    static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        TallyGame.privateView(state.tally, for: player)
    }
    static func result(_ state: State) -> GameResult? {
        guard let leaver = state.leaver else { return nil }
        let standings = state.tally.players.map { PlayerStanding(playerID: $0, rank: $0 == leaver ? 2 : 1) }
        return GameResult(standings: standings, headline: "Trio Quit: someone left")
    }
}

/// `TallyGame` that needs three players and never ends on its own when one leaves.
enum TrioTally: GameDefinition {
    typealias State = TallyGame.State
    typealias Action = TallyGame.Action
    typealias PublicView = TallyGame.PublicView
    typealias PrivateView = TallyGame.PrivateView

    static let info = GameInfo(id: "trio-tally", title: "Trio Tally", tagline: "Three to play", rules: "Bump.",
                               symbol: "star.fill", categories: [.party], minPlayers: 3, maxPlayers: 4)
    static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        TallyGame.initialState(players: players, seed: seed)
    }
    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        try TallyGame.reduce(&state, input)
    }
    static func publicView(_ state: State) -> PublicView { TallyGame.publicView(state) }
    static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        TallyGame.privateView(state, for: player)
    }
    static func result(_ state: State) -> GameResult? { TallyGame.result(state) }
}

#if os(iOS)
import SwiftUI
extension TrioTally: GameUI {
    @MainActor static func makeView(_ context: GameViewContext<TrioTally>) -> some View { Text("Trio Tally") }
}
extension TrioQuit: GameUI {
    @MainActor static func makeView(_ context: GameViewContext<TrioQuit>) -> some View { Text("Trio Quit") }
}
#else
extension TrioTally: GameUI {}
extension TrioQuit: GameUI {}
#endif
