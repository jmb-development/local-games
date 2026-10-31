import XCTest
import GameCore
@testable import Minefield

final class MinefieldTests: XCTestCase {
    typealias Sim = GameSimulator<Minefield>

    // MARK: Setup

    func testBoardGrowsWithTheTableAndEveryonePlants() {
        let two = Sim(playerCount: 2, seed: 1)
        XCTAssertEqual(two.view.columns, 6)
        XCTAssertEqual(two.view.rows, 6)
        XCTAssertEqual(two.view.mineCount, 7)
        XCTAssertEqual(two.view.totalRounds, 4, "two players plant twice each")
        XCTAssertEqual(two.state.planters[0], two.state.planters[2])
        XCTAssertNotEqual(two.state.planters[0], two.state.planters[1])

        let four = Sim(playerCount: 4, seed: 1)
        XCTAssertEqual(four.view.columns, 7)
        XCTAssertEqual(four.view.totalRounds, 4)
        XCTAssertEqual(Set(four.state.planters), Set(four.ids))

        let six = Sim(playerCount: 6, seed: 1)
        XCTAssertEqual(six.view.columns, 8)
        XCTAssertEqual(six.view.mineCount, 13)
        XCTAssertEqual(six.view.tiles.count, 64)
        XCTAssertEqual(Set(six.state.planters).count, 6)
    }

    func testFirstPhaseIsTimedPlanting() {
        let sim = Sim(playerCount: 3, seed: 2)
        XCTAssertEqual(sim.view.phase, .planting)
        XCTAssertEqual(sim.scheduledTick, Minefield.Timing.planting)
        XCTAssertEqual(sim.privateView(for: sim.planter).role, .planter)
        for p in sim.ids where p != sim.planter { XCTAssertEqual(sim.privateView(for: p).role, .sweeper) }
        XCTAssertTrue(sim.view.tiles.allSatisfy(\.isHidden))
    }

    // MARK: Planting

    func testPlanterBuriesMovesAndRemovesMines() throws {
        var sim = Sim(playerCount: 2, seed: 3)
        let planter = sim.planter
        try sim.send(.toggleMine(4), as: planter)
        try sim.send(.toggleMine(9), as: planter)
        XCTAssertEqual(sim.privateView(for: planter).plannedMines, [4, 9])
        XCTAssertEqual(sim.view.minesPlaced, 2, "sweepers see the progress")
        try sim.send(.toggleMine(4), as: planter)
        XCTAssertEqual(sim.privateView(for: planter).plannedMines, [9])
        try sim.send(.hideTreasure(20), as: planter)
        try sim.send(.hideTreasure(21), as: planter)
        XCTAssertEqual(sim.privateView(for: planter).plannedTreasure, 21)
        XCTAssertTrue(sim.view.treasureHidden)
        let sweeper = sim.ids.first { $0 != planter }!
        XCTAssertEqual(sim.privateView(for: sweeper).plannedMines, [], "the plan is secret")
        XCTAssertNil(sim.privateView(for: sweeper).plannedTreasure)
        try sim.send(.clearPlan, as: planter)
        XCTAssertEqual(sim.privateView(for: planter).plannedMines, [])
        XCTAssertNil(sim.privateView(for: planter).plannedTreasure)
    }

    func testPlantingRejectionsLeaveStateUntouched() throws {
        var sim = Sim(playerCount: 2, seed: 4)
        let planter = sim.planter
        let sweeper = sim.ids.first { $0 != planter }!
        try sim.assertRejected(.toggleMine(0), as: sweeper)
        try sim.assertRejected(.hideTreasure(0), as: sweeper)
        try sim.assertRejected(.fillRandomly, as: sweeper)
        try sim.assertRejected(.lockIn, as: sweeper)
        try sim.assertRejected(.toggleMine(-1), as: planter)
        try sim.assertRejected(.toggleMine(36), as: planter)
        try sim.assertRejected(.hideTreasure(99), as: planter)
        try sim.assertRejected(.lockIn, as: planter)
        try sim.send(.hideTreasure(10), as: planter)
        try sim.assertRejected(.toggleMine(10), as: planter)
        for t in 0..<7 { try sim.send(.toggleMine(t), as: planter) }
        try sim.assertRejected(.toggleMine(20), as: planter)
        try sim.assertRejected(.hideTreasure(3), as: planter)
        try sim.assertRejected(.fillRandomly, as: planter)
        // Sweeping actions during planting.
        try sim.assertRejected(.point(30), as: sweeper)
        try sim.assertRejected(.dig(30), as: sweeper)
        try sim.assertRejected(.mark(30), as: sweeper)
        try sim.assertRejected(.ready, as: sweeper)
        try sim.assertRejected(.ready, as: PlayerID("stranger"))
        try sim.send(.lockIn, as: planter)
        XCTAssertEqual(sim.view.phase, .sweeping)
    }

