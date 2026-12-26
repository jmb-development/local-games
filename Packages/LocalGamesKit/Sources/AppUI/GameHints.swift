import Foundation
import Observation

// First-time hints inside a match: on a player's first match of a game on this phone, short hints teach the
// controls one at a time ("Hold Drift while you turn"), each going away once the player has done the thing or after
// a short while. Never two at once, never on the wire: each phone decides for itself (`PlayedGames`).
//
// The copy for every game is in `GameHintCatalog` below, in one place, so it can be tweaked without touching a game.
// A game reports what the player did with `hints?.complete(GameHint.ID)` and, for a hint that waits for a moment
// (my turn, an item in hand), says when the moment has come with `hints?.cue(_:)`. The session container makes one
// `GameHints` a match (`\.gameHints`), active only on this phone's first match of the game, and draws the hint
// (`GameHintOverlay`) in the game's hint slot (`.gameHintSlot()`), else its toast slot, else at the top. "Show hints
// again" in the How to play sheet restarts them. Views: `GameHintView.swift`.

/// One hint: a short line of plain copy (no emoji, no exclamation marks) and an optional SF Symbol.
public struct GameHint: Hashable, Sendable, Identifiable {
    /// What the hint teaches, unique within its game ("steer", "flip"). The game reports it done by this id.
    public var id: String
    public var text: String
    public var symbol: String?
    /// Shown at once when its turn in the list comes (`.immediate`), or only once the game cues it (`.onCue`): a
    /// turn-based game's hint waits for my turn, an item hint for an item in hand.
    public var trigger: Trigger
    /// Seconds the hint stays up if the player doesn't do the thing.
    public var timeout: Double

    public enum Trigger: Hashable, Sendable {
        case immediate
        case onCue
    }

    /// The usual time on screen: long enough to read a short line twice, short enough not to nag.
    public static let defaultTimeout: Double = 8

    public init(_ id: String, _ text: String, symbol: String? = nil, trigger: Trigger = .immediate,
                timeout: Double = GameHint.defaultTimeout) {
        self.id = id
        self.text = text
        self.symbol = symbol
        self.trigger = trigger
        self.timeout = timeout
    }
}

/// The step sequencer: which hint (if any) shows now. A value type, so the rules are tested on Linux.
///
/// One hint at a time. The one showing stays until the player does the thing (`complete`) or its time runs out
/// (`timeOut`); then the next is the first in list order that is ready: `.immediate` hints always are, `.onCue`
/// hints once the game has cued them (my turn, an item in hand). A hint's time is its time on screen in all: one
/// taken down early (its moment passed, a toast came) shows again for what it has left. A hint waiting for a cue doesn't hold up a later
/// one that is ready (a guesser's hint isn't stuck behind the drawer's). Something done ahead of its hint (a boost
/// before the boost hint) is remembered and that hint never shows. Each hint shows at most once.
public struct HintSequence: Equatable, Sendable {
    public let steps: [GameHint]
    /// Hints done, skipped or shown for their time: never shown (again).
    public private(set) var finished: Set<String> = []
    /// Hints the game has cued and not taken back.
    public private(set) var cued: Set<String> = []
    /// The hint showing now.
    public private(set) var showing: String?
    /// Seconds each hint has been on screen so far.
    public private(set) var shownSeconds: [String: Double] = [:]
    /// False: nothing ever shows (a game played before on this phone).
    public private(set) var isActive: Bool

    public init(steps: [GameHint], isActive: Bool) {
        self.steps = steps
        self.isActive = isActive
        settle()
    }

    /// The hint to show now, if any.
    public var current: GameHint? {
        guard let showing else { return nil }
        return steps.first { $0.id == showing }
    }

    /// Every hint is through (or the sequence is off).
    public var isFinished: Bool { !isActive || steps.allSatisfy { finished.contains($0.id) } }

    /// The player did `id` (or it doesn't apply on this phone): it ends if showing and never shows otherwise.
    public mutating func complete(_ id: String) {
        guard isActive, steps.contains(where: { $0.id == id }) else { return }
        finished.insert(id)
        settle()
    }

    /// The moment for `id` has come (`ready`), or has gone again before it showed (`!ready`: a turn passed). A hint
    /// already showing that loses its moment steps down, to show again at the next one.
    public mutating func cue(_ id: String, _ ready: Bool = true) {
        guard isActive, !finished.contains(id), steps.contains(where: { $0.id == id }) else { return }
        if ready {
            cued.insert(id)
        } else {
            cued.remove(id)
            if showing == id, steps.first(where: { $0.id == id })?.trigger == .onCue { showing = nil }
        }
        settle()
    }

    /// Seconds `id` has left on screen.
    public func remaining(_ id: String) -> Double {
        guard let step = steps.first(where: { $0.id == id }) else { return 0 }
        return max(step.timeout - (shownSeconds[id] ?? 0), 0)
    }

