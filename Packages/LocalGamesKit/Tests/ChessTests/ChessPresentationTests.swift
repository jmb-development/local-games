import XCTest
import AppUI
import GameCore
@testable import Chess

final class ChessPresentationTests: XCTestCase {
    private let names: (PlayerID) -> String = { $0 == PlayerID("p1") ? "Ava" : "Ben" }

    private func view(fen: String = Position.startFEN, seats: [String] = ["p1", "p2"], current: String? = "p1",
                      inCheck: Bool = false, outcome: Chess.Outcome? = nil) -> Chess.PublicView {
        Chess.PublicView(fen: fen, seats: seats.map(PlayerID.init), currentPlayer: current.map(PlayerID.init),
                         sanMoves: [], lastMove: nil, inCheck: inCheck, outcome: outcome, drawOfferBy: nil,
                         canOfferDraw: [:])
    }

    func testCapturedAndMaterial() throws {
        // White has lost a knight and two pawns; Black has lost a queen.
        let p = try Position(fen: "rnb1kbnr/pppppppp/8/8/8/8/PPPPPP2/R1BQKBNR w KQkq - 0 1")
        XCTAssertEqual(ChessPresentation.captured(.white, in: p), [.knight, .pawn, .pawn])
        XCTAssertEqual(ChessPresentation.captured(.black, in: p), [.queen])
        XCTAssertEqual(ChessPresentation.materialBalance(p), 9 - 5)
        XCTAssertEqual(ChessPresentation.advantage(of: .white, in: p), 4)
        XCTAssertNil(ChessPresentation.advantage(of: .black, in: p))
        XCTAssertEqual(ChessPresentation.captured(.white, in: Position()), [])
    }

    func testPromotedPieceCancelsMissingPawn() throws {
        // White promoted a pawn to a second queen: no White piece counts as captured.
        let p = try Position(fen: "4k3/8/8/8/8/8/PPPPPPP1/RNBQKBNQ w - - 0 1")
        XCTAssertEqual(ChessPresentation.captured(.white, in: p), [.rook])
    }

    func testMovePairs() {
        let pairs = ChessPresentation.movePairs(["e4", "e5", "Nf3"])
        XCTAssertEqual(pairs.count, 2)
        XCTAssertEqual(pairs[0].number, 1)
        XCTAssertEqual(pairs[0].black, "e5")
        XCTAssertEqual(pairs[1].white, "Nf3")
        XCTAssertNil(pairs[1].black)
        XCTAssertEqual(pairs[1].whiteIndex, 2)
        XCTAssertTrue(ChessPresentation.movePairs([]).isEmpty)
    }

    func testSquareLabels() {
        let p = Position()
        XCTAssertEqual(ChessPresentation.squareLabel(Square("g1")!, in: p), "g1, white knight")
        XCTAssertEqual(ChessPresentation.squareLabel(Square("e8")!, in: p), "e8, black king")
        XCTAssertEqual(ChessPresentation.squareLabel(Square("e4")!, in: p), "e4, empty")
    }

    func testDisplayedAppliesPendingMove() {
        let v = view()
        let shown = ChessPresentation.displayed(v, pending: Move(uci: "e2e4"))
        XCTAssertEqual(shown.piece(at: Square("e4")!), Piece(.white, .pawn))
        XCTAssertEqual(ChessPresentation.displayed(v, pending: nil).fen, Position.startFEN)
        // An unreadable FEN falls back to the start position instead of crashing.
        XCTAssertEqual(ChessPresentation.position(view(fen: "nonsense")).fen, Position.startFEN)
    }

    func testTheLosingKingIsMarkedOnlyWhenSomeoneLost() throws {
        let p = Position()
        XCTAssertNil(ChessPresentation.lostKing(view(), in: p))
        XCTAssertNil(ChessPresentation.lostKing(view(outcome: .stalemate), in: p))
        XCTAssertEqual(ChessPresentation.lostKing(view(outcome: .resignation(winner: .white)), in: p)?.name, "e8")
        XCTAssertEqual(ChessPresentation.lostKing(view(outcome: .checkmate(winner: .black)), in: p)?.name, "e1")
    }

    func testTheLostKingIsMarkedEvenWhenTheOtherOneIsInCheck() throws {
        // White gives check with the queen, then resigns: the cross is White's, not the checked king's.
        let p = try Position(fen: "4k3/8/8/8/8/8/4Q3/4K3 b - - 0 1")
        let check = Square("e8"), lost = ChessPresentation.lostKing(view(outcome: .resignation(winner: .black)), in: p)
        XCTAssertEqual(ChessPresentation.checkedKing(in: p), check)
        XCTAssertEqual(ChessPresentation.markedKing(lost: lost, in: p), Square("e1"))
        XCTAssertEqual(ChessPresentation.markedKing(lost: nil, in: p), check, "nobody has lost: the king in check")
        XCTAssertNil(ChessPresentation.markedKing(lost: nil, in: Position()))
    }