    func testSubmitPlanValidation() throws {
        var sim = Sim(playerCount: 2, seed: 5)
        let planter = sim.planter
        try sim.assertRejected(.submitPlan(mines: [0, 1, 2], treasure: 30), as: planter)
        try sim.assertRejected(.submitPlan(mines: [0, 1, 2, 3, 4, 5, 5], treasure: 30), as: planter)
        try sim.assertRejected(.submitPlan(mines: [0, 1, 2, 3, 4, 5, 6, 7], treasure: 30), as: planter)
        try sim.assertRejected(.submitPlan(mines: [0, 1, 2, 3, 4, 5, 40], treasure: 30), as: planter)
        try sim.assertRejected(.submitPlan(mines: [0, 1, 2, 3, 4, 5, 6], treasure: 6), as: planter)
        try sim.assertRejected(.submitPlan(mines: [0, 1, 2, 3, 4, 5, 6], treasure: -3), as: planter)
        try sim.plant()
        XCTAssertEqual(sim.view.phase, .sweeping)
        XCTAssertEqual(sim.privateView(for: planter).plannedMines, Sim.cornerMines)
        XCTAssertEqual(sim.privateView(for: planter).plannedTreasure, Sim.cornerTreasure)
    }

    func testFillRandomlyCompletesAPartialPlan() throws {
        var sim = Sim(playerCount: 3, seed: 6)
        let planter = sim.planter
        try sim.send(.toggleMine(24), as: planter)
        try sim.send(.fillRandomly, as: planter)
        let plan = sim.privateView(for: planter)
        XCTAssertEqual(plan.plannedMines.count, sim.view.mineCount)
        XCTAssertTrue(plan.plannedMines.contains(24), "keeps what was placed")
        let treasure = try XCTUnwrap(plan.plannedTreasure)
        XCTAssertFalse(plan.plannedMines.contains(treasure))
    }

    // MARK: Sweeping

    func testLandingTileIsSafeQuietAndAwayFromTheTreasure() throws {
        for seed in 1...30 as ClosedRange<UInt64> {
            var sim = Sim(playerCount: 2, seed: seed)
            try sim.plant()
            let landing = try XCTUnwrap(sim.view.landing)
            XCTAssertFalse(sim.state.mines.contains(landing))
            XCTAssertNotEqual(landing, Sim.cornerTreasure)
            XCTAssertFalse(sim.state.board.neighbours(of: landing).contains(Sim.cornerTreasure))
            XCTAssertEqual(sim.view.tiles[landing], .safe(count: 0, sparkle: false))
            XCTAssertEqual(sim.view.tiles.filter { !$0.isHidden }.count, 1)
        }
    }

    func testSweepersNeverSeeTheMinesWhileDigging() throws {
        var sim = Sim(playerCount: 3, seed: 7)
        try sim.send(.fillRandomly, as: sim.planter)
        try sim.send(.lockIn, as: sim.planter)
        let view = sim.view
        XCTAssertFalse(view.tiles.contains { $0.isMine || $0.isTreasure })
        for p in sim.ids where p != sim.planter {
            XCTAssertEqual(sim.privateView(for: p).plannedMines, [])
        }
        XCTAssertEqual(sim.privateView(for: sim.planter).plannedMines.count, view.mineCount)
    }

