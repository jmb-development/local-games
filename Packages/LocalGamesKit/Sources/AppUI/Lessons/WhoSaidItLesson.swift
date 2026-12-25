import Foundation

public extension LessonCatalog {
    /// Who Said It?'s step ids. The walk-through (`WhoSaidItLessonDemo` in the WhoSaidIt module) reports each one
    /// when the player has done it.
    enum WhoSaidItStep {
        public static let pack = "who-pack"
        public static let write = "who-write"
        public static let guess = "who-guess"
        public static let next = "who-next"
        public static let points = "who-points"
        public static let winning = "who-winning"
    }

    /// A pretend round on this phone alone (Who Said It? has no computer players), with Mia and Theo.
    static let whoSaidIt: [LessonStep] = [
        LessonStep(WhoSaidItStep.pack, "Pick a pack",
                   "First everyone votes on the kind of questions. Tap a pack.",
                   symbol: "square.stack.fill"),
        LessonStep(WhoSaidItStep.write, "Answer",
                   "Everyone answers the same prompt in secret. Write a short answer and tap Send.",
                   symbol: "pencil.line"),
        LessonStep(WhoSaidItStep.guess, "Guess",
                   "The answers come up with no names. Tap who you think wrote each one.",
                   symbol: "hand.tap.fill"),
        LessonStep(WhoSaidItStep.next, "Talk about it",
                   "Now you see who wrote each answer. Ask for the story behind it, then tap Next.",
                   symbol: "bubble.left.and.bubble.right.fill"),
        LessonStep(WhoSaidItStep.points, "Points",
                   "A right guess scores 2. The writer scores 1 for each person they fooled.",
                   symbol: "star.fill", advance: .next),
        LessonStep(WhoSaidItStep.winning, "Winning",
                   "Each round has a new prompt. Most points after the last round wins.",
                   symbol: "trophy.fill", advance: .next),
    ]
}
