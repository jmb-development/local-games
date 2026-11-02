import Foundation
import RealtimeKit

/// Which circuit a race is on: one of the hand-made classics or a procedurally generated one.
///
/// The id rides on every public view as one integer (key `"tr"`); the circuit itself follows in pieces
/// (`RaceCircuit`), so a phone never has to trust its own build to match the host's. A classic id is sent as itself
/// (`0...`), a generated seed `s` as `-1 - s`. An integer literal means a classic id, so `trackID: 1` still reads
/// naturally.
public enum RaceTrackID: Hashable, Sendable, Codable, ExpressibleByIntegerLiteral, CustomStringConvertible {
    /// A hand-authored circuit, indexed into `RaceTracks.all` (out-of-range ids wrap).
    case classic(Int)
    /// A circuit built by `TrackGenerator` from `seed`.
    case generated(seed: UInt32)

    public init(integerLiteral value: Int) { self = .classic(value) }

    /// The single integer this id is sent as.
    public var wireValue: Int {
        switch self {
        case let .classic(id):
            let n = RaceTracks.count
            return ((id % n) + n) % n
        case let .generated(seed):
            return -1 - Int(seed)
        }
    }

    /// The id a wire integer stands for (the inverse of `wireValue`; any integer decodes to some valid id).
    public init(wireValue v: Int) {
        self = v >= 0 ? .classic(v) : .generated(seed: UInt32(clamping: -1 - v))
    }

    public init(from decoder: Decoder) throws {
        self.init(wireValue: try decoder.singleValueContainer().decode(Int.self))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(wireValue)
    }

    public var isGenerated: Bool {
        if case .generated = self { return true }
        return false
    }

    public var description: String {
        switch self {
        case let .classic(id): return "classic \(id)"
        case let .generated(seed): return "generated \(seed)"
        }
    }
}

// MARK: - Generator

/// Builds closed circuits from a seed.
///
/// Recipe: control points on a perturbed, stretched ring (with a few points pulled inward to make dents), then
/// per-edge features (a dead-straight run, an S-shaped chicane or a kink), smoothed with a centripetal Catmull-Rom
/// spline, scaled to a lap length, resampled every ~30 units, and turned so the start/finish line sits on the
/// longest straight. The result is checked against the constraints below; a candidate that fails is thrown away
/// and the next sub-seed is tried.
///
/// Constraints (`violations(of:)`):
/// - lap length in `lengthRange` (about 1-2 minutes for a 3-lap race at middling skill),
/// - centreline radius never below `minRadius` (the car's tightest circle at top speed is about 94),
/// - parts of the lap more than `separationAlong` apart along the road stay at least `separation` apart in
///   space (segment to segment), so roads never cross, never touch, and the grass and barriers of one section
///   never reach another,
/// - a straight of at least `startStraight` for the starting grid, a longest straight of at least
///   `minLongestStraight`, and at most `maxHairpins` hairpins.
///
/// Deterministic on every device: the randomness is integer SplitMix, angles use `DeterministicTrig` (plain
/// arithmetic, no platform maths library), and the geometry only uses `+ - * /` and square roots, which IEEE 754
/// rounds identically everywhere. So host and clients rebuild bit-identical tracks from the seed alone.
public enum TrackGenerator {
    /// Allowed lap length.
    public static let lengthRange: ClosedRange<Double> = 4300...6800
    /// Smallest centreline radius allowed anywhere.
    public static let minRadius: Double = 105
    /// How far from the road (centre to centre) a car can be before the barrier stops it.
    public static let reach: Double = RaceTracks.halfWidth + RacePhysics.grassWidth
    /// Sections further apart than this along the lap count as different parts of the circuit...
    public static let separationAlong: Double = reach * 4
    /// ...and must be at least this far apart in space.
    public static let separation: Double = reach * 2 + 20
    /// Length of low-curvature road needed around the start line (grid behind it plus a run to the first corner).
    public static let startStraight: Double = 390
    /// Most hairpins on one circuit.
    public static let maxHairpins = 2
    /// Spacing of the generated centreline points.
    public static let spacing: Double = 30
    /// Candidates tried before giving up on a seed (it never happens in practice; see the tests).
    public static let maxAttempts = 400
    /// Every circuit has at least one straight this long, where cars can run flat out and overtake.
    public static let minLongestStraight: Double = 520