    /// `id` was on screen for `seconds` more; once its time is used up it is done with. Ignored unless `id` is the
    /// hint showing now, so a late report can't end the next one.
    public mutating func noteShown(_ id: String, seconds: Double) {
        guard showing == id, seconds > 0 else { return }
        shownSeconds[id, default: 0] += seconds
        if remaining(id) <= 0 { timeOut(id) }
    }

    /// `id` is done with now, whatever time it had left. Ignored unless `id` is showing now.
    public mutating func timeOut(_ id: String) {
        guard showing == id else { return }
        finished.insert(id)
        settle()
    }

    /// From the first hint again, everything forgotten except what the game has cued ("Show hints again").
    public mutating func restart() {
        finished = []
        shownSeconds = [:]
        showing = nil
        isActive = !steps.isEmpty
        settle()
    }

    /// Picks the next hint once nothing (unfinished) is showing.
    private mutating func settle() {
        guard isActive else { showing = nil; return }
        if let showing, !finished.contains(showing) { return }
        showing = steps.first { !finished.contains($0.id) && ($0.trigger == .immediate || cued.contains($0.id)) }?.id
    }
}

/// One match's hints on this phone, shared by the game view (which reports with `complete` and `cue`) and the
/// session's hint overlay (which shows `current`). A call that changes nothing doesn't write, so a game can report
/// from a gesture's every change without redrawing anything; the game view never reads `current` in its body
/// unless it must step something aside for the hint.
@Observable
@MainActor
public final class GameHints {
    public private(set) var sequence: HintSequence
    /// A Learn lesson (`Lessons.swift`): the game's reports move it on instead of the hints, which stay off.
    public private(set) var lesson: LessonSequence?

    /// `firstMatch`: this phone had not played the game before this match (read before the match is recorded).
    public init(steps: [GameHint], firstMatch: Bool) {
        sequence = HintSequence(steps: steps, isActive: firstMatch && !steps.isEmpty)
    }

    /// A Learn lesson's steps: no hints, the lesson instead.
    public init(lesson steps: [LessonStep]) {
        sequence = HintSequence(steps: [], isActive: false)
        lesson = LessonSequence(steps: steps)
    }

    /// True while a Learn lesson is running (not yet finished): a game may keep a control on screen or explain more.
    public var isLesson: Bool { lesson.map { !$0.isFinished } ?? false }

    /// The lesson step showing now, if any (a game can step something aside for the coach card, or show the
    /// control the step is about).
    public var lessonStep: LessonStep? { lesson?.current }

    /// The hints for `gameID` from the catalog.
    public convenience init(gameID: String, firstMatch: Bool) {
        self.init(steps: GameHintCatalog.steps(for: gameID), firstMatch: firstMatch)
    }

    public var current: GameHint? { sequence.current }
    /// Hints are on in this match (this phone's first of the game, or "Show hints again"), shown already or not: a
    /// game that makes room for its hint keeps it all match, so nothing moves under a thumb when the hint goes.
    public var isOn: Bool { sequence.isActive }
    /// The game has hints to show again.
    public var hasHints: Bool { !sequence.steps.isEmpty }

    public func complete(_ id: String) {
        update { $0.complete(id) }
        updateLesson { $0.complete(id) }
    }

    /// The lesson's next step (after a done step's beat, or Next).
    public func advanceLesson() {
        updateLesson { $0.advance() }
    }

    /// Leaves out the lesson's steps `ids`, which don't apply on this phone (`LessonSequence.leaveOut`).
    public func leaveOutLessonSteps(_ ids: Set<String>) {
        updateLesson { $0.leaveOut(ids) }
    }

    /// Skips the rest of the lesson.
    public func skipLesson() {
        updateLesson { $0.skip() }
    }

    private func updateLesson(_ change: (inout LessonSequence) -> Void) {
        guard var next = lesson else { return }
        change(&next)
        if next != lesson { lesson = next }
    }

    /// Completes `id` when `condition` holds: for reporting from a value that changes often.
    public func complete(_ id: String, when condition: Bool) {
        if condition { complete(id) }
    }

    public func cue(_ id: String, _ ready: Bool = true) {
        update { $0.cue(id, ready) }
    }

    public func timeOut(_ id: String) {
        update { $0.timeOut(id) }
    }

    public func remaining(_ id: String) -> Double { sequence.remaining(id) }

    public func noteShown(_ id: String, seconds: Double) {
        update { $0.noteShown(id, seconds: seconds) }
    }

    public func restart() {
        update { $0.restart() }
    }

    /// Writes only a real change, so observers aren't invalidated by reports that change nothing.
    private func update(_ change: (inout HintSequence) -> Void) {
        var next = sequence
        change(&next)
        if next != sequence { sequence = next }
    }
}

