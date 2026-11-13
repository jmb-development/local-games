import Foundation
import GameCore

/// Display text for Sketch, kept out of the SwiftUI files so it is tested on Linux.
public enum SketchPresentation {
    /// One line of the guess feed, e.g. "Ben: banana", "Cleo is close", "Dev got it".
    public static func feedLine(_ entry: Sketch.FeedEntry, name: (PlayerID) -> String) -> String {
        let who = name(entry.player)
        switch entry.kind {
        case .guess: return "\(who): \(entry.text ?? "")"
        case .close: return "\(who) is close"
        case .correct: return "\(who) got it"
        case .award: return "\(who) said it"
        case .revoke: return "\(who)'s point was taken back"
        }
    }

    /// The headline under the timer.
    public static func status(_ view: Sketch.PublicView, me: PlayerID, isDrawer: Bool, hasSolved: Bool,
                              name: (PlayerID) -> String) -> String {
        let drawerName = view.drawer.map(name) ?? "Someone"
        switch view.phase {
        case .choosing:
            return isDrawer ? "Your turn to draw" : "\(drawerName) is picking a word\u{2026}"
        case .drawing:
            if isDrawer { return "Draw it. No letters or numbers." }
            if hasSolved { return "You got it. Keep it quiet." }
            return "\(drawerName) is drawing. Guess out loud."
        case .reveal:
            return "Talk about it, then tap Next"
        case .gameOver:
            return "Game over"
        }
    }

    /// The Next button after tapping it: "Waiting for Ben…", "Waiting for Ben and Cleo…", "Waiting for 3 more…".
    public static func waitingLine(_ waiting: [PlayerID], name: (PlayerID) -> String) -> String {
        switch waiting.count {
        case 0: return "Starting\u{2026}"
        case 1: return "Waiting for \(name(waiting[0]))\u{2026}"
        case 2: return "Waiting for \(name(waiting[0])) and \(name(waiting[1]))\u{2026}"
        default: return "Waiting for \(waiting.count) more\u{2026}"
        }
    }

    /// "Round 2 of 6".
    public static func roundLabel(_ view: Sketch.PublicView) -> String {
        "Round \(view.round) of \(view.totalRounds)"
    }

    /// The pattern spaced out for reading, e.g. "_ a _ _   _ _ _" (word gaps widened).
    public static func spacedPattern(_ pattern: String) -> String {
        var parts: [String] = []
        for ch in pattern {
            parts.append(ch == " " ? " " : String(ch))
        }
        return parts.joined(separator: " ")
    }

    /// VoiceOver reading of a pattern: "4 letters, second letter A" / "2 words: 3 and 5 letters".
    public static func spokenPattern(_ pattern: String) -> String {
        let words = pattern.split(whereSeparator: { $0 == " " })
        let counts = words.map { $0.filter { $0 != "-" }.count }
        var text = words.count == 1 ? "\(counts[0]) letters" : "\(words.count) words: " + counts.map(String.init).joined(separator: ", ") + " letters"
        let shown = pattern.enumerated().filter { $0.element.isLetter }
        if !shown.isEmpty {
            text += ". Hint: " + shown.map { "letter \($0.offset + 1) is \(String($0.element).uppercased())" }.joined(separator: ", ")
        }
        return text
    }

    /// What the reveal says about this round's points, one line per scorer, best first.
    public static func revealLines(_ summary: Sketch.RoundSummary, name: (PlayerID) -> String) -> [(player: PlayerID, text: String, points: Int)] {
        var lines: [(PlayerID, String, Int)] = summary.solves.map { solve in
            (solve.player, solve.saidOutLoud ? "said it" : "typed it", solve.points)
        }
        if summary.drawerPoints > 0 { lines.append((summary.drawer, "drew it", summary.drawerPoints)) }
        return lines.sorted { $0.2 > $1.2 }.map { (player: $0.0, text: $0.1, points: $0.2) }
    }

    /// The private feedback bubble under the guess field.
    public static func feedbackText(_ match: GuessMatch) -> String {
        switch match {
        case .correct: return "You got it"
        case .close: return "So close"
        case .wrong: return "Not it. Keep going."
        }
    }

    /// Splits a page into the finished strokes and the line still being drawn. The finished ones go on a layer
    /// that redraws only when they change; the live line has its own layer, so a new chunk of it never redraws
    /// the rest of the page. With `live` nil (or not on the page) every stroke counts as finished.
    public static func inkLayers(_ strokes: [SketchStroke], live: Int?) -> (finished: [SketchStroke], live: SketchStroke?) {
        guard let live, strokes.contains(where: { $0.id == live }) else { return (strokes, nil) }
        var finished: [SketchStroke] = []
        finished.reserveCapacity(strokes.count)
        var current: SketchStroke?
        for stroke in strokes {
            if stroke.id == live { current = stroke } else { finished.append(stroke) }
        }
        return (finished, current)
    }

    /// One place in the hint row: a letter box (empty until a hint shows its letter), a gap between words, or
    /// punctuation shown as it is (a hyphen).
    public enum PatternCell: Hashable, Sendable {
        case letter(Character?)
        case gap
        case mark(Character)
    }

    /// The pattern ("_a__ ___") as boxes for the hint row, letters upper-cased.
    public static func patternCells(_ pattern: String) -> [PatternCell] {
        pattern.map { ch -> PatternCell in
            if ch == "_" { return .letter(nil) }
            if ch == " " { return .gap }
            if ch.isLetter || ch.isNumber { return .letter(Character(ch.uppercased())) }
            return .mark(ch)
        }
    }

    /// The difficulty of a word as filled dots out of three (easy 1, medium 2, hard 3), so it never rests on
    /// colour alone.
    public static func difficultyDots(_ tier: SketchTier) -> Int { tier.rawValue + 1 }
}
