import XCTest
import GameCore
@testable import MemoryMatch

/// Adversarial play through `GameSimulator`: random fuzzing, a player leaving at every phase, duplicate and
/// out-of-order actions, strangers, and every timer path. Every step checks the full set of invariants.
final class MemoryMatchFuzzTests: XCTestCase {

    // MARK: - Random fuzzing

    func testRandomPlayAlwaysEndsAndOnlyThrowsGameErrors() throws {
        var stats = FuzzStats()
        for seed: UInt64 in [1, 2, 3, 42, 123_456_789] {
            for players in 1...6 {
                let outcome = fuzz(seed: seed, players: players, leaveRate: 0, stats: &stats)
                XCTAssertNotNil(outcome.sim.result, "seed \(seed), \(players) players: game never ended")
                XCTAssertTrue(outcome.sim.view.isComplete, "without leaves the board is always cleared")
                XCTAssertTrue(outcome.sim.state.finished)
                XCTAssertLessThan(outcome.steps, Self.maxSteps)
            }
        }
        // The fuzz really reached every rejection and timer path (so a quiet run proves something).
        XCTAssertEqual(stats.rejections, Self.allRejections.subtracting(["You've left this game"]))
        XCTAssertGreaterThan(stats.ticksDuringFlipBack, 50)
        XCTAssertGreaterThan(stats.flipsRejectedDuringFlipBack, 50)
        XCTAssertGreaterThan(stats.flipsRejectedDuringCelebration, 0)
        XCTAssertGreaterThan(stats.staleTicks, 50)
        XCTAssertGreaterThan(stats.duplicates, 50)
    }

    func testRandomPlayWithPlayersLeavingAlwaysEnds() throws {
        var stats = FuzzStats()
        for seed: UInt64 in [5, 8, 13, 21] {
            for players in 1...6 {
                // Odd seeds lose players often enough that some games end with nobody left.
                let outcome = fuzz(seed: seed, players: players, leaveRate: seed % 2 == 0 ? 5 : 40, stats: &stats)
                XCTAssertNotNil(outcome.sim.result, "seed \(seed), \(players) players: game never ended")
                XCTAssertLessThan(outcome.steps, Self.maxSteps)
            }
        }
        XCTAssertEqual(stats.rejections, Self.allRejections)
        XCTAssertGreaterThan(stats.currentLeftWithCardsUp, 0, "the current player left mid-turn at least once")
        XCTAssertGreaterThan(stats.endedByClearingTheBoard, 0, "players who stay still finish the board")
    }

    /// Many short games where players walk out at random moments: whatever is on the table when the last one
    /// goes, the final state is clean and nothing (late ticks included) changes it afterwards.
    func testPlayersWalkingOutAtRandomMomentsNeverCorruptTheEnd() throws {
        var stats = FuzzStats()
        for seed: UInt64 in 1...60 {
            for players in 1...3 {
                let outcome = fuzz(seed: seed, players: players, leaveRate: 120, stats: &stats)
                XCTAssertNotNil(outcome.sim.result, "seed \(seed), \(players) players")
            }
        }
        XCTAssertGreaterThan(stats.lastLeftWithCardsUp, 2, "the last player walked out mid-turn several times")
        XCTAssertGreaterThan(stats.endedByEveryoneLeaving, 60, "of 180 games")
    }

    /// Every message a flip can be refused with.
    static let allRejections: Set<String> = [
        GameError.gameOver.message, GameError.unknownPlayer.message, GameError.notYourTurn.message,
        "You've left this game", "Wait for the cards to flip back", "There's no card there",
        "That pair has already been found", "That card is already face up — pick another one",
    ]

    /// What a fuzz run actually exercised.
    struct FuzzStats {
        var rejections: Set<String> = []
        var ticksDuringFlipBack = 0
        var flipsRejectedDuringFlipBack = 0
        var flipsRejectedDuringCelebration = 0
        var staleTicks = 0
        var duplicates = 0
        var currentLeftWithCardsUp = 0
        var lastLeftWithCardsUp = 0
        var endedByEveryoneLeaving = 0
        var endedByClearingTheBoard = 0
    }

    // MARK: - Leaving at every phase

