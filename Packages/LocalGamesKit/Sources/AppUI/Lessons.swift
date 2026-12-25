import Foundation

// Learn: a step-by-step lesson for each game, from the Learn button on its page. Games with computer players are
// learned in a real match on this phone (`AppModel.playLesson`): real-time computer players hold still until the
// step that brings them in. Games without (Sketch, Who Said It?) have a walk-through of their own
// (`LessonDemoGame`). Either way a coach card shows one step at a time and waits until the player has done it,
// with no timer; a step that only explains has a Next button.
//
// A game reports what the player did the way it does for the first-time hints, `hints?.complete(id)` on
// `\.gameHints`: in a lesson that object carries the lesson (`GameHints.lesson`) instead of hints. A report only
// counts for the step showing now, so the player does each thing after reading it. Each game's steps are in its own
// file in `Lessons/`; the table below lists them.

/// One step of a lesson.
public struct LessonStep: Hashable, Sendable, Identifiable {
    /// What the game reports when the player has done it (`hints?.complete(id)`); unique within the lesson.
    public var id: String
    /// A short heading: "Steer", "Drift", "Bonk".
    public var title: String
    /// What to do, in a sentence or two of plain words (no emoji, no exclamation marks).
    public var text: String
    /// An SF Symbol for the gesture or the control.
    public var symbol: String?
    public var advance: Advance
    /// The computer players start playing from this step on (they hold still before it in a real-time game).
    /// The last step brings them in anyway.
    public var computersJoin: Bool

    public enum Advance: Hashable, Sendable {
        /// The step ends when the game reports `id`.
        case whenDone
        /// The step only explains: it ends with the Next button.
        case next
    }

    public init(_ id: String, _ title: String, _ text: String, symbol: String? = nil, advance: Advance = .whenDone,
                computersJoin: Bool = false) {
        self.id = id
        self.title = title
        self.text = text
        self.symbol = symbol
        self.advance = advance
        self.computersJoin = computersJoin
    }
}

/// Where a lesson is: the step showing, and whether it has just been done (the card says so for a beat, then the
/// view calls `advance()`). A value type, so the rules are tested on Linux.
public struct LessonSequence: Equatable, Sendable {
    public private(set) var steps: [LessonStep]
    /// The step showing; `steps.count` once the lesson is over.
    public private(set) var index = 0
    /// The step showing has been done; the next comes after a beat.
    public private(set) var currentDone = false
    /// The player skipped the rest.
    public private(set) var skipped = false
    /// The next step's thing, done during this step's ticked beat: the next step comes up already done, so a quick
    /// player isn't made to wait a whole turn to do it again.
    private var nextDoneEarly = false

    public init(steps: [LessonStep]) {
        self.steps = steps
    }

    public var current: LessonStep? { index < steps.count ? steps[index] : nil }
    public var isFinished: Bool { index >= steps.count }

    /// The computer players play: the step showing (or one before it) brings them in, or the lesson is over.
    public var computersPlay: Bool {
        isFinished || steps[...index].contains(where: \.computersJoin)
    }

    /// The player did `id`. Counts for the step showing, and for the next one while the step showing is ticked.
    public mutating func complete(_ id: String) {
        guard let current else { return }
        if current.id == id {
            currentDone = true
        } else if currentDone, index + 1 < steps.count, steps[index + 1].id == id,
                  steps[index + 1].advance == .whenDone {
            nextDoneEarly = true
        }
    }

    /// On to the next step: after a done step's beat, or the Next button on a step that only explains.
    public mutating func advance() {
        guard let current, currentDone || current.advance == .next else { return }
        index += 1
        currentDone = nextDoneEarly
        nextDoneEarly = false
    }

    /// Takes out steps that don't apply on this phone (another steering scheme's brake), so they never show and the
    /// count ("Step 3 of 6") only counts what this player will see. Steps already behind are left alone.
    public mutating func leaveOut(_ ids: Set<String>) {
        let kept = steps.enumerated().filter { $0.offset < index || !ids.contains($0.element.id) }
        guard kept.count != steps.count else { return }
        let showingLeftOut = current.map { ids.contains($0.id) } ?? false
        steps = kept.map(\.element)
        if showingLeftOut {
            currentDone = false
            nextDoneEarly = false
        }
    }

    /// Ends the lesson now (Skip).
    public mutating func skip() {
        guard !isFinished else { return }
        index = steps.count
        currentDone = false
        nextDoneEarly = false
        skipped = true
    }
}

/// Every game's lesson, by game id. The steps are in `Lessons/<Game>Lesson.swift`.
public enum LessonCatalog {
    /// The steps for `gameID`, in order; empty for a game without a lesson.
    public static func steps(for gameID: String) -> [LessonStep] {
        table[gameID] ?? []
    }

    /// Game ids with a lesson.
    public static var gameIDs: [String] { table.keys.filter { !(table[$0] ?? []).isEmpty }.sorted() }

    private static let table: [String: [LessonStep]] = [
        "racing": racing,
        "football": football,
        "party-board": partyBoard,
        "splat-pack": splatPack,
        "bumper": bumper,
        "baseball": baseball,
        "who-said-it": whoSaidIt,
        "sketch": sketch,
        "chess": chess,
        "memory-match": memoryMatch,
    ]
}
