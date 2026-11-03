import Foundation
import RealtimeKit

/// Precomputed driving data for one circuit, used by `RacingBot`: a smooth racing line (a sideways offset from
/// the centreline every few units) and the fastest speed the car's physics allows at each point of it.
///
/// Built once per circuit from public data only (the `Track` every phone already has), so a bot never needs the
/// host's state. Pure and deterministic.
public struct RaceLine: Sendable {
    /// Arc length (along the centreline) between samples.
    public let spacing: Double
    /// Lap length along the centreline.
    public let length: Double
    /// Centreline points, every `spacing` units from the start line.
    public let centre: [Vec2]
    /// Unit normals at each sample, pointing to the right of the direction of travel (positive lateral offsets).
    public let normals: [Vec2]
    /// Racing-line offset from the centreline at each sample (positive = right of travel).
    public let offsets: [Double]
    /// Fastest speed (units/s) at each sample: the car's grip-limited turn rate around the racing line's curvature
    /// (`RacePhysics.cornerSpeed`), lowered
    /// ahead of corners so the car can brake down in time. Not capped at the car's top speed (it is up to
    /// `uncappedSpeed` on straights), so a driver can scale it by a cornering margin and still reach top speed
    /// wherever the bend allows.
    public let speedLimit: [Double]

    /// Distance kept between the racing line and the road edge (car radius plus a safety margin).
    public static let edgeMargin: Double = 18
    /// Braking rate the speed profile plans with (well under the car's real brake, so there is slack).
    public static let plannedBraking: Double = 240
    /// The speed limit on a straight (four times the car's top speed: "no limit").
    public static let uncappedSpeed: Double = RacePhysics.params.maxSpeed * 4

    /// The line for every circuit, indexed like `RaceTracks.all` (computed on first use, thread-safe).
    public static let all: [RaceLine] = RaceTracks.all.map { RaceLine(track: $0.track) }

    /// The line for classic circuit `id` (wrapping out-of-range ids like `RaceTracks.info`).
    public static func line(_ id: Int) -> RaceLine {
        let n = all.count
        return all[((id % n) + n) % n]
    }

    /// The line for any circuit. A generated circuit's line is computed on first use (a few milliseconds) and
    /// cached.
    public static func line(_ id: RaceTrackID) -> RaceLine {
        switch id {
        case let .classic(index): return line(index)
        case .generated: return generatedCache.value(for: id) { RaceLine(track: RaceTracks.track(id)) }
        }
    }

    private static let generatedCache = TrackCache<RaceLine>(capacity: 8)

    /// Computes the racing line of `track`: an elastic band pulled tight (mostly minimum curvature, partly
    /// shortest path) inside the road, then a speed profile from its curvature and the car's limits.
    public init(track: Track, spacing: Double = 15, iterations: Int = 500) {
        let length = max(track.length, 1)
        let n = max(16, Int((length / max(spacing, 1)).rounded()))
        let ds = length / Double(n)
        self.spacing = ds
        self.length = length
        let centre = (0..<n).map { track.point(atDistance: Double($0) * ds) }
        func wrap(_ i: Int) -> Int { ((i % n) + n) % n }
        let normals = (0..<n).map { i -> Vec2 in
            let dir = (centre[wrap(i + 1)] - centre[wrap(i - 1)]).normalized
            return (dir == .zero ? Vec2.unitX : dir).perpendicular
        }
        // How far the line may move off the centre at each sample: the road minus the margin, and never past the
        // centre of a tight bend (where offset points would fold over each other).
        let roadLimit = max(0, track.halfWidth - Self.edgeMargin)
        let limits = (0..<n).map { i -> Double in
            let k = Self.curvature(centre[wrap(i - 2)], centre[i], centre[wrap(i + 2)])
            return k > 1e-9 ? min(roadLimit, 0.8 / k) : roadLimit
        }

        var offsets = [Double](repeating: 0, count: n)
        var points = centre
        let curvatureMix = 0.75
        for _ in 0..<max(0, iterations) {
            for i in 0..<n {
                let pm = points[wrap(i - 1)], pp = points[wrap(i + 1)]
                let pmm = points[wrap(i - 2)], ppp = points[wrap(i + 2)]
                let shortest = (pm + pp) * 0.5
                let smoothest = ((pm + pp) * 4 - (pmm + ppp)) / 6
                let target = shortest * (1 - curvatureMix) + smoothest * curvatureMix
                let desired = (target - centre[i]).dot(normals[i])
                let next = offsets[i] + 0.6 * (desired - offsets[i])
                offsets[i] = min(max(next, -limits[i]), limits[i])
                points[i] = centre[i] + normals[i] * offsets[i]
            }
        }

        // Speed profile: the turn-rate limit around each point, then a backward braking pass (twice round the
        // loop so the wrap at the start line is covered).
        var limit = (0..<n).map { i -> Double in
            let k = Self.curvature(points[wrap(i - 2)], points[i], points[wrap(i + 2)])
            return min(Self.uncappedSpeed, RacePhysics.cornerSpeed(curvature: k))
        }
        for pass in 0..<(2 * n) {
            let i = wrap(-pass - 1)
            let next = limit[wrap(i + 1)]
            limit[i] = min(limit[i], (next * next + 2 * Self.plannedBraking * ds).squareRoot())
        }

        self.centre = centre
        self.normals = normals
        self.offsets = offsets
        self.speedLimit = limit
    }

