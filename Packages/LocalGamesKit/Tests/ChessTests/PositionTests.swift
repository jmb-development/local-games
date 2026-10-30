import XCTest
@testable import Chess

final class PositionTests: XCTestCase {
    private func play(_ sans: [String], from fen: String = Position.startFEN) throws -> Position {
        var p = try Position(fen: fen)
        for san in sans {
            let m = try XCTUnwrap(p.move(fromSAN: san), "illegal \(san) in \(p.fen)")
            XCTAssertTrue(p.play(m))
        }
        return p
    }

    // MARK: FEN

    func testFENRoundTrips() throws {
        for fen in [Position.startFEN, PerftTests.kiwipete, PerftTests.position3, PerftTests.position4,
                    PerftTests.position5, PerftTests.position6,
                    "rnbqkbnr/ppp1p1pp/8/3pPp2/8/8/PPPP1PPP/RNBQKBNR w KQkq f6 0 3"] {
            XCTAssertEqual(try Position(fen: fen).fen, fen)
        }
    }

    func testFENDefaultsMissingClocks() throws {
        XCTAssertEqual(try Position(fen: "4k3/8/8/8/8/8/8/4K3 w - -").fen, "4k3/8/8/8/8/8/8/4K3 w - - 0 1")
    }

    func testRejectsBadFEN() {
        let bad = [
            "",
            "8/8/8/8/8/8/8/8 w - - 0 1",                                  // no kings
            "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP w KQkq - 0 1",            // seven ranks
            "rnbqkbnr/pppppppp/9/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",   // nine squares
            "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR x KQkq - 0 1",   // bad side
            "4k3/8/8/8/8/8/8/4R2K w - - 0 1",                             // side not to move in check
            "4k3/8/8/8/8/8/8/P3K3 w - - 0 1",                             // pawn on the first rank
            "4k3/8/8/8/8/8/8/4K3 w - e4 0 1",                             // en passant on the wrong rank
        ]
        for fen in bad { XCTAssertThrowsError(try Position(fen: fen), fen) }
    }

    func testEnPassantSquareOnlyWhenCapturable() throws {
        // 1. e4: no black pawn can capture on e3, so no en passant square.
        XCTAssertEqual(try play(["e4"]).fen, "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1")
        let p = try play(["e4", "a6", "e5", "d5"])
        XCTAssertEqual(p.enPassantSquare, Square("d6"))
        XCTAssertTrue(p.fen.contains(" d6 "))
    }

    // MARK: Special moves

    func testEnPassantCapture() throws {
        var p = try play(["e4", "a6", "e5", "d5"])
        let ep = try XCTUnwrap(p.move(fromSAN: "exd6"))
        XCTAssertEqual(ep, Move(from: Square("e5")!, to: Square("d6")!))
        XCTAssertEqual(p.san(for: ep), "exd6")
        p.play(ep)
        XCTAssertNil(p.piece(at: Square("d5")!))
        XCTAssertEqual(p.piece(at: Square("d6")!), Piece(.white, .pawn))
    }

    func testEnPassantOnlyOnTheNextMove() throws {
        let p = try play(["e4", "a6", "e5", "d5", "Nf3", "h6"])
        XCTAssertNil(p.move(fromSAN: "exd6"))
    }

    func testEnPassantThatExposesKingIsIllegal() throws {
        // White king on a5, black rook on h5: capturing en passant would clear the rank.
        let p = try Position(fen: "8/8/8/KPp4r/8/8/8/4k3 w - c6 0 1")
        XCTAssertFalse(p.legalMoves().contains(Move(from: Square("b5")!, to: Square("c6")!)))
    }

    func testCastlingBothSides() throws {
        let fen = "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R w KQkq - 0 1"
        var p = try Position(fen: fen)
        XCTAssertEqual(p.san(for: Move(uci: "e1g1")!), "O-O")
        XCTAssertEqual(p.san(for: Move(uci: "e1c1")!), "O-O-O")
        p.play(Move(uci: "e1g1")!)
        XCTAssertEqual(p.piece(at: Square("f1")!), Piece(.white, .rook))
        XCTAssertEqual(p.piece(at: Square("g1")!), Piece(.white, .king))
        XCTAssertTrue(p.fen.contains(" kq "))
        p.play(Move(uci: "e8c8")!)
        XCTAssertEqual(p.piece(at: Square("d8")!), Piece(.black, .rook))
        XCTAssertEqual(p.piece(at: Square("c8")!), Piece(.black, .king))
        XCTAssertTrue(p.fen.contains(" - "))
    }

