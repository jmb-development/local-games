import Foundation

public extension LessonCatalog {
    /// The ids Memory Match reports (`MemoryMatchView`).
    enum MemoryMatchStep {
        public static let flipTwo = "flip-two"
        public static let remember = "remember"
        public static let pair = "pair"
        public static let win = "win"
    }

    /// Memory Match against an easy computer: flipping two cards, what a miss does, making a pair (and going
    /// again), and how the game is won.
    static let memoryMatch: [LessonStep] = [
        LessonStep(MemoryMatchStep.flipTwo, "Flip two",
                   "On your turn, tap a card to turn it over, then tap a second card.",
                   symbol: "rectangle.on.rectangle"),
        LessonStep(MemoryMatchStep.remember, "Remember",
                   "Cards that don't match turn back over and the turn passes. Watch every card, the computer's too.",
                   symbol: "eye.fill", advance: .next),
        LessonStep(MemoryMatchStep.pair, "Make a pair",
                   "Turn over two matching pictures. The pair is yours and you go again.",
                   symbol: "square.on.square.fill"),
        LessonStep(MemoryMatchStep.win, "Win",
                   "When all the pairs are found, whoever has the most wins.",
                   symbol: "trophy.fill", advance: .next),
    ]
}
