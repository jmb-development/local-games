import XCTest
import GameCore
import RealtimeKit
@testable import MazeChase

/// Timers, leaving, duplicate and out-of-order actions, late turns and information leaks.
final class RobustnessTests: XCTestCase {
    // MARK: Late turns

    func testATurnJustAfterTheOpeningIsStillTaken() throws {
        var s = playingState(ghosts: false)
        // Heading left along row 15; (6, 16) below is open. The player is 0.3 squares past (6, 15).
        s.placePac(Cell(6, 15), moving: .left)
        s.pac.x = 5.7
        _ = try MC.reduce(&s, .action(.turn(.down), from: s.player))
        XCTAssertEqual(s.pac.x, 6, "stepped back onto the centre")
        XCTAssertEqual(s.pac.dir, .down)
        XCTAssertEqual(s.pac.facing, .down)
        XCTAssertNil(s.pac.queued)
        try tickFor(&s, seconds: 0.2)
        XCTAssertEqual(s.pac.x, 6)
        XCTAssertGreaterThan(s.pac.y, 15)
    }

    func testATurnTooLateWaitsForTheNextOpening() throws {
        var s = playingState(ghosts: false)
        s.placePac(Cell(6, 15), moving: .left)
        s.pac.x = 5.52   // still square 6 but past the grace: the next opening down is (4, 15)
        _ = try MC.reduce(&s, .action(.turn(.down), from: s.player))
        XCTAssertEqual(s.pac.x, 5.52)
        XCTAssertEqual(s.pac.queued, .down)
        try tickUntil(&s, until: { $0.pac.dir == .down }, limit: 1)
        XCTAssertEqual(s.pac.x, 4)
    }

    func testAnEarlyTurnIsQueuedAndANewTurnIntoAWallIsQueuedToo() throws {
        var s = playingState(ghosts: false)
        s.placePac(Cell(7, 15), moving: .left)
        s.pac.x = 6.3   // before the centre of (6, 15)
        _ = try MC.reduce(&s, .action(.turn(.down), from: s.player))
        XCTAssertEqual(s.pac.queued, .down)
        XCTAssertEqual(s.pac.x, 6.3)
        // Past the centre of (5, 15), whose square below is a wall: queued, nothing moves back.
        s.placePac(Cell(5, 15), moving: .left)
        s.pac.x = 4.9
        _ = try MC.reduce(&s, .action(.turn(.down), from: s.player))
        XCTAssertEqual(s.pac.queued, .down)
        XCTAssertEqual(s.pac.x, 4.9)
    }

    func testLateTurnsNeverSkipOrDoubleEatDots() throws {
        var s = playingState(ghosts: false)
        s.placePac(Cell(6, 15), moving: .left)
        try tickFor(&s, seconds: 1.0 / 30)   // x ≈ 5.77: still on (6, 15), whose dot is eaten
        let dot = try XCTUnwrap(MC.Maze.classic.pelletIndex(at: Cell(6, 15)))
        XCTAssertFalse(s.pellets[dot])
        let scoreBefore = s.score
        let eatenBefore = s.pellets.filter { !$0 }.count
        _ = try MC.reduce(&s, .action(.turn(.down), from: s.player))
        XCTAssertEqual(s.pac.x, 6)
        XCTAssertEqual(s.score, scoreBefore)
        XCTAssertEqual(s.pellets.filter { !$0 }.count, eatenBefore)
        try tickFor(&s, seconds: 0.2)
        XCTAssertEqual(s.score, scoreBefore + MC.Tuning.pelletPoints, "the next dot is (6, 16)'s")
    }

    // MARK: Turns at the square the player saw

