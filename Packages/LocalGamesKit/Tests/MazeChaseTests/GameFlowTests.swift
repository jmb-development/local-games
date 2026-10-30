import XCTest
import GameCore
@testable import MazeChase

final class GameFlowTests: XCTestCase {
    func testInfo() {
        let info = MC.info
        XCTAssertEqual(info.id, "maze-chase")
        XCTAssertEqual(info.minPlayers, 1)
        XCTAssertEqual(info.maxPlayers, 1)
        XCTAssertEqual(info.minimumAge, 5)
        XCTAssertEqual(info.categories, [.solo, .realtime])
        XCTAssertEqual(info.tickRate, 30)
        XCTAssertTrue(info.sendsViewsUnreliably)
        XCTAssertGreaterThanOrEqual(info.rules.components(separatedBy: "\n\n").count, 4)
    }

    func testInitialState() {
        let s = MC.initialState(players: .sample(1), seed: 1)
        XCTAssertEqual(s.phase, .ready)
        XCTAssertEqual(s.phaseTime, MC.Tuning.firstReadyTime)
        XCTAssertEqual(s.lives, 3)
        XCTAssertEqual(s.level, 1)
        XCTAssertEqual(s.score, 0)
        XCTAssertEqual(s.pellets.count, 146)
        XCTAssertEqual(s.powers, [true, true, true, true])
        XCTAssertEqual(s.ghosts.map(\.kind), [.red, .pink, .blue, .orange])
        XCTAssertEqual(s.name, "Ava")
        XCTAssertNil(MC.result(s))
    }

    func testReadyCountsDownIntoPlay() throws {
        var s = MC.initialState(players: .sample(1), seed: 1)
        try tickFor(&s, seconds: 2.9)
        XCTAssertEqual(s.phase, .ready)
        XCTAssertEqual(s.pac.x, 9)
        XCTAssertEqual(s.ghost(.red)?.x, 9)
        try tickFor(&s, seconds: 0.2)
        XCTAssertEqual(s.phase, .playing)
    }

    // MARK: Lives

    func testLosingALifeResetsPositionsButKeepsDots() throws {
        var s = playingState(seed: 2)
        try tickFor(&s, seconds: 0.5)
        let x = s.pac.x, y = s.pac.y
        s.setGhost(.red) { g in g.x = x; g.y = y }
        let effects = try MC.reduce(&s, .tick(elapsed: 1.0 / 60))
        XCTAssertEqual(s.phase, .dying)
        let score = s.score
        let eaten = s.pellets.filter { !$0 }.count
        XCTAssertGreaterThan(eaten, 0)
        XCTAssertEqual(s.lives, 2)
        XCTAssertTrue(effects.haptics.contains(.error))
        let view = MC.publicView(s)
        XCTAssertEqual(view.phase, .dying)
        // Nothing moves during the death animation.
        let frozen = s.ghosts
        try tickFor(&s, seconds: 1)
        XCTAssertEqual(s.ghosts, frozen)
        XCTAssertEqual(s.phase, .dying)
        try tickFor(&s, seconds: 0.7)
        XCTAssertEqual(s.phase, .ready)
        XCTAssertEqual(s.pac.x, 9)
        XCTAssertEqual(s.pac.y, 15)
        XCTAssertEqual(s.pac.dir, .left)
        XCTAssertEqual(s.ghosts.map(\.mode), [.roaming, .home, .home, .home])
        XCTAssertEqual(s.ghost(.red)?.x, 9)
        XCTAssertEqual(s.ghost(.red)?.y, 7)
        XCTAssertEqual(s.score, score)
        XCTAssertEqual(s.pellets.filter { !$0 }.count, eaten, "dots stay eaten")
        try tickFor(&s, seconds: 2.1)
        XCTAssertEqual(s.phase, .playing)
    }

    func testBonusLifeAtTenThousandOnlyOnce() throws {
        var s = playingState(ghosts: false)
        s.score = 9_995
        let effects = try tickFor(&s, seconds: 0.2)
        XCTAssertEqual(s.score, 10_005)
        XCTAssertEqual(s.lives, 4)
        XCTAssertTrue(s.bonusLifeAwarded)
        XCTAssertEqual(effects.announcements.count, 1)
        s.score = 19_995
        try tickFor(&s, seconds: 0.2)
        XCTAssertEqual(s.lives, 4)
    }

    // MARK: Levels