    func testADroppedPieceStaysOnlyWhereItMayMove() throws {
        let p = Position()
        let e2 = Square("e2")!
        XCTAssertTrue(ChessPresentation.dropStays(from: e2, to: Square("e4"), in: p))
        XCTAssertFalse(ChessPresentation.dropStays(from: e2, to: Square("e5"), in: p))
        XCTAssertFalse(ChessPresentation.dropStays(from: e2, to: e2, in: p), "put back down where it was")
        XCTAssertFalse(ChessPresentation.dropStays(from: e2, to: nil, in: p), "let go off the board")
        // A pawn on the last rank waits on its own square until a piece is chosen.
        let promoting = try Position(fen: "4k3/P7/8/8/8/8/8/4K3 w - - 0 1")
        XCTAssertFalse(ChessPresentation.dropStays(from: Square("a7")!, to: Square("a8"), in: promoting))
    }

    func testPromotionMovesAreGroupedBySquare() throws {
        let p = try Position(fen: "8/P6k/8/8/8/8/8/4K3 w - - 0 1")
        XCTAssertEqual(ChessPresentation.moves(from: Square("a7")!, to: Square("a8")!, in: p).count, 4)
        XCTAssertEqual(ChessPresentation.moves(from: Square("e1")!, to: Square("e2")!, in: p).count, 1)
        XCTAssertTrue(ChessPresentation.moves(from: Square("e1")!, to: Square("e3")!, in: p).isEmpty)
    }

    func testStatusLines() {
        let me = PlayerID("p1"), them = PlayerID("p2")
        XCTAssertEqual(ChessPresentation.status(view(), me: me, name: names), "Your move")
        XCTAssertEqual(ChessPresentation.status(view(inCheck: true), me: me, name: names), "Check. Your move")
        XCTAssertEqual(ChessPresentation.status(view(current: "p2"), me: me, name: names), "Ben to move")
        XCTAssertEqual(ChessPresentation.status(view(current: "p2", inCheck: true), me: me, name: names), "Ben is in check")
        let computer: (PlayerID) -> Bool = { $0 == them }
        XCTAssertEqual(ChessPresentation.status(view(current: "p2"), me: me, name: names, isComputer: computer),
                       "Ben is thinking")
        XCTAssertEqual(ChessPresentation.status(view(), me: me, name: names, isComputer: computer), "Your move")

        let mate = view(current: nil, outcome: .checkmate(winner: .white))
        XCTAssertEqual(ChessPresentation.status(mate, me: me, name: names), "Checkmate. You win")
        XCTAssertEqual(ChessPresentation.status(mate, me: them, name: names), "Checkmate. Ava wins")
        let resigned = view(current: nil, outcome: .resignation(winner: .black))
        XCTAssertEqual(ChessPresentation.status(resigned, me: me, name: names), "You resigned")
        XCTAssertEqual(ChessPresentation.status(resigned, me: them, name: names), "Ava resigned. You win")
        let left = view(current: nil, outcome: .forfeit(winner: .white))
        XCTAssertEqual(ChessPresentation.status(left, me: me, name: names), "Ben left. You win")
        XCTAssertEqual(ChessPresentation.status(left, me: PlayerID("x"), name: names), "Ben left the game")
        let draw = view(current: nil, outcome: .stalemate)
        XCTAssertEqual(ChessPresentation.status(draw, me: me, name: names), "Stalemate")
    }

    func testMoveHintOnlyEarlyAndOnMyMove() {
        XCTAssertEqual(ChessPresentation.moveHint(movesPlayed: 0, canMove: true, hasSelection: false),
                       "Tap a piece to see where it can go")
        XCTAssertEqual(ChessPresentation.moveHint(movesPlayed: 3, canMove: true, hasSelection: true),
                       "Tap a dot to move there")
        XCTAssertNil(ChessPresentation.moveHint(movesPlayed: 4, canMove: true, hasSelection: false))
        XCTAssertNil(ChessPresentation.moveHint(movesPlayed: 1, canMove: false, hasSelection: false))
    }
    // MARK: Move motion

    private func motion(_ fen: String, _ uci: String) throws -> ChessPresentation.MoveMotion? {
        let old = try Position(fen: fen)
        var new = old
        let move = try XCTUnwrap(Move(uci: uci))
        XCTAssertTrue(new.play(move))
        return ChessPresentation.motion(from: old, to: new, move: move)
    }

    func testMotionForAQuietMove() throws {
        let m = try XCTUnwrap(motion(Position.startFEN, "g1f3"))
        XCTAssertEqual(m.slides, [.init(from: Square("g1")!, to: Square("f3")!)])
        XCTAssertNil(m.captured)
        XCTAssertNil(m.capturedAt)
    }