    /// A generated centreline and how many candidates it took.
    public struct Output: Sendable {
        /// The closed centreline, starting at the start/finish line, in driving order.
        public var points: [Vec2]
        /// Candidates tried (1 = the first one passed).
        public var attempts: Int
        /// True when no candidate passed and the safe fallback ring was used.
        public var usedFallback: Bool
    }

    /// The centreline for `seed` (cached callers should use `RaceTracks.info(.generated(seed:))`).
    public static func generate(seed: UInt32) -> Output {
        let style = self.style(seed: seed)
        for attempt in 0..<maxAttempts {
            var rng = TrackRandom(seed: UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 ^ UInt64(attempt) &* 0xD1B5_4A32_D192_ED03)
            if let points = candidate(&rng, style: style), violations(of: points).isEmpty {
                return Output(points: points, attempts: attempt + 1, usedFallback: false)
            }
        }
        return Output(points: fallback(seed: seed), attempts: maxAttempts, usedFallback: true)
    }

    // MARK: Candidates

    /// How busy the circuit for `seed` is, 0 (a calm, flowing loop) ... 1 (packed with features). Fixed per seed,
    /// so every retry of a seed keeps its character.
    static func style(seed: UInt32) -> Double {
        var rng = TrackRandom(seed: UInt64(seed) ^ 0x57A7_1E00_D1CE_0001)
        // Skewed toward calm (mean 1/3 instead of 1/2): a chill game on a call should mostly get flowing
        // circuits with room to overtake, with the busy ones as the occasional challenge. Plain arithmetic only,
        // so every device agrees.
        let u = rng.unit()
        return u * u
    }

    /// One candidate centreline (before validation) with busyness `style` (see `style(seed:)`), or nil if it has
    /// no room for a start straight.
    static func candidate(_ rng: inout TrackRandom, style: Double = 0.5) -> [Vec2]? {
        let twoPi = DeterministicTrig.twoPi
        func lerp(_ calm: Double, _ busy: Double) -> Double { calm + (busy - calm) * style }
        let n = rng.int(7...(8 + Int((style * 5).rounded())))
        let aspect = rng.double(0.5...1.0)
        let (rs, rc) = DeterministicTrig.sinCos(rng.double(0...twoPi))
        func rotate(_ p: Vec2) -> Vec2 { Vec2(p.x * rc - p.y * rs, p.x * rs + p.y * rc) }

        // A wobbly ring, driven with the angle increasing (clockwise on a y-down screen).
        var ring: [Vec2] = []
        for i in 0..<n {
            let theta = (Double(i) + rng.double(-0.28...0.28)) / Double(n) * twoPi
            let r = rng.double(lerp(0.9, 0.76)...lerp(1.06, 1.14))
            let (s, c) = DeterministicTrig.sinCos(theta)
            ring.append(rotate(Vec2(c * r, s * r * aspect)))
        }
        // Dents: points pulled toward the middle make bean shapes, sharp bends and the odd hairpin.
        for _ in 0..<rng.int(0...(style < 0.35 ? 0 : style < 0.7 ? 1 : 2)) {
            let i = rng.int(0...(n - 1))
            ring[i] = ring[i] * rng.double(0.35...0.65)
        }

        // Features along each edge.
        var control: [Vec2] = []
        var chicanes = 0
        for i in 0..<n {
            let a = ring[i], b = ring[(i + 1) % n]
            control.append(a)
            let d = b - a
            let len = d.length
            guard len > 1e-6 else { continue }
            let side = d.perpendicular / len
            let roll = rng.unit()
            let straightOdds = lerp(0.34, 0.2), chicaneOdds = lerp(0.03, 0.22), kinkOdds = lerp(0.08, 0.26)
            if roll < straightOdds, len > 0.3 {
                // Straight: extra points on the chord keep the middle of the edge dead straight.
                control.append(a + d * 0.3)
                control.append(a + d * 0.7)
            } else if roll < straightOdds + chicaneOdds, chicanes < 2, len > 0.38 {
                // Chicane: a quick left-right (or right-left) wiggle.
                chicanes += 1
                let w = len * rng.double(0.1...0.16) * (rng.chance(0.5) ? 1 : -1)
                control.append(a + d * 0.36 + side * w)
                control.append(a + d * 0.64 - side * w)
            } else if roll < straightOdds + chicaneOdds + kinkOdds {
                // Kink: the edge bows in or out.
                control.append(a + d * 0.5 + side * (len * rng.double(-0.22...0.22)))
            }
        }

        // Smooth, scale to a lap length, resample evenly.
        var dense = centripetalCatmullRom(control, samplesPerSegment: 40)
        guard dense.count >= 8 else { return nil }
        let rawLength = closedLength(dense)
        guard rawLength > 1e-6 else { return nil }
        let target = rng.double(4700...6300)
        dense = dense.map { $0 * (target / rawLength) }
        var count = Int((closedLength(dense) / spacing).rounded())
        guard count >= 40 else { return nil }
        var points = Polyline(dense, closed: true).sample(count: count)
        // Ease bends that came out too tight, then restore the lap length.
        points = relaxed(points, toRadius: minRadius * 1.08)
        let relaxedLength = closedLength(points)
        points = points.map { $0 * (target / relaxedLength) }
        let poly = Polyline(points, closed: true)
        count = Int((poly.length / spacing).rounded())
        points = poly.sample(count: count)
        if rng.chance(0.5) { points.reverse() }   // half the circuits run the other way round

        // Start on the longest gentle stretch, far enough along it to fit the grid behind the line.
        let k = curvatures(points)
        guard let run = longestRun(k, below: 1 / 700) else { return nil }
        let ds = poly.length / Double(count)
        let runLength = Double(run.count) * ds
        guard runLength >= startStraight else { return nil }
        let behind = min(max(runLength * 0.6, 240), runLength - 150)
        let start = (run.start + Int((behind / ds).rounded())) % points.count
        return Array(points[start...] + points[..<start])
    }

