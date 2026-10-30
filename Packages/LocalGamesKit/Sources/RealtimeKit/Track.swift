import Foundation

/// A closed racing track: a closed centreline `Polyline` plus a half-width (the road extends `halfWidth` either side).
///
/// The start/finish line is at `centerline.points[0]` and the direction of travel follows the point order.
/// Progress is the fraction of a lap, `[0, 1)`. Count laps by accumulating `Track.progressDelta(from:to:)` between
/// ticks (it handles the wrap at the finish line) — never by comparing raw progress values.
public struct Track: Hashable, Codable, Sendable {
    /// The closed centreline.
    public let centerline: Polyline
    /// Half the road width.
    public var halfWidth: Double

    /// Creates a track through `points` (closed automatically) with the given half-width.
    public init(_ points: [Vec2], halfWidth: Double) {
        self.centerline = Polyline(points, closed: true)
        self.halfWidth = max(0, halfWidth)
    }

    private enum CodingKeys: String, CodingKey { case centerline, halfWidth }

    /// Decodes `{"centerline": {"points": [...], "closed": …}, "halfWidth": …}` through `init(_:halfWidth:)`, so a
    /// track is always closed (even if the JSON omits `"closed"`) and its half-width is never negative.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let line = try c.decode(Polyline.self, forKey: .centerline)
        self.init(line.points, halfWidth: try c.decode(Double.self, forKey: .halfWidth))
    }

    /// An elliptical track around `center`, starting at its rightmost point and running clockwise on screen.
    public static func oval(center: Vec2, radiusX: Double, radiusY: Double, segments: Int = 48,
                            halfWidth: Double) -> Track {
        let n = max(3, segments)
        let pts = (0..<n).map { i -> Vec2 in
            let a = Double(i) / Double(n) * AngleMath.twoPi
            return center + Vec2(cos(a) * radiusX, sin(a) * radiusY)
        }
        return Track(pts, halfWidth: halfWidth)
    }

    /// Lap length along the centreline.
    public var length: Double { centerline.length }

    /// Bounding box of the road surface (centreline bounds grown by `halfWidth`), or `nil` for an empty track.
    public var bounds: AABB? { centerline.bounds?.expanded(by: halfWidth) }

    // MARK: Progress

    /// Nearest centreline point to `p`.
    public func closestPoint(to p: Vec2) -> PathProjection { centerline.closestPoint(to: p) }

    /// Nearest centreline point to `p`, searching only near a previous segment (see `Polyline`).
    public func closestPoint(to p: Vec2, nearSegment hint: Int, window: Int) -> PathProjection {
        centerline.closestPoint(to: p, nearSegment: hint, window: window)
    }

    /// Lap progress of `p` in `[0, 1)`: distance along the centreline to its nearest point, over `length`.
    public func progress(of p: Vec2) -> Double {
        progress(atDistance: closestPoint(to: p).distanceAlong)
    }

    /// Lap progress in `[0, 1)` for an arc length (wrapped).
    public func progress(atDistance distance: Double) -> Double {
        guard length > 0 else { return 0 }
        let p = centerline.normalizedDistance(distance) / length
        return p >= 1 ? 0 : p
    }

    /// The signed change in progress from `from` to `to`, wrapped into `[-0.5, 0.5]`. Crossing the finish line
    /// forwards (0.98 → 0.02) gives `+0.04`, not `-0.96`. Sum these per tick to get laps completed.
    public static func progressDelta(from: Double, to: Double) -> Double {
        let d = to - from
        guard d.isFinite else { return 0 }
        return d - d.rounded()
    }

    // MARK: Positions

    /// The centreline point at arc length `distance` (wraps around the lap).
    public func point(atDistance distance: Double) -> Vec2 { centerline.point(atDistance: distance) }

    /// The centreline point at lap fraction `progress` (wraps).
    public func point(atProgress progress: Double) -> Vec2 { centerline.point(atDistance: progress * length) }

    /// Unit direction of travel at arc length `distance`.
    public func direction(atDistance distance: Double) -> Vec2 { centerline.tangent(atDistance: distance) }

    /// Heading (radians, RealtimeKit convention) of the direction of travel at arc length `distance`.
    public func heading(atDistance distance: Double) -> Double { direction(atDistance: distance).angle }

    /// A position and heading on the track: `distance` along the lap, shifted `lateralOffset` sideways
    /// (positive = to the right of the direction of travel on a y-down screen). Use it to lay out a starting grid,
    /// e.g. `pose(atDistance: -8 * Double(row), lateralOffset: column == 0 ? -3 : 3)`.
    public func pose(atDistance distance: Double, lateralOffset: Double = 0) -> (position: Vec2, heading: Double) {
        let dir = direction(atDistance: distance)
        return (point(atDistance: distance) + dir.perpendicular * lateralOffset, dir.angle)
    }

    /// Signed sideways distance of `p` from the centreline (positive = right of the direction of travel).
    /// Its magnitude is always the distance to the nearest centreline point, so `abs(lateralOffset(of: p)) <=
    /// halfWidth` exactly when `isInside(p)`. Off a corner, the side is judged against the corner's bisector.
    public func lateralOffset(of p: Vec2) -> Double {
        let proj = closestPoint(to: p)
        guard proj.distance > 0 else { return 0 }
        let n = centerline.segmentCount
        var side: Vec2
        if proj.t > 0 && proj.t < 1 {
            side = segmentDirection(proj.segmentIndex).perpendicular
        } else {
            // Nearest point is a vertex: use the bisector of the segments meeting there.
            let vertex = proj.t <= 0 ? proj.segmentIndex : proj.segmentIndex + 1
            let incoming = segmentDirection(near: vertex - 1, step: -1, limit: n).perpendicular
            let outgoing = segmentDirection(near: vertex, step: 1, limit: n).perpendicular
            side = incoming + outgoing
            if side.lengthSquared < 1e-12 { side = incoming }        // a 180° hairpin: no meaningful bisector
        }
        return (p - proj.point).dot(side) < 0 ? -proj.distance : proj.distance
    }

    /// Unit direction of centreline segment `index` (`.unitX` if degenerate).
    private func segmentDirection(_ index: Int) -> Vec2 {
        let (a, b) = centerline.segment(index)
        let dir = (b - a).normalized
        return dir == .zero ? .unitX : dir
    }

    /// Direction of the first non-degenerate segment at `index`, `index + step`, … (`.unitX` if all are degenerate).
    private func segmentDirection(near index: Int, step: Int, limit: Int) -> Vec2 {
        for k in 0..<Swift.max(1, limit) {
            let (a, b) = centerline.segment(index + k * step)
            let dir = (b - a).normalized
            if dir != .zero { return dir }
        }
        return .unitX
    }

    // MARK: Bounds

    /// True when `p` is on the road: within `halfWidth` of the centreline (edges count as inside).
    public func isInside(_ p: Vec2) -> Bool { isInside(p, halfWidth: halfWidth) }

    /// True when `p` is within `halfWidth` of the centreline (edges count as inside).
    public func isInside(_ p: Vec2, halfWidth: Double) -> Bool {
        closestPoint(to: p).distance <= halfWidth
    }

    /// If a circle (e.g. a car) at `center` with `radius` pokes past the road edge, the contact that pushes it back:
    /// `normal` points toward the centreline, `depth` is how far it pokes out, `point` is on the road edge.
    /// `nil` while the circle is fully on the road. Combine with `Collision.bounce` for walls.
    public func edgeContact(center: Vec2, radius: Double) -> Contact? {
        let proj = closestPoint(to: center)
        let excess = proj.distance + radius - halfWidth
        guard excess > 0 else { return nil }
        var normal = (proj.point - center).normalized
        if normal == .zero {
            // Centre exactly on the centreline (circle wider than the road): push toward the right side, arbitrarily.
            normal = segmentDirection(proj.segmentIndex).perpendicular
        }
        return Contact(normal: normal, depth: excess, point: proj.point - normal * halfWidth)
    }
}