    func testMotionForACapture() throws {
        // 1. e4 d5: exd5 takes the pawn on d5.
        let m = try XCTUnwrap(motion("rnbqkbnr/ppp1pppp/8/3p4/4P3/8/PPPP1PPP/RNBQKBNR w KQkq d6 0 2", "e4d5"))
        XCTAssertEqual(m.slides.count, 1)
        XCTAssertEqual(m.captured, Piece(.black, .pawn))
        XCTAssertEqual(m.capturedAt, Square("d5"))
    }

    func testMotionForEnPassantTakesTheBypassingPawn() throws {
        let m = try XCTUnwrap(motion("rnbqkbnr/ppp1p1pp/8/3pPp2/8/8/PPPP1PPP/RNBQKBNR w KQkq f6 0 3", "e5f6"))
        XCTAssertEqual(m.captured, Piece(.black, .pawn))
        XCTAssertEqual(m.capturedAt, Square("f5"))
    }

    func testMotionForCastlingMovesTheRookToo() throws {
        let m = try XCTUnwrap(motion("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1", "e1g1"))
        XCTAssertEqual(m.slides, [.init(from: Square("e1")!, to: Square("g1")!),
                                  .init(from: Square("h1")!, to: Square("f1")!)])
        let q = try XCTUnwrap(motion("r3k2r/8/8/8/8/8/8/R3K2R b KQkq - 0 1", "e8c8"))
        XCTAssertEqual(q.slides.last, .init(from: Square("a8")!, to: Square("d8")!))
        XCTAssertNil(q.captured)
    }

    func testMotionForAPromotionCapture() throws {
        let m = try XCTUnwrap(motion("1r5k/P7/8/8/8/8/8/4K3 w - - 0 1", "a7b8q"))
        XCTAssertEqual(m.slides, [.init(from: Square("a7")!, to: Square("b8")!)])
        XCTAssertEqual(m.captured, Piece(.black, .rook))
    }

    func testNoMotionWhenThePositionDidNotComeFromTheMove() throws {
        // A rejected move rolling back: the board goes from "after e4" back to the start, with no last move or
        // with an older one. Neither may animate.
        var afterE4 = Position()
        XCTAssertTrue(afterE4.play(Move(uci: "e2e4")!))
        XCTAssertNil(ChessPresentation.motion(from: afterE4, to: Position(), move: Move(uci: "e2e4")))
        XCTAssertNil(ChessPresentation.motion(from: afterE4, to: Position(), move: nil))
        XCTAssertNil(ChessPresentation.motion(from: Position(), to: Position(), move: Move(uci: "e2e4")))
    }

    func testColumnWidthOnPhonesAndIPads() {
        // Phones (upright): the whole width.
        for (w, h) in [(375.0, 667.0), (440.0, 956.0), (320.0, 700.0)] {
            XCTAssertEqual(ChessPresentation.columnWidth(width: w, height: h), w)
        }
        // A 13-inch iPad held sideways (square column): held to about the board.
        XCTAssertEqual(ChessPresentation.columnWidth(width: 1032, height: 1032), 1032 * 0.72, accuracy: 0.001)
        // Upright iPads: the board fills the width, so the column does too.
        XCTAssertEqual(ChessPresentation.columnWidth(width: 1032, height: 1376), 990.72, accuracy: 0.001)
        XCTAssertEqual(ChessPresentation.columnWidth(width: 834, height: 1194), 834)
        XCTAssertEqual(ChessPresentation.columnWidth(width: 744, height: 1133), 744)
        // A small square Stage Manager window: never under the readable width (here the whole width).
        XCTAssertEqual(ChessPresentation.columnWidth(width: 620, height: 620), 620)
        XCTAssertEqual(ChessPresentation.columnWidth(width: 800, height: 700), 640)
    }
}

/// Learn's Chess lesson: the steps that wait are the ones the game reports, and a capture is told from a move.
final class ChessLessonTests: XCTestCase {
    func testEveryStepThatWaitsIsOneTheGameReports() {
        let waiting = Set(LessonCatalog.chess.filter { $0.advance == .whenDone }.map(\.id))
        XCTAssertEqual(waiting, [LessonCatalog.ChessStep.move, LessonCatalog.ChessStep.capture])
    }

    func testCapturesIncludingEnPassant() throws {
        // White pawn e5 next to a black pawn that has just moved d7-d5; a black knight on f6.
        let p = try Position(fen: "rnbqkb1r/ppp1pppp/5n2/3pP3/8/8/PPPP1PPP/RNBQKBNR w KQkq d6 0 3")
        let take = try XCTUnwrap(Move(uci: "e5f6"))
        let enPassant = try XCTUnwrap(Move(uci: "e5d6"))
        let quiet = try XCTUnwrap(Move(uci: "g1f3"))
        XCTAssertTrue(p.legalMoves().contains(take) && p.legalMoves().contains(enPassant))
        XCTAssertTrue(ChessPresentation.isCapture(take, in: p))
        XCTAssertTrue(ChessPresentation.isCapture(enPassant, in: p))
        XCTAssertFalse(ChessPresentation.isCapture(quiet, in: p))
    }
}
