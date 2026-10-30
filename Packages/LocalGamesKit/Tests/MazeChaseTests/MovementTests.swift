import XCTest
import GameCore
@testable import MazeChase

final class MovementTests: XCTestCase {
    func testPlayerStartsMovingLeftAndStopsAtAWall() throws {
        var s = playingState(ghosts: false)
        XCTAssertEqual(s.pac.dir, .left)
        try tickFor(&s, seconds: 0.3)
        XCTAssertEqual(s.pac.y, 15)
        XCTAssertEqual(s.pac.x, 9 - 7 * 0.3, accuracy: 0.02)
        try tickFor(&s, seconds: 1.5)
        // Row 15 has a wall at column 3, so the player waits on (4, 15).
        XCTAssertEqual(s.pac.x, 4)
        XCTAssertEqual(s.pac.y, 15)
        XCTAssertNil(s.pac.dir)
        XCTAssertEqual(s.pac.facing, .left)
        let before = s.pac
        try tickFor(&s, seconds: 1)
        XCTAssertEqual(s.pac.x, before.x)
        XCTAssertEqual(s.pac.mouth, before.mouth, "the mouth stops chomping while stopped")
    }

    func testQueuedTurnWaitsForTheNextOpening() throws {
        var s = playingState(ghosts: false)
        // Down is a wall under (9…7, 15); the first opening going left is column 6.
        _ = try MC.reduce(&s, .action(.turn(.down), from: s.player))
        XCTAssertEqual(s.pac.queued, .down)
        XCTAssertEqual(s.pac.dir, .left)
        try tickFor(&s, seconds: 0.3)
        XCTAssertEqual(s.pac.y, 15, "still in the corridor")
        XCTAssertEqual(s.pac.queued, .down)
        try tickFor(&s, seconds: 0.3)
        XCTAssertEqual(s.pac.x, 6, "turned exactly on the square centre")
        XCTAssertGreaterThan(s.pac.y, 15)
        XCTAssertEqual(s.pac.dir, .down)
        XCTAssertEqual(s.pac.facing, .down)
        XCTAssertNil(s.pac.queued)
    }

    func testQueuedTurnAppliesAtTheVeryNextIntersection() throws {
        var s = playingState(ghosts: false)
        _ = try MC.reduce(&s, .action(.turn(.up), from: s.player))
        try tickFor(&s, seconds: 0.4)
        // (8, 14) is the first open square above the corridor.
        XCTAssertEqual(s.pac.x, 8)
        XCTAssertLessThan(s.pac.y, 15)
        XCTAssertEqual(s.pac.dir, .up)
    }

    func testTurnQueuedDuringReadyHappensOnceThePlayStarts() throws {
        var s = MC.initialState(players: .sample(1), seed: 3)
        s.ghosts.removeAll()
        XCTAssertEqual(s.phase, .ready)
        _ = try MC.reduce(&s, .action(.turn(.up), from: s.player))
        try tickFor(&s, seconds: 1)
        XCTAssertEqual(s.pac.x, 9, "nothing moves during READY")
        XCTAssertEqual(s.pac.queued, .up)
        try tickUntil(&s, until: { $0.pac.dir == .up }, limit: 3)
        XCTAssertEqual(s.phase, .playing)
        XCTAssertEqual(s.pac.x, 8)
    }

    func testReversingIsImmediate() throws {
        var s = playingState(ghosts: false)
        try tickFor(&s, seconds: 0.1)
        let x = s.pac.x
        XCTAssertLessThan(x, 9)
        XCTAssertNotEqual(x, x.rounded(), "mid-square")
        _ = try MC.reduce(&s, .action(.turn(.right), from: s.player))
        XCTAssertEqual(s.pac.dir, .right)
        XCTAssertEqual(s.pac.facing, .right)
        try tickFor(&s, seconds: 0.1)
        XCTAssertGreaterThan(s.pac.x, x)
    }

