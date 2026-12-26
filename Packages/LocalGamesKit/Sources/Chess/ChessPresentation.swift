import Foundation
import GameCore
import AppUI

/// Display logic for the chess screen, kept free of SwiftUI so it is unit-tested on Linux.
public enum ChessPresentation {
    /// The position in a public view (the start position if the FEN were ever unreadable).
    public static func position(_ view: Chess.PublicView) -> Position {
        (try? Position(fen: view.fen)) ?? Position()
    }

    /// The position to draw: the view's, with `pending` (my move on its way to the host) already played.
    public static func displayed(_ view: Chess.PublicView, pending: Move?) -> Position {
        var p = position(view)
        if let pending { p.play(pending) }
        return p
    }

    /// The widest the upright (portrait) chess column gets in a space of `width` × `height` points.
    ///
    /// The board is square and sized by the shorter side, but the status line, player bars (captured pieces), move
    /// list and buttons span the column. On an iPad's square-ish frame (e.g. 1032 × 1032, or 1032 × 1376) the full
    /// width would stretch them well past the board, so on a big space the column is held to about the board's
    /// size: 72% of the height (the rest goes to the rows above and below the board), never under the readable
    /// width. Below iPad sizes, and wherever that cap is wider than the space, the column is the whole width, so
    /// phones are unchanged.
    public static func columnWidth(width: Double, height: Double) -> Double {
        guard ScreenLayout.isBig(width: width, height: height) else { return width }
        return min(width, max(ScreenLayout.readableWidth, height * 0.72))
    }

    /// Pieces of `color` no longer on the board (taken by the other side), most valuable first.
    /// A promoted piece cancels out a missing pawn, as on most chess sites.
    public static func captured(_ color: PieceColor, in position: Position) -> [PieceKind] {
        let start: [PieceKind: Int] = [.queen: 1, .rook: 2, .bishop: 2, .knight: 2, .pawn: 8]
        var onBoard: [PieceKind: Int] = [:]
        for sq in Square.all {
            if let p = position.piece(at: sq), p.color == color { onBoard[p.kind, default: 0] += 1 }
        }
        // Extra pieces beyond the starting set came from promotions: count them as pawns still on the board.
        var promoted = 0
        for (kind, n) in start where kind != .pawn { promoted += max(0, (onBoard[kind] ?? 0) - n) }
        var out: [PieceKind] = []
        for kind in [PieceKind.queen, .rook, .bishop, .knight, .pawn] {
            var have = onBoard[kind] ?? 0
            if kind == .pawn { have += promoted }
            out += Array(repeating: kind, count: max(0, start[kind]! - have))
        }
        return out
    }

    /// Material on the board in points (pawn 1, minor 3, rook 5, queen 9), White minus Black.
    public static func materialBalance(_ position: Position) -> Int {
        Square.all.reduce(0) { sum, sq in
            guard let p = position.piece(at: sq) else { return sum }
            return sum + (p.color == .white ? p.kind.points : -p.kind.points)
        }
    }

    /// Material lead of `color` in points, or nil when it is not ahead.
    public static func advantage(of color: PieceColor, in position: Position) -> Int? {
        let lead = materialBalance(position) * (color == .white ? 1 : -1)
        return lead > 0 ? lead : nil
    }

    /// One row of the move list: "12. Nf3 Nc6".
    public struct MovePair: Hashable, Identifiable, Sendable {
        public var number: Int
        public var white: String
        public var black: String?
        /// Indices into the SAN list.
        public var whiteIndex: Int
        public var id: Int { number }
    }

    /// Groups SAN moves into numbered pairs.
    public static func movePairs(_ san: [String]) -> [MovePair] {
        stride(from: 0, to: san.count, by: 2).map { i in
            MovePair(number: i / 2 + 1, white: san[i], black: i + 1 < san.count ? san[i + 1] : nil, whiteIndex: i)
        }
    }

    /// VoiceOver label for a square: "e4, white knight" or "e4, empty".
    public static func squareLabel(_ square: Square, in position: Position) -> String {
        "\(square.name), \(position.piece(at: square)?.name ?? "empty")"
    }

    /// The legal moves from `from` to `to` in `position` (several only for a promotion).
    public static func moves(from: Square, to: Square, in position: Position) -> [Move] {
        position.legalMoves(from: from).filter { $0.to == to }
    }

    /// `move` takes a piece in `position` (en passant included: a pawn changing file onto an empty square).
    public static func isCapture(_ move: Move, in position: Position) -> Bool {
        if position.piece(at: move.to) != nil { return true }
        return position.piece(at: move.from)?.kind == .pawn && move.from.file != move.to.file
    }

    /// Room kept above the status line in portrait during a Learn lesson, so the coach card (standing on top of
    /// the board) covers the status line and the opponent's card but not the navigation bar.
    public static let lessonCardRoom: Double = 48

