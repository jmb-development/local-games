import Foundation

/// The nearest point on a `Polyline` (or `Track`) to some query point.
public struct PathProjection: Hashable, Sendable {
    /// The nearest point on the path.
    public var point: Vec2
    /// Index of the segment containing `point` (segment `i` runs from `points[i]` to the next point).
    public var segmentIndex: Int
    /// Position of `point` within its segment, `0...1`.
    public var t: Double
    /// Arc length from the path's start to `point`. In `[0, length)` for closed paths, `[0, length]` for open ones.
    public var distanceAlong: Double
    /// Distance from the query point to `point`.
    public var distance: Double

    /// Creates a projection.
    public init(point: Vec2, segmentIndex: Int, t: Double, distanceAlong: Double, distance: Double) {
        self.point = point
        self.segmentIndex = segmentIndex
        self.t = t
        self.distanceAlong = distanceAlong
        self.distance = distance
    }
}

/// An open or closed chain of line segments with precomputed arc lengths.
///
/// A closed polyline joins its last point back to the first; if you pass the first point again at the end it is
/// dropped. An empty polyline behaves like a single point at the origin; one point is a single point.
/// Codable as `{"points": [[x, y], …], "closed": Bool}`.
public struct Polyline: Hashable, Sendable {
    /// The vertices, in order.
    public let points: [Vec2]
    /// Whether the last vertex connects back to the first.
    public let isClosed: Bool
    /// Total arc length.
    public let length: Double
    /// `cumulative[i]` = arc length at the start of segment `i`; one extra trailing element equal to `length`.
    private let cumulative: [Double]

    /// Creates a polyline through `points`; `closed` joins the end back to the start.
    public init(_ points: [Vec2], closed: Bool = false) {
        var pts = points
        if closed, pts.count > 1, pts.first == pts.last { pts.removeLast() }
        self.points = pts
        self.isClosed = closed
        let segs = Polyline.segmentCount(pointCount: pts.count, closed: closed)
        var cum: [Double] = [0]
        cum.reserveCapacity(segs + 1)
        var total = 0.0
        for i in 0..<segs {
            total += pts[i].distance(to: pts[(i + 1) % pts.count])
            cum.append(total)
        }
        self.cumulative = cum
        self.length = total
    }

    private static func segmentCount(pointCount n: Int, closed: Bool) -> Int {
        guard n >= 2 else { return 0 }
        return closed ? n : n - 1
    }

    /// Number of segments (`points.count` when closed, `points.count − 1` when open; 0 with fewer than 2 points).
    public var segmentCount: Int { cumulative.count - 1 }

    /// Endpoints of segment `index` (wrapped into range for closed paths, clamped for open ones).
    public func segment(_ index: Int) -> (a: Vec2, b: Vec2) {
        guard segmentCount > 0 else { let p = points.first ?? .zero; return (p, p) }
        let i = normalizedSegmentIndex(index)
        return (points[i], points[(i + 1) % points.count])
    }

    /// Arc length at the start of segment `index` (wrapped/clamped like `segment(_:)`).
    public func distanceAlong(atSegmentStart index: Int) -> Double {
        guard segmentCount > 0 else { return 0 }
        return cumulative[normalizedSegmentIndex(index)]
    }

    private func normalizedSegmentIndex(_ index: Int) -> Int {
        let n = segmentCount
        if isClosed { return ((index % n) + n) % n }
        return min(max(index, 0), n - 1)
    }

    /// Bounding box of the vertices, or `nil` when empty.
    public var bounds: AABB? { AABB(containing: points) }

    // MARK: Queries

    /// The nearest point on the whole path to `p` (ties go to the lowest segment index).
    public func closestPoint(to p: Vec2) -> PathProjection {
        guard segmentCount > 0 else {
            let only = points.first ?? .zero
            return PathProjection(point: only, segmentIndex: 0, t: 0, distanceAlong: 0, distance: only.distance(to: p))
        }
        return closestPoint(to: p, among: 0..<segmentCount)
    }

    /// The nearest point to `p` searching only segments within `window` of `hint` (wrapping on closed paths).
    /// Use the previous frame's `segmentIndex` as the hint so a car cannot "jump" to a nearby but different part of a
    /// twisty track (hairpins, figure eights). A window covering the whole path is the same as `closestPoint(to:)`.
    public func closestPoint(to p: Vec2, nearSegment hint: Int, window: Int) -> PathProjection {
        let n = segmentCount
        let w = max(0, window)
        guard n > 0, w < n / 2 else { return closestPoint(to: p) }   // i.e. 2w + 1 < n, without overflow
        // Bring the hint into range first so `hint ± w` cannot overflow. On an open path a hint further than `w`
        // outside the segments matches nothing either way (→ full search below).
        let h = isClosed ? normalizedSegmentIndex(hint) : min(max(hint, -w - 1), n + w)
        let start = h - w
        var best: PathProjection?
        for k in 0...(2 * w) {
            let raw = start + k
            if !isClosed && (raw < 0 || raw >= n) { continue }
            let candidate = project(p, onSegment: normalizedSegmentIndex(raw))
            if let current = best, current.distance <= candidate.distance { continue }
            best = candidate
        }
        return best ?? closestPoint(to: p)
    }