    func testClearingTheLastDotStartsTheNextLevel() throws {
        var s = playingState(ghosts: true)
        let last = try XCTUnwrap(MC.Maze.classic.pelletIndex(at: Cell(8, 15)))
        s.pellets = s.pellets.indices.map { $0 == last }
        s.powers = [false, false, false, false]
        let effects = try tickFor(&s, seconds: 0.2)
        XCTAssertEqual(s.phase, .levelClear)
        XCTAssertEqual(s.score, 10)
        XCTAssertEqual(MC.dotsLeft(MC.publicView(s)), 0)
        XCTAssertTrue(effects.haptics.contains(.success))
        XCTAssertEqual(effects.announcements.first, "Level 1 cleared! The ghosts get faster…")
        try tickFor(&s, seconds: 2.3)
        XCTAssertEqual(s.level, 2)
        XCTAssertEqual(s.phase, .ready)
        XCTAssertEqual(s.pellets, Array(repeating: true, count: 146))
        XCTAssertEqual(s.powers, [true, true, true, true])
        XCTAssertEqual(s.pac.x, 9)
        XCTAssertEqual(s.lives, 3)
        XCTAssertEqual(MC.publicView(s).level, 2)
        // Level 2 ghosts are faster and stay frightened for less time.
        XCTAssertGreaterThan(MC.Tuning.ghostSpeed(level: 2), MC.Tuning.ghostSpeed(level: 1))
        XCTAssertEqual(MC.Tuning.frightDuration(level: 2), 6)
        s.phase = .playing
        s.placePac(Cell(2, 15), moving: .left)
        try tickUntil(&s, until: { $0.frightTime > 0 }, limit: 0.5)
        XCTAssertEqual(s.frightTime, 6, accuracy: 0.05)
    }

    // MARK: Game over

    func testLastLifeEndsTheGameWithTheScore() throws {
        var s = playingState(seed: 6)
        s.lives = 1
        s.score = 1_230
        s.level = 3
        let x = s.pac.x, y = s.pac.y
        s.setGhost(.red) { g in g.x = x; g.y = y }
        _ = try MC.reduce(&s, .tick(elapsed: 1.0 / 60))
        XCTAssertEqual(s.phase, .dying)
        XCTAssertEqual(s.lives, 0)
        let effects = try tickFor(&s, seconds: 1.7)
        XCTAssertEqual(s.phase, .gameOver)
        XCTAssertTrue(effects.haptics.contains(.heavy))
        XCTAssertNil(MC.result(s), "the GAME OVER banner shows first")
        XCTAssertThrowsError(try MC.reduce(&s, .action(.turn(.up), from: s.player))) {
            XCTAssertEqual($0 as? GameError, .gameOver)
        }
        try tickFor(&s, seconds: 2.6)
        let result = try XCTUnwrap(MC.result(s))
        XCTAssertEqual(result.standings.count, 1)
        XCTAssertEqual(result.standings[0].playerID, s.player)
        XCTAssertEqual(result.standings[0].rank, 1)
        XCTAssertEqual(result.standings[0].score, 1_230)
        XCTAssertEqual(result.standings[0].detail, "Level 3")
        XCTAssertEqual(result.headline, "Game over — Ava scored 1,230 points!")
        XCTAssertFalse(result.headline.contains("p1"), "no raw player IDs")
        // Finished games ignore time and reject actions.
        let frozen = try encoded(s)
        try tickFor(&s, seconds: 1)
        XCTAssertEqual(try encoded(s), frozen)
        XCTAssertThrowsError(try MC.reduce(&s, .action(.pause, from: s.player)))
    }

    func testFullGamesThroughTheSimulator() throws {
        for seed: UInt64 in [1, 2] {
            for playerCount in [1, 2] {
                var sim = GameSimulator<MC>(playerCount: playerCount, seed: seed)
                let me = sim[0]
                let turns: [MC.Direction] = [.up, .right, .down, .left, .up, .left]
                var maxViewBytes = 0
                var deaths = 0
                var lastLives = sim.state.lives
                var ticks = 0
                while !sim.isOver && ticks < 40_000 {
                    if ticks % 17 == 0 && sim.publicView().phase != .gameOver {
                        try sim.send(.turn(turns[(ticks / 17 + Int(seed)) % turns.count]), as: me)
                    }
                    try sim.tick(hostTick)
                    ticks += 1
                    if sim.state.lives < lastLives { deaths += 1 }
                    lastLives = sim.state.lives
                    if ticks % 10 == 0 { maxViewBytes = max(maxViewBytes, try encoded(sim.publicView()).count) }
                }
                let result = try XCTUnwrap(sim.result, "seed \(seed), \(playerCount) players: no result")
                XCTAssertEqual(result.standings.map(\.playerID), [me])
                XCTAssertEqual(result.standings[0].score, sim.state.score)
                XCTAssertGreaterThan(sim.state.score, 0)
                XCTAssertTrue(result.standings[0].detail?.hasPrefix("Level ") ?? false)
                XCTAssertGreaterThanOrEqual(deaths, 3)
                XCTAssertLessThan(maxViewBytes, 600)
                XCTAssertNil(sim.scheduledTick, "a real-time game never needs scheduled ticks")
                XCTAssertNoThrow(try sim.fireScheduledTick())
                _ = try sim.codableRoundTrip()
            }
        }
    }