    /// Smooths only around bends tighter than `radius`: each pass pulls every point near a too-tight spot toward
    /// its neighbours (strongest at the spot, fading over a few points), so gentle bends, straights and wiggles
    /// elsewhere keep their shape. Re-spaces the points evenly every few passes.
    static func relaxed(_ input: [Vec2], toRadius radius: Double, maxPasses: Int = 600) -> [Vec2] {
        var points = input
        let n = points.count
        guard n >= 8 else { return points }
        let reachPoints = 5
        for pass in 0..<maxPasses {
            var weight = [Double](repeating: 0, count: n)
            var tight = false
            for i in 0..<n {
                let k1 = abs(curvature(points[(i + n - 1) % n], points[i], points[(i + 1) % n]))
                let k2 = abs(curvature(points[(i + n - 2) % n], points[i], points[(i + 2) % n]))
                guard max(k1, k2) * radius > 1 else { continue }
                tight = true
                for d in -reachPoints...reachPoints {
                    let j = ((i + d) % n + n) % n
                    weight[j] = max(weight[j], 1 - Double(abs(d)) / Double(reachPoints + 1))
                }
            }
            guard tight else { break }
            var next = points
            for i in 0..<n where weight[i] > 0 {
                let mid = (points[(i + n - 1) % n] + points[(i + 1) % n]) * 0.5
                next[i] = points[i] + (mid - points[i]) * (0.5 * weight[i])
            }
            points = next
            if pass % 8 == 7 { points = Polyline(points, closed: true).sample(count: n) }
        }
        return Polyline(points, closed: true).sample(count: n)
    }

    /// A safe circuit for a seed that never produced a valid candidate: a stretched ring with no features.
    static func fallback(seed: UInt32) -> [Vec2] {
        // Two 1400-unit straights joined by 500-radius half circles (about 5940 units), starting mid-straight.
        let straight = 1400.0, r = 500.0
        var outline: [Vec2] = []
        for i in 0..<20 { outline.append(Vec2(Double(i) * straight / 20 - straight / 2, -r)) }
        for i in 0..<52 {
            let (s, c) = DeterministicTrig.sinCos(Double(i) / 52 * DeterministicTrig.twoPi / 2)
            outline.append(Vec2(straight / 2 + s * r, -c * r))
        }
        for i in 0..<20 { outline.append(Vec2(straight / 2 - Double(i) * straight / 20, r)) }
        for i in 0..<52 {
            let (s, c) = DeterministicTrig.sinCos(Double(i) / 52 * DeterministicTrig.twoPi / 2)
            outline.append(Vec2(-straight / 2 - s * r, c * r))
        }
        let poly = Polyline(outline, closed: true)
        let points = poly.sample(count: Int((poly.length / spacing).rounded()))
        let start = 25   // about 750 units along the top straight
        return Array(points[start...] + points[..<start])
    }

