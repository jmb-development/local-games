import Foundation
import GameCore
import RealtimeKit

/// Icing Trace: a dotted line is drawn on a cake (a wave, a zigzag, a loop or a swirl). Trace it with your finger
/// to pipe the icing. When you lift your finger the phone sends the stroke (up to `maxPoints` points in a 0…100
/// square) and the host scores it: how much of the line you covered, times how neatly you stayed on it. Two
/// tries, the better one counts.
///
/// Neatness is graded, not pass or fail: each bit of the stroke earns full credit while it hugs the line (within
/// `snugTolerance`, about half the width of the piped icing), then less and less the further it strays, and
/// nothing past `neatTolerance`. So a careful trace scores in the 90s, a wobbly one that keeps near the line
/// about 70, and one that wanders off scores low.
public struct IcingTrace: Minigame {
    static let kind = MinigameKind.icingTrace
    public static let tries = 2
    public static let seconds: TimeInterval = 12
    /// The most points a stroke may carry.
    public static let maxPoints = 80
    /// A line sample counts as covered when the stroke passes this close (unit square).
    public static let coverTolerance = 0.07
    /// A stroke point this close to the line is perfectly neat (full credit).
    public static let snugTolerance = 0.015
    /// A stroke point this far from the line or further earns no neatness credit; in between, credit falls off
    /// evenly.
    public static let neatTolerance = 0.065
    /// The soft band drawn round the line: its edge is where a stroke earns half credit.
    public static var bandHalfWidth: Double { (snugTolerance + neatTolerance) / 2 }
    public static let shapes = ["wave", "zigzag", "loop", "swirl"]

    /// The line, in the unit square (y down), as hundredths.
    public var path: [Vec2]
    public var shape: Int
    public var order: [PlayerID]
    /// Score of each try (0…100).
    public var scores: [PlayerID: [Double]] = [:]

    init(players: [PlayerID], rng: inout GameRNG) {
        order = players
        shape = rng.int(in: 0...(Self.shapes.count - 1))
        path = Self.makePath(shape: shape, rng: &rng)
    }

    var duration: TimeInterval { Self.seconds }

    /// One of the four shapes with random proportions, 24 points, hundredths.
    static func makePath(shape: Int, rng: inout GameRNG) -> [Vec2] {
        let n = 24
        var pts: [Vec2] = []
        switch shape {
        case 0:   // wave
            let amp = 0.12 + 0.01 * Double(rng.int(in: 0...10))
            let cycles = [1.0, 1.5, 2.0][rng.int(in: 0...2)]
            for i in 0..<n {
                let u = Double(i) / Double(n - 1)
                pts.append(Vec2(0.1 + 0.8 * u, 0.5 + amp * sin(2 * .pi * cycles * u)))
            }
        case 1:   // zigzag
            let teeth = rng.int(in: 3...4)
            let corners = (0...(teeth * 2)).map { k in
                Vec2(0.1 + 0.8 * Double(k) / Double(teeth * 2), k % 2 == 0 ? 0.66 : 0.34)
            }
            pts = resample(corners, count: n)
        case 2:   // loop: most of a circle
            let start = Double(rng.int(in: 0...7)) * .pi / 4
            let r = 0.26 + 0.01 * Double(rng.int(in: 0...6))
            for i in 0..<n {
                let a = start + 1.8 * .pi * Double(i) / Double(n - 1)
                pts.append(Vec2(0.5 + r * cos(a), 0.5 + r * sin(a)))
            }
        default:  // swirl: an S of two half circles
            let r = 0.17 + 0.01 * Double(rng.int(in: 0...4))
            let flip = rng.int(in: 0...1) == 0 ? 1.0 : -1.0
            for i in 0..<n {
                let u = Double(i) / Double(n - 1)
                if u < 0.5 {
                    let a = -.pi / 2 - flip * .pi * (u / 0.5)
                    pts.append(Vec2(0.5 + r * cos(a), 0.5 - r + r * sin(a)))
                } else {
                    let a = -.pi / 2 + flip * .pi * ((u - 0.5) / 0.5)
                    pts.append(Vec2(0.5 + r * cos(a), 0.5 + r + r * sin(a)))
                }
            }
        }
        return pts.map { Vec2(MiniMath.hundredths($0.x), MiniMath.hundredths($0.y)) }
    }

