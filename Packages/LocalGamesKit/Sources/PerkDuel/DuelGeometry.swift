import Foundation
import RealtimeKit

// The three collision shapes every kitchen object is built from, and what a pea or a body learns when it runs
// into one. x grows right, y grows down.

/// A solid axis-aligned rectangle. Blocks fighters and peas from every side; its top is standable.
public struct Box: Hashable, Sendable {
    public var min: Vec2
    public var max: Vec2

    public init(min: Vec2, max: Vec2) {
        self.min = min
        self.max = max
    }

    public init(center: Vec2, half: Vec2) {
        min = center - half
        max = center + half
    }

    public var center: Vec2 { (min + max) * 0.5 }
    public var half: Vec2 { (max - min) * 0.5 }
    public var width: Double { max.x - min.x }
    public var height: Double { max.y - min.y }

    /// True when a box of half-size `half` centred at `center` overlaps this one by more than a hair.
    @inlinable public func overlaps(center c: Vec2, half h: Vec2) -> Bool {
        c.x + h.x > min.x + Geometry.skin && c.x - h.x < max.x - Geometry.skin
            && c.y + h.y > min.y + Geometry.skin && c.y - h.y < max.y - Geometry.skin
    }

    /// Distance clockwise round the outline from the top-left corner to the outline point nearest `p`
    /// (top edge first, then the right side, the underside and the left side).
    public func along(_ p: Vec2) -> Double {
        let w = width, h = height
        let dTop = abs(p.y - min.y), dBottom = abs(p.y - max.y), dLeft = abs(p.x - min.x), dRight = abs(p.x - max.x)
        let x = Swift.min(Swift.max(p.x, min.x), max.x), y = Swift.min(Swift.max(p.y, min.y), max.y)
        let nearest = Swift.min(dTop, dBottom, dLeft, dRight)
        if nearest == dTop { return x - min.x }
        if nearest == dRight { return w + (y - min.y) }
        if nearest == dBottom { return w + h + (max.x - x) }
        return 2 * w + h + (max.y - y)
    }

    /// The outline point `along` units clockwise from the top-left corner, and the outward normal there.
    public func outline(at along: Double) -> (point: Vec2, normal: Vec2) {
        let w = width, h = height
        let total = 2 * (w + h)
        guard total > 0 else { return (min, Vec2(0, -1)) }
        var s = along.truncatingRemainder(dividingBy: total)
        if s < 0 { s += total }
        if s <= w { return (Vec2(min.x + s, min.y), Vec2(0, -1)) }
        if s <= w + h { return (Vec2(max.x, min.y + (s - w)), Vec2(1, 0)) }
        if s <= 2 * w + h { return (Vec2(max.x - (s - w - h), max.y), Vec2(0, 1)) }
        return (Vec2(min.x, max.y - (s - 2 * w - h)), Vec2(-1, 0))
    }
}

/// A one-way segment from `a` to `b` (`a.x < b.x`), possibly tilted. A fighter lands on it only from above and
/// can jump up through it; peas hit it from both sides. `canDrop` is false when nothing lies below it.
public struct Plank: Hashable, Sendable {
    public var a: Vec2
    public var b: Vec2
    public var canDrop: Bool

    public init(a: Vec2, b: Vec2, canDrop: Bool = true) {
        self.a = a
        self.b = b
        self.canDrop = canDrop
    }

    public var length: Double { a.distance(to: b) }
    /// Unit vector from `a` to `b`.
    public var direction: Vec2 { (b - a).normalized }
    /// Tilt in radians; positive when the right end is lower.
    public var angle: Double { atan2(b.y - a.y, b.x - a.x) }

    /// The plank line's y at `x` (x is clamped to the plank's span).
    @inlinable public func y(at x: Double) -> Double {
        let span = b.x - a.x
        guard span > 1e-9 else { return Swift.min(a.y, b.y) }
        let t = Swift.min(Swift.max((x - a.x) / span, 0), 1)
        return a.y + (b.y - a.y) * t
    }

    /// Distance from `a` along the plank to the point above or below `x`.
    @inlinable public func along(x: Double) -> Double {
        let span = b.x - a.x
        guard span > 1e-9 else { return 0 }
        return Swift.min(Swift.max((x - a.x) / span, 0), 1) * length
    }