    func testAnyPlayerLeavingAtAnyPhaseLeavesAPlayableGame() throws {
        for players in 1...6 {
            for phase in Phase.allCases {
                for offset in 0..<players {
                    var sim = try Self.sim(at: phase, players: players, seed: UInt64(10 + players))
                    let seats = sim.state.seats
                    let anchor = sim.current.flatMap { seats.firstIndex(of: $0) } ?? 0
                    let leaver = seats[(anchor + offset) % seats.count]
                    let before = sim.state
                    let resultBefore = sim.result
                    try sim.playerLeft(leaver)
                    assertInvariants(sim)
                    let context = "\(players) players, \(phase), seat +\(offset)"

                    if phase == .finished {
                        XCTAssertEqual(sim.state, before, "leaving after the result changes nothing (\(context))")
                        XCTAssertEqual(sim.result, resultBefore)
                        continue
                    }
                    XCTAssertTrue(sim.state.departed.contains(leaver), context)
                    XCTAssertEqual(sim.view.scores.first { $0.player == leaver }?.hasLeft, true, context)
                    XCTAssertEqual(sim.view.lastEvent?.kind, .left, context)
                    XCTAssertNotEqual(sim.current, leaver, context)

                    if players == 1 {
                        let result = try XCTUnwrap(sim.result, "solo leaving ends the game (\(context))")
                        if phase == .celebration {
                            XCTAssertTrue(result.headline.hasPrefix("Done in"), context)
                        } else {
                            XCTAssertTrue(result.headline.hasPrefix("Stopped after"), context)
                        }
                        continue
                    }
                    // Everyone else can still finish the board, and the leaver's pairs still count.
                    try sim.finishGame()
                    let result = try XCTUnwrap(sim.result, context)
                    XCTAssertEqual(Set(result.standings.map(\.playerID)), Set(seats), context)
                    let leaverRow = try XCTUnwrap(result.standings.first { $0.playerID == leaver })
                    XCTAssertEqual(leaverRow.score, before.scores[leaver], "pairs of a leaver are kept (\(context))")
                    XCTAssertEqual(leaverRow.detail?.hasSuffix("left early"), true, context)
                    XCTAssertEqual(result.standings.compactMap(\.score).reduce(0, +), sim.state.tiles.count / 2)
                    XCTAssertFalse(result.headline.contains("p1") || result.headline.contains("p2"), "no raw IDs")
                }
            }
        }
    }

    func testEveryoneLeavingAtAnyPhaseEndsTheGame() throws {
        for players in 1...6 {
            for phase in Phase.allCases where phase != .finished {
                var sim = try Self.sim(at: phase, players: players, seed: UInt64(40 + players))
                // Leave starting with the current player, so turns move on as people go.
                let current = sim.current
                let order = sim.state.seats.filter { $0 == current } + sim.state.seats.filter { $0 != current }
                for (i, id) in order.enumerated() {
                    XCTAssertNil(sim.result, "\(players) players, \(phase): ended with \(i) gone")
                    try sim.playerLeft(id)
                    assertInvariants(sim)
                }
                let result = try XCTUnwrap(sim.result, "\(players) players, \(phase)")
                XCTAssertEqual(result.standings.count, players)
                XCTAssertNil(sim.current)
                if phase == .celebration {
                    XCTAssertFalse(result.headline.contains("left"), "a cleared board is still a win: \(result.headline)")
                } else if players == 1 {
                    XCTAssertTrue(result.headline.hasPrefix("Stopped after"))
                } else {
                    XCTAssertEqual(result.headline, "Everyone left the game")
                }
                // Nothing moves any more.
                let frozen = sim.state
                try sim.tick(MemoryMatch.flipBackDelay)
                XCTAssertEqual(sim.state, frozen)
                XCTAssertThrowsError(try sim.send(.flip(0), as: sim[0])) { error in
                    XCTAssertEqual(error as? GameError, .gameOver)
                }
            }
        }
    }