    // MARK: Validation

    /// Every constraint `points` breaks (empty when it is a valid circuit). Expects evenly spaced points.
    public static func violations(of points: [Vec2]) -> [String] {
        let n = points.count
        guard n >= 40 else { return ["too few points"] }
        var problems: [String] = []
        let length = closedLength(points)
        if !lengthRange.contains(length) { problems.append("length \(Int(length))") }
        let radius = minimumRadius(points)
        if radius < minRadius { problems.append("radius \(Int(radius))") }
        let k = curvatures(points)
        // The start line sits on a straight with room for the grid behind it.
        let ds = length / Double(n)
        let behind = Int((240 / ds).rounded(.up)), ahead = Int((140 / ds).rounded(.up))
        if (-behind...ahead).contains(where: { abs(k[(($0 % n) + n) % n]) >= 1 / 700 }) {
            problems.append("no start straight")
        }
        if problems.isEmpty {   // the expensive checks only for otherwise good candidates
            let stats = TrackStats(points: points)
            if stats.hairpins > maxHairpins { problems.append("\(stats.hairpins) hairpins") }
            if stats.longestStraight < minLongestStraight { problems.append("longest straight \(Int(stats.longestStraight))") }
            let gap = closestApproach(points)
            if gap < separation { problems.append("sections \(Int(gap)) apart") }
        }
        return problems
    }

    /// The smallest distance between two segments that are more than `separationAlong` apart along the lap
    /// (0 when the road crosses itself).
    public static func closestApproach(_ points: [Vec2]) -> Double {
        let n = points.count
        guard n >= 3 else { return .infinity }
        var along = [Double](repeating: 0, count: n + 1)
        for i in 0..<n { along[i + 1] = along[i] + points[i].distance(to: points[(i + 1) % n]) }
        let length = along[n]
        var best = Double.infinity
        for i in 0..<n {
            let a = points[i], b = points[(i + 1) % n]
            for j in (i + 1)..<n {
                var gap = abs(along[j] - along[i])
                gap = min(gap, length - gap)
                guard gap > separationAlong else { continue }
                let c = points[j], d = points[(j + 1) % n]
                // Cheap reject: segments are short, so far-apart endpoints mean far-apart segments.
                guard a.distanceSquared(to: c) < (best + 200) * (best + 200) else { continue }
                best = min(best, segmentDistance(a, b, c, d))
            }
        }
        return best
    }

    /// Smallest radius of the circle through each point and its neighbours one and two points away.
    public static func minimumRadius(_ points: [Vec2]) -> Double {
        let n = points.count
        var worst = 0.0
        for i in 0..<n {
            let k1 = abs(curvature(points[(i + n - 1) % n], points[i], points[(i + 1) % n]))
            let k2 = abs(curvature(points[(i + n - 2) % n], points[i], points[(i + 2) % n]))
            worst = max(worst, k1, k2)
        }
        return worst > 0 ? 1 / worst : .infinity
    }

    // MARK: Geometry helpers

    /// Signed curvature at each point (circle through the points two either side; positive turns right of travel
    /// on a y-down screen, i.e. clockwise).
    static func curvatures(_ points: [Vec2]) -> [Double] {
        let n = points.count
        return (0..<n).map { curvature(points[(($0 - 2) % n + n) % n], points[$0], points[($0 + 2) % n]) }
    }

    /// Signed curvature of the circle through `a`, `b`, `c`; 0 when they are in a line.
    static func curvature(_ a: Vec2, _ b: Vec2, _ c: Vec2) -> Double {
        let product = (b - a).length * (c - b).length * (a - c).length
        guard product > 1e-12 else { return 0 }
        return 2 * (b - a).cross(c - a) / product
    }

    /// The longest cyclic run of points whose curvature magnitude stays under `limit`.
    static func longestRun(_ k: [Double], below limit: Double) -> (start: Int, count: Int)? {
        let n = k.count
        guard let breakAt = k.firstIndex(where: { abs($0) >= limit }) else { return (0, n) }
        var best: (start: Int, count: Int)?
        var runStart: Int?
        for step in 1...n {
            let i = (breakAt + step) % n
            if abs(k[i]) < limit {
                if runStart == nil { runStart = step }
            } else if let s = runStart {
                let count = step - s
                if count > (best?.count ?? 0) { best = ((breakAt + s) % n, count) }
                runStart = nil
            }
        }
        return best
    }

