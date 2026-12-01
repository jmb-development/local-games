import Foundation

public extension LessonCatalog {
    /// The step ids Table Kickabout reports (`hints?.complete(...)` in `FootballMatchView`).
    enum KickaboutStep {
        public static let goal = "kick-goal"
        public static let run = "kick-run"
        public static let sprint = "kick-sprint"
        public static let pass = "kick-pass"
        public static let lob = "kick-lob"
        public static let shoot = "kick-shoot"
        public static let switchPlayer = "kick-switch"
        public static let tackle = "kick-tackle"
    }

    /// Table Kickabout, learned in a 1 v 1 against the computer. Until the Tackle step the match is calm
    /// (`Football.State.lessonComputers`): every other figurine stands still, the clock stands and the learner's
    /// team kicks off, so the learner has the tomato for Pass, Lob and Shoot. A pass or lob hands control to the
    /// teammate who gets it, so the learner keeps the ball; after the shot it is loose (or the other team kicks off),
    /// which is when Switch shows. The computers join in for Tackle.
    static let football: [LessonStep] = [
        LessonStep(KickaboutStep.goal, "The goal",
                   "Knock the tomato into the goal at the far end. First to 5 goals wins.",
                   symbol: "soccerball", advance: .next),
        LessonStep(KickaboutStep.run, "Run", "Drag anywhere on the left half to run.",
                   symbol: "hand.draw.fill"),
        LessonStep(KickaboutStep.sprint, "Sprint",
                   "Push the stick right out to its edge to sprint. The ring round it shows your puff.",
                   symbol: "hare.fill"),
        LessonStep(KickaboutStep.pass, "Pass",
                   "With the tomato at your feet, tap Pass. You take over the teammate who gets it.",
                   symbol: "arrow.turn.up.right"),
        LessonStep(KickaboutStep.lob, "Lob", "Tap Lob to lift the tomato over anyone in the way.",
                   symbol: "arrow.up.forward"),
        LessonStep(KickaboutStep.shoot, "Shoot",
                   "Hold Shoot and drag to aim at the goal, then let go. Hold longer for a harder shot.",
                   symbol: "scope"),
        LessonStep(KickaboutStep.switchPlayer, "Switch",
                   "Without the tomato, tap Switch to take over your teammate.",
                   symbol: "arrow.left.arrow.right"),
        LessonStep(KickaboutStep.tackle, "Tackle",
                   "Now the other team plays. Get close to whoever has the tomato and tap Tackle or Slide.",
                   symbol: "shoeprints.fill", computersJoin: true),
    ]
}