/// Every game's first-time hints, by game id. Short, plain, one action each; the list order is the order they come
/// in. A game reports with the `GameHintCatalog.ID` constants, so a typo is a compile error, not a hint that never
/// ends. Most hints wait for their moment (`.onCue`): the start of play, my turn, an item in hand. Several games
/// also teach in place already (Racing's steering captions in the countdown, Spoon Ball's call slot, Chess's first
/// moves line, the minigame intro cards), so these hints teach the next thing rather than say it twice.
public enum GameHintCatalog {
    /// The hint ids games report.
    public enum ID {
        // Racing
        public static let drift = "drift"
        public static let driftHalves = "drift-halves"
        public static let item = "item"
        // Table Kickabout, Bumper Pan, Splat Pack
        public static let move = "move"
        public static let shoot = "shoot"
        public static let tackle = "tackle"
        public static let bonk = "bonk"
        public static let flick = "flick"
        public static let dodge = "dodge"
        // Placemat Party
        public static let roll = "roll"
        // Spoon Ball
        public static let power = "power"
        // Who Said It?
        public static let answer = "answer"
        // Sketch
        public static let draw = "draw"
        public static let award = "award"
        // Chess
        public static let chessMove = "chess-move"
        // Memory Match
        public static let flip = "flip"
    }

    /// The hints for `gameID`, in order; empty for a game without any.
    public static func steps(for gameID: String) -> [GameHint] {
        table[gameID] ?? []
    }

    /// Game ids with hints.
    public static var gameIDs: [String] { table.keys.sorted() }

    private static let table: [String: [GameHint]] = [
        // Steering is shown beside the controls in the countdown; these come once the race is on. Only the drift
        // hint for this phone's steering scheme shows (the game skips the other).
        "racing": [
            GameHint(ID.drift, "Hold Drift as you turn. Let go for a boost.", symbol: "flame.fill", trigger: .onCue),
            GameHint(ID.driftHalves, "Turning? Add your other thumb to drift. Both at once brakes.", symbol: "flame.fill",
                     trigger: .onCue),
            GameHint(ID.item, "You have an item. Tap it to use it.", symbol: "gift.fill", trigger: .onCue),
        ],
        "football": [
            GameHint(ID.move, "Drag on the left side to run.", symbol: "hand.draw.fill", trigger: .onCue),
            GameHint(ID.shoot, "You have the ball. Hold Shoot, aim, then let go.", symbol: "scope",
                     trigger: .onCue),
            GameHint(ID.tackle, "Get close and tap Tackle to win the ball.", symbol: "shoeprints.fill",
                     trigger: .onCue),
        ],
        "party-board": [
            GameHint(ID.roll, "Your turn. Tap Roll the die to move.", symbol: "dice.fill", trigger: .onCue,
                     timeout: 12),
        ],
        "splat-pack": [
            GameHint(ID.move, "Drag on the left side to run.", symbol: "hand.draw.fill", trigger: .onCue),
            GameHint(ID.flick, "Drag on the right side to aim. Let go to flick.", symbol: "scope",
                     trigger: .onCue),
            GameHint(ID.dodge, "Tap Roll to dodge a pea.", symbol: "wind", trigger: .onCue),
        ],
        "bumper": [
            GameHint(ID.move, "Drag on the left side to roll.", symbol: "hand.draw.fill", trigger: .onCue),
            GameHint(ID.bonk, "Tap Bonk to dash into someone.", symbol: "bolt.fill", trigger: .onCue),
        ],
        // Swinging, pitching, fielding and throwing are each taught where they happen (the call slot, the pitch
        // hint, the throw pad), so the one hint is the thing nothing else says.
        "baseball": [
            GameHint(ID.power, "Tap Power for a bigger hit. It is harder to time.", symbol: "bolt.fill",
                     trigger: .onCue),
        ],
        // How to guess is on the status line all along ("Tap who you think wrote each answer").
        "who-said-it": [
            GameHint(ID.answer, "Nobody sees who wrote what until the guessing.", symbol: "eye.slash.fill",
                     trigger: .onCue, timeout: 10),
        ],
        "sketch": [
            GameHint(ID.draw, "Draw your word with one finger. No letters.", symbol: "scribble", trigger: .onCue),
            GameHint(ID.award, "When someone says the word, tap their name under Said it.",
                     symbol: "person.fill.checkmark", trigger: .onCue, timeout: 10),
        ],
        "chess": [
            GameHint(ID.chessMove, "Your move. Tap a piece, then tap where it goes.", symbol: "hand.tap.fill",
                     trigger: .onCue, timeout: 10),
        ],
        "memory-match": [
            GameHint(ID.flip, "Your turn. Tap two cards to flip them.", symbol: "rectangle.on.rectangle",
                     trigger: .onCue, timeout: 10),
        ],
    ]
}