    static func closedLength(_ points: [Vec2]) -> Double {
        var total = 0.0
        for i in points.indices { total += points[i].distance(to: points[(i + 1) % points.count]) }
        return total
    }

    static func segmentDistance(_ a: Vec2, _ b: Vec2, _ c: Vec2, _ d: Vec2) -> Double {
        let d1 = (b - a).cross(c - a), d2 = (b - a).cross(d - a)
        let d3 = (d - c).cross(a - c), d4 = (d - c).cross(b - c)
        if (d1 > 0) != (d2 > 0), (d3 > 0) != (d4 > 0), d1 != 0, d2 != 0, d3 != 0, d4 != 0 { return 0 }
        return min(pointSegment(a, c, d), pointSegment(b, c, d), pointSegment(c, a, b), pointSegment(d, a, b))
    }

    static func pointSegment(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> Double {
        let ab = b - a
        let l2 = ab.lengthSquared
        guard l2 > 0 else { return p.distance(to: a) }
        let t = min(max((p - a).dot(ab) / l2, 0), 1)
        return p.distance(to: a + ab * t)
    }

    /// Samples a closed centripetal Catmull-Rom spline through `control` (which, unlike the uniform kind, never
    /// overshoots into loops when control points are unevenly spaced). Starts exactly at `control[0]`.
    static func centripetalCatmullRom(_ control: [Vec2], samplesPerSegment: Int) -> [Vec2] {
        let n = control.count
        guard n >= 4 else { return control }
        func knot(_ a: Vec2, _ b: Vec2) -> Double { max(a.distance(to: b).squareRoot(), 1e-6) }
        func mix(_ p: Vec2, _ q: Vec2, _ t0: Double, _ t1: Double, _ t: Double) -> Vec2 {
            p * ((t1 - t) / (t1 - t0)) + q * ((t - t0) / (t1 - t0))
        }
        var out: [Vec2] = []
        out.reserveCapacity(n * samplesPerSegment)
        for i in 0..<n {
            let p0 = control[(i + n - 1) % n], p1 = control[i], p2 = control[(i + 1) % n], p3 = control[(i + 2) % n]
            let t0 = 0.0, t1 = t0 + knot(p0, p1), t2 = t1 + knot(p1, p2), t3 = t2 + knot(p2, p3)
            for s in 0..<samplesPerSegment {
                let t = t1 + (t2 - t1) * Double(s) / Double(samplesPerSegment)
                let a1 = mix(p0, p1, t0, t1, t), a2 = mix(p1, p2, t1, t2, t), a3 = mix(p2, p3, t2, t3, t)
                let b1 = mix(a1, a2, t0, t2, t), b2 = mix(a2, a3, t1, t3, t)
                out.append(mix(b1, b2, t1, t2, t))
            }
        }
        return out
    }
}

// MARK: - Analysis

/// What a circuit is like: its corners, straights and a difficulty estimate from its curvature. Works for any
/// track (classic or generated); the centreline is resampled evenly first.
public struct TrackStats: Hashable, Sendable {
    /// Lap length.
    public var length: Double
    /// Smallest centreline radius.
    public var minRadius: Double
    /// Bends (each run of curvature tighter than a 500-unit radius one way).
    public var corners: Int
    /// Bends of 125 degrees or more with a radius under 260.
    public var hairpins: Int
    /// Quick left-right (or right-left) pairs.
    public var chicanes: Int
    /// Long, open bends (radius 220 or more all the way through).
    public var sweepers: Int
    /// Straights of 300 units or more.
    public var straights: Int
    /// The longest straight.
    public var longestStraight: Double
    /// Total turning per lap in radians (2 pi for a plain loop; wiggles add more).
    public var totalTurning: Double
    /// 0 (gentle) ... 1 (twisty), from how much and how tightly the road turns.
    public var difficulty: Double

    /// Difficulty at which a circuit counts as "Medium" (Sunny Oval is about 0.1, Loop Valley 0.4).
    public static let mediumFrom = 0.38
    /// Difficulty at which a circuit counts as "Tricky" (Chicane Park is about 0.5).
    public static let trickyFrom = 0.72

