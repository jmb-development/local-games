import Foundation
import GameCore
import AppUI

/// Client-side batching for Tap Frenzy: counts every tap locally and says when to send `.tapProgress`,
/// at most once every `Reflex.frenzyBatchInterval`. Times are seconds on any monotonic clock.
public struct TapBatcher: Hashable, Sendable {
    /// Taps counted on this device.
    public private(set) var count = 0
    /// The last count handed out for sending.
    public private(set) var sentCount = 0
    /// When that happened.
    public private(set) var lastSentAt: Double?
    public let interval: Double

    public init(interval: Double = Reflex.frenzyBatchInterval) {
        self.interval = interval
    }

    /// Counts a tap; returns the total to send now, or nil to wait for the next batch.
    public mutating func tap(at now: Double) -> Int? {
        count += 1
        return flushIfDue(at: now)
    }

    /// The total to send now if there are unsent taps and the interval has passed; call it periodically.
    public mutating func flushIfDue(at now: Double) -> Int? {
        guard count > sentCount else { return nil }
        if let last = lastSentAt, now - last < interval { return nil }
        sentCount = count
        lastSentAt = now
        return count
    }

    /// The final send when the tapping window closes: hands out any unsent taps now, without waiting for the
    /// interval, so the last batch reaches the host well inside `Reflex.frenzyGrace`.
    public mutating func flushAll(at now: Double) -> Int? {
        guard count > sentCount else { return nil }
        sentCount = count
        lastSentAt = now
        return count
    }

    /// True while some taps have not been sent yet.
    public var hasUnsent: Bool { count > sentCount }
}

/// When each Simon pad lights up while the sequence is shown. Every client derives the same schedule from
/// the public sequence and the moment the play phase started.
public enum SimonSchedule {
    /// Index into the sequence of the step lit `elapsed` seconds into the show, or nil between flashes.
    public static func litStep(at elapsed: Double, count: Int) -> Int? {
        let t = elapsed - Reflex.simonLeadIn
        guard t >= 0, Reflex.simonStep > 0 else { return nil }
        let step = Int(t / Reflex.simonStep)
        guard step < count else { return nil }
        return t - Double(step) * Reflex.simonStep < Reflex.simonFlash ? step : nil
    }

    /// The pad lit `elapsed` seconds into the show, or nil.
    public static func litPad(at elapsed: Double, sequence: [Int]) -> Int? {
        litStep(at: elapsed, count: sequence.count).map { sequence[$0] }
    }
}

/// Words for the screens, kept out of SwiftUI so they can be tested.
public enum ReflexText {
    /// "Red", "Blue", … for a palette index (shared with AppUI's color names).
    public static func colourName(_ paletteIndex: Int) -> String { PlayerTint.name(forIndex: paletteIndex) }

    /// The banner under the header: what is happening and what I can do now.
    public static func banner(_ view: Reflex.PublicView, status: Reflex.RoundStatus) -> (text: String, canAct: Bool) {
        switch view.phase {
        case .intro:
            return ("Read the rules — starting soon", false)
        case .results:
            return (view.isFinalRound ? "Final results" : "Round \(view.round) results", false)
        case .finished:
            return ("Game over", false)
        case .play:
            switch status {
            case let .answered(place):
                return place == 1 ? ("You were 1st — brilliant!", false)
                                  : ("You were \(StandingsFormatter.ordinal(place)) — nice!", false)
            case .out:
                return (view.game == .greenLight ? "Too early! You're out this round" : "Oops! You're out this round", false)
            case .waiting:
                return (callToAction(view), view.isLive)
            }
        }
    }

    static func callToAction(_ view: Reflex.PublicView) -> String {
        switch view.game {
        case .greenLight: return view.isLive ? "GO! Tap now!" : "Wait for green…"
        case .oddOneOut: return "Find the odd one out!"
        case .quickMath: return "Tap the right answer!"
        case .colourWord: return "Tap the color of the INK!"
        case .tapFrenzy: return "Tap! Tap! Tap!"
        case .simon: return view.isLive ? "Your turn — repeat the colors!" : "Watch the colors…"
        }
    }

    /// The short line on a results screen that reveals the answer.
    public static func reveal(_ challenge: Reflex.Challenge?) -> String? {
        switch challenge {
        case .greenLight?: return "Fastest fingers after GO"
        case let .oddOneOut(grid)?: return "The odd one was the \(Reflex.pictureName(grid.odd))"
        case let .quickMath(question, options, answerIndex)?:
            guard let i = answerIndex, options.indices.contains(i) else { return question }
            return "\(question) = \(options[i])"
        case let .colourWord(card)?: return "The ink was \(colourName(card.ink))"
        case .tapFrenzy?: return "Most taps wins"
        case let .simon(sequence)?: return "It was " + sequence.map(simonColourName).joined(separator: ", ")
        case nil: return nil
        }
    }

    /// A Simon pad (palette 0–3: red, blue, green, yellow) as a color name, for the results reveal.
    public static func simonColourName(_ pad: Int) -> String {
        (0..<Reflex.simonPadCount).contains(pad) ? colourName(pad) : "Grey"
    }

    /// Badge on the player strip: points, plus a checkmark / xmark symbol during play (drawn as an SF Symbol)
    /// and the same said out loud for VoiceOver.
    public static func badge(_ line: Reflex.ScoreLine) -> (text: String, symbol: String?, spoken: String) {
        let points = "\(line.points) pt\(line.points == 1 ? "" : "s")"
        let said = "\(line.points) point\(line.points == 1 ? "" : "s")"
        switch line.mark {
        case .answered?: return (points, "checkmark", "answered, \(said)")
        case .out?: return (points, "xmark", "out, \(said)")
        case nil: return (points, nil, said)
        }
    }

    /// Scoreboard rows ranked by points (ties share a rank), seat order within a tie.
    public static func ranked(_ scoreboard: [Reflex.ScoreLine]) -> [(rank: Int, line: Reflex.ScoreLine)] {
        var rows: [(rank: Int, seat: Int, line: Reflex.ScoreLine)] = []
        for (seat, line) in scoreboard.enumerated() {
            let rank = 1 + scoreboard.filter { $0.points > line.points }.count
            rows.append((rank: rank, seat: seat, line: line))
        }
        rows.sort { a, b in a.rank == b.rank ? a.seat < b.seat : a.rank < b.rank }
        return rows.map { (rank: $0.rank, line: $0.line) }
    }
}
