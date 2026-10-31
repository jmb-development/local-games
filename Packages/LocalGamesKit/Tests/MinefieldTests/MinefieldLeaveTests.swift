import XCTest
import GameCore
@testable import Minefield

/// Players leaving at every phase: the game keeps going while two people are left, and ends cleanly otherwise.
final class MinefieldLeaveTests: XCTestCase {
    typealias Sim = GameSimulator<Minefield>

    func testTwoPlayersOneLeavesEndsTheGameInEveryPhase() throws {
        // Planting, sweeping, round over.
        for phase in 0..<3 {
            var sim = Sim(playerCount: 2, seed: UInt64(30 + phase))
            if phase >= 1 { try sim.plant() }
            if phase >= 2 { try sim.send(.dig(Sim.cornerTreasure), as: sim.current!) }
            let leaver = sim.ids[phase % 2]
            try sim.playerLeft(leaver)
            let result = try XCTUnwrap(sim.result, "phase \(phase)")
            XCTAssertEqual(result.standings.count, 2)
            XCTAssertEqual(result.standings.first { $0.playerID == leaver }?.detail, "Left the game")
            XCTAssertEqual(sim.view.phase, .finished)
            _ = try sim.codableRoundTrip()
        }
    }

    func testPlanterLeavingWhilePlantingFinishesTheirFieldAtRandom() throws {
        var sim = Sim(playerCount: 3, seed: 33)
        let planter = sim.planter
        try sim.send(.toggleMine(10), as: planter)
        try sim.playerLeft(planter)
        XCTAssertEqual(sim.view.phase, .sweeping)
        XCTAssertEqual(sim.state.mines.count, sim.view.mineCount)
        XCTAssertTrue(sim.state.mines.contains(10))
        XCTAssertEqual(sim.view.sweepers.count, 2)
        XCTAssertFalse(sim.view.sweepers.contains(planter))
        XCTAssertNotNil(sim.current)
        XCTAssertEqual(sim.view.totalRounds, 3, "their own round is the one in play")
        try sim.assertRejected(.toggleMine(4), as: planter)
    }

    func testPlanterLeavingWhileSweepingLetsTheRoundFinish() throws {
        var sim = Sim(playerCount: 3, seed: 34)
        try sim.plant([0, 1, 2, 3, 4, 5, 6, 7, 8, 9], treasure: 48)
        let planter = sim.planter
        try sim.playerLeft(planter)
        XCTAssertEqual(sim.view.phase, .sweeping)
        try sim.send(.dig(48), as: sim.current!)
        XCTAssertEqual(sim.view.phase, .roundOver)
        try sim.everyoneReady()
        XCTAssertEqual(sim.view.phase, .planting)
        XCTAssertNotEqual(sim.planter, planter)
    }

    func testCurrentSweeperLeavingPassesTheTurn() throws {
        var sim = Sim(playerCount: 4, seed: 35)
        try sim.plant(Array(0..<10), treasure: 48)
        let order = sim.view.sweepers
        try sim.send(.point(sim.safeHiddenTile()!), as: order[0])
        try sim.send(.mark(sim.safeHiddenTile()!), as: order[0])
        try sim.playerLeft(order[0])
        XCTAssertEqual(sim.current, order[1])
        XCTAssertNil(sim.view.pointer(of: order[0]))
        XCTAssertFalse(sim.view.marks.contains { $0.player == order[0] })
        XCTAssertEqual(sim.scheduledTick, Minefield.Timing.turn)
        try sim.assertRejected(.dig(sim.safeHiddenTile()!), as: order[0])
        // The next time round, order[0] is skipped.
        try sim.send(.dig(sim.safeHiddenTile()!), as: order[1])
        try sim.send(.dig(sim.safeHiddenTile()!), as: order[2])
        XCTAssertEqual(sim.current, order[1])
    }

    func testLastLiveSweeperLeavingEndsTheRound() throws {
        var sim = Sim(playerCount: 4, seed: 36)
        try sim.plant(Array(0..<10), treasure: 48)
        let planter = sim.planter
        let order = sim.view.sweepers
        // order[0] and order[1] lose both lives.
        try sim.send(.dig(sim.hiddenMine()!), as: order[0])
        try sim.send(.dig(sim.hiddenMine()!), as: order[1])
        try sim.send(.dig(sim.safeHiddenTile()!), as: order[2])
        try sim.send(.dig(sim.hiddenMine()!), as: order[0])
        try sim.send(.dig(sim.hiddenMine()!), as: order[1])
        XCTAssertEqual(sim.current, order[2])
        try sim.playerLeft(order[2])
        XCTAssertEqual(sim.view.phase, .roundOver)
        XCTAssertEqual(sim.view.score(of: planter), 4 * Minefield.Scoring.mineHit + Minefield.Scoring.treasureKept)
    }

    func testOffTurnSweeperLeavingKeepsTheTurn() throws {
        var sim = Sim(playerCount: 3, seed: 37)
        try sim.plant(Array(0..<10), treasure: 48)
        let order = sim.view.sweepers
        try sim.playerLeft(order[1])
        XCTAssertEqual(sim.current, order[0])
        try sim.send(.dig(sim.safeHiddenTile()!), as: order[0])
        XCTAssertEqual(sim.current, order[0], "the only sweeper left keeps digging")
    }

    func testLeavingBetweenRoundsCountsAsReadyAndDropsTheirFutureRound() throws {
        var sim = Sim(playerCount: 4, seed: 38)
        try sim.finishRoundByTreasure()
        let laterPlanter = sim.state.planters[2]
        for p in sim.ids where p != laterPlanter { try sim.send(.ready, as: p) }
        XCTAssertEqual(sim.view.phase, .roundOver, "waiting for one more")
        try sim.playerLeft(laterPlanter)
        XCTAssertEqual(sim.view.phase, .planting)
        XCTAssertEqual(sim.view.totalRounds, 3)
        XCTAssertFalse(sim.state.planters.dropFirst().contains(laterPlanter))
        while !sim.isOver {
            try sim.finishRoundByTreasure()
            try sim.everyoneReady()
        }
        XCTAssertEqual(sim.result?.standings.count, 4)
    }

    func testLeavingTwiceOrAfterTheEndIsHarmless() throws {
        var sim = Sim(playerCount: 3, seed: 39)
        try sim.playerLeft(sim.ids[2])
        let before = try sim.snapshot()
        try sim.playerLeft(sim.ids[2])
        try sim.playerLeft(PlayerID("nobody"))
        XCTAssertEqual(try sim.snapshot(), before)
        try sim.playerLeft(sim.ids[1])
        XCTAssertTrue(sim.isOver)
        let end = try sim.snapshot()
        try sim.playerLeft(sim.ids[0])
        XCTAssertEqual(try sim.snapshot(), end)
    }

    func testEveryoneButOneLeavingAtEachPhaseOfABiggerGame() throws {
        for phase in 0..<3 {
            var sim = Sim(playerCount: 5, seed: UInt64(40 + phase))
            if phase >= 1 { try sim.send(.fillRandomly, as: sim.planter); try sim.send(.lockIn, as: sim.planter) }
            if phase >= 2 { try sim.finishRoundByTreasure() }
            for p in sim.ids.dropFirst() {
                try sim.playerLeft(p)
                _ = try sim.codableRoundTrip()
            }
            XCTAssertTrue(sim.isOver, "phase \(phase)")
        }
    }
}
