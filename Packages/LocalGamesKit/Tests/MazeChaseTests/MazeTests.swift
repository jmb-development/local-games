import XCTest
import GameCore
@testable import MazeChase

final class MazeTests: XCTestCase {
    func testClassicMazeCounts() {
        let m = MC.Maze.classic
        XCTAssertEqual(m.width, 19)
        XCTAssertEqual(m.height, 21)
        XCTAssertEqual(m.tiles.count, 19 * 21)
        XCTAssertEqual(m.tiles.filter { $0 == .wall }.count, 198)
        XCTAssertEqual(m.tiles.filter { $0 == .void }.count, 12)
        XCTAssertEqual(m.tiles.filter { $0 == .path }.count, 185)
        XCTAssertEqual(m.pellets.count, 146)
        XCTAssertEqual(m.powerPellets, [Cell(1, 2), Cell(17, 2), Cell(1, 15), Cell(17, 15)])
        XCTAssertEqual(m.playerStart, Cell(9, 15))
        XCTAssertEqual(m.pelletIndex(at: Cell(8, 15)), 98)
        XCTAssertNil(m.pelletIndex(at: m.playerStart))
        XCTAssertEqual(m.powerIndex(at: Cell(1, 15)), 2)
        XCTAssertNil(m.powerIndex(at: Cell(8, 15)))
    }

    func testGhostHouse() {
        let m = MC.Maze.classic
        XCTAssertEqual(m.door, Cell(9, 8))
        XCTAssertEqual(m.kind(at: m.door), .door)
        XCTAssertEqual(m.ghostExit, Cell(9, 7))
        XCTAssertEqual(m.penCenter, Cell(9, 9))
        XCTAssertEqual(m.penCells, [Cell(8, 9), Cell(9, 9), Cell(10, 9)])
        // The player can't enter the house or the door.
        XCTAssertFalse(m.isCorridor(m.door))
        for c in m.penCells { XCTAssertFalse(m.isCorridor(c)) }
        XCTAssertTrue(m.isCorridor(m.ghostExit))
    }

    func testTunnelWrapsHorizontally() {
        let m = MC.Maze.classic
        XCTAssertEqual(m.tunnelRows, [9])
        XCTAssertEqual(m.neighbor(of: Cell(0, 9), .left), Cell(18, 9))
        XCTAssertEqual(m.neighbor(of: Cell(18, 9), .right), Cell(0, 9))
        XCTAssertNil(m.neighbor(of: Cell(0, 1), .left))
        XCTAssertNil(m.neighbor(of: Cell(5, 0), .up))
        let expected: Set<Cell> = [Cell(0, 9), Cell(1, 9), Cell(2, 9), Cell(3, 9),
                                   Cell(15, 9), Cell(16, 9), Cell(17, 9), Cell(18, 9)]
        XCTAssertEqual(m.tunnelCells, expected)
        XCTAssertEqual(m.cell(x: -0.4, y: 9), Cell(0, 9))
        XCTAssertEqual(m.cell(x: 18.4, y: 9), Cell(18, 9))
        XCTAssertEqual(m.wrapX(-0.6), 18.4, accuracy: 1e-9)
        XCTAssertEqual(m.wrapX(18.5), -0.5, accuracy: 1e-9)
        XCTAssertEqual(m.wrappedDX(from: 18.4, to: -0.37), 0.23, accuracy: 1e-9)
    }

    func testEveryDotIsReachableAndEveryCorridorLeadsHome() {
        let m = MC.Maze.classic
        var seen: Set<Cell> = [m.playerStart]
        var queue = [m.playerStart]
        while let cell = queue.popLast() {
            for d in MC.Direction.allCases {
                guard let n = m.neighbor(of: cell, d), m.isCorridor(n), !seen.contains(n) else { continue }
                seen.insert(n)
                queue.append(n)
            }
        }
        for p in m.pellets + m.powerPellets { XCTAssertTrue(seen.contains(p), "unreachable dot at \(p)") }
        XCTAssertEqual(seen.count, 185)
        for r in 0..<m.height {
            for c in 0..<m.width where m.isCorridor(Cell(c, r)) {
                XCTAssertLessThan(m.homeDistance(from: Cell(c, r)), 60, "no way home from \(Cell(c, r))")
            }
        }
        XCTAssertEqual(m.homeDistance(from: m.ghostExit), 0)
        XCTAssertEqual(m.homeDistance(from: m.door), Int.max)
    }

    func testMazeIsMirrorSymmetric() {
        for row in MC.Maze.classicRows { XCTAssertEqual(row, String(row.reversed())) }
    }

    func testParseErrors() {
        XCTAssertThrowsError(try MC.Maze(rows: [])) { XCTAssertEqual($0 as? MC.MazeError, .empty) }
        XCTAssertThrowsError(try MC.Maze(rows: ["###", "##"])) {
            XCTAssertEqual($0 as? MC.MazeError, .raggedRows(row: 1))
        }
        XCTAssertThrowsError(try MC.Maze(rows: ["#x#"])) {
            XCTAssertEqual($0 as? MC.MazeError, .unknownCharacter("x", row: 0, col: 1))
        }
        XCTAssertThrowsError(try MC.Maze(rows: ["#.#"])) { XCTAssertEqual($0 as? MC.MazeError, .missingPlayerStart) }
        XCTAssertThrowsError(try MC.Maze(rows: ["#P#"])) {
            guard case .badGhostHouse = $0 as? MC.MazeError else { return XCTFail("\($0)") }
        }
        // A minimal valid maze parses.
        let tiny = try? MC.Maze(rows: ["#####", "#_P_#", "##-##", "#===#", "#####"])
        XCTAssertEqual(tiny?.ghostExit, Cell(2, 1))
        XCTAssertEqual(tiny?.tunnelRows, [])
    }

    func testPelletBitsRoundTrip() {
        var rng = GameRNG(seed: 5)
        for count in [0, 1, 4, 5, 146] {
            let bits = (0..<count).map { _ in rng.next() % 2 == 0 }
            let hex = MC.PelletBits.hex(bits)
            XCTAssertEqual(hex.count, (count + 3) / 4)
            XCTAssertEqual(MC.PelletBits.bits(fromHex: hex, count: count), bits)
            XCTAssertEqual(MC.PelletBits.count(inHex: hex), bits.filter { $0 }.count)
        }
        XCTAssertEqual(MC.PelletBits.hex([true, false, false, true, true]), "98")
        XCTAssertEqual(MC.PelletBits.hex(Array(repeating: true, count: 146)).count, 37)
        // Garbage reads as eaten rather than crashing.
        XCTAssertEqual(MC.PelletBits.bits(fromHex: "z", count: 4), [false, false, false, false])
    }

    func testDirections() {
        for d in MC.Direction.allCases {
            XCTAssertEqual(d.opposite.opposite, d)
            XCTAssertEqual(d.dx + d.opposite.dx, 0)
            XCTAssertEqual(d.dy + d.opposite.dy, 0)
        }
        XCTAssertEqual(MC.Direction.allCases, [.up, .left, .down, .right])
        XCTAssertEqual(MC.Direction.down.dy, 1)   // y-down like SwiftUI
        XCTAssertEqual(MC.Direction.down.angle, Double.pi / 2, accuracy: 1e-12)
    }
}