    func testNextPlayerLeavingDuringPendingFlipBackIsSkipped() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 4, seed: 61)
        let p = try XCTUnwrap(sim.current)
        let seats = sim.state.seats
        let i = try XCTUnwrap(seats.firstIndex(of: p))
        let next = seats[(i + 1) % 4], afterNext = seats[(i + 2) % 4]
        try sim.missOne(fireTick: false)
        XCTAssertEqual(sim.view.nextPlayer, next)
        try sim.playerLeft(next)
        XCTAssertEqual(sim.view.nextPlayer, afterNext, "the public view already shows who is really next")
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.current, afterNext)
    }

    // MARK: - Duplicate and out-of-order actions

    func testDuplicateAndLateActionsAreRejectedWithoutSideEffects() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 3, seed: 62)
        let p = try XCTUnwrap(sim.current)
        let (a, b) = try XCTUnwrap(sim.faceDownPair())

        try sim.send(.flip(a), as: p)
        try expectRejected(&sim, .flip(a), as: p, "That card is already face up — pick another one")
        try sim.send(.flip(b), as: p)
        // The second flip arrives twice (a double tap that slipped past the client guard).
        try expectRejected(&sim, .flip(b), as: p, "That pair has already been found")
        try expectRejected(&sim, .flip(a), as: p, "That pair has already been found")
        XCTAssertEqual(sim.view.pairs(of: p), 1, "a duplicate never scores twice")
        XCTAssertEqual(sim.view.moves, 1, "a duplicate is never counted as a move")

        // A mismatch, then the same flips again while they are showing.
        let (c, d) = try XCTUnwrap(sim.faceDownMismatch())
        try sim.send(.flip(c), as: p)
        try sim.send(.flip(d), as: p)
        let effectsBefore = sim.effects.count
        try expectRejected(&sim, .flip(c), as: p, "Wait for the cards to flip back")
        try expectRejected(&sim, .flip(d), as: p, "Wait for the cards to flip back")
        XCTAssertEqual(sim.effects.count, effectsBefore, "rejections emit no effects (no extra ticks)")

        // The flip-back tick arrives twice: the turn moves on exactly once.
        try sim.fireScheduledTick()
        let next = try XCTUnwrap(sim.current)
        XCTAssertNotEqual(next, p)
        let afterFirstTick = sim.state
        try sim.tick(MemoryMatch.flipBackDelay)
        XCTAssertEqual(sim.state, afterFirstTick, "a duplicate tick never skips a player")

        // A late flip from the previous player (sent just before the turn passed) is refused.
        try expectRejected(&sim, .flip(c), as: p, GameError.notYourTurn.message)
        try sim.send(.flip(c), as: next)
        XCTAssertTrue(sim.view.cells[c].faceUp)
    }

    func testStrangersAreRejectedInEveryPhase() throws {
        let strangers = [PlayerID("stranger"), PlayerID(""), PlayerID("p99"), PlayerID("P1")]
        for phase in Phase.allCases {
            var sim = try Self.sim(at: phase, players: 3, seed: 63)
            for stranger in strangers {
                for index in [0, -1, Int.max] {
                    let before = sim.state
                    XCTAssertThrowsError(try sim.send(.flip(index), as: stranger), "\(phase)") { error in
                        let expected: GameError = (phase == .celebration || phase == .finished) ? .gameOver : .unknownPlayer
                        XCTAssertEqual(error as? GameError, expected, "\(phase)")
                    }
                    XCTAssertEqual(sim.state, before)
                }
                let before = sim.state
                try sim.playerLeft(stranger)
                XCTAssertEqual(sim.state, before, "a stranger leaving changes nothing (\(phase))")
            }
        }
    }

    func testOutOfRangeIndicesNeverTrap() throws {
        for players in [1, 3, 6] {
            var sim = GameSimulator<MemoryMatch>(playerCount: players, seed: 64)
            let p = try XCTUnwrap(sim.current)
            let n = sim.state.tiles.count
            for index in [Int.min, Int.min + 1, -100, -1, n, n + 1, 1_000_000, Int.max] {
                try expectRejected(&sim, .flip(index), as: p, "There's no card there")
            }
            // Same after one card is up.
            try sim.send(.flip(0), as: p)
            for index in [Int.min, -1, n, Int.max] {
                try expectRejected(&sim, .flip(index), as: p, "There's no card there")
            }
        }
    }

    // MARK: - Timers

    func testEveryTimerPath() throws {
        // 1. A tick when nothing waits is ignored, whatever its elapsed time.
        var sim = GameSimulator<MemoryMatch>(playerCount: 2, seed: 65)
        let start = sim.state
        for elapsed in [0, -1, 1.2, 1e9, .infinity, .nan] as [TimeInterval] {
            try sim.tick(elapsed)
            XCTAssertEqual(sim.state, start)
        }

        // 2. A mismatch schedules exactly one flip-back tick; firing it (with any elapsed) flips back and passes.
        let p = try XCTUnwrap(sim.current)
        let q = try XCTUnwrap(sim.ids.first { $0 != p })
        let ticksBefore = sim.scheduledTickCount
        try sim.missOne(fireTick: false)
        XCTAssertEqual(sim.scheduledTickCount, ticksBefore + 1)
        XCTAssertEqual(sim.scheduledTick, MemoryMatch.flipBackDelay)
        try sim.tick(.nan)
        XCTAssertFalse(sim.view.pendingFlipBack)
        XCTAssertEqual(sim.current, q)

        // 3. A match never schedules a tick (no waiting after a pair).
        let matchTicks = sim.scheduledTickCount
        try sim.matchOne()
        XCTAssertEqual(sim.scheduledTickCount, matchTicks)

        // 4. Clearing the board schedules the celebration; the result waits for it.
        try sim.finishGame(fireCelebration: false)
        XCTAssertTrue(sim.view.isComplete)
        XCTAssertNil(sim.result)
        XCTAssertEqual(sim.scheduledTick, MemoryMatch.celebrationDelay)
        let celebrating = sim.state
        try sim.fireScheduledTick()
        XCTAssertNotNil(sim.result)
        XCTAssertEqual(MemoryMatch.publicView(sim.state), MemoryMatch.publicView(celebrating),
                       "the finished flag is not in the public view, so ending sends no extra view")

        // 5. Ticks after the result change nothing.
        let done = sim.state
        try sim.tick(5)
        XCTAssertEqual(sim.state, done)
    }

    func testStaleFlipBackTickAfterTheCurrentPlayerLeftNeverCutsANewMismatchShort() throws {
        // The host honours only the latest scheduled tick, so a new mismatch replaces the stale one.
        var sim = GameSimulator<MemoryMatch>(playerCount: 3, seed: 66)
        let p = try XCTUnwrap(sim.current)
        try sim.missOne(fireTick: false)
        try sim.playerLeft(p)
        let next = try XCTUnwrap(sim.current)
        let staleCount = sim.scheduledTickCount
        try sim.missOne(fireTick: false)
        XCTAssertEqual(sim.scheduledTickCount, staleCount + 1, "the new mismatch schedules its own tick")
        XCTAssertTrue(sim.view.pendingFlipBack)
        XCTAssertEqual(sim.current, next)
        try sim.fireScheduledTick()
        XCTAssertNotEqual(sim.current, next)
        XCTAssertNotEqual(sim.current, p)
    }

    // MARK: - Fuzz engine

    static let maxSteps = 20_000

    /// Plays one game at random until it ends. `leaveRate` is how many steps in 1000 make someone (or a stranger)
    /// leave; leaves take the place of duplicate deliveries.
    private func fuzz(seed: UInt64, players: Int, leaveRate: Int,
                      stats: inout FuzzStats) -> (steps: Int, sim: GameSimulator<MemoryMatch>) {
        var sim = GameSimulator<MemoryMatch>(playerCount: players, seed: seed)
        var rng = GameRNG(seed: seed &* 0x9E37 &+ UInt64(players) &+ UInt64(leaveRate) &* 1_000)
        let leaveFrom = 1_000 - min(max(0, leaveRate), 60)
        let strangers = [PlayerID("stranger"), PlayerID(""), PlayerID("p99")]
        var last: (MemoryMatch.Action, PlayerID)?
        let n0 = sim.state.tiles.count
        var steps = 0
        assertInvariants(sim)
        while sim.result == nil, steps < Self.maxSteps {
            steps += 1
            let n = sim.state.tiles.count
            let roll = rng.int(in: 0...999)
            let before = sim.state
            let wasPending = before.pendingFlipBack
            let wasComplete = MemoryMatch.isComplete(before)
            let waiting = wasPending || wasComplete
            // Heavy leave rates also steal from the sensible moves, so games end early and often by walking out.
            let walksOut = leaveRate > 60 && rng.int(in: 0...999) < leaveRate - 60
            let isTick = !walksOut && ((0..<600).contains(roll) ? waiting : (800..<940).contains(roll))
            do {
                switch walksOut ? 999 : roll {
                case 0..<600:
                    // A sensible move: wait out a flip-back, or the current player flips a face-down card.
                    if sim.state.pendingFlipBack || sim.view.isComplete {
                        XCTAssertNotNil(sim.scheduledTick, "the game waits on a tick that was never scheduled")
                        try sim.fireScheduledTick()
                    } else if let p = sim.current {
                        // Half the time the player remembers where the partner of their face-up card is.
                        let tiles = sim.state.tiles
                        let up = sim.state.faceUp.first
                        let partner = up.flatMap { u in tiles.indices.first { $0 != u && tiles[$0].symbol == tiles[u].symbol } }
                        let down = sim.view.cells.indices.filter { !sim.view.cells[$0].showsFace }
                        let index = (rng.int(in: 0...1) == 0 ? partner : nil) ?? rng.element(of: down) ?? 0
                        last = (.flip(index), p)
                        try sim.send(.flip(index), as: p)
                    }
                case 600..<800:
                    // Anybody (or a stranger) flips anything.
                    let who = rng.element(of: sim.ids + strangers)!
                    let index = rng.element(of: [Int.min, -1, 0, n - 1, n, n + 1, Int.max, rng.int(in: -3...(n + 3))])!
                    last = (.flip(index), who)
                    try sim.send(.flip(index), as: who)
                case 800..<880:
                    try sim.fireScheduledTick()
                case 880..<940:
                    try sim.tick(rng.element(of: [0, -1, 0.5, 1.2, 2, 1e9, .infinity, .nan] as [TimeInterval])!)
                case 940..<leaveFrom:
                    // The last action again (duplicate delivery).
                    if let (action, who) = last {
                        stats.duplicates += 1
                        try sim.send(action, as: who)
                    }
                default:
                    if leaveRate > 0, let who = rng.element(of: sim.ids + strangers) {
                        if who == MemoryMatch.currentPlayer(before), !before.faceUp.isEmpty {
                            stats.currentLeftWithCardsUp += 1
                            if before.seats.filter({ !before.departed.contains($0) }) == [who] { stats.lastLeftWithCardsUp += 1 }
                        }
                        try sim.playerLeft(who)
                    }
                }
                if isTick {
                    if wasPending { stats.ticksDuringFlipBack += 1 }
                    if !waiting, sim.state == before { stats.staleTicks += 1 }
                }
            } catch let error as GameError {
                XCTAssertEqual(sim.state, before, "a rejected input (\(error.message)) changed the state")
                XCTAssertFalse(error.message.isEmpty)
                XCTAssertTrue(Self.allRejections.contains(error.message), "unexpected message: \(error.message)")
                stats.rejections.insert(error.message)
                if wasPending { stats.flipsRejectedDuringFlipBack += 1 }
                if wasComplete { stats.flipsRejectedDuringCelebration += 1 }
            } catch {
                XCTFail("seed \(seed), \(players) players: non-GameError thrown: \(error)")
            }
            assertInvariants(sim, json: steps % 16 == 0)
        }
        if sim.view.isComplete { stats.endedByClearingTheBoard += 1 } else { stats.endedByEveryoneLeaving += 1 }
        // After the result nothing may move: late ticks (the host may already have one queued), flips, leaves.
        let final = sim.state
        let result = sim.result
        for _ in 0..<12 {
            let who = rng.element(of: sim.ids + strangers)!
            do {
                try sim.tick(rng.element(of: [MemoryMatch.flipBackDelay, MemoryMatch.celebrationDelay, .nan])!)
                try sim.playerLeft(who)
                XCTAssertThrowsError(try sim.send(.flip(rng.int(in: -1...n0)), as: who)) { error in
                    XCTAssertEqual(error as? GameError, .gameOver)
                }
            } catch {
                XCTFail("after the result: \(error)")
            }
            XCTAssertEqual(sim.state, final, "seed \(seed), \(players) players: the state changed after the result")
            XCTAssertEqual(sim.result, result)
        }
        return (steps, sim)
    }

    // MARK: - Phases

    enum Phase: CaseIterable {
        case start, oneCardUp, pendingFlipBack, rightAfterAMatch, celebration, finished
    }

    static func sim(at phase: Phase, players: Int, seed: UInt64) throws -> GameSimulator<MemoryMatch> {
        var sim = GameSimulator<MemoryMatch>(playerCount: players, seed: seed)
        switch phase {
        case .start:
            break
        case .oneCardUp:
            let p = try XCTUnwrap(sim.current)
            try sim.send(.flip(try XCTUnwrap(sim.faceDownMismatch()).0), as: p)
        case .pendingFlipBack:
            try sim.missOne(fireTick: false)
        case .rightAfterAMatch:
            try sim.matchOne()
        case .celebration:
            try sim.finishGame(fireCelebration: false)
        case .finished:
            try sim.finishGame()
        }
        assertInvariants(sim)
        return sim
    }

    private func expectRejected(_ sim: inout GameSimulator<MemoryMatch>, _ action: MemoryMatch.Action, as player: PlayerID,
                                _ message: String, line: UInt = #line) throws {
        let before = sim.state
        let effects = sim.effects.count
        XCTAssertThrowsError(try sim.send(action, as: player), line: line) { error in
            XCTAssertEqual((error as? GameError)?.message, message, line: line)
        }
        XCTAssertEqual(sim.state, before, "a rejected flip changed the state", line: line)
        XCTAssertEqual(sim.effects.count, effects, line: line)
    }
}

