import XCTest
import GameCore
@testable import MazeChase

final class GhostTests: XCTestCase {
    /// The player one square from the bottom-left power pellet; all ghosts far away along the top corridor,
    /// between squares, heading left.
    private func powerSetup() -> MC.State {
        var s = playingState(seed: 4)
        s.placePac(Cell(2, 15), moving: .left)
        for (i, kind) in MC.GhostKind.allCases.enumerated() {
            s.setGhost(kind) { g in
                g.mode = .roaming
                g.x = 16.7 - Double(i)
                g.y = 1
                g.dir = .left
            }
        }
        return s
    }

    /// Moves a ghost onto the player.
    private func touch(_ s: inout MC.State, _ kind: MC.GhostKind) {
        let x = s.pac.x, y = s.pac.y
        s.setGhost(kind) { g in
            g.x = x
            g.y = y
        }
    }

    func testPowerPelletFrightensGhostsAndTheyReverse() throws {
        var s = powerSetup()
        let ok = try tickUntil(&s, until: { $0.frightTime > 0 }, limit: 0.5)
        XCTAssertTrue(ok)
        XCTAssertFalse(s.powers[2])
        XCTAssertEqual(s.score, 10 + 50, "the dot on (2, 15) then the power pellet on (1, 15)")
        XCTAssertEqual(s.frightTime, 7, accuracy: 0.05)
        XCTAssertTrue(s.ghosts.allSatisfy(\.frightened))
        // Every roaming ghost turned around.
        for g in s.ghosts { XCTAssertEqual(g.dir, .right, "\(g.kind)") }
        XCTAssertEqual(MC.publicView(s).ghosts.map(\.look), [.frightened, .frightened, .frightened, .frightened])
        XCTAssertEqual(MC.publicView(s).powers, [0, 1, 3])

        // Fright wears off after 7 s.
        try tickFor(&s, seconds: 7.1, step: 1.0 / 60)
        XCTAssertEqual(s.frightTime, 0)
        XCTAssertFalse(s.ghosts.contains(where: \.frightened))
    }

    func testEatingGhostsScoresEscalatingPoints() throws {
        var s = powerSetup()
        try tickUntil(&s, until: { $0.frightTime > 0 }, limit: 0.5)
        let base = s.score
        var expected = base
        for (n, kind) in MC.GhostKind.allCases.enumerated() {
            touch(&s, kind)
            let effects = try MC.reduce(&s, .tick(elapsed: 1.0 / 60))
            let points = [200, 400, 800, 1600][n]
            expected += points
            XCTAssertEqual(s.score, expected, "ghost #\(n + 1)")
            XCTAssertEqual(s.ghost(kind)?.mode, .eaten)
            XCTAssertEqual(s.ghost(kind)?.frightened, false)
            XCTAssertEqual(s.popup?.points, points)
            XCTAssertTrue(effects.haptics.contains(.success))
            XCTAssertEqual(s.phase, .playing, "eating a frightened ghost is safe")
        }
        XCTAssertEqual(s.score - base, 3000)
        XCTAssertEqual(MC.publicView(s).ghosts.map(\.look), [.eyes, .eyes, .eyes, .eyes])
        // A second power pellet starts the count again at 200.
        s.placePac(Cell(16, 15), moving: .right)
        try tickUntil(&s, until: { !$0.powers[3] }, limit: 1)
        XCTAssertEqual(s.ghostsEaten, 0)
        XCTAssertEqual(MC.Tuning.ghostPoints(eatenSoFar: 0), 200)
        XCTAssertEqual(MC.Tuning.ghostPoints(eatenSoFar: 9), 1600)
    }

    func testEatenGhostReturnsToTheHouseAndRespawns() throws {
        var s = powerSetup()
        try tickUntil(&s, until: { $0.frightTime > 0 }, limit: 0.5)
        s.ghosts = s.ghosts.filter { $0.kind == .pink }
        touch(&s, .pink)
        _ = try MC.reduce(&s, .tick(elapsed: 1.0 / 60))
        XCTAssertEqual(s.ghost(.pink)?.mode, .eaten)
        var modes: [MC.GhostMode] = [.eaten]
        let back = try tickUntil(&s, until: { state in
            let mode = state.ghost(.pink)!.mode
            if modes.last != mode { modes.append(mode) }
            return mode == .roaming
        }, limit: 6)
        XCTAssertTrue(back, "modes seen: \(modes)")
        XCTAssertEqual(modes, [.eaten, .entering, .leaving, .roaming])
        let g = try XCTUnwrap(s.ghost(.pink))
        XCTAssertFalse(g.frightened, "a respawned ghost is dangerous again")
        XCTAssertGreaterThan(s.frightTime, 0, "…even while the others are still frightened")
        XCTAssertEqual(g.x, 9)
        XCTAssertEqual(g.y, 7, accuracy: 0.3)
    }