    func testSafeDigShowsTheCountAndTheSparkle() throws {
        var sim = Sim(playerCount: 2, seed: 8)
        try sim.plant()
        let sweeper = try XCTUnwrap(sim.current)
        // 28 touches the treasure (35) and no mine.
        try sim.send(.point(28), as: sweeper)
        XCTAssertEqual(sim.view.pointer(of: sweeper), 28)
        try sim.send(.dig(28), as: sweeper)
        XCTAssertEqual(sim.view.tiles[28], .safe(count: 0, sparkle: true))
        XCTAssertNil(sim.view.pointer(of: sweeper), "digging clears the pointer")
        XCTAssertEqual(sim.view.digs, 1)
        XCTAssertEqual(sim.view.treasureValue, Minefield.Scoring.treasureStart - 1)
        // 13 touches mines 6, 7, 8, 12: four.
        guard sim.view.landing != 13 else { return }
        try sim.send(.dig(13), as: sweeper)
        XCTAssertEqual(sim.view.tiles[13], .safe(count: sim.mineCount(around: 13), sparkle: false))
        XCTAssertEqual(sim.view.tiles[13].count, 4)
        XCTAssertEqual(sim.view.lastEvent?.kind, .safe)
    }

    func testMineCostsALifeAndPaysThePlanter() throws {
        var sim = Sim(playerCount: 2, seed: 9)
        try sim.plant()
        let planter = sim.planter
        let sweeper = try XCTUnwrap(sim.current)
        try sim.send(.dig(0), as: sweeper)
        XCTAssertEqual(sim.view.tiles[0], .mine(exposed: false))
        XCTAssertEqual(sim.view.hits, [Minefield.Hit(tile: 0, player: sweeper)])
        XCTAssertEqual(sim.view.livesLeft(sweeper), 2)
        XCTAssertEqual(sim.view.score(of: planter), Minefield.Scoring.mineHit)
        XCTAssertTrue(sim.effects.contains(.haptic(.error, players: [sweeper])))
        XCTAssertTrue(sim.effects.contains(.haptic(.success, players: [planter])))
        XCTAssertTrue(sim.effects.contains { if case let .announce(t) = $0 { return t.hasPrefix("Boom!") }; return false })
        try sim.assertRejected(.dig(0), as: sweeper)
        try sim.assertRejected(.point(0), as: sweeper)
        try sim.assertRejected(.mark(0), as: sweeper)
    }

    func testTreasureScoresLessAfterEveryDigAndEndsTheRound() throws {
        var sim = Sim(playerCount: 2, seed: 10)
        try sim.plant()
        let sweeper = try XCTUnwrap(sim.current)
        for _ in 0..<3 {
            let t = try XCTUnwrap(sim.safeHiddenTile())
            try sim.send(.dig(t), as: sweeper)
        }
        XCTAssertEqual(sim.view.treasureValue, 9)
        try sim.send(.dig(Sim.cornerTreasure), as: sweeper)
        XCTAssertEqual(sim.view.phase, .roundOver)
        XCTAssertEqual(sim.view.score(of: sweeper), 9)
        XCTAssertEqual(sim.view.tiles[Sim.cornerTreasure], .treasure(exposed: false))
        XCTAssertEqual(sim.view.history.last?.finder, sweeper)
        XCTAssertEqual(sim.view.history.last?.treasurePoints, 9)
        // The whole field is shown once the round is over.
        for m in Sim.cornerMines { XCTAssertEqual(sim.view.tiles[m], .mine(exposed: true)) }
        XCTAssertEqual(sim.privateView(for: sim.planter).plannedMines, [], "nothing secret left")
        XCTAssertEqual(sim.scheduledTick, Minefield.Timing.roundOver)
    }

    func testTreasureValueHasAFloor() {
        XCTAssertEqual(Minefield.Scoring.treasureValue(afterDigs: 0), 12)
        XCTAssertEqual(Minefield.Scoring.treasureValue(afterDigs: 9), 3)
        XCTAssertEqual(Minefield.Scoring.treasureValue(afterDigs: 30), 3)
        XCTAssertEqual(Minefield.Scoring.treasureValue(afterDigs: -2), 12)
    }

    func testPlanterKeepsTheTreasureWhenEverySweeperIsOut() throws {
        var sim = Sim(playerCount: 2, seed: 11)
        try sim.plant()
        let planter = sim.planter
        let sweeper = try XCTUnwrap(sim.current)
        for m in [0, 1, 2] { try sim.send(.dig(m), as: sweeper) }
        XCTAssertEqual(sim.view.phase, .roundOver)
        XCTAssertEqual(sim.view.score(of: planter), 3 * Minefield.Scoring.mineHit + Minefield.Scoring.treasureKept)
        XCTAssertNil(sim.view.history.last?.finder)
        XCTAssertEqual(sim.view.tiles[Sim.cornerTreasure], .treasure(exposed: true))
    }