    /// The point `along` units from `a`.
    public func point(at along: Double) -> Vec2 { a + direction * Swift.min(Swift.max(along, 0), length) }
}

/// A solid circle, fixed or loose.
public struct Ball: Hashable, Sendable {
    public var center: Vec2
    public var radius: Double

    public init(center: Vec2, radius: Double) {
        self.center = center
        self.radius = radius
    }

    /// Arc length from the top of the ball, clockwise positive, to the surface point in direction `normal`.
    public func along(normal n: Vec2) -> Double { atan2(n.x, -n.y) * radius }

    /// The surface point `along` units of arc clockwise from the top, and the outward normal there.
    public func surface(at along: Double) -> (point: Vec2, normal: Vec2) {
        guard radius > 0 else { return (center, Vec2(0, -1)) }
        let t = along / radius
        let n = Vec2(sin(t), -cos(t))
        return (center + n * radius, n)
    }
}

/// Which surface something touched or stands on.
///
/// - `box(i)`, `plank(i)`, `ball(i)`: index into `MapBuild.boxes`, `.planks`, `.balls` (the fixed pieces).
/// - `dynamic(i)`: index into `MapBuild.dynamic` (a tippable, a loose map piece or a crumbly piece).
/// - `object(serial)`: a perk object that is a surface (a cutting board), by `WorldObject.serial`.
/// - `loose(serial)`: a perk-made loose body (a Fruit Bowl tomato), by `WorldObject.serial`.
///
/// Encoded as one Int: `kind * 1000 + index`, so indices and serials stay below 1000.
public enum SurfaceRef: Hashable, Sendable, Codable {
    case box(Int), plank(Int), dynamic(Int), object(Int), loose(Int), ball(Int)

    public var code: Int {
        switch self {
        case let .box(i): return i
        case let .plank(i): return 1000 + i
        case let .dynamic(i): return 2000 + i
        case let .object(i): return 3000 + i
        case let .loose(i): return 4000 + i
        case let .ball(i): return 5000 + i
        }
    }

    public init?(code: Int) {
        guard code >= 0 else { return nil }
        let index = code % 1000
        switch code / 1000 {
        case 0: self = .box(index)
        case 1: self = .plank(index)
        case 2: self = .dynamic(index)
        case 3: self = .object(index)
        case 4: self = .loose(index)
        case 5: self = .ball(index)
        default: return nil
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let code = try c.decode(Int.self)
        guard let ref = SurfaceRef(code: code) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unknown surface \(code)")
        }
        self = ref
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(code)
    }
}

/// What a pea or a body ran into.
public struct Touch: Hashable, Sendable {
    /// The point on the surface.
    public var point: Vec2
    /// Unit vector pointing out of the surface toward whatever touched it.
    public var normal: Vec2
    /// How far the toucher overlaps the surface along `normal`.
    public var depth: Double
    public var surface: SurfaceRef
    /// The surface's terrain classes (`.springy` is added where a bouncy patch covers the point).
    public var classes: TerrainClass
    /// Where along the surface, in the surface's own measure (see `Box.along`, `Plank.along`, `Ball.along`). A
    /// patch laid at this value rides along when the surface moves.
    public var along: Double

    public init(point: Vec2, normal: Vec2, depth: Double, surface: SurfaceRef, classes: TerrainClass, along: Double) {
        self.point = point
        self.normal = normal
        self.depth = depth
        self.surface = surface
        self.classes = classes
        self.along = along
    }
}

/// Shape tests shared by bodies, peas and loose pieces.
public enum Geometry {
    /// Overlaps thinner than this are treated as touching, not overlapping (a body standing on a floor does not
    /// snag on the next floor piece).
    public static let skin: Double = 1e-6