    private func closestPoint(to p: Vec2, among range: Range<Int>) -> PathProjection {
        var best = project(p, onSegment: range.lowerBound)
        for i in range.dropFirst() {
            let candidate = project(p, onSegment: i)
            if candidate.distance < best.distance { best = candidate }
        }
        return best
    }

    private func project(_ p: Vec2, onSegment i: Int) -> PathProjection {
        let (a, b) = segment(i)
        let (point, t) = Collision.closestPointOnSegment(p, a, b)
        var along = cumulative[i] + (cumulative[i + 1] - cumulative[i]) * t
        if isClosed && along >= length { along = 0 }
        return PathProjection(point: point, segmentIndex: i, t: t, distanceAlong: along, distance: point.distance(to: p))
    }

    /// Wraps (closed) or clamps (open) an arc length into the path's range.
    public func normalizedDistance(_ distance: Double) -> Double {
        guard length > 0, distance.isFinite else { return 0 }
        if isClosed {
            var d = fmod(distance, length)
            if d < 0 { d += length }
            return d >= length ? 0 : d
        }
        return min(max(distance, 0), length)
    }

    /// Segment index and in-segment `t` at an arc length (never a zero-length segment unless all are).
    private func locate(_ distance: Double) -> (index: Int, t: Double) {
        let n = segmentCount
        guard n > 0, length > 0 else { return (0, 0) }
        let d = normalizedDistance(distance)
        // Last segment whose start is <= d and which has positive length.
        var lo = 0, hi = n - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if cumulative[mid] <= d { lo = mid } else { hi = mid - 1 }
        }
        var i = lo
        while i > 0 && cumulative[i + 1] - cumulative[i] <= 0 { i -= 1 }
        let segLen = cumulative[i + 1] - cumulative[i]
        let t = segLen > 0 ? min(max((d - cumulative[i]) / segLen, 0), 1) : 0
        return (i, t)
    }

    /// The point at arc length `distance` from the start (wrapping when closed, clamped when open).
    public func point(atDistance distance: Double) -> Vec2 {
        guard segmentCount > 0 else { return points.first ?? .zero }
        let (i, t) = locate(distance)
        let (a, b) = segment(i)
        return a.lerp(to: b, t)
    }

    /// Unit direction of travel at arc length `distance` (`.unitX` for a degenerate path).
    public func tangent(atDistance distance: Double) -> Vec2 {
        guard segmentCount > 0, length > 0 else { return .unitX }
        let (i, _) = locate(distance)
        let (a, b) = segment(i)
        let dir = (b - a).normalized
        return dir == .zero ? .unitX : dir
    }

    /// Points every `spacing` units of arc length from the start. Closed paths stop before wrapping back to the start;
    /// open paths include the end point. At most 100 000 points.
    public func sample(spacing: Double) -> [Vec2] {
        guard spacing > 0, spacing.isFinite, length > 0 else { return points.first.map { [$0] } ?? [] }
        let steps = (length / spacing).rounded(.down)          // may exceed Int.max for a tiny spacing
        let count = steps < 100_000 ? Int(steps) + 1 : 100_000
        var out: [Vec2] = []
        out.reserveCapacity(count + 1)
        for i in 0..<count {
            let d = Double(i) * spacing
            if isClosed && d >= length { break }
            out.append(point(atDistance: d))
        }
        if !isClosed, let last = points.last, out.last != last { out.append(last) }
        return out
    }

    /// `count` points evenly spaced by arc length (closed: not repeating the start; open: both ends included).
    public func sample(count: Int) -> [Vec2] {
        guard count > 0 else { return [] }
        guard length > 0 else { return Array(repeating: points.first ?? .zero, count: count) }
        if count == 1 { return [point(atDistance: 0)] }
        let step = isClosed ? length / Double(count) : length / Double(count - 1)
        return (0..<count).map { point(atDistance: Double($0) * step) }
    }
}

extension Polyline: Codable {
    private enum CodingKeys: String, CodingKey { case points, closed }

    /// Decodes `{"points": [...], "closed": Bool}`; arc lengths are recomputed.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(try c.decode([Vec2].self, forKey: .points),
                  closed: try c.decodeIfPresent(Bool.self, forKey: .closed) ?? false)
    }

    /// Encodes `{"points": [...], "closed": Bool}`.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(points, forKey: .points)
        try c.encode(isClosed, forKey: .closed)
    }
}
