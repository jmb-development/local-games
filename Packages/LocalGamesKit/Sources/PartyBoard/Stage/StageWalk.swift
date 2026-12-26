import Foundation

/// A piece on its way along a path, as positions over time: hops along the line, a high throw from a toaster, a slide down
/// a towel. Timed exactly as the host times it (`BoardMap.seconds`).
public struct StageWalk: Sendable {
    public struct Leg: Sendable {
        public var from: SIMD3<Double>
        public var to: SIMD3<Double>
        public var step: BoardMap.Step
        public var seconds: Double
    }

    public var legs: [Leg]
    public var start: Double

    public init(legs: [Leg], start: Double) {
        self.legs = legs
        self.start = start
    }

    /// Along `path` on `map`; `footing` says where feet go on a space.
    public init(path: [Int], on map: BoardMap, start: Double, footing: (Int) -> SIMD3<Double>) {
        self.start = start
        legs = zip(path, path.dropFirst()).map { a, b in
            let step = map.exit(from: a, to: b)?.step ?? .hop
            return Leg(from: footing(a), to: footing(b), step: step, seconds: BoardMap.seconds(step))
        }
    }

    public var end: Double { start + legs.reduce(0) { $0 + $1.seconds } }

    public struct Sample: Equatable, Sendable {
        public var position: SIMD3<Double>
        /// Which way it is going (x, z; zero before it sets off and once it is there).
        public var heading: SIMD2<Double>
        public var step: BoardMap.Step
        /// Legs finished.
        public var landed: Int
        /// How far through the leg under way (0...1).
        public var progress: Double
        public var isDone: Bool
    }

    public func sample(at time: Double) -> Sample {
        guard let first = legs.first, let last = legs.last else {
            return Sample(position: .zero, heading: .zero, step: .hop, landed: 0, progress: 1, isDone: true)
        }
        var t = time - start
        guard t > 0 else { return Sample(position: first.from, heading: .zero, step: first.step, landed: 0, progress: 0, isDone: false) }
        for (k, leg) in legs.enumerated() {
            if t < leg.seconds {
                let u = t / leg.seconds
                return Sample(position: Self.point(leg, at: u), heading: [leg.to.x - leg.from.x, leg.to.z - leg.from.z],
                              step: leg.step, landed: k, progress: u, isDone: false)
            }
            t -= leg.seconds
        }
        return Sample(position: last.to, heading: .zero, step: last.step, landed: legs.count, progress: 1, isDone: true)
    }

    static func point(_ leg: Leg, at u: Double) -> SIMD3<Double> {
        switch leg.step {
        case .hop:
            // Off the ground for most of the hop, with a beat on it at each end.
            let t = min(max((u - 0.08) / 0.84, 0), 1)
            var p = leg.from + (leg.to - leg.from) * t
            p.y += 5.2 * 4 * t * (1 - t)
            return p
        case .launch:
            // Straight up first, then over.
            let across = u * u * (3 - 2 * u)
            var p = leg.from + (leg.to - leg.from) * across
            let rise = max(leg.to.y - leg.from.y, 0) + 16
            p.y = leg.from.y + (leg.to.y - leg.from.y) * u + (rise - (leg.to.y - leg.from.y) * 0.5) * 4 * u * (1 - u) * 0.72
            return p
        case .slide:
            // Slow over the edge, quick down, easing out at the foot.
            let along = u * u * (3 - 2 * u)
            let drop = min(max((along - 0.12) / 0.88, 0), 1)
            let fall = drop * drop * (3 - 2 * drop)
            let across = leg.from + (leg.to - leg.from) * along
            return [across.x, leg.from.y + (leg.to.y - leg.from.y) * fall, across.z]
        }
    }
}

/// How a figure gives with its hops, so it reads as something with weight: it stretches as it rises and falls, and
/// squashes on landing with one small overshoot. Scales are about its feet; the width keeps the volume.
public enum StageBounce {
    /// How much a landing squashes at the end of a walk, and on the way.
    public static let land = 0.14, pass = 0.07
    /// How long a landing takes to settle.
    public static let settle = 0.6
    private static let down = 0.07

    public static func stretch(_ u: Double) -> Double {
        let s = sin(2 * Double.pi * min(max(u, 0), 1))
        return 1 + 0.1 * s * s
    }

    /// Lean forward (radians) through a hop.
    public static func lean(_ u: Double) -> Double { 0.12 * sin(2 * Double.pi * min(max(u, 0), 1)) }

    /// Height scale `t` seconds after a landing.
    public static func squash(since t: Double, depth: Double) -> Double {
        guard t > 0, t < settle else { return 1 }
        if t < down { return 1 - depth * sin(t / down * Double.pi / 2) }
        let s = t - down
        return 1 - depth * exp(-9 * s) * cos(15 * s)
    }

    public static func width(forHeight h: Double) -> Double { 1 / max(h, 0.2).squareRoot() }
}

public extension BoardMap {
    /// Where the players sharing a space stand round it: whose turn it is in the middle at the front, the rest beside
    /// and behind them.
    static func spread(_ slot: Int, of count: Int) -> SIMD2<Double> {
        guard count > 1 else { return .zero }
        let ring = 4.4, turn = 2 * Double.pi * Double(slot) / Double(count)
        return [sin(turn) * ring, cos(turn) * ring * 0.8]
    }
}