    // MARK: Illegal actions

    func testIllegalActionsAreRejectedWithoutChangingState() throws {
        var sim = GameSimulator<MC>(playerCount: 2, seed: 3)
        let me = sim[0], watcher = sim[1]
        func rejects(_ action: MC.Action, as player: PlayerID, _ message: String? = nil,
                     line: UInt = #line) throws {
            let before = try encoded(sim.state)
            XCTAssertThrowsError(try sim.send(action, as: player), line: line) { error in
                if let message { XCTAssertEqual((error as? GameError)?.message, message, line: line) }
            }
            XCTAssertEqual(try encoded(sim.state), before, "state changed on a rejected action", line: line)
        }
        try rejects(.turn(.up), as: PlayerID("stranger"), GameError.unknownPlayer.message)
        try rejects(.turn(.up), as: watcher, "Only Ava is playing this game")
        try rejects(.pause, as: watcher)
        try rejects(.resume, as: me, "The game isn't paused")
        try sim.send(.pause, as: me)
        XCTAssertTrue(sim.publicView().paused)
        try rejects(.pause, as: me, "The game is already paused")
        try rejects(.turn(.left), as: me, "The game is paused — tap Resume to keep playing")
        try sim.send(.resume, as: me)
        XCTAssertFalse(sim.publicView().paused)
        try sim.send(.turn(.right), as: me)   // legal

        // After the game is over every action is rejected.
        try sim.playerLeft(me)
        try rejects(.turn(.up), as: me, GameError.gameOver.message)
        try rejects(.resume, as: me, GameError.gameOver.message)
    }

    func testTurningDuringTheDeathAnimationIsQuietlyAccepted() throws {
        var s = playingState()
        let x = s.pac.x, y = s.pac.y
        s.setGhost(.red) { g in g.x = x; g.y = y }
        _ = try MC.reduce(&s, .tick(elapsed: 1.0 / 60))
        XCTAssertEqual(s.phase, .dying)
        XCTAssertNoThrow(try MC.reduce(&s, .action(.turn(.up), from: s.player)))
    }

