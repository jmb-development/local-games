import Foundation

/// A detected overlap between two shapes.
///
/// Touching shapes (distance exactly equal to the sum of radii) **do** count as a contact, with `depth == 0`.
public struct Contact: Hashable, Codable, Sendable {
    /// Unit vector along which to separate. For `circleCircle` it points from A toward B; for shape-vs-static
    /// queries (`circleSegment`, `Track.edgeContact`) it points the way the moving circle should be pushed.
    public var normal: Vec2
    /// Penetration depth (≥ 0): how far apart along `normal` the shapes must move to stop overlapping.
    public var depth: Double
    /// A representative contact point (on the surface of the static shape, or midway between circles).
    public var point: Vec2

    /// Creates a contact.
    public init(normal: Vec2, depth: Double, point: Vec2) {
        self.normal = normal
        self.depth = depth
        self.point = point
    }
}

/// Simple 2D collision queries for top-down games. Pure functions; all shapes are passed as plain values.
public enum Collision {
    /// Overlap between circle A (`centerA`, `radiusA`) and circle B. `nil` when separated.
    /// The normal points from A to B (`.unitX` if the centres coincide). Negative radii count as 0 (a point).
    public static func circleCircle(_ centerA: Vec2, _ radiusA: Double, _ centerB: Vec2, _ radiusB: Double) -> Contact? {
        let radiusA = Swift.max(0, radiusA), radiusB = Swift.max(0, radiusB)
        let delta = centerB - centerA
        let radii = radiusA + radiusB
        let dsq = delta.lengthSquared
        guard dsq <= radii * radii else { return nil }
        let dist = dsq.squareRoot()
        let normal = dist > 0 ? delta / dist : .unitX
        let depth = max(0, radii - dist)
        // Midpoint of the overlapping region along the centre line.
        let point = centerA + normal * (radiusA - depth / 2)
        return Contact(normal: normal, depth: depth, point: point)
    }

