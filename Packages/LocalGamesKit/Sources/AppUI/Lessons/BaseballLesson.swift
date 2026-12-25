import Foundation

public extension LessonCatalog {
    /// The step ids Spoon Ball reports (`hints?.complete(...)` in `SpoonBallView`).
    enum SpoonBallStep {
        public static let play = "spoon-play"
        public static let aim = "spoon-aim"
        public static let swing = "spoon-swing"
        public static let power = "spoon-power"
        public static let bunt = "spoon-bunt"
        public static let run = "spoon-run"
        public static let steal = "spoon-steal"
        public static let pickPitch = "spoon-pick-pitch"
        public static let aimPitch = "spoon-aim-pitch"
        public static let throwPitch = "spoon-throw-pitch"
        public static let field = "spoon-field"
        public static let throwBase = "spoon-throw-base"
    }

    /// Spoon Ball, learned in a 1 v 1 against the computer: bat, run and steal, then pitch, field and throw. The
    /// match view tells the host which situation each step needs (`SpoonBallLesson.Drill` in the Baseball module:
    /// batting, a ball put in play to run on, a runner on first to steal, pitching, grounders with a runner on
    /// first) and the host keeps the match in it, with no pitch clock and no end, until the lesson is over. The
    /// computer pitcher waits through the first step and starts pitching at the second.
    static let baseball: [LessonStep] = [
        LessonStep(SpoonBallStep.play, "Spoon Ball",
                   "Score more runs than the computer in 3 innings. You bat first, and three outs switch sides.",
                   symbol: "baseball.fill", advance: .next),
        LessonStep(SpoonBallStep.aim, "Aim",
                   "Push the stick on the left to move the spoon. Put it where the tomato will cross the box.",
                   symbol: "dpad.fill", computersJoin: true),
        LessonStep(SpoonBallStep.swing, "Swing",
                   "Tap Swing as the ring closes on the tomato. The middle of the tomato has to meet the spoon.",
                   symbol: "hand.tap.fill"),
        LessonStep(SpoonBallStep.power, "Power",
                   "Tap Power for a big hit. Its spoon is smaller and the timing tighter, so it misses more.",
                   symbol: "bolt.fill"),
        LessonStep(SpoonBallStep.bunt, "Bunt",
                   "Turn on Toggle bunt to hold the spoon flat. The tomato drops softly in front of the plate.",
                   symbol: "arrow.down.to.line"),
        LessonStep(SpoonBallStep.run, "Run",
                   "Swing at this one. Then tap the Go button on the right to send your runner on a base.",
                   symbol: "figure.run"),
        LessonStep(SpoonBallStep.steal, "Steal",
                   "With a runner on, tap Steal before the pitch. They run as the pitcher lets go.",
                   symbol: "hare.fill"),
        LessonStep(SpoonBallStep.pickPitch, "Pitch",
                   "Now you pitch. Tap Sizzler, Swirl or Simmer on the left to pick a pitch.",
                   symbol: "flame.fill"),
        LessonStep(SpoonBallStep.aimPitch, "Aim it",
                   "Push the stick on the left to move the target in the box.",
                   symbol: "scope"),
        LessonStep(SpoonBallStep.throwPitch, "Throw",
                   "Hold Throw on the right and let go when the dot is on the gold.",
                   symbol: "hand.raised.fill"),
        LessonStep(SpoonBallStep.field, "Field",
                   "Push the stick on the left to run your fielder to the path of the ball. They pick it up.",
                   symbol: "figure.baseball"),
        LessonStep(SpoonBallStep.throwBase, "Throw out",
                   "Tap a base on the pad on the right to throw there. The star marks the best throw.",
                   symbol: "arrow.up.forward"),
    ]
}