    func testCastlingConditions() throws {
        // Through check: a black rook on f8 covers f1.
        var p = try Position(fen: "4kr2/8/8/8/8/8/8/R3K2R w KQ - 0 1")
        XCTAssertFalse(p.isLegal(Move(uci: "e1g1")!))
        XCTAssertTrue(p.isLegal(Move(uci: "e1c1")!))
        // Out of check.
        p = try Position(fen: "4k3/8/8/8/8/8/4r3/R3K2R w KQ - 0 1")
        XCTAssertFalse(p.isLegal(Move(uci: "e1g1")!))
        XCTAssertFalse(p.isLegal(Move(uci: "e1c1")!))
        // Into check.
        p = try Position(fen: "4k1r1/8/8/8/8/8/8/R3K2R w KQ - 0 1")
        XCTAssertFalse(p.isLegal(Move(uci: "e1g1")!))
        // b1 attacked does not stop queen-side castling, but a piece on b1 does.
        p = try Position(fen: "1r2k3/8/8/8/8/8/8/R3K2R w KQ - 0 1")
        XCTAssertTrue(p.isLegal(Move(uci: "e1c1")!))
        p = try Position(fen: "4k3/8/8/8/8/8/8/RN2K2R w KQ - 0 1")
        XCTAssertFalse(p.isLegal(Move(uci: "e1c1")!))
        // Moving the rook loses that side's right; capturing a rook removes the opponent's.
        var q = try Position(fen: "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")
        q.play(Move(uci: "h1h8")!)
        XCTAssertTrue(q.fen.contains(" Qq "))
        // Moving the king loses both.
        var k = try Position(fen: "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")
        k.play(Move(uci: "e1e2")!)
        XCTAssertTrue(k.fen.contains(" kq "))
    }

    func testPromotionNeedsAPieceAndOffersFour() throws {
        let p = try Position(fen: "8/P6k/8/8/8/8/8/4K3 w - - 0 1")
        let promos = p.legalMoves(from: Square("a7")!)
        XCTAssertEqual(Set(promos.compactMap(\.promotion)), [.queen, .rook, .bishop, .knight])
        XCTAssertFalse(p.isLegal(Move(uci: "a7a8")!))
        var q = p
        q.play(Move(uci: "a7a8n")!)
        XCTAssertEqual(q.piece(at: Square("a8")!), Piece(.white, .knight))
        XCTAssertEqual(p.san(for: Move(uci: "a7a8q")!), "a8=Q")
    }

    // MARK: Endings

    func testFoolsMate() throws {
        let p = try play(["f3", "e5", "g4", "Qh4#"])
        XCTAssertTrue(p.isCheckmate)
        XCTAssertFalse(p.isStalemate)
        XCTAssertTrue(p.legalMoves().isEmpty)
    }

    func testStalemate() throws {
        let p = try Position(fen: "7k/5Q2/6K1/8/8/8/8/8 b - - 0 1")
        XCTAssertTrue(p.isStalemate)
        XCTAssertFalse(p.isCheckmate)
    }

    func testInsufficientMaterial() throws {
        XCTAssertTrue(try Position(fen: "4k3/8/8/8/8/8/8/4K3 w - - 0 1").hasInsufficientMaterial)
        XCTAssertTrue(try Position(fen: "4k3/8/8/8/8/8/8/4KN2 w - - 0 1").hasInsufficientMaterial)
        XCTAssertTrue(try Position(fen: "4kb2/8/8/8/8/8/8/2B1K3 w - - 0 1").hasInsufficientMaterial) // same colour bishops
        XCTAssertFalse(try Position(fen: "4k1b1/8/8/8/8/8/8/2B1K3 w - - 0 1").hasInsufficientMaterial)
        XCTAssertFalse(try Position(fen: "4k3/8/8/8/8/8/8/3NKN2 w - - 0 1").hasInsufficientMaterial)
        XCTAssertFalse(try Position(fen: "4k3/8/8/8/8/8/P7/4K3 w - - 0 1").hasInsufficientMaterial)
        XCTAssertFalse(try Position(fen: "4k3/8/8/8/8/8/8/R3K3 w - - 0 1").hasInsufficientMaterial)
    }