    /// Curvature (1 / radius) of the circle through three points; 0 when they are in a line.
    static func curvature(_ a: Vec2, _ b: Vec2, _ c: Vec2) -> Double {
        let ab = (b - a).length, bc = (c - b).length, ca = (a - c).length
        let product = ab * bc * ca
        guard product > 1e-9 else { return 0 }
        return abs((b - a).cross(c - a)) * 2 / product
    }

    // MARK: Lookup (linear interpolation, wrapping round the lap)

    private func locate(_ distance: Double) -> (i: Int, j: Int, t: Double) {
        let n = centre.count
        var d = distance.truncatingRemainder(dividingBy: length)
        if d < 0 { d += length }
        if !d.isFinite { d = 0 }
        let x = d / spacing
        let i = min(Int(x), n - 1)
        return (i, (i + 1) % n, x - Double(i))
    }

    /// Racing-line offset from the centreline at centreline distance `distance`.
    public func offset(atDistance distance: Double) -> Double {
        let (i, j, t) = locate(distance)
        return offsets[i] + (offsets[j] - offsets[i]) * t
    }

    /// Speed limit at centreline distance `distance`.
    public func speedLimit(atDistance distance: Double) -> Double {
        let (i, j, t) = locate(distance)
        return speedLimit[i] + (speedLimit[j] - speedLimit[i]) * t
    }

    /// The point at centreline distance `distance`, shifted `lateral` units to the right of travel.
    public func point(atDistance distance: Double, lateral: Double) -> Vec2 {
        let (i, j, t) = locate(distance)
        let c = centre[i].lerp(to: centre[j], t)
        let nrm = normals[i].lerp(to: normals[j], t).normalized
        return c + nrm * lateral
    }

    /// Unit right-hand normal at centreline distance `distance`.
    public func normal(atDistance distance: Double) -> Vec2 {
        let (i, j, t) = locate(distance)
        return normals[i].lerp(to: normals[j], t).normalized
    }

    /// The racing line's point at centreline distance `distance`.
    public func racingPoint(atDistance distance: Double) -> Vec2 {
        point(atDistance: distance, lateral: offset(atDistance: distance))
    }

    /// Theoretical lap time following the line at its speed limit with a flying start (a lower bound for any
    /// driver of this car on this line).
    public var idealLapTime: Double {
        var time = 0.0
        for i in centre.indices {
            let j = (i + 1) % centre.count
            let a = racingPoint(atDistance: Double(i) * spacing), b = racingPoint(atDistance: Double(j) * spacing)
            time += a.distance(to: b) / max(1, min(speedLimit[i], speedLimit[j], RacePhysics.params.maxSpeed))
        }
        return time
    }
}