    func testEyesDoNotHurtThePlayer() throws {
        var s = playingState(ghosts: true)
        s.placePac(Cell(1, 3), moving: nil)
        s.ghosts = s.ghosts.filter { $0.kind == .red }
        s.setGhost(.red) { g in
            g.mode = .eaten
            g.x = 1
            g.y = 3
        }
        _ = try MC.reduce(&s, .tick(elapsed: 1.0 / 60))
        XCTAssertEqual(s.phase, .playing)
        XCTAssertEqual(s.lives, 3)
    }

    func testGhostsLeaveTheHouseInOrder() throws {
        var s = playingState()
        XCTAssertEqual(s.ghosts.map(\.mode), [.roaming, .home, .home, .home])
        for kind in [MC.GhostKind.pink, .blue, .orange] {
            let i = try XCTUnwrap(s.ghosts.firstIndex { $0.kind == kind })
            let delay = MC.Tuning.releaseDelay(kind, level: 1)
            s.roundTime = delay - 0.01
            MC.moveGhost(&s, i, dt: 1.0 / 60)
            XCTAssertEqual(s.ghosts[i].mode, .home, "\(kind) waits")
            s.roundTime = delay
            MC.moveGhost(&s, i, dt: 1.0 / 60)
            XCTAssertEqual(s.ghosts[i].mode, .leaving, "\(kind) leaves")
            var steps = 0
            while s.ghosts[i].mode == .leaving && steps < 120 {
                MC.moveGhost(&s, i, dt: 1.0 / 60)
                steps += 1
                XCTAssertTrue(s.ghosts[i].x == 9 || s.ghosts[i].y >= 8.7, "walks out through the door")
            }
            XCTAssertEqual(s.ghosts[i].mode, .roaming)
            XCTAssertEqual(s.ghosts[i].x, 9)
            XCTAssertEqual(s.ghosts[i].y, 7)
        }
        XCTAssertLessThan(MC.Tuning.releaseDelay(.orange, level: 3), MC.Tuning.releaseDelay(.orange, level: 1))
    }

    func testTargets() {
        var s = playingState()
        s.placePac(Cell(9, 15), moving: .left)
        s.modeIndex = 1   // chase
        XCTAssertFalse(MC.isScatter(s))
        XCTAssertEqual(MC.target(for: .red, ghostAt: Cell(1, 1), in: s), Cell(9, 15))
        XCTAssertEqual(MC.target(for: .pink, ghostAt: Cell(1, 1), in: s), Cell(5, 15), "4 squares ahead")
        XCTAssertEqual(MC.target(for: .blue, ghostAt: Cell(1, 1), in: s), Cell(9, 15))
        XCTAssertEqual(MC.target(for: .orange, ghostAt: Cell(17, 1), in: s), Cell(9, 15), "far: chases")
        XCTAssertEqual(MC.target(for: .orange, ghostAt: Cell(9, 13), in: s), Cell(0, 22), "close: retreats")
        s.modeIndex = 0   // scatter
        XCTAssertTrue(MC.isScatter(s))
        XCTAssertEqual(MC.target(for: .red, ghostAt: Cell(1, 1), in: s), Cell(16, -3))
        XCTAssertEqual(MC.target(for: .pink, ghostAt: Cell(1, 1), in: s), Cell(2, -3))
        s.modeIndex = 99  // chase forever after the schedule
        XCTAssertFalse(MC.isScatter(s))
    }