    func testATurnAtTheDrawnSquareIsTakenThereEvenNearlyASquareLate() throws {
        var s = playingState(ghosts: false)
        // The screen showed the chomper on (6, 15) (opening below), but the host is already 0.8 squares past it,
        // in square 5 (wall below). The reported square wins: back to (6, 15) and down.
        s.placePac(Cell(6, 15), moving: .left)
        s.pac.x = 5.2
        let eatenBefore = s.pellets.filter { !$0 }.count
        _ = try MC.reduce(&s, .action(.turn(.down, at: Cell(6, 15), swipe: true), from: s.player))
        XCTAssertEqual(s.pac.x, 6)
        XCTAssertEqual(s.pac.y, 15)
        XCTAssertEqual(s.pac.dir, .down)
        XCTAssertNil(s.pac.queued)
        XCTAssertNil(s.pac.queuedReach)
        XCTAssertEqual(s.pellets.filter { !$0 }.count, eatenBefore, "stepping back eats nothing")
        try tickFor(&s, seconds: 0.2)
        XCTAssertEqual(s.pac.x, 6)
        XCTAssertGreaterThan(s.pac.y, 15)

        // Without the reported square the same turn is too late and waits for (4, 15).
        var plain = playingState(ghosts: false)
        plain.placePac(Cell(6, 15), moving: .left)
        plain.pac.x = 5.2
        _ = try MC.reduce(&plain, .action(.turn(.down), from: plain.player))
        XCTAssertEqual(plain.pac.queued, .down)
        XCTAssertEqual(plain.pac.x, 5.2)
    }

    func testTheDrawnSquareIsOnlyTrustedAlongTheStretchJustTravelled() throws {
        // A whole square (or more) past it: the chomper could have turned since, so it is not taken.
        var s = playingState(ghosts: false)
        s.placePac(Cell(5, 15), moving: .left)
        _ = try MC.reduce(&s, .action(.turn(.down, at: Cell(6, 15)), from: s.player))
        XCTAssertEqual(s.pac.x, 5)
        XCTAssertEqual(s.pac.queued, .down)

        // Not on that square's line (a different row), or a wall: ignored, the normal rules apply.
        for bad in [Cell(6, 16), Cell(6, 14), Cell(0, 0), Cell(-3, 99)] {
            var t = playingState(ghosts: false)
            t.placePac(Cell(6, 15), moving: .left)
            t.pac.x = 5.4
            _ = try MC.reduce(&t, .action(.turn(.down, at: bad), from: t.player))
            XCTAssertEqual(t.pac.x, 5.4, "reported \(bad)")
            XCTAssertEqual(t.pac.queued, .down, "reported \(bad)")
        }

        // The reported square ahead of the chomper (it never gets there before the host does): just queued,
        // and the normal turn happens on arrival.
        var ahead = playingState(ghosts: false)
        ahead.placePac(Cell(7, 15), moving: .left)
        ahead.pac.x = 6.6
        _ = try MC.reduce(&ahead, .action(.turn(.down, at: Cell(6, 15), swipe: true), from: ahead.player))
        XCTAssertEqual(ahead.pac.queued, .down)
        try tickUntil(&ahead, until: { $0.pac.dir == .down }, limit: 1)
        XCTAssertEqual(ahead.pac.x, 6)
    }

    func testTheDrawnSquareWorksThroughTheTunnel() throws {
        // Row 9 wraps: the chomper went left out of (0, 9) and is now drawn there but already at x = 18.3 on the host.
        var s = playingState(ghosts: false)
        s.placePac(Cell(18, 9), moving: .left)
        s.pac.x = 18.3
        _ = try MC.reduce(&s, .action(.turn(.right, at: Cell(0, 9)), from: s.player))
        XCTAssertEqual(s.pac.dir, .right, "reversing is always instant")
        // A sideways turn at the drawn tunnel square is a wall, so nothing moves back.
        var t = playingState(ghosts: false)
        t.placePac(Cell(18, 9), moving: .left)
        t.pac.x = 18.3
        _ = try MC.reduce(&t, .action(.turn(.up, at: Cell(0, 9), swipe: true), from: t.player))
        XCTAssertEqual(t.pac.x, 18.3)
        XCTAssertEqual(t.pac.queued, .up)
    }

    // MARK: Queued turns