    /// The point on segment `a`–`b` nearest to `p`, and its parameter `t` in `[0, 1]` (0 at `a`, 1 at `b`).
    /// A degenerate segment (`a == b`) returns `a` with `t = 0`.
    public static func closestPointOnSegment(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> (point: Vec2, t: Double) {
        let ab = b - a
        let lsq = ab.lengthSquared
        guard lsq > 0 else { return (a, 0) }
        let t = min(max((p - a).dot(ab) / lsq, 0), 1)
        return (a + ab * t, t)
    }

    /// Distance from `p` to the segment `a`–`b`.
    public static func distanceToSegment(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> Double {
        closestPointOnSegment(p, a, b).point.distance(to: p)
    }

    /// Overlap between a circle and a static segment (e.g. a wall). `nil` when separated.
    /// `normal` points from the nearest point on the segment toward the circle centre — push the circle along it by
    /// `depth`. `point` is that nearest point (an endpoint when the circle is beyond the segment's ends). If the
    /// centre lies exactly on the segment, the normal is the segment's `perpendicular` direction. A negative radius
    /// counts as 0.
    public static func circleSegment(center: Vec2, radius: Double, _ a: Vec2, _ b: Vec2) -> Contact? {
        let radius = Swift.max(0, radius)
        let (closest, _) = closestPointOnSegment(center, a, b)
        let delta = center - closest
        let dsq = delta.lengthSquared
        guard dsq <= radius * radius else { return nil }
        let dist = dsq.squareRoot()
        let normal: Vec2
        if dist > 0 {
            normal = delta / dist
        } else {
            let side = (b - a).perpendicular.normalized
            normal = side == .zero ? .unitX : side
        }
        return Contact(normal: normal, depth: max(0, radius - dist), point: closest)
    }

    /// Even-odd point-in-polygon test. `polygon` is a list of vertices (implicitly closed; either winding). Points
    /// exactly on an edge may report either answer. Fewer than 3 vertices → `false`. Self-intersecting polygons
    /// follow the even-odd rule (e.g. the centre of a pentagram is outside).
    public static func pointInPolygon(_ p: Vec2, _ polygon: [Vec2]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let a = polygon[i], b = polygon[j]
            if (a.y > p.y) != (b.y > p.y) {
                let xCross = a.x + (p.y - a.y) * (b.x - a.x) / (b.y - a.y)
                if p.x < xCross { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    /// Intersection point of segments `a1`–`a2` and `b1`–`b2`, or `nil` if they do not cross (parallel and
    /// collinear segments return `nil`). Endpoints count. Handy for finish-line crossing and line of sight.
    public static func segmentIntersection(_ a1: Vec2, _ a2: Vec2, _ b1: Vec2, _ b2: Vec2) -> Vec2? {
        let r = a2 - a1, s = b2 - b1
        let denom = r.cross(s)
        guard denom != 0 else { return nil }
        let qp = b1 - a1
        let t = qp.cross(s) / denom
        let u = qp.cross(r) / denom
        let eps = 1e-12
        guard t >= -eps, t <= 1 + eps, u >= -eps, u <= 1 + eps else { return nil }
        return a1 + r * t
    }

    /// Pushes two overlapping circles apart along the line between them, sharing the correction by inverse mass
    /// (a heavier body moves less). Pass `.infinity` as a mass for an immovable body; non-positive masses are
    /// treated as immovable too. Returns the contact (before resolution), or `nil` if they did not overlap.
    @discardableResult
    public static func resolveCircles(_ centerA: inout Vec2, radiusA: Double, massA: Double = 1,
                                      _ centerB: inout Vec2, radiusB: Double, massB: Double = 1) -> Contact? {
        guard let contact = circleCircle(centerA, radiusA, centerB, radiusB) else { return nil }
        let invA = massA > 0 && massA.isFinite ? 1 / massA : 0
        let invB = massB > 0 && massB.isFinite ? 1 / massB : 0
        let invSum = invA + invB
        guard invSum > 0, contact.depth > 0 else { return contact }
        let correction = contact.normal * contact.depth
        centerA -= correction * (invA / invSum)
        centerB += correction * (invB / invSum)
        return contact
    }

    /// Velocity after hitting a surface with unit `normal` (pointing toward the mover). Only the approaching part of
    /// the velocity is changed: `restitution` 0 = stop dead against the wall (slide along it), 1 = perfect bounce.
    /// Velocities already moving away from the surface are returned unchanged.
    public static func bounce(velocity: Vec2, normal: Vec2, restitution: Double = 0.5) -> Vec2 {
        let vn = velocity.dot(normal)
        guard vn < 0 else { return velocity }
        return velocity - normal * ((1 + max(0, restitution)) * vn)
    }
}

/// Axis-aligned bounding box, inclusive on all edges (touching boxes intersect).
/// Codable as `{"min": [x, y], "max": [x, y]}`; decoding sorts the corners like `init(min:max:)`.
public struct AABB: Hashable, Codable, Sendable {
    /// Minimum corner (smallest x and y; top-left on a y-down screen).
    public var min: Vec2
    /// Maximum corner (largest x and y; bottom-right on a y-down screen).
    public var max: Vec2

    /// Creates a box from two corners in any order (they are sorted per axis).
    public init(min a: Vec2, max b: Vec2) {
        self.min = Vec2(Swift.min(a.x, b.x), Swift.min(a.y, b.y))
        self.max = Vec2(Swift.max(a.x, b.x), Swift.max(a.y, b.y))
    }

    /// Creates a box from its centre and half-extents (negative extents are made positive).
    public init(center: Vec2, halfSize: Vec2) {
        let h = Vec2(abs(halfSize.x), abs(halfSize.y))
        self.init(min: center - h, max: center + h)
    }

    /// The smallest box containing all `points`, or `nil` for an empty list.
    public init?(containing points: [Vec2]) {
        guard let first = points.first else { return nil }
        var lo = first, hi = first
        for p in points.dropFirst() {
            lo = Vec2(Swift.min(lo.x, p.x), Swift.min(lo.y, p.y))
            hi = Vec2(Swift.max(hi.x, p.x), Swift.max(hi.y, p.y))
        }
        self.init(min: lo, max: hi)
    }

    /// Width (`max.x − min.x`).
    public var width: Double { max.x - min.x }
    /// Height (`max.y − min.y`).
    public var height: Double { max.y - min.y }
    /// `(width, height)`.
    public var size: Vec2 { max - min }
    /// Centre point.
    public var center: Vec2 { (min + max) * 0.5 }

    /// True when `p` is inside or on the edge.
    public func contains(_ p: Vec2) -> Bool {
        p.x >= min.x && p.x <= max.x && p.y >= min.y && p.y <= max.y
    }

    /// True when `other` lies entirely inside this box (edges may coincide).
    public func contains(_ other: AABB) -> Bool {
        other.min.x >= min.x && other.max.x <= max.x && other.min.y >= min.y && other.max.y <= max.y
    }

    /// True when the boxes overlap or touch.
    public func intersects(_ other: AABB) -> Bool {
        min.x <= other.max.x && max.x >= other.min.x && min.y <= other.max.y && max.y >= other.min.y
    }

    /// True when a circle overlaps or touches this box (a negative radius counts as 0).
    public func intersects(circleCenter center: Vec2, radius: Double) -> Bool {
        let r = Swift.max(0, radius)
        return clamp(center).distanceSquared(to: center) <= r * r
    }

    /// The point inside the box nearest to `p` (`p` itself if inside).
    public func clamp(_ p: Vec2) -> Vec2 {
        Vec2(Swift.min(Swift.max(p.x, min.x), max.x), Swift.min(Swift.max(p.y, min.y), max.y))
    }

    /// This box grown by `amount` on every side (negative shrinks; never past its centre).
    public func expanded(by amount: Double) -> AABB {
        let half = Vec2(Swift.max(0, width / 2 + amount), Swift.max(0, height / 2 + amount))
        return AABB(center: center, halfSize: half)
    }

    private enum CodingKeys: String, CodingKey { case min, max }

    /// Decodes `{"min": [x, y], "max": [x, y]}`, sorting the corners so `min ≤ max` holds on both axes.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(min: try c.decode(Vec2.self, forKey: .min), max: try c.decode(Vec2.self, forKey: .max))
    }

    /// The smallest box containing both boxes.
    public func union(_ other: AABB) -> AABB {
        AABB(min: Vec2(Swift.min(min.x, other.min.x), Swift.min(min.y, other.min.y)),
             max: Vec2(Swift.max(max.x, other.max.x), Swift.max(max.y, other.max.y)))
    }
}