    /// Status line for `me`: whose move, check, or how the game ended. A computer opponent (`isComputer`) on
    /// the move "is thinking" rather than "to move".
    public static func status(_ view: Chess.PublicView, me: PlayerID, name: (PlayerID) -> String,
                              isComputer: (PlayerID) -> Bool = { _ in false }) -> String {
        let mine = view.color(of: me)
        if let outcome = view.outcome { return outcomeText(outcome, view: view, mine: mine, name: name) }
        guard let current = view.currentPlayer else { return "" }
        if current == me { return view.inCheck ? "Check. Your move" : "Your move" }
        let who = name(current)
        if view.inCheck { return "\(who) is in check" }
        return isComputer(current) ? "\(who) is thinking" : "\(who) to move"
    }

    /// Moves played before the "how to move" hint goes away.
    public static let hintMoves = 4

    /// A how-to line for new players while it is my move early in the game: "Tap a piece to see where it can
    /// go", then "Tap a dot to move there" once a piece is picked up. `nil` otherwise.
    public static func moveHint(movesPlayed: Int, canMove: Bool, hasSelection: Bool) -> String? {
        guard canMove, movesPlayed < hintMoves else { return nil }
        return hasSelection ? "Tap a dot to move there" : "Tap a piece to see where it can go"
    }

    /// How the game ended, from `mine`'s point of view (nil for an onlooker).
    public static func outcomeText(_ outcome: Chess.Outcome, view: Chess.PublicView, mine: PieceColor?,
                                   name: (PlayerID) -> String) -> String {
        guard let winner = outcome.winner else { return outcome.title }
        let winnerName = view.player(for: winner).map(name) ?? winner.name
        let loserName = view.player(for: winner.opponent).map(name) ?? winner.opponent.name
        let iWon = mine == winner
        let iLost = mine == winner.opponent
        switch outcome {
        case .checkmate:
            return iWon ? "Checkmate. You win" : "Checkmate. \(winnerName) wins"
        case .resignation:
            return iWon ? "\(loserName) resigned. You win" : iLost ? "You resigned" : "\(loserName) resigned"
        case .forfeit:
            return iWon ? "\(loserName) left. You win" : iLost ? "You left the game" : "\(loserName) left the game"
        default:
            return outcome.title
        }
    }

    /// The square of the king whose side lost, for the mark on the final position; nil while the game goes on, and
    /// for a draw.
    public static func lostKing(_ view: Chess.PublicView, in position: Position) -> Square? {
        view.outcome?.winner.flatMap { position.kingSquare(of: $0.opponent) }
    }

    /// The square of the king in check, if one is.
    public static func checkedKing(in position: Position) -> Square? {
        position.isInCheck ? position.kingSquare(of: position.sideToMove) : nil
    }

    /// The king that wears the mark: the one that lost, whoever is in check (you can resign while giving check), else
    /// the one in check.
    public static func markedKing(lost: Square?, in position: Position) -> Square? {
        lost ?? checkedKing(in: position)
    }

    /// A piece dragged from `from` and let go over `to` (nil: off the board) stays there: it is one legal move. False
    /// means the piece goes back to its square: not a legal move, or a promotion still waiting for a choice.
    public static func dropStays(from: Square, to: Square?, in position: Position) -> Bool {
        guard let to else { return false }
        return moves(from: from, to: to, in: position).count == 1
    }

    // MARK: Move motion

    /// One piece travelling across the board.
    public struct Slide: Hashable, Sendable {
        public var from: Square
        public var to: Square
    }

    /// What the board should animate when the position changes by one move: the pieces that travel (the mover,
    /// and the rook as well when castling) and the piece taken, if any, with the square it was taken on (not the
    /// mover's square for en passant).
    public struct MoveMotion: Hashable, Sendable {
        public var slides: [Slide]
        public var captured: Piece?
        public var capturedAt: Square?
    }

    /// The motion from `old` to `new` when `new` is exactly `old` with `move` played; nil otherwise (a rejected
    /// move rolling back, a rejoin, a new game), so the board never animates a move that did not just happen.
    public static func motion(from old: Position, to new: Position, move: Move?) -> MoveMotion? {
        guard let move, let mover = old.piece(at: move.from), mover.color == old.sideToMove else { return nil }
        var after = old
        guard after.play(move), after.fen == new.fen else { return nil }
        var slides = [Slide(from: move.from, to: move.to)]
        if mover.kind == .king && abs(move.to.file - move.from.file) == 2 {
            let kingside = move.to.file > move.from.file
            slides.append(Slide(from: Square(file: kingside ? 7 : 0, rank: move.from.rank),
                                to: Square(file: kingside ? 5 : 3, rank: move.from.rank)))
        }
        var capturedAt: Square?
        if let taken = old.piece(at: move.to), taken.color != mover.color {
            capturedAt = move.to
        } else if mover.kind == .pawn && move.from.file != move.to.file {
            capturedAt = Square(file: move.to.file, rank: move.from.rank)
        }
        return MoveMotion(slides: slides, captured: capturedAt.flatMap { old.piece(at: $0) }, capturedAt: capturedAt)
    }
}
