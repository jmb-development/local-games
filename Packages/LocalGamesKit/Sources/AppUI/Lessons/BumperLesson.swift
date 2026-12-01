import Foundation

public extension LessonCatalog {
    /// Bumper Pan: roll, Bonk, the edge, then the computer joins in to be bonked; pickups and how a round is won.
    /// The match holds still until the computer joins (`Bumper.State.lessonHeld`): no shrinking, no clock, nobody
    /// falls off.
    static let bumper: [LessonStep] = [
        LessonStep(BumperStep.roll, "Roll",
                   "Drag anywhere on the left half of the screen to roll. Drag further to go faster.",
                   symbol: "hand.draw.fill"),
        LessonStep(BumperStep.bonk, "Bonk", "Tap Bonk on the right for a quick burst forward.",
                   symbol: "burst.fill"),
        LessonStep(BumperStep.edge, "The edge",
                   "Slide over the edge of the pan and you are out. Near it, drag back toward the middle to grip.",
                   symbol: "circle.dashed", advance: .next),
        LessonStep(BumperStep.bonkSomeone, "Bonk someone",
                   "The computer is rolling now. Roll at it and tap Bonk just before you hit.",
                   symbol: "burst.fill", computersJoin: true),
        LessonStep(BumperStep.pickups, "Pickups",
                   "Roll over a pickup when one appears. Cast iron makes you heavy, jelly makes you bouncy.",
                   symbol: "sparkles", advance: .next),
        LessonStep(BumperStep.win, "Win",
                   "The pan shrinks as it heats up. The last toy on the pan wins the round.",
                   symbol: "trophy.fill", advance: .next),
    ]

    /// Bumper Pan's step ids, reported by `BumperView`.
    enum BumperStep {
        public static let roll = "roll"
        public static let bonk = "bonk"
        public static let edge = "edge"
        public static let bonkSomeone = "bonk-someone"
        public static let pickups = "pickups"
        public static let win = "win"
    }
}