    func testASwipedTurnThatFindsNoOpeningSoonIsDropped() throws {
        var s = playingState(ghosts: false)
        // Heading right along row 15 from (7, 15): the next opening down is (12, 15), five squares on.
        s.placePac(Cell(7, 15), moving: .right)
        _ = try MC.reduce(&s, .action(.turn(.down, swipe: true), from: s.player))
        XCTAssertEqual(s.pac.queued, .down)
        XCTAssertEqual(s.pac.queuedReach, MC.Tuning.swipeQueueReach)
        try tickUntil(&s, until: { $0.pac.x >= 12.5 }, limit: 2)
        XCTAssertEqual(s.pac.dir, .right, "the stale swipe did not fire at (12, 15)")
        XCTAssertNil(s.pac.queued)
        XCTAssertNil(s.pac.queuedReach)

        // The arrow pad (no `swipe`) still waits for the opening, however far.
        var pad = playingState(ghosts: false)
        pad.placePac(Cell(7, 15), moving: .right)
        _ = try MC.reduce(&pad, .action(.turn(.down, at: Cell(7, 15)), from: pad.player))
        XCTAssertNil(pad.pac.queuedReach)
        try tickUntil(&pad, until: { $0.pac.dir == .down }, limit: 2)
        XCTAssertEqual(pad.pac.x, 12)
    }

    func testASwipeALittleEarlyStillTurnsAtTheNextCorner() throws {
        var s = playingState(ghosts: false)
        s.placePac(Cell(11, 15), moving: .right)
        s.pac.x = 10.7   // 1.3 squares before (12, 15)
        _ = try MC.reduce(&s, .action(.turn(.down, at: Cell(11, 15), swipe: true), from: s.player))
        XCTAssertEqual(s.pac.queued, .down)
        try tickUntil(&s, until: { $0.pac.dir == .down }, limit: 1)
        XCTAssertEqual(s.pac.x, 12)
        XCTAssertNil(s.pac.queuedReach)
    }

    func testASwipeAfterAnExpiredOneOrAReverseStartsFresh() throws {
        var s = playingState(ghosts: false)
        s.placePac(Cell(7, 15), moving: .right)
        _ = try MC.reduce(&s, .action(.turn(.down, swipe: true), from: s.player))
        _ = try MC.reduce(&s, .action(.turn(.left), from: s.player))   // reverse: clears the queue
        XCTAssertNil(s.pac.queued)
        XCTAssertNil(s.pac.queuedReach)
        _ = try MC.reduce(&s, .action(.turn(.down, swipe: true), from: s.player))
        _ = try MC.reduce(&s, .action(.turn(.up), from: s.player))    // a held pad key replaces the swipe for good
        XCTAssertEqual(s.pac.queued, .up)
        XCTAssertNil(s.pac.queuedReach)
    }

