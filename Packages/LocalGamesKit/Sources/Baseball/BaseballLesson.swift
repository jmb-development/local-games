import Foundation
import GameCore
import AppUI

/// **Learn** for Spoon Ball (the steps are AppUI's `LessonCatalog.baseball`): a match on this phone against one
/// computer, flagged as a lesson (`GameSetting.isLesson`, so `State.lesson`). Each step names a **drill**, the
/// situation it needs, and the host keeps the match in it, with Practice's set-up (`Baseball.applyPractice`):
/// batting against live pitches, a pitch that is put in play whatever the swing (to run), a runner on first (to
/// steal), pitching to the computer, and one grounder after another with a runner on first (to field, then throw).
///
/// How the drill reaches the host: the match view (on this phone, which hosts the lesson) says which step is up
/// (`SpoonBallLesson.drill`); the host reads it on every tick (`Baseball.reduce`) and acts only between pitches
/// (`stepLesson`). Nothing new goes on the wire, as with Practice. While a drill is on, the pitcher's clock never
/// runs out (the lesson waits for the player) and the game never ends; once the lesson is over (the drill is
/// nil) the match goes on as an ordinary one from where it is. In any other match `State.lesson` is nil and none
/// of this runs.
public enum SpoonBallLesson {
    /// The situation a lesson step needs.
    public enum Drill: String, Codable, Sendable, Hashable, CaseIterable {
        /// The person bats against live pitches.
        case bat
        /// The person bats, and the next pitch goes into the left-centre gap whatever they do: a ball to run on.
        case batInPlay
        /// The person bats with a runner who can steal (on first, if nobody is).
        case steal
        /// The person pitches; the computer bats.
        case pitch
        /// The person fields: a grounder to short with a runner on first, one after another, so there is a throw
        /// to make.
        case field

        /// The set-up `applyPractice` makes for it.
        var practice: SpoonBallPractice {
            switch self {
            case .bat, .batInPlay: return SpoonBallPractice(role: .bat, ball: .live)
            case .steal: return SpoonBallPractice(role: .bat, ball: .live, runners: 0b001)
            case .pitch: return SpoonBallPractice(role: .field, ball: .live)
            case .field: return SpoonBallPractice(role: .field, ball: .grounderShort, runners: 0b001)
            }
        }
    }

    /// The drill for the lesson step `id` (`LessonCatalog.baseball`): nil for none (no lesson, or it is over).
    public static func drill(forStep id: String?) -> Drill? {
        typealias Step = LessonCatalog.SpoonBallStep
        switch id {
        case nil: return nil
        case Step.run: return .batInPlay
        case Step.steal: return .steal
        case Step.pickPitch, Step.aimPitch, Step.throwPitch: return .pitch
        case Step.field, Step.throwBase: return .field
        default: return .bat
        }
    }

    /// The width of the place the coach card hangs from in a lesson (`SpoonBallHUD`): the card's least width
    /// (`LessonCoachOverlay.minWidth`), so it starts at the left margin.
    public static let cardSlotWidth: CGFloat = 280

    /// The ball a `batInPlay` pitch is put in play as: into the gap, where nobody catches it.
    static let gapBall = SpoonBallPractice.Ball.gapLeft

    /// How long between two of the `field` drill's grounders (the last play's call has its moment).
    static let fieldPause: Double = 1.2

    private final class Desk: @unchecked Sendable {
        let lock = NSLock()
        var drill: Drill?
    }
    private static let desk = Desk()

    /// The drill of the lesson step showing on this phone (nil: no lesson, or it is over). The lesson's match view
    /// sets it; the host reads it on its ticks, and only in a lesson match.
    public static var drill: Drill? {
        get {
            desk.lock.lock()
            defer { desk.lock.unlock() }
            return desk.drill
        }
        set {
            desk.lock.lock()
            desk.drill = newValue
            desk.lock.unlock()
        }
    }
}

extension Baseball {
    /// Seconds an aim phase lasts while a lesson drill is on: the lesson waits for the player (and a held-back
    /// computer pitcher), with no countdown.
    static let lessonAimSeconds: Double = 3600

    /// The person learning in a lesson match: the one who isn't a computer.
    static func learner(_ state: State) -> PlayerID? {
        state.players.first { !state.bots.contains($0) && !state.left.contains($0) }
    }

    /// A lesson drill is on: the game doesn't end.
    static func lessonHolds(_ state: State) -> Bool {
        state.lesson == true && state.lessonDrill != nil
    }

    /// One host tick of a lesson match (`State.lesson`) with the step's `drill` (see `SpoonBallLesson`). Only between
    /// pitches (the aim phase, or the side switch): the situation is set up again when it no longer fits the drill
    /// (the person isn't at bat for a batting drill, no runner can steal, every new grounder), the pitch is
    /// scripted into the gap for `batInPlay`, and the aim clock is stretched so nothing is thrown for anyone. With
    /// no drill (the lesson is over) the aim clock goes back to normal and the match is an ordinary one.
    static func stepLesson(_ state: inout State, drill: SpoonBallLesson.Drill?) {
        guard state.lesson == true, !state.finished, let person = learner(state) else { return }
        let before = state.lessonDrill
        state.lessonDrill = drill
        let lessonAimSteps = Int((lessonAimSeconds * stepRate).rounded())
        guard let drill else {
            if before != nil {
                if state.phase == .aim, state.phaseSteps >= lessonAimSteps {
                    beginPhase(&state, .aim, seconds: aimGameSeconds)
                }
                if state.phase == .aim { state.practiceBall = nil }
            }
            return
        }
        guard state.phase == .aim || state.phase == .switchSides else { return }
        let fits: Bool
        switch drill {
        case .bat, .batInPlay:
            fits = state.batter == person
        case .steal:
            fits = state.batter == person && stealable(0b1110, bases: state.bases) != 0
        case .pitch:
            fits = state.pitcher == person
        case .field:
            // A new grounder once the last play's call has had its moment (at once when the drill begins).
            let paused = state.phase == .aim
                && Double(state.step - state.phaseStep) >= SpoonBallLesson.fieldPause * stepRate
            fits = before == .field && !paused
        }
        if state.phase == .aim { state.practiceBall = nil }
        if !fits { applyPractice(&state, drill.practice, for: person) }
        guard state.phase == .aim else { return }
        if drill == .batInPlay, state.batter == person { state.practiceBall = SpoonBallLesson.gapBall.launch }
        if state.phaseSteps < lessonAimSteps { state.phaseSteps = lessonAimSteps }
    }
}
