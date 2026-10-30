import XCTest
@testable import Chess

/// Move-generator verification against the standard perft positions from the chessprogramming wiki.
final class PerftTests: XCTestCase {
    static let kiwipete = "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1"
    static let position3 = "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1"
    static let position4 = "r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1"
    static let position4Mirrored = "r2q1rk1/pP1p2pp/Q4n2/bbp1p3/Np6/1B3NBn/pPPP1PPP/R3K2R b KQ - 0 1"
    static let position5 = "rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8"
    static let position6 = "r4rk1/1pp1qppp/p1np1n2/2b1p1B1/2B1P1b1/P1NP1N2/1PP1QPPP/R4RK1 w - - 0 10"

    private func assertPerft(_ fen: String, _ expected: [Int], file: StaticString = #filePath, line: UInt = #line) throws {
        let p = try Position(fen: fen)
        for (i, n) in expected.enumerated() {
            XCTAssertEqual(p.perft(i + 1), n, "\(fen) depth \(i + 1)", file: file, line: line)
        }
    }

    func testStartPosition() throws {
        try assertPerft(Position.startFEN, [20, 400, 8902, 197_281])
    }

    func testKiwipete() throws {
        try assertPerft(Self.kiwipete, [48, 2039, 97_862])
    }

    func testPosition3EndgameWithEnPassantPins() throws {
        try assertPerft(Self.position3, [14, 191, 2812, 43_238])
    }

    func testPosition4PromotionsAndCastling() throws {
        try assertPerft(Self.position4, [6, 264, 9467])
        try assertPerft(Self.position4Mirrored, [6, 264, 9467])
    }

    func testPosition5() throws {
        try assertPerft(Self.position5, [44, 1486, 62_379])
    }

    func testPosition6() throws {
        try assertPerft(Self.position6, [46, 2079])
    }

    /// Incremental hash, scores and counts after make must equal a fresh parse of the resulting FEN, and
    /// unmake must restore everything.
    func testIncrementalStateMatchesFreshParse() throws {
        for fen in [Position.startFEN, Self.kiwipete, Self.position3, Self.position4, Self.position5] {
            var p = try Position(fen: fen)
            let before = (p.fen, p.hashKey, p.mgScore, p.egScore, p.phase, p.counts)
            var moves: [Int] = []
            p.generateLegal(into: &moves)
            for m in moves {
                p.make(m)
                let fresh = try Position(fen: p.fen)
                XCTAssertEqual(p.hashKey, fresh.hashKey, "hash after \(PM.move(m)) in \(fen)")
                XCTAssertEqual(p.mgScore, fresh.mgScore)
                XCTAssertEqual(p.egScore, fresh.egScore)
                XCTAssertEqual(p.phase, fresh.phase)
                XCTAssertEqual(p.counts, fresh.counts)
                XCTAssertEqual(p.kingSq, fresh.kingSq)
                var replies: [Int] = []
                p.generateLegal(into: &replies)
                for r in replies.prefix(8) {
                    p.make(r)
                    XCTAssertEqual(p.hashKey, try Position(fen: p.fen).hashKey, "hash after \(PM.move(m)) \(PM.move(r))")
                    p.unmake(r)
                }
                p.unmake(m)
                XCTAssertEqual(p.fen, before.0)
                XCTAssertEqual(p.hashKey, before.1)
                XCTAssertEqual(p.counts, before.5)
            }
        }
    }
}