// MARK: - Shared adversarial helpers

extension GameSimulator where G == MemoryMatch {
    /// How many `.scheduleTick` effects were emitted so far.
    var scheduledTickCount: Int {
        effects.filter { if case .scheduleTick = $0 { return true } else { return false } }.count
    }

    /// Plays the rest of the game perfectly from any phase (finishing a half-turn first), waiting out flip-backs.
    /// Fails if the game ever waits on a tick that was never scheduled.
    mutating func finishGame(fireCelebration: Bool = true, file: StaticString = #filePath, line: UInt = #line) throws {
        var guardSteps = 0
        while result == nil {
            guardSteps += 1
            if guardSteps > 500 { return XCTFail("game did not finish", file: file, line: line) }
            if state.pendingFlipBack || view.isComplete {
                if view.isComplete && !fireCelebration { return }
                guard scheduledTick != nil else { return XCTFail("stalled: nothing scheduled", file: file, line: line) }
                try fireScheduledTick()
                continue
            }
            guard let p = current else { return XCTFail("stalled: nobody's turn", file: file, line: line) }
            if let up = state.faceUp.first {
                let partner = state.tiles.indices.first { $0 != up && state.tiles[$0].symbol == state.tiles[up].symbol }!
                try send(.flip(partner), as: p)
            } else {
                try matchOne()
            }
            assertInvariants(self, file: file, line: line)
        }
    }
}

