import Foundation
import GameCore

/// Sprinkle Count: a cupcake covered in sprinkles of four colours shows for `showFor` seconds, then disappears
/// and the question appears: "How many PINK sprinkles?" Tap one of four numbers. Correct answers rank by speed
/// (measured on each phone); wrong or missing answers come last.
public struct SprinkleCount: Minigame {
    static let kind = MinigameKind.sprinkleCount
    public static let showFor = 4.0
    public static let answerWindow = 7.0
    /// `PlayerPalette` indices of the sprinkle colours: pink, blue, yellow, green.
    public static let colors = [7, 1, 3, 2]
    public static let colorNames = ["pink", "blue", "yellow", "green"]
    public static let optionCount = 4

    public var counts: [Int]
    /// Which colour is asked (index into `colors`).
    public var asked: Int
    public var options: [Int]
    /// Seeds the sprinkle layout (`layout(seed:counts:)`), worked out once here on the host.
    public var layoutSeed: UInt64
    /// Every sprinkle, as the host laid them out. Sent to the phones as-is, so what they draw never depends on
    /// their own build's layout code.
    public var sprinkles: [Sprinkle] = []
    public var order: [PlayerID]
    public var answers: [PlayerID: Answer] = [:]

    public struct Answer: Codable, Sendable, Hashable {
        public var option: Int
        public var t: Double
    }

    init(players: [PlayerID], rng: inout GameRNG) {
        order = players
        counts = (0..<Self.colors.count).map { _ in rng.int(in: 3...11) }
        asked = rng.int(in: 0...(Self.colors.count - 1))
        let correct = counts[asked]
        var near = Array(Set((max(1, correct - 3)...(correct + 3)).filter { $0 != correct })).sorted()
        rng.shuffle(&near)
        options = rng.shuffled([correct] + Array(near.prefix(Self.optionCount - 1)))
        layoutSeed = rng.next()
        sprinkles = Self.layout(seed: layoutSeed, counts: counts)
    }

    var duration: TimeInterval { Self.showFor + Self.answerWindow }
    public var correctIndex: Int { options.firstIndex(of: counts[asked]) ?? 0 }

    mutating func apply(_ input: MiniInput, from player: PlayerID, elapsed: TimeInterval) throws {
        guard order.contains(player) else { throw GameError("You're not in this minigame") }
        guard case let .answer(option, t) = input else { throw GameError("Tap a number") }
        guard options.indices.contains(option) else { throw GameError("Tap one of the numbers") }
        guard answers[player] == nil else { throw GameError("You already answered") }
        guard elapsed >= Self.showFor - 0.5 else { throw GameError("Keep counting until the cupcake goes") }
        // Time counts from when the question appeared.
        answers[player] = Answer(option: option, t: MiniMath.hundredths(max(0, t - Self.showFor)))
    }

    mutating func remove(_ player: PlayerID) {
        order.removeAll { $0 == player }
        answers[player] = nil
    }

    func isFinished(elapsed: TimeInterval) -> Bool { !order.isEmpty && order.allSatisfy { answers[$0] != nil } }

    func outcomes() -> [PlayerID: MiniOutcome] {
        var out: [PlayerID: MiniOutcome] = [:]
        let right = counts[asked]
        for id in order {
            if let a = answers[id] {
                if a.option == correctIndex {
                    out[id] = MiniOutcome(score: 100 - a.t, detail: "Right in \(MiniMath.seconds(a.t))")
                } else {
                    out[id] = MiniOutcome(score: 0, detail: "Said \(options[a.option]), it was \(right)", failed: true)
                }
            } else {
                out[id] = MiniOutcome(score: 0, detail: "No answer", failed: true)
            }
        }
        return out
    }

    public struct View: Codable, Sendable, Equatable {
        public var counts: [Int]
        public var asked: Int
        public var options: [Int]
        public var seed: UInt64
        public var answered: [PlayerID]
        /// The host's sprinkles (nil from a host that only sent the seed).
        public var sprinkles: [Sprinkle]? = nil
        enum CodingKeys: String, CodingKey {
            case counts = "c", asked = "a", options = "o", seed = "s", answered = "d", sprinkles = "sp"
        }

        /// What to draw: the host's sprinkles, or (from an older host) a layout worked out from the seed.
        public var drawnSprinkles: [Sprinkle] { sprinkles ?? SprinkleCount.layout(seed: seed, counts: counts) }
    }

    func view(elapsed: TimeInterval, final: Bool) -> MiniView {
        .sprinkleCount(View(counts: counts, asked: asked, options: options, seed: layoutSeed,
                            answered: order.filter { answers[$0] != nil },
                            sprinkles: sprinkles.isEmpty ? nil : sprinkles))
    }

    func privateView(for player: PlayerID) -> MiniPrivate? {
        guard let a = answers[player] else { return MiniPrivate() }
        return MiniPrivate(picks: [a.option], value: a.t, done: true)
    }

    /// One drawn sprinkle: position in a unit circle, angle (radians) and colour index into `colors`. Kept to
    /// hundredths and sent as `[x, y, angle, color]` in hundredths, so a cupcake of 44 costs about 700 bytes.
    public struct Sprinkle: Sendable, Hashable, Codable {
        public var x: Double
        public var y: Double
        public var angle: Double
        public var color: Int

        public init(x: Double, y: Double, angle: Double, color: Int) {
            self.x = MiniMath.hundredths(x)
            self.y = MiniMath.hundredths(y)
            self.angle = MiniMath.hundredths(angle)
            self.color = color
        }

        public init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            let x = try c.decode(Int.self), y = try c.decode(Int.self), a = try c.decode(Int.self)
            let color = try c.decode(Int.self)
            self.init(x: Double(x) / 100, y: Double(y) / 100, angle: Double(a) / 100,
                      color: min(max(color, 0), SprinkleCount.colors.count - 1))
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.unkeyedContainer()
            try c.encode(Int((x * 100).rounded()))
            try c.encode(Int((y * 100).rounded()))
            try c.encode(Int((angle * 100).rounded()))
            try c.encode(color)
        }
    }

    /// Where every sprinkle sits on the cupcake: deterministic from the seed, the same on every phone.
    public static func layout(seed: UInt64, counts: [Int]) -> [Sprinkle] {
        var rng = GameRNG(seed: seed)
        var out: [Sprinkle] = []
        for (color, n) in counts.enumerated() {
            for _ in 0..<max(0, n) {
                // Rejection-sample a spot not too close to the others so they stay countable.
                var best = (x: 0.0, y: 0.0)
                var bestGap = -1.0
                for _ in 0..<12 {
                    let r = 0.88 * Double.random(in: 0...1, using: &rng).squareRoot()
                    let a = Double.random(in: 0..<(2 * .pi), using: &rng)
                    let c = (x: r * cos(a), y: r * sin(a))
                    let gap = out.map { hypot($0.x - c.x, $0.y - c.y) }.min() ?? 1
                    if gap > bestGap { best = c; bestGap = gap }
                    if gap > 0.16 { break }
                }
                out.append(Sprinkle(x: best.x, y: best.y, angle: Double.random(in: 0..<Double.pi, using: &rng),
                                    color: color))
            }
        }
        return rng.shuffled(out)
    }
}