    /// `count` points evenly spaced along a polyline.
    public static func resample(_ line: [Vec2], count: Int) -> [Vec2] {
        guard line.count > 1, count > 1 else { return line }
        var lengths = [0.0]
        for i in 1..<line.count { lengths.append(lengths[i - 1] + line[i - 1].distance(to: line[i])) }
        let total = lengths.last!
        guard total > 1e-9 else { return Array(repeating: line[0], count: count) }
        var out: [Vec2] = []
        var seg = 1
        for k in 0..<count {
            let s = total * Double(k) / Double(count - 1)
            while seg < line.count - 1 && lengths[seg] < s { seg += 1 }
            let a = lengths[seg - 1], b = lengths[seg]
            let f = b - a > 1e-12 ? (s - a) / (b - a) : 0
            out.append(line[seg - 1].lerp(to: line[seg], min(1, max(0, f))))
        }
        return out
    }

    /// Distance from `p` to the nearest point of a polyline.
    static func distance(_ p: Vec2, to line: [Vec2]) -> Double {
        guard line.count > 1 else { return line.first.map { $0.distance(to: p) } ?? .infinity }
        var best = Double.infinity
        for i in 1..<line.count {
            let a = line[i - 1], ab = line[i] - a
            let l2 = ab.lengthSquared
            let t = l2 > 1e-12 ? min(1, max(0, (p - a).dot(ab) / l2)) : 0
            best = min(best, p.distance(to: a + ab * t))
        }
        return best
    }

    /// Neatness credit (0…1) for a stroke point `d` from the line.
    static func neatness(atDistance d: Double) -> Double {
        if d <= snugTolerance { return 1 }
        if d >= neatTolerance { return 0 }
        return 1 - (d - snugTolerance) / (neatTolerance - snugTolerance)
    }

    /// 0…100: coverage of the line times the stroke's average neatness.
    public static func score(stroke: [Vec2], path: [Vec2]) -> Double {
        guard stroke.count > 1 else { return 0 }
        let samples = resample(path, count: 60)
        let trace = resample(stroke, count: 60)
        let covered = Double(samples.filter { distance($0, to: stroke) <= coverTolerance }.count) / Double(samples.count)
        let neat = trace.reduce(0) { $0 + neatness(atDistance: distance($1, to: path)) } / Double(trace.count)
        return MiniMath.hundredths(100 * covered * neat)
    }

    mutating func apply(_ input: MiniInput, from player: PlayerID, elapsed: TimeInterval) throws {
        guard order.contains(player) else { throw GameError("You're not in this minigame") }
        guard case let .trace(points) = input else { throw GameError("Trace the line with your finger") }
        let mine = scores[player] ?? []
        guard mine.count < Self.tries else { throw GameError("You've used both tries") }
        guard points.count >= 2, points.count <= Self.maxPoints else { throw GameError("Trace along the line") }
        guard points.allSatisfy({ $0.isFinite && (-0.2...1.2).contains($0.x) && (-0.2...1.2).contains($0.y) }) else {
            throw GameError("Stay on the cake")
        }
        scores[player] = mine + [Self.score(stroke: points, path: path)]
    }

    mutating func remove(_ player: PlayerID) {
        order.removeAll { $0 == player }
        scores[player] = nil
    }

    func isFinished(elapsed: TimeInterval) -> Bool {
        !order.isEmpty && order.allSatisfy { (scores[$0]?.count ?? 0) >= Self.tries }
    }

    func best(_ player: PlayerID) -> Double? { scores[player]?.max() }

    func outcomes() -> [PlayerID: MiniOutcome] {
        var out: [PlayerID: MiniOutcome] = [:]
        for id in order {
            if let b = best(id) {
                out[id] = MiniOutcome(score: b, detail: "\(Int(b.rounded()))% neat", failed: b <= 0)
            } else {
                out[id] = MiniOutcome(score: 0, detail: "No icing piped", failed: true)
            }
        }
        return out
    }

    public struct View: Codable, Sendable, Equatable {
        /// The line as hundredths, flattened `[x0, y0, x1, y1, …]`.
        public var path: [Int]
        public var players: [PlayerID]
        /// Tries used by each of `players`.
        public var tries: [Int]
        /// Best whole-percent score of each of `players` (−1: none yet).
        public var best: [Int]
        enum CodingKeys: String, CodingKey { case path = "l", players = "p", tries = "t", best = "b" }

        public var points: [Vec2] {
            stride(from: 0, to: path.count - 1, by: 2).map { Vec2(Double(path[$0]) / 100, Double(path[$0 + 1]) / 100) }
        }
    }

    func view(elapsed: TimeInterval, final: Bool) -> MiniView {
        .icingTrace(View(path: path.flatMap { [Int(($0.x * 100).rounded()), Int(($0.y * 100).rounded())] },
                         players: order, tries: order.map { scores[$0]?.count ?? 0 },
                         best: order.map { best($0).map { Int($0.rounded()) } ?? -1 }))
    }

    func privateView(for player: PlayerID) -> MiniPrivate? {
        let mine = scores[player] ?? []
        return MiniPrivate(picks: Array(mine.indices), value: mine.max(), done: mine.count >= Self.tries)
    }
}
