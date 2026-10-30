import Foundation
import GameCore

/// Round generators. All randomness comes from the `GameRNG` in `State`.
extension Reflex {
    /// Pairs of look-alike SF Symbols for Odd One Out. Either one may be the odd one.
    static let lookAlikes: [(String, String)] = [
        ("star.fill", "star.leadinghalf.filled"), ("heart.fill", "heart.slash.fill"), ("moon.fill", "moon.stars.fill"),
        ("cloud.fill", "cloud.drizzle.fill"), ("bell.fill", "bell.slash.fill"),
        ("speaker.wave.2.fill", "speaker.wave.1.fill"), ("battery.100", "battery.75"), ("lock.fill", "lock.open.fill"),
        ("sun.max.fill", "sun.min.fill"), ("eye.fill", "eye.slash.fill"), ("cat.fill", "dog.fill"),
        ("circle.fill", "circle.bottomhalf.filled"), ("hand.thumbsup.fill", "hand.thumbsdown.fill"),
        ("arrow.up.circle.fill", "arrow.up.right.circle.fill"), ("clock.fill", "alarm.fill"),
    ]

    /// Spoken names for the Odd One Out pictures, for the results reveal and VoiceOver.
    static let lookAlikeNames: [String: String] = [
        "star.fill": "star", "star.leadinghalf.filled": "half star", "heart.fill": "heart",
        "heart.slash.fill": "crossed-out heart", "moon.fill": "moon", "moon.stars.fill": "moon with stars",
        "cloud.fill": "cloud", "cloud.drizzle.fill": "drizzle cloud", "bell.fill": "bell",
        "bell.slash.fill": "crossed-out bell", "speaker.wave.2.fill": "loud speaker",
        "speaker.wave.1.fill": "quiet speaker", "battery.100": "full battery", "battery.75": "three-quarter battery",
        "lock.fill": "locked padlock", "lock.open.fill": "open padlock", "sun.max.fill": "big sun",
        "sun.min.fill": "small sun", "eye.fill": "eye", "eye.slash.fill": "crossed-out eye", "cat.fill": "cat",
        "dog.fill": "dog", "circle.fill": "full circle", "circle.bottomhalf.filled": "half-filled circle",
        "hand.thumbsup.fill": "thumbs up", "hand.thumbsdown.fill": "thumbs down",
        "arrow.up.circle.fill": "up arrow", "arrow.up.right.circle.fill": "diagonal arrow",
        "clock.fill": "clock", "alarm.fill": "alarm clock",
    ]

    /// The spoken name of an Odd One Out picture.
    public static func pictureName(_ symbol: String) -> String {
        lookAlikeNames[symbol] ?? PlayerAvatar.spokenName(symbol)
    }

    /// Five different micro-games in a random order.
    static func makePlan(rng: inout GameRNG) -> [MicroGame] {
        Array(rng.shuffled(MicroGame.allCases).prefix(roundCount))
    }

    static func makeSpec(for game: MicroGame, rng: inout GameRNG) -> RoundSpec {
        switch game {
        case .greenLight: return .greenLight(wait: makeGreenLightWait(rng: &rng))
        case .oddOneOut: return .oddOneOut(makeOddOneOut(rng: &rng))
        case .quickMath: return .quickMath(makeMathProblem(rng: &rng))
        case .colourWord: return .colourWord(makeColourWord(rng: &rng))
        case .tapFrenzy: return .tapFrenzy
        case .simon: return .simon(sequence: makeSimonSequence(rng: &rng))
        }
    }

    /// 1.5–5 s, in tenths of a second.
    static func makeGreenLightWait(rng: inout GameRNG) -> TimeInterval {
        let tenths = rng.int(in: Int(greenLightWait.lowerBound * 10)...Int(greenLightWait.upperBound * 10))
        return Double(tenths) / 10
    }

    static func makeOddOneOut(rng: inout GameRNG) -> OddOneOutGrid {
        let pair = rng.element(of: lookAlikes) ?? lookAlikes[0]
        let flip = rng.int(in: 0...1) == 1
        return OddOneOutGrid(common: flip ? pair.1 : pair.0, odd: flip ? pair.0 : pair.1,
                             oddIndex: rng.int(in: 0...(gridCellCount - 1)))
    }

    /// A sum a six-year-old can do quickly, with three distinct non-negative near-miss distractors.
    /// Adults race on speed, so the numbers stay small: sums to 24, single-digit take-aways, and only the
    /// friendly end of the times tables (up to 5 × 5) so the youngest players are not shut out of the round.
    static func makeMathProblem(rng: inout GameRNG) -> MathProblem {
        let op = rng.element(of: MathOperator.allCases) ?? .plus
        let left: Int, right: Int
        switch op {
        case .plus:
            left = rng.int(in: 2...12)
            right = rng.int(in: 2...12)
        case .minus:
            left = rng.int(in: 5...19)
            right = rng.int(in: 1...min(9, left - 1))
        case .times:
            left = rng.int(in: 2...5)
            right = rng.int(in: 2...5)
        }
        let answer = op.apply(left, right)
        var candidates: [Int] = []
        for delta in rng.shuffled([-3, -2, -1, 1, 2, 3, 10, -10]) {
            let value = answer + delta
            if value >= 0, value != answer, !candidates.contains(value) { candidates.append(value) }
        }
        if op == .times {
            // Classic times-table slips: one row up or down.
            for value in [left * (right + 1), left * (right - 1)] where value != answer && !candidates.contains(value) {
                candidates.insert(value, at: 0)
            }
        }
        // `answer` ≥ 1 and the deltas ±1…±3 always leave at least three candidates.
        let options = rng.shuffled([answer] + Array(candidates.prefix(optionCount - 1)))
        return MathProblem(left: left, op: op, right: right, options: options)
    }

    /// The word names one colour and is printed in another; the options include both, plus two more.
    static func makeColourWord(rng: inout GameRNG) -> ColourWordCard {
        let palette = rng.shuffled(colourWordPalette)
        let word = palette[0], ink = palette[1]
        let options = rng.shuffled(Array(palette.prefix(optionCount)))
        return ColourWordCard(word: word, ink: ink, options: options)
    }

    /// 4–6 pads; never the same pad three times in a row.
    static func makeSimonSequence(rng: inout GameRNG) -> [Int] {
        let length = rng.int(in: simonLength)
        var sequence: [Int] = []
        while sequence.count < length {
            let pad = rng.int(in: 0...(simonPadCount - 1))
            if sequence.count >= 2, sequence[sequence.count - 1] == pad, sequence[sequence.count - 2] == pad { continue }
            sequence.append(pad)
        }
        return sequence
    }
}