    func testOldTurnMessagesStillDecode() throws {
        let old = Data(#"{"turn":{"_0":1}}"#.utf8)
        XCTAssertEqual(try GameCoding.decode(MC.Action.self, from: old), .turn(.left))
        let new = MC.Action.turn(.up, at: Cell(3, 4), swipe: true)
        XCTAssertEqual(try GameCoding.decode(MC.Action.self, from: encoded(new)), new)
    }

    // MARK: Turns that change nothing

    func testTurnsDuringTheDeathAndLevelClearAnimationsChangeNothing() throws {
        var s = playingState()
        let x = s.pac.x, y = s.pac.y
        s.setGhost(.red) { g in g.x = x; g.y = y }
        _ = try MC.reduce(&s, .tick(elapsed: 1.0 / 60))
        XCTAssertEqual(s.phase, .dying)
        for d in MC.Direction.allCases {
            let before = s
            XCTAssertEqual(try MC.reduce(&s, .action(.turn(d), from: s.player)), [])
            XCTAssertEqual(s, before, "turning \(d) while dying")
        }
        var c = playingState(ghosts: false)
        c.pellets = c.pellets.indices.map { $0 == 98 }
        c.powers = [false, false, false, false]
        try tickFor(&c, seconds: 0.2)
        XCTAssertEqual(c.phase, .levelClear)
        for d in MC.Direction.allCases {
            let before = c
            _ = try MC.reduce(&c, .action(.turn(d), from: c.player))
            XCTAssertEqual(c, before, "turning \(d) while the level clears")
        }
    }

    // MARK: Duplicate, out-of-order and foreign actions

    func testDuplicateAndOutOfOrderActions() throws {
        var sim = GameSimulator<MC>(playerCount: 1, seed: 4)
        let me = sim[0]
        func rejects(_ action: MC.Action, as player: PlayerID, _ message: String, line: UInt = #line) {
            let before = sim.state
            XCTAssertThrowsError(try sim.send(action, as: player), line: line) {
                XCTAssertEqual(($0 as? GameError)?.message, message, line: line)
            }
            XCTAssertEqual(sim.state, before, line: line)
        }
        rejects(.resume, as: me, "The game isn't paused")                 // resume before pause
        try sim.send(.turn(.right), as: me)
        try sim.send(.turn(.right), as: me)                                // the same turn twice: harmless
        XCTAssertEqual(sim.state.pac.dir, .right)
        XCTAssertNil(sim.state.pac.queued)
        try sim.send(.turn(.up), as: me)
        try sim.send(.turn(.up), as: me)
        XCTAssertEqual(sim.state.pac.queued, .up)
        try sim.send(.turn(.right), as: me)                                // cancels the queued turn
        XCTAssertNil(sim.state.pac.queued)
        try sim.send(.pause, as: me)
        rejects(.pause, as: me, "The game is already paused")
        rejects(.turn(.left), as: me, "The game is paused — tap Resume to keep playing")
        rejects(.turn(.left), as: PlayerID("intruder"), GameError.unknownPlayer.message)
        let frozen = sim.state
        for _ in 0..<60 { try sim.tick(hostTick) }
        XCTAssertEqual(sim.state, frozen, "nothing moves while paused")
        try sim.send(.resume, as: me)
        rejects(.resume, as: me, "The game isn't paused")
        // Foreign players, in every phase the game reaches.
        var phases = Set<MC.Phase>()
        while !sim.isOver {
            phases.insert(sim.state.phase)
            rejects(.pause, as: PlayerID("intruder"), GameError.unknownPlayer.message)
            try sim.tick(hostTick)
        }
        XCTAssertTrue(phases.isSuperset(of: [.ready, .playing, .dying, .gameOver]))
        rejects(.turn(.up), as: me, GameError.gameOver.message)
        rejects(.pause, as: me, GameError.gameOver.message)
        rejects(.resume, as: me, GameError.gameOver.message)
        rejects(.resume, as: PlayerID("intruder"), GameError.unknownPlayer.message)
    }

    // MARK: Leaving

    /// Drives a real game (through the simulator) into `phase` and has the player leave there.
    func testLeavingThroughTheSimulatorInEveryPhase() throws {
        func reach(_ wanted: MC.Phase, paused: Bool = false) throws -> GameSimulator<MC> {
            var sim = GameSimulator<MC>(playerCount: 2, seed: 9)
            var guardTicks = 0
            while sim.state.phase != wanted && !sim.isOver && guardTicks < 20_000 {
                try sim.tick(hostTick)
                guardTicks += 1
            }
            if paused { try sim.send(.pause, as: sim[0]) }
            return sim
        }
        for (phase, paused) in [(MC.Phase.ready, false), (.playing, false), (.playing, true), (.dying, false),
                                (.dying, true), (.gameOver, false)] {
            var sim = try reach(phase, paused: paused)
            XCTAssertEqual(sim.state.phase, phase)
            XCTAssertNil(sim.result)
            let score = sim.state.score
            try sim.playerLeft(sim[1])
            XCTAssertNil(sim.result, "the spectator leaving changes nothing")
            try sim.playerLeft(sim[0])
            let result = try XCTUnwrap(sim.result, "\(phase)")
            XCTAssertEqual(result.standings.map(\.playerID), [sim[0]])
            XCTAssertEqual(result.standings[0].score, score)
            XCTAssertEqual(result.headline, "Ava left the maze with \(MC.formatted(score)) points")
            XCTAssertFalse(sim.state.paused)
            let after = sim.state
            try sim.playerLeft(sim[0])
            try sim.tick(1)
            XCTAssertEqual(sim.state, after, "nothing happens after the end")
            XCTAssertThrowsError(try sim.send(.turn(.up), as: sim[0]))
        }
    }

    func testLeavingDuringTheLevelClearAnimation() throws {
        var s = playingState(ghosts: false)
        s.pellets = s.pellets.indices.map { $0 == 98 }
        s.powers = [false, false, false, false]
        try tickFor(&s, seconds: 0.2)
        XCTAssertEqual(s.phase, .levelClear)
        _ = try MC.reduce(&s, .playerLeft(s.player))
        let result = try XCTUnwrap(MC.result(s))
        XCTAssertEqual(result.standings[0].detail, "Level 1")
        XCTAssertTrue(result.headline.hasPrefix("Ava left the maze"))
    }

    // MARK: Every timer

    /// Ticks at the host rate while the phase stays `phase` (and the game isn't finished); returns how long.
    private func time(in phase: MC.Phase, _ s: inout MC.State, line: UInt = #line) throws -> Double {
        XCTAssertEqual(s.phase, phase, line: line)
        var t = 0.0
        while s.phase == phase && !s.finished && t < 100 {
            _ = try MC.reduce(&s, .tick(elapsed: hostTick))
            t += hostTick
        }
        return t
    }

    /// Puts a dangerous ghost on the player.
    private func catchPlayer(_ s: inout MC.State) {
        s.ghosts = [MC.Ghost(kind: .red, x: s.pac.x, y: s.pac.y, dir: .left, mode: .roaming, frightened: false)]
    }

    func testEveryTimerPathAtHostTickRate() throws {
        let slack = hostTick + 1e-9
        var s = MC.initialState(players: .sample(1), seed: 2)
        // READY (first) lasts 3 s.
        XCTAssertEqual(try time(in: .ready, &s), MC.Tuning.firstReadyTime, accuracy: slack)
        XCTAssertEqual(s.phase, .playing)
        // Ghosts leave on their timers: pink after 1 s, orange after 7 s.
        try tickFor(&s, seconds: 1.1)
        XCTAssertNotEqual(s.ghost(.pink)?.mode, .home)
        XCTAssertEqual(s.ghost(.orange)?.mode, .home)
        // Scatter (7 s) → chase, and chase for good after the whole schedule.
        s.ghosts.removeAll()
        XCTAssertEqual(s.modeIndex, 0)
        try tickFor(&s, seconds: 7 - s.modeTime - 0.1)
        XCTAssertEqual(s.modeIndex, 0)
        try tickFor(&s, seconds: 0.2)
        XCTAssertEqual(s.modeIndex, 1)
        let wholeSchedule: Double = MC.Tuning.modeSchedule(level: 1).reduce(0, +)
        try tickFor(&s, seconds: wholeSchedule - 7 + 1)
        XCTAssertEqual(s.modeIndex, MC.Tuning.modeSchedule(level: 1).count)
        XCTAssertFalse(MC.isScatter(s))
        // A points popup lasts 1 s.
        s.popup = MC.Popup(x: 1, y: 1, points: 200)
        s.popupTime = MC.Tuning.popupTime
        try tickFor(&s, seconds: 0.95)
        XCTAssertNotNil(s.popup)
        try tickFor(&s, seconds: 0.1)
        XCTAssertNil(s.popup)
        // Fright runs out and every ghost turns back.
        s.ghosts = MC.startingGhosts(MC.Maze.classic)
        for i in s.ghosts.indices { s.ghosts[i].frightened = true }
        s.frightTime = 0.5
        try tickFor(&s, seconds: 0.55)
        XCTAssertEqual(s.frightTime, 0)
        XCTAssertFalse(s.ghosts.contains(where: \.frightened))
        // Caught: dying (1.6 s) → READY (2 s) → playing, with the scatter/chase clock restarted.
        catchPlayer(&s)
        try tickFor(&s, seconds: hostTick)
        XCTAssertEqual(try time(in: .dying, &s), MC.Tuning.dyingTime, accuracy: slack)
        XCTAssertEqual(s.lives, 2)
        XCTAssertEqual(s.modeIndex, 0)
        XCTAssertEqual(try time(in: .ready, &s), MC.Tuning.readyTime, accuracy: slack)
        XCTAssertEqual(s.phase, .playing)
        // Last dot: level clear (2.2 s) → READY on level 2 (2 s) → playing.
        s.ghosts.removeAll()
        s.pellets = s.pellets.indices.map { $0 == 98 }
        s.powers = [false, false, false, false]
        try tickUntil(&s, until: { $0.phase == .levelClear }, limit: 1, step: hostTick)
        XCTAssertEqual(try time(in: .levelClear, &s), MC.Tuning.levelClearTime, accuracy: slack)
        XCTAssertEqual(s.level, 2)
        XCTAssertEqual(try time(in: .ready, &s), MC.Tuning.readyTime, accuracy: slack)
        // The last life: dying → GAME OVER (2.5 s) → the result.
        s.lives = 1
        catchPlayer(&s)
        try tickFor(&s, seconds: hostTick)
        XCTAssertEqual(try time(in: .dying, &s), MC.Tuning.dyingTime, accuracy: slack)
        XCTAssertEqual(s.phase, .gameOver)
        XCTAssertNil(MC.result(s))
        XCTAssertEqual(try time(in: .gameOver, &s), MC.Tuning.gameOverTime, accuracy: slack)
        XCTAssertTrue(s.finished)
        XCTAssertEqual(MC.result(s)?.standings.first?.detail, "Level 2")
    }

    func testPauseFreezesEveryTimer() throws {
        func frozen(_ state: MC.State, line: UInt = #line) throws {
            var s = state
            _ = try MC.reduce(&s, .action(.pause, from: s.player))
            let paused = s
            try tickFor(&s, seconds: 10)
            XCTAssertEqual(s, paused, "phase \(state.phase)", line: line)
            _ = try MC.reduce(&s, .action(.resume, from: s.player))
            try tickFor(&s, seconds: 0.1)
            XCTAssertNotEqual(s.clock.tick, paused.clock.tick, line: line)
        }
        let ready = MC.initialState(players: .sample(1), seed: 1)
        try frozen(ready)
        var playing = playingState()
        playing.frightTime = 3
        playing.popup = MC.Popup(x: 1, y: 1, points: 400)
        playing.popupTime = 0.5
        try frozen(playing)
        var dying = playingState()
        let x = dying.pac.x, y = dying.pac.y
        dying.setGhost(.red) { g in g.x = x; g.y = y }
        _ = try MC.reduce(&dying, .tick(elapsed: 1.0 / 60))
        XCTAssertEqual(dying.phase, .dying)
        try frozen(dying)
        var clearing = playingState(ghosts: false)
        clearing.pellets = clearing.pellets.indices.map { $0 == 98 }
        clearing.powers = [false, false, false, false]
        try tickFor(&clearing, seconds: 0.2)
        XCTAssertEqual(clearing.phase, .levelClear)
        try frozen(clearing)
    }

    // MARK: Ghost edge cases

    func testAGhostEatenOnItsWayOutOfTheHouseGoesBackIn() throws {
        var s = playingState()
        s.ghosts = s.ghosts.filter { $0.kind == .pink }
        s.setGhost(.pink) { g in
            g.mode = .leaving
            g.x = 9
            g.y = 7.4
            g.dir = .up
            g.frightened = true
        }
        s.frightTime = 5
        s.placePac(Cell(9, 7), moving: nil)
        _ = try MC.reduce(&s, .tick(elapsed: 1.0 / 60))
        XCTAssertEqual(s.ghost(.pink)?.mode, .eaten)
        XCTAssertEqual(s.score, 200)
        s.placePac(Cell(1, 19), moving: nil)   // out of the way of the respawned ghost
        var modes: [MC.GhostMode] = [.eaten]
        let back = try tickUntil(&s, until: { state in
            let m = state.ghost(.pink)!.mode
            if modes.last != m { modes.append(m) }
            return m == .roaming
        }, limit: 5)
        XCTAssertTrue(back, "\(modes)")
        XCTAssertEqual(modes, [.eaten, .entering, .leaving, .roaming])
    }

    func testARespawnedGhostCatchesThePlayerEvenDuringAFright() throws {
        var s = playingState()
        s.frightTime = 4
        s.ghosts = s.ghosts.filter { $0.kind == .red }
        s.setGhost(.red) { g in
            g.mode = .roaming
            g.frightened = false   // came back out of the house
            g.x = 5.4
            g.y = 15
            g.dir = .right
        }
        s.placePac(Cell(6, 15), moving: .left)
        _ = try MC.reduce(&s, .tick(elapsed: hostTick))
        XCTAssertEqual(s.phase, .dying)
        XCTAssertEqual(s.frightTime, 0)
        XCTAssertEqual(s.lives, 2)
    }

    func testEatingOneGhostAndBeingCaughtByAnotherInTheSameStep() throws {
        var s = playingState()
        s.frightTime = 4
        s.ghosts = Array(s.ghosts.prefix(2))
        s.placePac(Cell(6, 15), moving: nil)
        s.pellets[try XCTUnwrap(MC.Maze.classic.pelletIndex(at: Cell(6, 15)))] = false
        s.ghosts[0] = MC.Ghost(kind: .red, x: 6, y: 15, dir: .left, mode: .roaming, frightened: true)
        s.ghosts[1] = MC.Ghost(kind: .pink, x: 6.2, y: 15, dir: .left, mode: .roaming, frightened: false)
        _ = try MC.reduce(&s, .tick(elapsed: 1.0 / 60))
        XCTAssertEqual(s.score, 200, "the blue ghost was eaten first")
        XCTAssertEqual(s.phase, .dying, "then the other one caught the player")
        XCTAssertFalse(s.ghosts.contains(where: \.frightened))
    }

    // MARK: Information

    /// Nothing in the public view depends on hidden state, and the private view is the same empty value for
    /// every seat, so no player can learn anything another can't.
    func testViewsNeverLeakHiddenStateAlongAWholeGame() throws {
        var sim = GameSimulator<MC>(playerCount: 2, seed: 31)
        let bot = Autopilot()
        var checked = 0
        while !sim.isOver && checked < 6_000 {
            let v = sim.publicView()
            if v.phase == .playing, let d = bot.decide(v) { try? sim.send(.turn(d), as: sim[0]) }
            try sim.tick(hostTick)
            checked += 1
            guard checked % 7 == 0 else { continue }
            var other = sim.state
            other.rng = GameRNG(seed: UInt64(checked))
            other.pac.queued = MC.Direction.allCases[checked % 4]
            var clock = sim.state.clock
            _ = clock.advance(by: clock.dt * 0.3)
            if clock.tick == sim.state.clock.tick { other.clock = clock }
            other.modeTime += 0.5
            other.roundTime += 3
            other.names = [:]
            other.bonusLifeAwarded.toggle()
            XCTAssertEqual(MC.publicView(other), MC.publicView(sim.state),
                           "the view changed with hidden state only")
            let json = String(decoding: try GameCoding.encode(MC.publicView(sim.state)), as: UTF8.self)
            for id in sim.ids { XCTAssertFalse(json.contains("\"\(id.rawValue)\"")) }
            XCTAssertFalse(json.contains("Ava") || json.contains("Ben"))
            let a = try GameCoding.encode(MC.privateView(sim.state, for: sim[0]))
            let b = try GameCoding.encode(MC.privateView(sim.state, for: sim[1]))
            XCTAssertEqual(a, b)
            XCTAssertEqual(String(decoding: a, as: UTF8.self), "{}")
        }
        XCTAssertGreaterThan(checked, 500)
    }
}