    /// "Easy", "Medium" or "Tricky".
    public var difficultyLabel: String {
        difficulty < Self.mediumFrom ? "Easy" : difficulty < Self.trickyFrom ? "Medium" : "Tricky"
    }

    /// A one-line description for the countdown, e.g. "Medium · 1 hairpin · 2 chicanes".
    public var summary: String {
        var parts = [difficultyLabel]
        func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        if hairpins > 0 { parts.append(plural(hairpins, "hairpin")) }
        if chicanes > 0 { parts.append(plural(chicanes, "chicane")) }
        if hairpins == 0 && chicanes == 0 { parts.append(plural(corners, "bend")) }
        return parts.joined(separator: " · ")
    }

    public init(track: Track) {
        let count = max(40, Int((track.length / TrackGenerator.spacing).rounded()))
        self.init(points: track.centerline.sample(count: count))
    }

    /// Stats of a closed centreline given as evenly spaced points.
    public init(points: [Vec2]) {
        let n = points.count
        let length = TrackGenerator.closedLength(points)
        let ds = length / Double(max(n, 1))
        let k = TrackGenerator.curvatures(points)
        self.length = length
        minRadius = TrackGenerator.minimumRadius(points)
        totalTurning = k.reduce(0) { $0 + abs($1) } * ds

        // Corners: runs of one sign tighter than the threshold (cyclic, starting just after a quiet point).
        struct Bend { var start: Int; var end: Int; var turn: Double; var peak: Double }
        let cornerK = 1 / 500.0
        var bends: [Bend] = []
        if n > 0, let quiet = k.firstIndex(where: { abs($0) < cornerK }) {
            var current: Bend?
            for step in 1...n {
                let i = quiet + step
                let ki = k[i % n]
                if abs(ki) >= cornerK, current.map({ ($0.turn > 0) == (ki > 0) }) ?? true {
                    if current == nil { current = Bend(start: i, end: i, turn: 0, peak: 0) }
                    current!.end = i
                    current!.turn += ki * ds
                    current!.peak = max(current!.peak, abs(ki))
                } else {
                    if let c = current { bends.append(c) }
                    current = abs(ki) >= cornerK ? Bend(start: i, end: i, turn: ki * ds, peak: abs(ki)) : nil
                }
            }
            if let c = current { bends.append(c) }
        }
        // Ignore wisps that barely turn.
        bends = bends.filter { abs($0.turn) > 0.2 }
        corners = bends.count
        hairpins = bends.filter { abs($0.turn) >= 2.18 && 1 / $0.peak < 260 }.count
        sweepers = bends.filter { 1 / $0.peak >= 220 }.count
        var chicanes = 0
        var i = 0
        while i < bends.count {
            let a = bends[i], b = bends[(i + 1) % bends.count]
            let gap = Double(((b.start - a.end) % n + n) % n) * ds
            if bends.count > 1, (a.turn > 0) != (b.turn > 0), gap <= 150, abs(a.turn) < 1.5, abs(b.turn) < 1.5 {
                chicanes += 1
                i += 2
            } else {
                i += 1
            }
        }
        self.chicanes = chicanes

        // Straights.
        var straightLengths: [Double] = []
        if n > 0, let bent = k.firstIndex(where: { abs($0) >= 1 / 1500.0 }) {
            var run = 0
            for step in 1...n {
                if abs(k[(bent + step) % n]) < 1 / 1500.0 { run += 1 } else {
                    if run > 0 { straightLengths.append(Double(run) * ds) }
                    run = 0
                }
            }
        } else if n > 0 {
            straightLengths = [length]
        }
        straights = straightLengths.filter { $0 >= 300 }.count
        longestStraight = straightLengths.max() ?? 0

        // Difficulty: turning per 1000 units of road, how much of it is in tight bends, and the tightest radius.
        let density = totalTurning / max(length / 1000, 1e-9)
        let tightTurning = bends.filter { 1 / $0.peak < 180 }.reduce(0) { $0 + abs($1.turn) }
        let wiggle = min(max((density - 1.2) / 1.6, 0), 1)
        let tight = min(tightTurning / 9, 1)
        let sharp = min(max((260 - minRadius) / 170, 0), 1)
        difficulty = min(max(0.45 * wiggle + 0.35 * tight + 0.2 * sharp, 0), 1)
    }
}

// MARK: - Names

/// Friendly generated names, e.g. "Maple Hollow Raceway". The first word picks the HUD symbol; the last word
/// follows the circuit's character (open speedways, twisty circuits).
enum TrackNames {
    static let themes: [(word: String, symbol: String)] = [
        ("Maple", "leaf.fill"), ("Comet", "sparkles"), ("Thunder", "bolt.fill"), ("Frosty", "snowflake"),
        ("Ember", "flame.fill"), ("Moonbeam", "moon.stars.fill"), ("Breezy", "wind"), ("Harbour", "sailboat.fill"),
        ("Rabbit", "hare.fill"), ("Turtle", "tortoise.fill"), ("Bluebird", "bird.fill"), ("Raindrop", "drop.fill"),
        ("Starlight", "star.fill"), ("Sunset", "sun.horizon.fill"), ("Cloudy", "cloud.sun.fill"),
        ("Goldfish", "fish.fill"), ("Pebble", "circle.hexagongrid.fill"), ("Rainbow", "rainbow"),
        ("Pine", "tree.fill"), ("Bumblebee", "ladybug.fill"), ("Lantern", "lightbulb.fill"), ("Rocket", "airplane"),
        ("Clover", "leaf.circle.fill"), ("Snowy", "cloud.snow.fill"),
    ]
    static let places = [
        "Ridge", "Hollow", "Bay", "Canyon", "Meadow", "Hills", "Lakes", "Woods", "Dunes", "Cove", "Fields", "Peak",
        "Marsh", "Springs", "Glen", "Point",
    ]
    static let gentle = ["Speedway", "Ring", "Raceway", "Loop"]
    static let medium = ["Circuit", "Raceway", "Park", "Grand Prix"]
    static let twisty = ["Twists", "Circuit", "Wiggle", "Grand Prix"]