    /// A circle against a box: the touch, or nil when clear.
    public static func circleBox(center c: Vec2, radius r: Double, box: Box) -> (point: Vec2, normal: Vec2, depth: Double)? {
        let q = Vec2(Swift.min(Swift.max(c.x, box.min.x), box.max.x), Swift.min(Swift.max(c.y, box.min.y), box.max.y))
        let d = c - q
        let distSq = d.lengthSquared
        if distSq > r * r { return nil }
        if distSq > 1e-18 {
            let dist = distSq.squareRoot()
            return (q, d / dist, r - dist)
        }
        // The centre is inside: leave by the nearest side.
        let left = c.x - box.min.x, right = box.max.x - c.x, up = c.y - box.min.y, down = box.max.y - c.y
        let nearest = Swift.min(left, right, up, down)
        if nearest == up { return (Vec2(c.x, box.min.y), Vec2(0, -1), up + r) }
        if nearest == left { return (Vec2(box.min.x, c.y), Vec2(-1, 0), left + r) }
        if nearest == right { return (Vec2(box.max.x, c.y), Vec2(1, 0), right + r) }
        return (Vec2(c.x, box.max.y), Vec2(0, 1), down + r)
    }

    /// A circle against a segment (both sides and the end caps).
    public static func circleSegment(center c: Vec2, radius r: Double, a: Vec2, b: Vec2)
        -> (point: Vec2, normal: Vec2, depth: Double, t: Double)? {
        let closest = Collision.closestPointOnSegment(c, a, b)
        let d = c - closest.point
        let distSq = d.lengthSquared
        if distSq > r * r { return nil }
        if distSq > 1e-18 {
            let dist = distSq.squareRoot()
            return (closest.point, d / dist, r - dist, closest.t)
        }
        // Exactly on the line: push out upward across it.
        let dir = (b - a).normalized
        var n = Vec2(dir.y, -dir.x)
        if n.y > 0 || n == .zero { n = n == .zero ? Vec2(0, -1) : -n }
        return (closest.point, n, r, closest.t)
    }

    /// A circle against a circle.
    public static func circleBall(center c: Vec2, radius r: Double, ball: Ball) -> (point: Vec2, normal: Vec2, depth: Double)? {
        let d = c - ball.center
        let reach = r + ball.radius
        let distSq = d.lengthSquared
        if distSq > reach * reach { return nil }
        let dist = distSq.squareRoot()
        let n = dist > 1e-9 ? d / dist : Vec2(0, -1)
        return (ball.center + n * ball.radius, n, reach - dist)
    }

    /// The smallest move that takes a box of half-size `half` at `center` out of `box`, as a unit direction and a
    /// distance; nil when they do not overlap.
    public static func boxBox(center c: Vec2, half h: Vec2, box: Box) -> (normal: Vec2, depth: Double)? {
        guard box.overlaps(center: c, half: h) else { return nil }
        let left = c.x + h.x - box.min.x, right = box.max.x - (c.x - h.x)
        let up = c.y + h.y - box.min.y, down = box.max.y - (c.y - h.y)
        let nearest = Swift.min(left, right, up, down)
        if nearest == up { return (Vec2(0, -1), up) }
        if nearest == left { return (Vec2(-1, 0), left) }
        if nearest == right { return (Vec2(1, 0), right) }
        return (Vec2(0, 1), down)
    }

    /// True when the segment `a`-`b` passes within `radius` of `box`.
    public static func segmentNearBox(_ a: Vec2, _ b: Vec2, radius: Double, box: Box) -> Bool {
        let lo = box.min - Vec2(radius, radius), hi = box.max + Vec2(radius, radius)
        let d = b - a
        var t0 = 0.0, t1 = 1.0
        for (p, dir, mn, mx) in [(a.x, d.x, lo.x, hi.x), (a.y, d.y, lo.y, hi.y)] {
            if abs(dir) < 1e-12 {
                if p < mn || p > mx { return false }
            } else {
                var u = (mn - p) / dir, v = (mx - p) / dir
                if u > v { swap(&u, &v) }
                t0 = Swift.max(t0, u)
                t1 = Swift.min(t1, v)
                if t0 > t1 { return false }
            }
        }
        return true
    }

    /// True when the segments `a`-`b` and `c`-`d` come within `radius` of each other.
    public static func segmentNearSegment(_ a: Vec2, _ b: Vec2, _ c: Vec2, _ d: Vec2, radius: Double) -> Bool {
        if Collision.segmentIntersection(a, b, c, d) != nil { return true }
        return Collision.distanceToSegment(a, c, d) <= radius || Collision.distanceToSegment(b, c, d) <= radius
            || Collision.distanceToSegment(c, a, b) <= radius || Collision.distanceToSegment(d, a, b) <= radius
    }
}
