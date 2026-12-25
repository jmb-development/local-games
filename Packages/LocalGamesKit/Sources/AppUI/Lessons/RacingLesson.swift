import Foundation

public extension LessonCatalog {
    /// Racing: steer, brake, drift, an item and using it, then the computer races too. Brake and drift work
    /// differently in the two steering schemes (`RaceSteering`), so each scheme has its own pair of steps; the race
    /// screen passes over the pair this phone's scheme doesn't use. The race can't end before the computer joins in
    /// (`Racing.State.lessonHeld`), and a lesson goes straight to a single race.
    static let racing: [LessonStep] = [
        LessonStep(RacingStep.steer, "Steer",
                   "The kart drives itself. Hold left to turn left, and right to turn right.",
                   symbol: "arrow.left.and.right"),
        LessonStep(RacingStep.brakeHalves, "Brake",
                   "Put both thumbs down at the same time to brake. Keep holding to back up.",
                   symbol: "hand.raised.fill"),
        LessonStep(RacingStep.driftHalves, "Drift",
                   "In a bend, hold the side you turn to, then add your other thumb. Let go for a boost.",
                   symbol: "tornado"),
        LessonStep(RacingStep.brakeButton, "Brake", "Hold Brake to slow down. Keep holding to back up.",
                   symbol: "hand.raised.fill"),
        LessonStep(RacingStep.driftButton, "Drift",
                   "In a bend, hold Drift while you turn. Let go for a boost.", symbol: "tornado"),
        LessonStep(RacingStep.getItem, "Items", "Drive through a biscuit tin on the road to pick up an item.",
                   symbol: "gift.fill"),
        LessonStep(RacingStep.useItem, "Use it", "Tap the item button by your right thumb to use it.",
                   symbol: "hand.tap.fill"),
        LessonStep(RacingStep.race, "Race",
                   "The computer is racing now. Finish all the laps first to win.",
                   symbol: "flag.checkered", advance: .next, computersJoin: true),
    ]

    /// Racing's step ids, reported by `RacingView`.
    enum RacingStep {
        public static let steer = "steer"
        /// Brake with the halves ("Simple") steering: both thumbs at once.
        public static let brakeHalves = "brake-halves"
        /// Brake with the buttons steering: the Brake button.
        public static let brakeButton = "brake-button"
        /// Drift with the halves steering: add the other thumb while turning.
        public static let driftHalves = "drift-halves"
        /// Drift with the buttons steering: the Drift button.
        public static let driftButton = "drift-button"
        public static let getItem = "get-item"
        public static let useItem = "use-item"
        public static let race = "race"

        /// The steps for the halves steering only, and for the buttons steering only.
        public static let halvesOnly: Set<String> = [brakeHalves, driftHalves]
        public static let buttonsOnly: Set<String> = [brakeButton, driftButton]
    }
}