    func testTurnsRotateAndSkipSweepersWhoAreOut() throws {
        var sim = Sim(playerCount: 4, seed: 12)
        let board = sim.state.board
        let mines = Array(0..<board.mines)
        try sim.plant(mines, treasure: board.count - 1)
        let order = sim.view.sweepers
        XCTAssertEqual(order.count, 3)
        XCTAssertFalse(order.contains(sim.planter))
        XCTAssertEqual(sim.current, order[0])
        try sim.assertRejected(.dig(sim.safeHiddenTile()!), as: order[1])
        try sim.send(.dig(sim.safeHiddenTile()!), as: order[0])
        XCTAssertEqual(sim.current, order[1])
        // order[1] loses both lives; afterwards only order[2] and order[0] take turns.
        try sim.send(.dig(sim.hiddenMine()!), as: order[1])
        try sim.send(.dig(sim.safeHiddenTile()!), as: order[2])
        try sim.send(.dig(sim.safeHiddenTile()!), as: order[0])
        try sim.send(.dig(sim.hiddenMine()!), as: order[1])
        XCTAssertEqual(sim.view.livesLeft(order[1]), 0)
        XCTAssertEqual(sim.current, order[2])
        try sim.send(.dig(sim.safeHiddenTile()!), as: order[2])
        XCTAssertEqual(sim.current, order[0])
        try sim.send(.dig(sim.safeHiddenTile()!), as: order[0])
        XCTAssertEqual(sim.current, order[2])
        // Out of lives: no more digging, but still part of the conversation.
        try sim.send(.point(sim.safeHiddenTile()!), as: order[1])
        try sim.send(.mark(sim.safeHiddenTile()!), as: order[1])
        XCTAssertNotNil(sim.view.pointer(of: order[1]))
        XCTAssertTrue(sim.view.marks.contains { $0.player == order[1] })
    }

    func testPointingAndPencilMarks() throws {
        var sim = Sim(playerCount: 3, seed: 13)
        try sim.plant([0, 1, 2, 3, 4, 5, 6, 7, 8, 9], treasure: 48)
        let planter = sim.planter
        let order = sim.view.sweepers
        let a = try XCTUnwrap(sim.safeHiddenTile())
        let b = try XCTUnwrap(sim.safeHiddenTile(avoiding: [a]))
        let c = try XCTUnwrap(sim.safeHiddenTile(avoiding: [a, b]))
        // Anyone sweeping may point and mark, even off-turn; the Planter may not.
        try sim.send(.point(a), as: order[1])
        try sim.send(.point(b), as: order[0])
        XCTAssertEqual(sim.view.pointers.map(\.tile).sorted(), [a, b].sorted())
        try sim.send(.point(nil), as: order[1])
        XCTAssertEqual(sim.view.pointers.count, 1)
        try sim.assertRejected(.point(a), as: planter)
        try sim.assertRejected(.mark(a), as: planter)
        try sim.assertRejected(.dig(a), as: planter)
        try sim.assertRejected(.point(99), as: order[0])
        try sim.send(.mark(a), as: order[1])
        try sim.send(.mark(a), as: order[0])
        try sim.send(.mark(c), as: order[0])
        XCTAssertEqual(sim.view.marks.filter { $0.tile == a }.count, 2)
        try sim.send(.mark(c), as: order[0])
        XCTAssertFalse(sim.view.marks.contains { $0.tile == c }, "marking again removes the flag")
        // Digging a flagged tile clears every flag on it.
        try sim.send(.dig(a), as: order[0])
        XCTAssertTrue(sim.view.marks.isEmpty)
        let landing = try XCTUnwrap(sim.view.landing)
        try sim.assertRejected(.point(landing), as: order[1])
        try sim.assertRejected(.mark(landing), as: order[1])
        try sim.assertRejected(.dig(landing), as: order[1])
        try sim.assertRejected(.dig(-1), as: order[1])
    }

    func testPointingTheSameTileTwiceChangesNothing() throws {
        var sim = Sim(playerCount: 2, seed: 14)
        try sim.plant()
        let sweeper = try XCTUnwrap(sim.current)
        try sim.send(.point(20), as: sweeper)
        let before = try sim.snapshot()
        try sim.send(.point(20), as: sweeper)
        XCTAssertEqual(try sim.snapshot(), before)
    }