    /// The name and SF Symbol for generated seed `seed`, given the circuit's `stats`.
    static func name(seed: UInt32, stats: TrackStats) -> (name: String, symbol: String) {
        var rng = TrackRandom(seed: UInt64(seed) ^ 0x5EED_0F_7A_C3_5A)
        let theme = themes[rng.int(0...(themes.count - 1))]
        let place = places[rng.int(0...(places.count - 1))]
        let kinds = stats.difficulty < TrackStats.mediumFrom ? gentle
            : stats.difficulty < TrackStats.trickyFrom ? medium : twisty
        let kind = kinds[rng.int(0...(kinds.count - 1))]
        return ("\(theme.word) \(place) \(kind)", theme.symbol)
    }
}

// MARK: - Deterministic helpers

/// SplitMix64 with integer-only conversions, so the same seed gives the same numbers on every device and every
/// Swift version (unlike `Double.random(in:using:)`, whose algorithm is not guaranteed).
struct TrackRandom {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in `[0, 1)`.
    mutating func unit() -> Double { Double(next() >> 11) * 0x1p-53 }

    mutating func double(_ range: ClosedRange<Double>) -> Double {
        range.lowerBound + (range.upperBound - range.lowerBound) * unit()
    }

    mutating func int(_ range: ClosedRange<Int>) -> Int {
        range.lowerBound + Int(next() % UInt64(range.count))
    }

    mutating func chance(_ p: Double) -> Bool { unit() < p }
}

/// Sine and cosine from plain arithmetic (range reduction, a Taylor polynomial and two angle doublings), so the
/// generator never depends on a platform's maths library. Accurate to about 1e-15, which is plenty for geometry.
enum DeterministicTrig {
    static let twoPi = 6.283185307179586

    static func sinCos(_ x: Double) -> (sin: Double, cos: Double) {
        guard x.isFinite else { return (0, 1) }
        let r = x - (x / twoPi).rounded() * twoPi            // [-pi, pi]
        let h = r / 4                                        // [-pi/4, pi/4]
        let h2 = h * h
        var s = h, c = 1.0
        var termS = h, termC = 1.0
        for k in 1...9 {
            let a = Double(2 * k), b = Double(2 * k + 1)
            termS *= -h2 / (a * b)
            termC *= -h2 / ((a - 1) * a)
            s += termS
            c += termC
        }
        for _ in 0..<2 {   // double the angle twice
            (s, c) = (2 * s * c, c * c - s * s)
        }
        return (s, c)
    }
}