    func testMalformedActionsDoNotDecode() {
        XCTAssertThrowsError(try GameCoding.decode(MC.Action.self, from: Data(#"{"turn":{"_0":7}}"#.utf8)))
        XCTAssertThrowsError(try GameCoding.decode(MC.Action.self, from: Data(#"{"jump":{}}"#.utf8)))
    }

    // MARK: Pause

    func testPauseFreezesTime() throws {
        var sim = GameSimulator<MC>(playerCount: 1, seed: 8)
        for _ in 0..<120 { try sim.tick(hostTick) }
        try sim.send(.pause, as: sim[0])
        let frozen = sim.publicView()
        for _ in 0..<90 { try sim.tick(hostTick) }
        XCTAssertEqual(sim.publicView(), frozen)
        try sim.send(.resume, as: sim[0])
        try sim.tick(hostTick)
        XCTAssertGreaterThan(sim.publicView().tick, frozen.tick)
    }

    // MARK: Leaving

    func testPlayerLeavingEndsTheGameInEveryPhase() throws {
        func leave(_ state: MC.State, line: UInt = #line) throws {
            var s = state
            let score = s.score
            _ = try MC.reduce(&s, .playerLeft(PlayerID("someone-else")))
            XCTAssertNil(MC.result(s), "a stranger leaving changes nothing", line: line)
            _ = try MC.reduce(&s, .playerLeft(s.player))
            let result = try XCTUnwrap(MC.result(s), line: line)
            XCTAssertEqual(result.standings.first?.score, score, line: line)
            XCTAssertEqual(result.headline, "Ava left the maze with \(MC.formatted(score)) points", line: line)
            // Leaving twice, or ticks afterwards, change nothing.
            let after = try encoded(s)
            _ = try MC.reduce(&s, .playerLeft(s.player))
            _ = try MC.reduce(&s, .tick(elapsed: 1))
            XCTAssertEqual(try encoded(s), after, line: line)
        }
        let ready = MC.initialState(players: .sample(1), seed: 1)
        try leave(ready)

        var playing = playingState()
        try tickFor(&playing, seconds: 1)
        XCTAssertEqual(playing.phase, .playing)
        try leave(playing)

        var paused = playing
        _ = try MC.reduce(&paused, .action(.pause, from: paused.player))
        try leave(paused)

        var dying = playing
        let x = dying.pac.x, y = dying.pac.y
        dying.setGhost(.red) { g in g.mode = .roaming; g.x = x; g.y = y; g.frightened = false }
        _ = try MC.reduce(&dying, .tick(elapsed: 1.0 / 60))
        XCTAssertEqual(dying.phase, .dying)
        try leave(dying)

        var cleared = playingState()
        cleared.pellets = cleared.pellets.indices.map { $0 == 98 }
        cleared.powers = [false, false, false, false]
        try tickFor(&cleared, seconds: 0.2)
        XCTAssertEqual(cleared.phase, .levelClear)
        try leave(cleared)

        var over = dying
        over.lives = 0
        try tickFor(&over, seconds: 1.7)
        XCTAssertEqual(over.phase, .gameOver)
        try leave(over)
    }

    func testLeavingThroughTheSimulator() throws {
        var sim = GameSimulator<MC>(playerCount: 2, seed: 5)
        for _ in 0..<150 { try sim.tick(hostTick) }
        try sim.playerLeft(sim[1])
        XCTAssertNil(sim.result, "a spectator leaving doesn't end the game")
        try sim.playerLeft(sim[0])
        XCTAssertEqual(sim.result?.winners, [sim[0]])
    }

    func testEmptyTableDoesNotCrash() throws {
        var s = MC.initialState(players: [], seed: 1)
        try tickFor(&s, seconds: 4)
        XCTAssertEqual(s.phase, .playing)
        _ = MC.publicView(s)
    }

    // MARK: Determinism and time

    func testSameSeedAndInputsReplayIdentically() throws {
        func play(seed: UInt64) throws -> GameSimulator<MC> {
            var sim = GameSimulator<MC>(playerCount: 1, seed: seed)
            let script: [Int: MC.Direction] = [100: .up, 130: .right, 170: .down, 200: .left, 260: .up,
                                               320: .right, 400: .down, 460: .left, 520: .up]
            for i in 0..<1_200 {
                if let d = script[i], sim.publicView().phase != .gameOver, !sim.isOver {
                    try sim.send(.turn(d), as: sim[0])
                }
                // Uneven, but identical, host tick lengths.
                try sim.tick(i % 3 == 0 ? 0.04 : 0.03)
            }
            return sim
        }
        let a = try play(seed: 77), b = try play(seed: 77)
        XCTAssertEqual(try encoded(a.state), try encoded(b.state))
        XCTAssertEqual(a.publicView(), b.publicView())
        XCTAssertEqual(a.effects, b.effects)

        // Restoring a mid-game snapshot continues identically too.
        var original = MC.initialState(players: .sample(1), seed: 12)
        try tickFor(&original, seconds: 9)
        var restored = try GameCoding.decode(MC.State.self, from: encoded(original))
        try tickFor(&original, seconds: 5)
        try tickFor(&restored, seconds: 5)
        XCTAssertEqual(original, restored)
    }

    func testOddTickLengthsAreSafe() throws {
        var s = playingState()
        let before = try encoded(s)
        _ = try MC.reduce(&s, .tick(elapsed: -1))
        _ = try MC.reduce(&s, .tick(elapsed: .nan))
        _ = try MC.reduce(&s, .tick(elapsed: .infinity))
        _ = try MC.reduce(&s, .tick(elapsed: 0))
        XCTAssertEqual(try encoded(s), before)
        // A long stall runs at most a few steps instead of teleporting everyone.
        _ = try MC.reduce(&s, .tick(elapsed: 5))
        XCTAssertLessThanOrEqual(s.clock.tick, 8)
        XCTAssertEqual(s.pac.x, 9 - 7 * 8.0 / 60, accuracy: 0.01)
    }
}