    // MARK: Between rounds and the end

    func testReadyStartsTheNextRoundWithTheNextPlanter() throws {
        var sim = Sim(playerCount: 3, seed: 15)
        let first = sim.planter
        try sim.finishRoundByTreasure()
        XCTAssertEqual(sim.view.phase, .roundOver)
        try sim.send(.ready, as: sim.ids[0])
        let before = try sim.snapshot()
        try sim.send(.ready, as: sim.ids[0])
        XCTAssertEqual(try sim.snapshot(), before, "a second ready is a no-op")
        XCTAssertEqual(sim.view.ready, [sim.ids[0]])
        try sim.everyoneReady()
        XCTAssertEqual(sim.view.phase, .planting)
        XCTAssertEqual(sim.view.round, 1)
        XCTAssertNotEqual(sim.planter, first)
        XCTAssertTrue(sim.view.tiles.allSatisfy(\.isHidden))
        XCTAssertTrue(sim.view.hits.isEmpty)
        XCTAssertNil(sim.view.lastEvent)
        XCTAssertEqual(sim.privateView(for: sim.planter).role, .planter)
        XCTAssertEqual(sim.privateView(for: first).role, .sweeper)
    }

    func testFullGameReachesAResultRankedByScore() throws {
        var sim = Sim(playerCount: 3, seed: 16)
        var planters: [PlayerID] = []
        while !sim.isOver {
            planters.append(sim.planter)
            try sim.finishRoundByTreasure()
            try sim.everyoneReady()
        }
        XCTAssertEqual(Set(planters), Set(sim.ids), "everyone planted once")
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.standings.count, 3)
        let scores = result.standings.map { $0.score ?? 0 }
        XCTAssertEqual(scores, scores.sorted(by: >))
        XCTAssertEqual(scores.reduce(0, +), sim.state.scores.values.reduce(0, +))
        XCTAssertEqual(sim.view.phase, .finished)
        XCTAssertNil(sim.view.planter)
        try sim.assertRejected(.ready, as: sim.ids[0])
        try sim.assertRejected(.dig(0), as: sim.ids[0])
        XCTAssertTrue(sim.privateView(for: sim.ids[0]).role == .spectator)
    }

    func testTiesShareFirstPlace() throws {
        var sim = Sim(playerCount: 2, seed: 17)
        // Each sweeper finds the treasure on their first dig in both of their rounds: 12 each.
        while !sim.isOver {
            try sim.finishRoundByTreasure()
            try sim.everyoneReady()
        }
        XCTAssertEqual(sim.result?.winners.count, 2)
        XCTAssertEqual(sim.result?.headline, "It's a tie!")
    }

    // MARK: Timers

    func testPlantingTimeoutFillsTheFieldAndStartsDigging() throws {
        var sim = Sim(playerCount: 2, seed: 18)
        try sim.send(.toggleMine(3), as: sim.planter)
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.view.phase, .sweeping)
        XCTAssertTrue(sim.state.mines.contains(3))
        XCTAssertEqual(sim.state.mines.count, 7)
        XCTAssertNotNil(sim.state.treasure)
        XCTAssertEqual(sim.scheduledTick, Minefield.Timing.turn)
    }

    func testEarlyTickOnlyRunsTheClockDown() throws {
        var sim = Sim(playerCount: 2, seed: 19)
        try sim.tick(30)
        XCTAssertEqual(sim.view.phase, .planting)
        XCTAssertEqual(sim.scheduledTick ?? 0, Minefield.Timing.planting - 30, accuracy: 0.001)
        try sim.tick(.nan)
        XCTAssertEqual(sim.view.phase, .planting)
        try sim.tick(-5)
        XCTAssertEqual(sim.view.phase, .planting)
        try sim.tick(.infinity)
        XCTAssertEqual(sim.view.phase, .sweeping)
        _ = try sim.codableRoundTrip()
    }

    func testTurnTimeoutPassesTheTurn() throws {
        var sim = Sim(playerCount: 3, seed: 20)
        try sim.plant([0, 1, 2, 3, 4, 5, 6, 7, 8, 9], treasure: 48)
        let order = sim.view.sweepers
        try sim.send(.point(sim.safeHiddenTile()!), as: order[0])
        try sim.send(.point(nil), as: order[0])
        let clock = sim.view.clock
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.current, order[1])
        XCTAssertEqual(sim.view.lastEvent?.kind, .timeout)
        XCTAssertNil(sim.view.pointer(of: order[0]))
        XCTAssertGreaterThan(sim.view.clock, clock)
        XCTAssertEqual(sim.view.livesLeft(order[0]), 2, "no penalty for thinking too long")
    }

    func testTurnTimeoutDigsThePointedTile() throws {
        var sim = Sim(playerCount: 3, seed: 20)
        try sim.plant([0, 1, 2, 3, 4, 5, 6, 7, 8, 9], treasure: 48)
        let order = sim.view.sweepers
        let tile = try XCTUnwrap(sim.safeHiddenTile())
        try sim.send(.point(tile), as: order[0])
        try sim.fireScheduledTick()
        XCTAssertFalse(sim.view.tiles[tile].isHidden)
        XCTAssertEqual(sim.view.digs, 1)
        XCTAssertEqual(sim.current, order[1])
    }

    func testSecondIdleTimeoutInARowDigsForTheSweeper() throws {
        var sim = Sim(playerCount: 3, seed: 22)
        try sim.plant([0, 1, 2, 3, 4, 5, 6, 7, 8, 9], treasure: 48)
        let order = sim.view.sweepers
        try sim.fireScheduledTick()                                  // order[0] idles
        try sim.send(.dig(sim.safeHiddenTile()!), as: order[1])      // order[1] digs
        XCTAssertEqual(sim.current, order[0])
        let hiddenBefore = sim.view.tiles.filter(\.isHidden).count
        try sim.fireScheduledTick()                                  // order[0] idles again: the game digs for them
        XCTAssertEqual(sim.view.tiles.filter(\.isHidden).count, hiddenBefore - 1, "waiting it out is not free")
    }

    func testIdleTableCannotStallTheRound() throws {
        // A lone sweeper who never acts (the kid wandered off the call): the round still ends.
        var sim = Sim(playerCount: 2, seed: 24)
        try sim.plant()
        let planter = sim.planter
        var ticks = 0
        while sim.view.phase == .sweeping && ticks < 10 { try sim.fireScheduledTick(); ticks += 1 }
        XCTAssertEqual(sim.view.phase, .roundOver)
        XCTAssertLessThanOrEqual(ticks, 2)
        XCTAssertEqual(sim.view.score(of: planter), Minefield.Scoring.treasureKept)
        // Same with three idle sweepers.
        var big = Sim(playerCount: 4, seed: 25)
        try big.plant(Array(0..<big.state.board.mines), treasure: big.state.board.count - 1)
        ticks = 0
        while big.view.phase == .sweeping && ticks < 40 { try big.fireScheduledTick(); ticks += 1 }
        XCTAssertEqual(big.view.phase, .roundOver)
    }

    func testPlanterEarnsWhatTheTreasureLost() throws {
        var sim = Sim(playerCount: 2, seed: 10)
        try sim.plant()
        let planter = sim.planter
        let sweeper = try XCTUnwrap(sim.current)
        for _ in 0..<4 { try sim.send(.dig(sim.safeHiddenTile()!), as: sweeper) }
        try sim.send(.dig(Sim.cornerTreasure), as: sweeper)
        XCTAssertEqual(sim.view.score(of: sweeper), 8)
        XCTAssertEqual(sim.view.score(of: planter), 4)
        XCTAssertEqual(sim.view.history.last?.planterPoints, 4)
        XCTAssertEqual(Minefield.Scoring.planterHoldBonus(afterDigs: 0), 0)
        XCTAssertEqual(Minefield.Scoring.planterHoldBonus(afterDigs: 20), 9)
    }

    func testFlagsAreCappedAtTheMineCount() throws {
        var sim = Sim(playerCount: 2, seed: 26)
        try sim.plant()
        let sweeper = try XCTUnwrap(sim.current)
        let hidden = (0..<sim.state.board.count).filter { Minefield.isHidden($0, sim.state) }
        for t in hidden.prefix(sim.view.mineCount) { try sim.send(.mark(t), as: sweeper) }
        try sim.assertRejected(.mark(hidden[sim.view.mineCount]), as: sweeper)
        try sim.send(.mark(hidden[0]), as: sweeper)   // removing one is always fine
    }

    func testRoundOverTimeoutStartsTheNextRound() throws {
        var sim = Sim(playerCount: 2, seed: 21)
        try sim.finishRoundByTreasure()
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.view.phase, .planting)
        XCTAssertEqual(sim.view.round, 1)
        XCTAssertEqual(sim.scheduledTick, Minefield.Timing.planting)
    }

    // MARK: Determinism and coding

    func testSameSeedSameGame() throws {
        func play(_ seed: UInt64) throws -> Data {
            var sim = Sim(playerCount: 4, seed: seed)
            try sim.send(.fillRandomly, as: sim.planter)
            try sim.send(.lockIn, as: sim.planter)
            for _ in 0..<4 {
                guard let p = sim.current, let t = sim.safeHiddenTile() else { break }
                try sim.send(.dig(t), as: p)
            }
            return try GameCoding.encode(sim.view)
        }
        XCTAssertEqual(try play(77), try play(77))
        XCTAssertNotEqual(try play(77), try play(78))
    }

    func testStateRoundTripsThroughJSONInEveryPhase() throws {
        var sim = Sim(playerCount: 3, seed: 22)
        try sim.send(.toggleMine(5), as: sim.planter)
        var copy = try sim.codableRoundTrip()
        XCTAssertEqual(Minefield.publicView(copy), sim.view)
        try sim.send(.fillRandomly, as: sim.planter)
        try sim.send(.lockIn, as: sim.planter)
        try sim.send(.point(sim.safeHiddenTile()!), as: sim.current!)
        try sim.send(.mark(sim.safeHiddenTile()!), as: sim.current!)
        copy = try sim.codableRoundTrip()
        XCTAssertEqual(Minefield.publicView(copy), sim.view)
        for p in sim.ids { XCTAssertEqual(Minefield.privateView(copy, for: p), sim.privateView(for: p)) }
        try sim.finishRoundByTreasure()
        copy = try sim.codableRoundTrip()
        XCTAssertEqual(Minefield.publicView(copy), sim.view)
        while !sim.isOver { try sim.everyoneReady(); if !sim.isOver { try sim.finishRoundByTreasure() } }
        copy = try sim.codableRoundTrip()
        XCTAssertEqual(Minefield.result(copy), sim.result)
    }

    func testTileCodesRoundTrip() throws {
        let tiles: [Minefield.Tile] = [.hidden, .safe(count: 0, sparkle: false), .safe(count: 8, sparkle: true),
                                       .safe(count: 3, sparkle: false), .mine(exposed: false), .mine(exposed: true),
                                       .treasure(exposed: false), .treasure(exposed: true)]
        let decoded = try GameCoding.decode([Minefield.Tile].self, from: GameCoding.encode(tiles))
        XCTAssertEqual(decoded, tiles)
        XCTAssertEqual(Minefield.Tile(code: 57), .hidden)
        XCTAssertEqual(String(decoding: try GameCoding.encode(tiles), as: UTF8.self), "[-1,0,24,3,100,101,200,201]")
    }

    func testViewsStaySmall() throws {
        // Worst case with realistic profile IDs: six players, every pointer set, every flag used.
        let players = (0..<6).map { PlayerInfo(id: PlayerID("player-\(String(repeating: "x", count: 11))\($0)"), name: "Player \($0)") }
        var sim = Sim(players: players, seed: 23)
        try sim.send(.fillRandomly, as: sim.planter)
        try sim.send(.lockIn, as: sim.planter)
        let hidden = (0..<sim.state.board.count).filter { Minefield.isHidden($0, sim.state) }
        for p in sim.view.sweepers {
            try sim.send(.point(hidden.last!), as: p)
            for t in hidden.prefix(sim.view.mineCount) { try sim.send(.mark(t), as: p) }
        }
        XCTAssertLessThan(try GameCoding.encode(sim.view).count, 3_000, "small enough to resend on every pointer move")
        XCTAssertLessThan(try GameCoding.encode(sim.privateView(for: sim.planter)).count, 200)
    }

    func testInfoIsCallFriendly() {
        let info = Minefield.info
        XCTAssertEqual(info.id, "minefield")
        XCTAssertEqual(info.minPlayers, 2)
        XCTAssertEqual(info.maxPlayers, 6)
        XCTAssertTrue(info.categories.contains(.party))
        XCTAssertTrue(info.tagline.lowercased().contains("call"))
        XCTAssertNil(info.tickRate)
    }
}
