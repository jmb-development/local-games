import Foundation
import GameCore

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

    /// Status line for `me`: whose move, check, or how the game ended. A computer opponent (`isComputer`) on
    /// the move "is thinking" rather than "to move".
    public static func status(_ view: Chess.PublicView, me: PlayerID, name: (PlayerID) -> String,
                              isComputer: (PlayerID) -> Bool = { _ in false }) -> String {
        let mine = view.color(of: me)
        if let outcome = view.outcome { return outcomeText(outcome, view: view, mine: mine, name: name) }
        guard let current = view.currentPlayer else { return "" }
        if current == me { return view.inCheck ? "Check! Your move" : "Your move" }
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
            return iWon ? "Checkmate! You win" : "Checkmate. \(winnerName) wins"
        case .resignation:
            return iWon ? "\(loserName) resigned. You win!" : iLost ? "You resigned" : "\(loserName) resigned"
        case .forfeit:
            return iWon ? "\(loserName) left. You win!" : iLost ? "You left the game" : "\(loserName) left the game"
        default:
            return outcome.title
        }
    }
}