    func testRedPicksTheSquareNearestItsTargetAndNeverReverses() {
        var s = playingState()
        s.modeIndex = 1
        s.placePac(Cell(17, 19), moving: nil)   // bottom right
        var rng = GameRNG(seed: 1)
        let red = s.ghost(.red)!
        // At (9, 3) moving right: up is a wall, left is behind it; down (9, 4) is a wall → right.
        XCTAssertEqual(MC.chooseDirection(for: red, at: Cell(9, 3), current: .right, state: s, rng: &rng), .right)
        // At (4, 3) coming from the left: options right and down; the target is below-right.
        XCTAssertEqual(MC.chooseDirection(for: red, at: Cell(4, 3), current: .right, state: s, rng: &rng), .down)
        // Never reverses even when behind is closer.
        s.placePac(Cell(1, 3), moving: nil)
        let choice = MC.chooseDirection(for: red, at: Cell(4, 3), current: .right, state: s, rng: &rng)
        XCTAssertNotEqual(choice, .left)
    }

    func testBlueIsRandomBiased() {
        var s = playingState()
        s.modeIndex = 1
        s.placePac(Cell(17, 19), moving: nil)
        let blue = s.ghost(.blue)!
        var rng = GameRNG(seed: 11)
        var counts: [MC.Direction: Int] = [:]
        for _ in 0..<1000 {
            let d = MC.chooseDirection(for: blue, at: Cell(4, 3), current: .right, state: s, rng: &rng)!
            counts[d, default: 0] += 1
        }
        XCTAssertNil(counts[.left], "no reversing")
        XCTAssertGreaterThan(counts[.down] ?? 0, 750, "mostly chases")
        XCTAssertGreaterThan(counts[.right] ?? 0, 50, "but sometimes wanders")
    }

    func testFrightenedGhostsWanderRandomly() {
        var s = playingState()
        s.placePac(Cell(17, 19), moving: nil)
        var red = s.ghost(.red)!
        red.frightened = true
        var rng = GameRNG(seed: 2)
        var seen = Set<MC.Direction>()
        for _ in 0..<200 {
            seen.insert(MC.chooseDirection(for: red, at: Cell(4, 3), current: .right, state: s, rng: &rng)!)
        }
        XCTAssertEqual(seen, [.up, .down, .right], "anything but back")
    }

    func testScatterChaseSwitchReversesRoamingGhosts() throws {
        var s = playingState()
        s.ghosts = s.ghosts.filter { $0.kind == .red }
        s.setGhost(.red) { g in
            g.x = 5.5
            g.y = 1
            g.dir = .right
        }
        s.modeTime = 7 - 1.0 / 120
        _ = try MC.reduce(&s, .tick(elapsed: 1.0 / 60))
        XCTAssertEqual(s.modeIndex, 1)
        XCTAssertEqual(s.ghost(.red)?.dir, .left)
        XCTAssertLessThan(s.ghost(.red)!.x, 5.5)
        // The schedule clock stands still while ghosts are frightened.
        s.frightTime = 3
        let t = s.modeTime
        try tickFor(&s, seconds: 1)
        XCTAssertEqual(s.modeTime, t)
    }

    func testGhostsGetFasterAndFrightGetsShorterEachLevel() {
        for level in 1...4 {
            XCTAssertLessThan(MC.Tuning.ghostSpeed(level: level), MC.Tuning.ghostSpeed(level: level + 1))
            XCTAssertGreaterThan(MC.Tuning.frightDuration(level: level), MC.Tuning.frightDuration(level: level + 1))
        }
        for level in 1...20 {
            XCTAssertLessThan(MC.Tuning.ghostSpeed(level: level), MC.Tuning.pacSpeed(level: level),
                              "ghosts stay slightly slower than the player")
            XCTAssertLessThan(MC.Tuning.frightenedSpeed(level: level), MC.Tuning.ghostSpeed(level: level))
            XCTAssertGreaterThanOrEqual(MC.Tuning.frightDuration(level: level), 2)
        }
        XCTAssertEqual(MC.Tuning.frightDuration(level: 1), 7)
        XCTAssertEqual(MC.Tuning.pacSpeed(level: 1), 7)
    }

    func testGhostsSlowDownInTheTunnel() throws {
        var s = playingState()
        s.placePac(Cell(1, 19), moving: nil)
        s.modeIndex = 1
        s.ghosts = s.ghosts.filter { $0.kind == .red }
        s.setGhost(.red) { g in
            g.x = 2
            g.y = 9
            g.dir = .left
        }
        _ = try MC.reduce(&s, .tick(elapsed: hostTick))
        let moved = abs(s.ghost(.red)!.x - 2)
        XCTAssertEqual(moved, MC.Tuning.tunnelSpeed(level: 1) * hostTick, accuracy: 0.01)
    }
}