    func testTurningIntoAWallIsBlocked() throws {
        var s = playingState(ghosts: false)
        s.placePac(Cell(1, 3), moving: nil)
        s.pac.facing = .up
        // (0, 3) on the left is the outer wall.
        _ = try MC.reduce(&s, .action(.turn(.left), from: s.player))
        try tickFor(&s, seconds: 0.5)
        XCTAssertEqual(s.pac.x, 1)
        XCTAssertEqual(s.pac.y, 3)
        XCTAssertNil(s.pac.dir)
        XCTAssertEqual(s.pac.queued, .left, "the turn waits until it becomes possible")
        _ = try MC.reduce(&s, .action(.turn(.right), from: s.player))
        try tickFor(&s, seconds: 0.2)
        XCTAssertGreaterThan(s.pac.x, 1)
        XCTAssertEqual(s.pac.y, 3)
    }

    func testEveryPositionStaysOnTheCorridorLines() throws {
        var s = playingState(seed: 9)
        let turns: [MC.Direction] = [.up, .left, .down, .right, .down, .left]
        for i in 0..<900 {
            if i % 25 == 0 { _ = try? MC.reduce(&s, .action(.turn(turns[(i / 25) % turns.count]), from: s.player)) }
            _ = try MC.reduce(&s, .tick(elapsed: hostTick))
            let m = MC.Maze.classic
            // At least one coordinate is on a square centre, and the square under the player is a corridor.
            let onLine = s.pac.x == s.pac.x.rounded() || s.pac.y == s.pac.y.rounded()
            XCTAssertTrue(onLine, "off the corridor lines at \(s.pac.x), \(s.pac.y)")
            XCTAssertTrue(m.isCorridor(m.cell(x: s.pac.x, y: s.pac.y)))
            for g in s.ghosts where g.mode == .roaming || g.mode == .eaten {
                XCTAssertTrue(g.x == g.x.rounded() || g.y == g.y.rounded(), "\(g.kind) off the lines")
                XCTAssertTrue(m.isCorridor(m.cell(x: g.x, y: g.y)), "\(g.kind) in a wall at \(g.x), \(g.y)")
            }
        }
    }

    func testTunnelWrapsLeftToRight() throws {
        var s = playingState(ghosts: false)
        s.placePac(Cell(2, 9), moving: .left)
        try tickFor(&s, seconds: 0.5)
        // 3.5 squares left from column 2 comes out at 17.5 on the other side.
        XCTAssertEqual(s.pac.x, 17.5, accuracy: 0.02)
        XCTAssertEqual(s.pac.y, 9)
        XCTAssertEqual(s.pac.dir, .left)
        XCTAssertEqual(s.playerCell.row, 9)
    }

    func testTunnelWrapsRightToLeft() throws {
        var s = playingState(ghosts: false)
        s.placePac(Cell(17, 9), moving: .right)
        try tickFor(&s, seconds: 0.3)
        XCTAssertEqual(s.pac.x, 0.1, accuracy: 0.02)
        XCTAssertEqual(MC.publicView(s).pac.x, 0.1, accuracy: 0.011)
    }

    func testEatingPelletsScoresTen() throws {
        var s = playingState(ghosts: false)
        let index = try XCTUnwrap(MC.Maze.classic.pelletIndex(at: Cell(8, 15)))
        XCTAssertTrue(s.pellets[index])
        try tickFor(&s, seconds: 0.2)   // x ≈ 7.6: on square 8
        XCTAssertFalse(s.pellets[index])
        XCTAssertEqual(s.score, 10)
        let view = MC.publicView(s)
        XCTAssertEqual(MC.dotsLeft(view), 149)
        XCTAssertFalse(MC.PelletBits.bits(fromHex: view.pellets, count: 146)[index])
        try tickFor(&s, seconds: 2)
        // Squares 8…4 on row 15 have dots: 5 × 10.
        XCTAssertEqual(s.score, 50)
        XCTAssertEqual(s.pellets.filter { !$0 }.count, 5)
    }
}
