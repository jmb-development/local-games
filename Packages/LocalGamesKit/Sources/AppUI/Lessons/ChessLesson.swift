import Foundation

public extension LessonCatalog {
    /// The ids Chess reports (`ChessView`).
    enum ChessStep {
        public static let move = "move"
        public static let turns = "turns"
        public static let pieces = "pieces"
        public static let capture = "capture"
        public static let check = "check"
        public static let win = "win"
    }

    /// Chess against an easy computer: moving (tap a piece, tap a dot, or drag), taking turns, capturing, check and
    /// how a game ends. Each piece's moves are left to the How to play sheet (the question mark).
    static let chess: [LessonStep] = [
        LessonStep(ChessStep.move, "Move",
                   "Tap one of your pieces to see dots where it can go. Tap a dot to move it there.",
                   symbol: "hand.tap.fill"),
        LessonStep(ChessStep.turns, "Take turns",
                   "You and the computer move one piece each in turn. Its last move stays marked on the board.",
                   symbol: "arrow.left.arrow.right", advance: .next),
        LessonStep(ChessStep.pieces, "Pieces",
                   "Each kind of piece moves its own way. The question mark at the top lists them all.",
                   symbol: "questionmark.circle.fill", advance: .next),
        LessonStep(ChessStep.capture, "Capture",
                   "Move onto one of their pieces to take it. Corner marks show a piece you can take.",
                   symbol: "scope"),
        LessonStep(ChessStep.check, "Check",
                   "A king under attack is in check, and its square glows red. Get yours out of check on your move.",
                   symbol: "exclamationmark.shield.fill", advance: .next),
        LessonStep(ChessStep.win, "Checkmate",
                   "Trap their king so it can't escape and you win. Resign gives up, and Offer draw asks to share it.",
                   symbol: "crown.fill", advance: .next),
    ]
}
