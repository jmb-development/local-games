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

    /// The status line under the header: what is happening and what I can do now. `canAct` paints it in my
    /// colour.
    public static func banner(_ view: Reflex.PublicView, status: Reflex.RoundStatus) -> (text: String, canAct: Bool) {
        switch view.phase {
        case .intro:
            return ("Read the rules, starting soon", false)
        case .results:
            return (view.isFinalRound ? "Final results" : "Round \(view.round) results", false)
        case .finished:
            return ("Game over", false)
        case .play:
            switch status {
            case let .answered(place):
                return ("You were \(StandingsFormatter.ordinal(place))", false)
            case .out:
                return (view.game == .greenLight ? "Too early, you're out this round" : "You're out this round", false)
            case .waiting:
                return (callToAction(view), view.isLive)
            }
        }
    }

    static func callToAction(_ view: Reflex.PublicView) -> String {
        switch view.game {
        case .greenLight: return view.isLive ? "Go, tap now" : "Wait for green"
        case .oddOneOut: return "Find the odd one out"
        case .quickMath: return "Tap the right answer"
        case .colourWord: return "Tap the color of the ink"
        case .tapFrenzy: return "Tap as fast as you can"
        case .simon: return view.isLive ? "Your turn, repeat the colors" : "Watch the colors"
        }
    }

    /// The outcome chip once I'm done: "1st · 0.27 s", "3rd", "Too early by 0.42 s", "Out this round".
    /// `reaction` is the time this phone measured for my answer; `earlyBy` how long before green I tapped.
    public static func outcome(_ status: Reflex.RoundStatus, game: Reflex.MicroGame,
                               reaction: TimeInterval?, earlyBy: TimeInterval?) -> String? {
        switch status {
        case .waiting:
            return nil
        case let .answered(place):
            let ordinal = StandingsFormatter.ordinal(place)
            guard let reaction, game != .tapFrenzy else { return ordinal }
            return "\(ordinal) · \(Reflex.timeText(reaction))"
        case .out:
            guard game == .greenLight else { return "Out this round" }
            guard let earlyBy, earlyBy > 0 else { return "Too early" }
            return "Too early by \(Reflex.timeText(earlyBy))"
        }
    }

    /// The short line on a results screen that reveals the answer.
    public static func reveal(_ challenge: Reflex.Challenge?) -> String? {
        switch challenge {
        case .greenLight?: return "Fastest tap after green"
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

    // MARK: - Photo finish

    /// One placed player on the results' photo-finish track.
    public struct FinishMark: Hashable, Sendable, Identifiable {
        public var player: PlayerID
        public var place: Int
        /// Seconds (reaction games) or taps (Tap Frenzy).
        public var value: Double
        /// Where the mark sits along the track, 0...1 (0 = the start line). The replay's sweep line reaches it
        /// at this fraction of the sweep, so reaction games land the quickest first and Tap Frenzy lands the fewest
        /// taps first and the winner last.
        public var position: Double
        /// The gap to the winner: "+0.31 s" or "12 fewer taps"; nil for the winner (and anyone tied with them).
        public var gap: String?
        public var id: PlayerID { player }
    }

    /// The photo-finish track for a round's results, or nil when no placed player has a usable number (an older
    /// host, or nobody answered). Reaction games run from 0 s to a little past the slowest time; Tap Frenzy from
    /// 0 taps to a little past the most.
    public static func photoFinish(_ results: [Reflex.ResultLine], game: Reflex.MicroGame)
        -> (marks: [FinishMark], scaleEnd: Double)? {
        let frenzy = game == .tapFrenzy
        let placed: [(line: Reflex.ResultLine, value: Double)] = results.compactMap { line in
            guard let place = line.place, place > 0, let value = number(line, frenzy: frenzy), value >= 0 else { return nil }
            return (line, value)
        }
        guard let top = placed.map(\.value).max(), top > 0 else { return nil }
        let best = frenzy ? top : (placed.map(\.value).min() ?? 0)
        let scaleEnd = niceScaleEnd(top * 1.12, frenzy: frenzy)
        let marks = placed.map { entry -> FinishMark in
            let v = entry.value
            var gap: String?
            if frenzy {
                let fewer = Int((best - v).rounded())
                if fewer > 0 { gap = "\(fewer) fewer tap\(fewer == 1 ? "" : "s")" }
            } else {
                let behind = ((v - best) * 100).rounded() / 100
                if behind > 0 { gap = "+" + Reflex.timeText(behind) }
            }
            return FinishMark(player: entry.line.player, place: entry.line.place ?? 0, value: v,
                              position: min(1, v / scaleEnd), gap: gap)
        }
        return (marks, scaleEnd)
    }

    /// Tick values for the track's chalk ruler, from 0 to `scaleEnd`: about four to six of them.
    public static func rulerTicks(scaleEnd: Double, game: Reflex.MicroGame) -> [Double] {
        guard scaleEnd > 0 else { return [0] }
        let steps: [Double] = game == .tapFrenzy ? [1, 2, 5, 10, 20, 25, 50] : [0.05, 0.1, 0.2, 0.25, 0.5, 1, 2]
        let step = steps.first { scaleEnd / $0 <= 6 } ?? (steps.last ?? 1)
        var ticks: [Double] = []
        var t = 0.0
        while t <= scaleEnd + 1e-9 {
            ticks.append((t * 100).rounded() / 100)
            t += step
        }
        return ticks
    }

    /// "0.5 s" / "1 s" / "20" for a ruler tick.
    public static func tickLabel(_ value: Double, game: Reflex.MicroGame) -> String {
        if game == .tapFrenzy { return "\(Int(value.rounded()))" }
        if value == value.rounded() { return "\(Int(value)) s" }
        let tenths = (value * 10).rounded() / 10
        if abs(tenths - value) < 1e-9 { return String(format: "%.1f s", value) }
        return String(format: "%.2f s", value)
    }

    /// One or two plain lines about the gaps: the race for first ("Ava beat Ben by 0.04 s, less than a
    /// blink") and, when it is big, how far behind the last placed player was ("Cleo took 3.1 times as long as
    /// Ava"). Empty when fewer than two players placed.
    public static func gapLines(_ results: [Reflex.ResultLine], game: Reflex.MicroGame,
                                name: (PlayerID) -> String) -> [String] {
        let frenzy = game == .tapFrenzy
        let placed = results.compactMap { line -> (PlayerID, Double)? in
            guard line.place != nil, let v = number(line, frenzy: frenzy) else { return nil }
            return (line.player, v)
        }.sorted { frenzy ? $0.1 > $1.1 : $0.1 < $1.1 }
        guard placed.count >= 2 else { return [] }
        let first = placed[0].0, a = placed[0].1
        let second = placed[1].0, b = placed[1].1
        var lines: [String] = []
        if frenzy {
            let gap = Int((a - b).rounded())
            lines.append(gap == 0 ? "\(name(first)) and \(name(second)) tied on \(Int(a)) taps"
                                  : "\(name(first)) beat \(name(second)) by \(gap) tap\(gap == 1 ? "" : "s")")
        } else {
            let gap = ((b - a) * 100).rounded() / 100
            if gap <= 0 {
                lines.append("\(name(first)) and \(name(second)) tied at \(Reflex.timeText(a))")
            } else if gap < 0.1 {
                lines.append("\(name(first)) beat \(name(second)) by \(Reflex.timeText(gap)), less than a blink")
            } else {
                lines.append("\(name(first)) beat \(name(second)) by \(Reflex.timeText(gap))")
            }
        }
        // The slowest placed player, when they were a long way behind.
        let last = placed[placed.count - 1].0, z = placed[placed.count - 1].1
        let ratio = frenzy ? (z > 0 ? a / z : 0) : (a > 0 ? z / a : 0)
        if ratio >= 2 {
            let times = timesText(ratio)
            if placed.count == 2 {
                lines.append(frenzy ? "That's \(times) as many taps" : "\(name(last)) took \(times) as long")
            } else {
                lines.append(frenzy ? "\(name(first)) tapped \(times) as often as \(name(last))"
                                    : "\(name(last)) took \(times) as long as \(name(first))")
            }
        }
        return lines
    }

    /// "twice", "3.1 times".
    static func timesText(_ ratio: Double) -> String {
        let tenths = (ratio * 10).rounded() / 10
        if tenths == 2 { return "twice" }
        if tenths == tenths.rounded() { return "\(Int(tenths)) times" }
        return String(format: "%.1f times", tenths)
    }

    /// A placed line's number: the new `time` / `taps` fields, or (from an older host) read back from
    /// `detail` ("0.42 s", "12 taps").
    static func number(_ line: Reflex.ResultLine, frenzy: Bool) -> Double? {
        if frenzy {
            if let taps = line.taps { return Double(taps) }
            let digits = line.detail.prefix { $0.isNumber }
            return digits.isEmpty ? nil : Double(String(digits))
        }
        if let time = line.time { return time }
        guard line.detail.hasSuffix(" s") else { return nil }
        return Double(line.detail.dropLast(2))
    }

    /// A round end for the ruler: reaction games to the next 0.1 s (0.5 s past 2 s); taps to the next 5.
    static func niceScaleEnd(_ raw: Double, frenzy: Bool) -> Double {
        if frenzy { return max(5, (raw / 5).rounded(.up) * 5) }
        let step = raw > 2 ? 0.5 : 0.1
        return max(0.3, ((raw / step).rounded(.up) * step * 100).rounded() / 100)
    }
}
