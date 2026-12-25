import Foundation

public extension LessonCatalog {
    /// Splat Pack: run, jump, drop through a ledge and flick while the computer stands still, then it joins in to
    /// be rolled past; then falls, the kettle and how a round is won. A lesson starts straight on round 1 with no
    /// starter perk, and the round holds still until the computer joins (`PerkDuel.State.lessonHeld`): no kettle,
    /// no time limit, nobody knocked out.
    static let splatPack: [LessonStep] = [
        LessonStep(SplatPackStep.run, "Run", "Slide your left thumb left or right to run.",
                   symbol: "hand.draw.fill"),
        LessonStep(SplatPackStep.jump, "Jump",
                   "Press Jump, and press it again in the air to jump twice. Hold it to jump higher.",
                   symbol: "arrow.up"),
        LessonStep(SplatPackStep.drop, "Drop down",
                   "Standing on a ledge, push your left thumb down to drop through it.",
                   symbol: "arrow.down.to.line"),
        LessonStep(SplatPackStep.flick, "Flick",
                   "Drag your right thumb to aim, then let go to flick a pea. Slide back to the middle to cancel.",
                   symbol: "scope"),
        LessonStep(SplatPackStep.roll, "Roll",
                   "The computer is flicking now. Press Roll to slip through its peas.",
                   symbol: "wind", computersJoin: true),
        LessonStep(SplatPackStep.kettle, "Falling",
                   "A fall off the counter costs health. Once the kettle boils, a fall knocks you out.",
                   symbol: "flame.fill", advance: .next),
        LessonStep(SplatPackStep.win, "Win",
                   "The last one standing wins the round. Lose a round and you pick a perk to keep.",
                   symbol: "trophy.fill", advance: .next),
    ]

    /// Splat Pack's step ids, reported by `PerkDuelView`.
    enum SplatPackStep {
        public static let run = "run"
        public static let jump = "jump"
        public static let drop = "drop"
        public static let flick = "flick"
        public static let roll = "roll"
        public static let kettle = "kettle"
        public static let win = "win"
    }
}
