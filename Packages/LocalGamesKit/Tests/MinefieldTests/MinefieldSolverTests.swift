import XCTest
import GameCore
@testable import Minefield

final class MinefieldSolverTests: XCTestCase {
    typealias Tile = Minefield.Tile

    /// A sweeping-phase view of a `columns` x `rows` field with these tiles.
    func view(_ tiles: [Tile], columns: Int, rows: Int, mines: Int) -> Minefield.PublicView {
        Minefield.PublicView(phase: .sweeping, round: 0, totalRounds: 2, planter: PlayerID("p1"),
                             columns: columns, rows: rows, mineCount: mines,
                             seats: [PlayerID("p1"), PlayerID("p2")], scores: [0, 0],
                             sweepers: [PlayerID("p2")], lives: [3], currentSweeper: PlayerID("p2"),
                             tiles: tiles, hits: [], pointers: [], markSets: [], minesPlaced: mines,
                             treasureHidden: true, treasureValue: 12, digs: 0, landing: nil, lastEvent: nil,
                             moves: 1, clock: 1, phaseDuration: 60, ready: [], departed: [], history: [])
    }

    func testZeroMakesItsNeighboursSafe() {
        // 3x3, centre dug: 0 mines around => everything else safe; with 1 mine total that can't be, so use mines 0.
        var tiles = [Tile](repeating: .hidden, count: 9)
        tiles[4] = .safe(count: 0, sparkle: true)
        let s = MinefieldSolver(view(tiles, columns: 3, rows: 3, mines: 0))
        XCTAssertEqual(s.safe, Set([0, 1, 2, 3, 5, 6, 7, 8]))
        XCTAssertTrue(s.mines.isEmpty)
    }

    func testFullNumberMarksMines() {
        // Row of 3: [1][?][?] ... a 3x1 strip, left dug with 1 and only one hidden neighbour.
        var tiles = [Tile](repeating: .hidden, count: 3)
        tiles[0] = .safe(count: 1, sparkle: false)
        let s = MinefieldSolver(view(tiles, columns: 3, rows: 1, mines: 1))
        XCTAssertEqual(s.mines, [1])
        XCTAssertEqual(s.safe, [2], "the global count clears the rest")
        XCTAssertEqual(s.mineChance[1], 1)
        XCTAssertEqual(s.mineChance[2], 0)
    }

    func testSubsetRule() {
        // 3x2, top row dug, each showing 1: tile 0 sees {3,4}, tile 1 sees {3,4,5}, so 5 is safe; then tile 2
        // ({4,5}) pins the mine on 4, and 3 is safe.
        var tiles = [Tile](repeating: .hidden, count: 6)
        for i in 0..<3 { tiles[i] = .safe(count: 1, sparkle: false) }
        let s = MinefieldSolver(view(tiles, columns: 3, rows: 2, mines: 1))
        XCTAssertEqual(s.safe, [3, 5])
        XCTAssertEqual(s.mines, [4])
    }

    func testSparklesNarrowTheTreasure() {
        // 5x5: centre (12) sparkles; 0 does not. Candidates are 12's hidden neighbours minus 0's.
        var tiles = [Tile](repeating: .hidden, count: 25)
        tiles[12] = .safe(count: 0, sparkle: true)
        tiles[0] = .safe(count: 0, sparkle: false)
        let s = MinefieldSolver(view(tiles, columns: 5, rows: 5, mines: 2))
        XCTAssertEqual(s.treasureCandidates, Set([7, 8, 11, 13, 16, 17, 18]), "6 touches 0, so it can't be")
        XCTAssertEqual(s.treasureChance.values.reduce(0, +), 1, accuracy: 1e-9)
        XCTAssertGreaterThan(s.split(by: 2), 0)
    }

    func testALoneTreasureCandidateIsSafe() {
        // 3x1: [sparkle 1][?][?]. 0 touches only 1, so the treasure is 1 and the mine must be 2... but the number
        // says 1 mine around 0, which would be tile 1: contradiction avoided by a count of 0.
        var tiles = [Tile](repeating: .hidden, count: 3)
        tiles[0] = .safe(count: 0, sparkle: true)
        let s = MinefieldSolver(view(tiles, columns: 3, rows: 1, mines: 1))
        XCTAssertEqual(s.treasureCandidates, [1])
        XCTAssertTrue(s.safe.contains(1))
        XCTAssertEqual(s.mines, [2])
    }

    func testDugMinesCountTowardNumbers() {
        // 3x1: [mine][2][?]: tile 1 says 2, one is the dug mine, so 2 is a mine.
        let tiles: [Tile] = [.mine(exposed: false), .safe(count: 2, sparkle: false), .hidden]
        let s = MinefieldSolver(view(tiles, columns: 3, rows: 1, mines: 2))
        XCTAssertEqual(s.minesLeft, 1)
        XCTAssertEqual(s.mines, [2])
    }

    func testChancesAreProbabilities() throws {
        var sim = GameSimulator<Minefield>(playerCount: 4, seed: 3)
        try sim.send(.fillRandomly, as: sim.planter)
        try sim.send(.lockIn, as: sim.planter)
        for _ in 0..<5 {
            guard let p = sim.current, let t = sim.safeHiddenTile() else { break }
            try sim.send(.dig(t), as: p)
        }
        let s = MinefieldSolver(sim.view)
        for (_, p) in s.mineChance { XCTAssertTrue((0...1).contains(p)) }
        // Never wrong about certainties.
        for t in s.safe { XCTAssertFalse(sim.state.mines.contains(t)) }
        for t in s.mines { XCTAssertTrue(sim.state.mines.contains(t)) }
        XCTAssertTrue(s.treasureCandidates.contains(sim.state.treasure!))
    }

    /// Over many random fields and digs, every certainty the solver claims is true.
    func testCertaintiesAreAlwaysRight() throws {
        for seed in 1...40 as ClosedRange<UInt64> {
            var sim = GameSimulator<Minefield>(playerCount: 2 + Int(seed % 5), seed: seed)
            try sim.send(.fillRandomly, as: sim.planter)
            try sim.send(.lockIn, as: sim.planter)
            var rng = GameRNG(seed: seed)
            while sim.view.phase == .sweeping, let p = sim.current {
                let s = MinefieldSolver(sim.view)
                for t in s.safe { XCTAssertFalse(sim.state.mines.contains(t), "seed \(seed)") }
                for t in s.mines { XCTAssertTrue(sim.state.mines.contains(t), "seed \(seed)") }
                XCTAssertTrue(s.treasureCandidates.contains(sim.state.treasure!), "seed \(seed)")
                let hidden = sim.view.tiles.indices.filter { sim.view.tiles[$0].isHidden }
                try sim.send(.dig(rng.element(of: hidden)!), as: p)
            }
        }
    }
}