    func testRepetitionCount() throws {
        var p = Position()
        let cycle = ["Nf3", "Nf6", "Ng1", "Ng8"]
        for san in cycle { p.play(p.move(fromSAN: san)!) }
        XCTAssertEqual(p.repetitionCount, 2)
        for san in cycle { p.play(p.move(fromSAN: san)!) }
        XCTAssertEqual(p.repetitionCount, 3)
        // Survives the wire.
        let decoded = try JSONDecoder().decode(Position.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(decoded.repetitionCount, 3)
        XCTAssertEqual(decoded, p)
    }

    func testFiftyMoveClock() throws {
        var p = try Position(fen: "4k3/8/8/8/8/8/8/R3K3 w - - 98 80")
        p.play(Move(uci: "a1a2")!)
        p.play(Move(uci: "e8d8")!)
        XCTAssertEqual(p.halfmoveClock, 100)
        XCTAssertEqual(p.fullmoveNumber, 81)
    }

    // MARK: SAN

    func testSANDisambiguation() throws {
        let p = try Position(fen: "4k3/8/8/8/8/8/1N2KN2/R6R w - - 0 1")
        XCTAssertEqual(p.san(for: Move(uci: "b2d3")!), "Nbd3")
        XCTAssertEqual(p.san(for: Move(uci: "a1d1")!), "Rad1")
        XCTAssertEqual(p.san(for: Move(uci: "h1d1")!), "Rhd1")
        XCTAssertEqual(p.san(for: Move(uci: "h1h7")!), "Rh7")
        let ranks = try Position(fen: "4k3/8/8/R7/8/8/8/R3K3 w - - 0 1")
        XCTAssertEqual(ranks.san(for: Move(uci: "a1a3")!), "R1a3")
        let both = try Position(fen: "7k/8/8/8/Q1Q5/8/Q7/4K3 w - - 0 1")
        XCTAssertEqual(both.san(for: Move(uci: "a4b3")!), "Qa4b3")
        XCTAssertEqual(p.san(for: Move(uci: "e2e3")!), "Ke3")
        XCTAssertNil(p.san(for: Move(uci: "e2e4")!))
    }

    func testSANCheckMarks() throws {
        let p = try Position(fen: "4k3/8/8/8/8/8/8/R3K3 w - - 0 1")
        XCTAssertEqual(p.san(for: Move(uci: "a1a8")!), "Ra8+")
        let mate = try Position(fen: "6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1")
        XCTAssertEqual(mate.san(for: Move(uci: "a1a8")!), "Ra8#")
        XCTAssertEqual(mate.move(fromSAN: "Ra8#"), Move(uci: "a1a8"))
        XCTAssertEqual(try Position(fen: "r3k2r/8/8/8/8/8/8/4K3 b kq - 0 1").move(fromSAN: "0-0-0"), Move(uci: "e8c8"))
    }

    // MARK: Types

    func testSquareAndMoveText() {
        XCTAssertEqual(Square("a1")?.index, 0)
        XCTAssertEqual(Square("h8")?.index, 63)
        XCTAssertNil(Square("i1"))
        XCTAssertNil(Square("a9"))
        XCTAssertEqual(Square("e4")?.name, "e4")
        XCTAssertTrue(Square("a1")!.isDark)
        XCTAssertFalse(Square("h1")!.isDark)
        XCTAssertEqual(Move(uci: "e7e8q")?.promotion, .queen)
        XCTAssertNil(Move(uci: "e7e8k"))
        XCTAssertNil(Move(uci: "e7"))
        XCTAssertEqual(Move(uci: "g1f3")?.uci, "g1f3")
    }

    func testMoveAndSquareCodable() throws {
        let m = Move(uci: "b7b8n")!
        let data = try JSONEncoder().encode([m])
        XCTAssertEqual(String(data: data, encoding: .utf8), "[\"b7b8n\"]")
        XCTAssertEqual(try JSONDecoder().decode([Move].self, from: data), [m])
        XCTAssertThrowsError(try JSONDecoder().decode([Move].self, from: Data("[\"zz\"]".utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode([Square].self, from: Data("[64]".utf8)))
    }
}
