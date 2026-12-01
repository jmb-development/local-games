import Foundation

public extension LessonCatalog {
    /// Sketch's step ids. The walk-through (`SketchLessonDemo` in the Sketch module) reports each one when the
    /// player has done it.
    enum SketchStep {
        public static let pickWord = "sketch-pick-word"
        public static let draw = "sketch-draw"
        public static let undo = "sketch-undo"
        public static let saidIt = "sketch-said-it"
        public static let next = "sketch-next"
        public static let guess = "sketch-guess"
        public static let points = "sketch-points"
        public static let winning = "sketch-winning"
    }

    /// A pretend round on this phone alone (Sketch has no computer players): you draw first while Mia and Theo
    /// guess, then Mia draws and you guess.
    static let sketch: [LessonStep] = [
        LessonStep(SketchStep.pickWord, "Pick a word",
                   "Your turn to draw. Tap one of the three words, which only you can see.",
                   symbol: "hand.tap.fill"),
        LessonStep(SketchStep.draw, "Draw it",
                   "Draw your word on the paper with one finger. No letters or numbers.",
                   symbol: "scribble"),
        LessonStep(SketchStep.undo, "Fix it",
                   "Pick a color and a brush under the paper. Tap the curved arrow to undo your last line.",
                   symbol: "arrow.uturn.backward"),
        LessonStep(SketchStep.saidIt, "Said it",
                   "On a call people shout out guesses. Mia just said your word, so tap Mia under Said it.",
                   symbol: "person.fill.checkmark"),
        LessonStep(SketchStep.next, "Round over",
                   "Everyone sees the word and who scored. Have a laugh, then tap Next.",
                   symbol: "arrow.right"),
        LessonStep(SketchStep.guess, "Guess",
                   "Now Mia draws and you guess. Type the word and send it, or on a call just say it.",
                   symbol: "keyboard"),
        LessonStep(SketchStep.points, "Points",
                   "Guess fast for more points, and harder words are worth more. The drawer scores when people get it.",
                   symbol: "star.fill", advance: .next),
        LessonStep(SketchStep.winning, "Winning",
                   "Everyone takes turns to draw. Most points after the last round wins.",
                   symbol: "trophy.fill", advance: .next),
    ]
}
