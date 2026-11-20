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

    func testPauseFlagSurvivesTheWireAndOlderLobbiesDecode() async throws {
        var lobby = LobbyState(sessionName: "T", hostID: PlayerID("h"), players: [])
        lobby.isMatchPaused = true
        let data = try GameCoding.encode(lobby)
        XCTAssertTrue(try GameCoding.decode(LobbyState.self, from: data).isMatchPaused)
        let old = Data(#"{"sessionName":"T","hostID":"h","players":[],"maxPlayers":8,"isGameInProgress":true}"#.utf8)
        XCTAssertFalse(try GameCoding.decode(LobbyState.self, from: old).isMatchPaused)
    }
}