/// Every rule the state and its public view must satisfy after any input.
func assertInvariants(_ sim: GameSimulator<MemoryMatch>, json: Bool = true,
                      file: StaticString = #filePath, line: UInt = #line) {
    let s = sim.state
    let v = sim.publicView()
    XCTAssertEqual(s.tiles.count, s.columns * s.rows, file: file, line: line)
    XCTAssertEqual(s.tiles.count % 2, 0, file: file, line: line)
    XCTAssertLessThanOrEqual(s.faceUp.count, 2, file: file, line: line)
    XCTAssertEqual(Set(s.faceUp).count, s.faceUp.count, "a card is face up twice", file: file, line: line)
    XCTAssertEqual(s.pendingFlipBack, s.faceUp.count == 2, "pending flip-back iff two cards are up", file: file, line: line)
    for i in s.faceUp {
        XCTAssertTrue(s.tiles.indices.contains(i), file: file, line: line)
        if s.tiles.indices.contains(i) { XCTAssertNil(s.tiles[i].matchedBy, "a matched card is face up", file: file, line: line) }
    }
    if s.faceUp.count == 2 {
        XCTAssertNotEqual(s.tiles[s.faceUp[0]].symbol, s.tiles[s.faceUp[1]].symbol, "a pair left face up", file: file, line: line)
    }
    // Pairs: every picture twice, both cards found together by the same player.
    var bySymbol: [String: [MemoryMatch.Tile]] = [:]
    for t in s.tiles { bySymbol[t.symbol, default: []].append(t) }
    for (symbol, tiles) in bySymbol {
        XCTAssertEqual(tiles.count, 2, "\(symbol) is not on exactly two cards", file: file, line: line)
        XCTAssertEqual(tiles.first?.matchedBy, tiles.last?.matchedBy, "half a pair found", file: file, line: line)
    }
    // Scores match the board.
    XCTAssertEqual(Set(s.scores.keys), Set(s.seats), file: file, line: line)
    for seat in s.seats {
        let found = s.tiles.filter { $0.matchedBy == seat }.count / 2
        XCTAssertEqual(s.scores[seat], found, "score of \(seat)", file: file, line: line)
        XCTAssertEqual(v.pairs(of: seat), found, file: file, line: line)
    }
    XCTAssertTrue(s.tiles.allSatisfy { $0.matchedBy.map(s.seats.contains) ?? true }, file: file, line: line)
    XCTAssertTrue(s.departed.isSubset(of: Set(s.seats)), "a stranger was recorded as departed", file: file, line: line)
    XCTAssertGreaterThanOrEqual(s.moves, s.tiles.filter { $0.matchedBy != nil }.count / 2, file: file, line: line)
    // Turn.
    let complete = MemoryMatch.isComplete(s)
    let everyoneLeft = MemoryMatch.everyoneLeft(s)
    if complete || everyoneLeft {
        XCTAssertNil(v.currentPlayer, file: file, line: line)
        XCTAssertFalse(s.pendingFlipBack, file: file, line: line)
    } else {
        XCTAssertNotNil(v.currentPlayer, "nobody's turn in a running game", file: file, line: line)
        if let c = v.currentPlayer { XCTAssertFalse(s.departed.contains(c), "a departed player has the turn", file: file, line: line) }
    }
    if let next = v.nextPlayer { XCTAssertFalse(s.departed.contains(next), file: file, line: line) }
    // Liveness: whenever the game waits for a tick, one is scheduled.
    if sim.result == nil && (s.pendingFlipBack || complete) {
        XCTAssertNotNil(sim.scheduledTick, "the game waits on a tick nobody scheduled", file: file, line: line)
    }
    // View mirrors the state.
    XCTAssertEqual(v.cells.count, s.tiles.count, file: file, line: line)
    XCTAssertEqual(v.columns * v.rows, v.cells.count, file: file, line: line)
    XCTAssertEqual(v.pendingFlipBack, s.pendingFlipBack, file: file, line: line)
    XCTAssertEqual(v.isComplete, complete, file: file, line: line)
    XCTAssertEqual(v.scores.map(\.player), s.seats, file: file, line: line)
    XCTAssertEqual(v.faceUpCount, s.faceUp.count, file: file, line: line)
    assertNoLeak(sim, json: json, file: file, line: line)
    // Result.
    if let r = sim.result {
        XCTAssertTrue(s.finished || everyoneLeft, file: file, line: line)
        XCTAssertEqual(r.standings.count, s.seats.count, file: file, line: line)
        XCTAssertEqual(Set(r.standings.map(\.playerID)), Set(s.seats), file: file, line: line)
        if !s.seats.isEmpty { XCTAssertEqual(r.standings.first?.rank, 1, file: file, line: line) }
        XCTAssertFalse(r.headline.isEmpty, file: file, line: line)
        for seat in s.seats where r.headline.contains(seat.rawValue + " ") {
            XCTFail("raw player ID in the headline: \(r.headline)", file: file, line: line)
        }
    } else {
        XCTAssertFalse(s.finished, file: file, line: line)
        XCTAssertFalse(everyoneLeft, file: file, line: line)
    }
}
