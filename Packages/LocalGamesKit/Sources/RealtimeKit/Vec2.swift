import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A 2D vector of `Double`s: positions, velocities, directions and offsets in real-time games.
///
/// **Coordinate convention.** RealtimeKit is screen-style, like SwiftUI: `+x` points right and `+y` points
/// **down**. Angles are measured from `+x` toward `+y` (`atan2(y, x)`), so a *positive* angle turns
/// **clockwise on screen**. `rotated(by:)`, `angle`, `perpendicular`, `cross` and the car model all follow this
/// rule, so you can map world units straight to points and never flip a sign.
///
/// Codable as a compact two-element array, `[x, y]`, to keep snapshots small. JSON cannot carry NaN or
/// infinity, so keep encoded vectors finite (see `isFinite` and `rounded(toPlaces:)`).
public struct Vec2: Hashable, Sendable, CustomStringConvertible {
    /// Horizontal component (`+x` is right).
    public var x: Double
    /// Vertical component (`+y` is down on screen).
    public var y: Double

    /// Creates a vector from its components.
    @inlinable public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    /// Creates a vector from labelled components.
    @inlinable public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    /// A vector of the given `length` pointing at `angle` radians (measured from `+x` toward `+y`).
    @inlinable public init(angle: Double, length: Double = 1) {
        self.x = cos(angle) * length
        self.y = sin(angle) * length
    }

    /// `(0, 0)`.
    public static let zero = Vec2(0, 0)
    /// `(1, 0)`: pointing right; the direction of heading `0`.
    public static let unitX = Vec2(1, 0)
    /// `(0, 1)`: pointing down on screen; the direction of heading `π/2`.
    public static let unitY = Vec2(0, 1)

    /// `"(x, y)"`.
    public var description: String { "(\(x), \(y))" }

    // MARK: Arithmetic

    /// Component-wise sum.
    @inlinable public static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    /// Component-wise difference.
    @inlinable public static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    /// Negation.
    @inlinable public static prefix func - (v: Vec2) -> Vec2 { Vec2(-v.x, -v.y) }
    /// Scale by a scalar.
    @inlinable public static func * (v: Vec2, s: Double) -> Vec2 { Vec2(v.x * s, v.y * s) }
    /// Scale by a scalar.
    @inlinable public static func * (s: Double, v: Vec2) -> Vec2 { Vec2(v.x * s, v.y * s) }
    /// Divide by a scalar. Dividing by zero yields non-finite components, as with `Double`.
    @inlinable public static func / (v: Vec2, s: Double) -> Vec2 { Vec2(v.x / s, v.y / s) }
    /// In-place sum.
    @inlinable public static func += (a: inout Vec2, b: Vec2) { a = a + b }
    /// In-place difference.
    @inlinable public static func -= (a: inout Vec2, b: Vec2) { a = a - b }
    /// In-place scale.
    @inlinable public static func *= (v: inout Vec2, s: Double) { v = v * s }
    /// In-place divide.
    @inlinable public static func /= (v: inout Vec2, s: Double) { v = v / s }

    // MARK: Products and lengths

    /// Dot product: `|a||b|cos θ`. Zero when perpendicular.
    @inlinable public func dot(_ other: Vec2) -> Double { x * other.x + y * other.y }

    /// 2D cross product (the z of the 3D cross): `x₁y₂ − y₁x₂ = |a||b|sin θ`.
    /// Positive when `other` lies at a positive (clockwise-on-screen) angle from `self`.
    @inlinable public func cross(_ other: Vec2) -> Double { x * other.y - y * other.x }

    /// Euclidean length.
    @inlinable public var length: Double { (x * x + y * y).squareRoot() }

    /// Squared length; cheaper than `length` for comparisons.
    @inlinable public var lengthSquared: Double { x * x + y * y }

    /// Unit vector in the same direction, or `.zero` for a zero (or non-finite length) vector.
    public var normalized: Vec2 {
        let len = length
        guard len > 0, len.isFinite else { return .zero }
        return Vec2(x / len, y / len)
    }

    /// Angle of this vector in radians, in `(-π, π]`, measured from `+x` toward `+y`. `0` for `.zero`.
    @inlinable public var angle: Double { atan2(y, x) }

    /// This vector rotated by `radians` (positive = toward `+y`, i.e. clockwise on screen).
    public func rotated(by radians: Double) -> Vec2 {
        let c = cos(radians), s = sin(radians)
        return Vec2(x * c - y * s, x * s + y * c)
    }

    /// This vector rotated by +90°: `(-y, x)`. For a direction of travel this points to the traveller's
    /// **right** on screen (y-down). Use `-perpendicular` for the left side.
    @inlinable public var perpendicular: Vec2 { Vec2(-y, x) }

    /// Linear interpolation from `self` (t = 0) to `other` (t = 1). `t` is not clamped.
    @inlinable public func lerp(to other: Vec2, _ t: Double) -> Vec2 {
        Vec2(x + (other.x - x) * t, y + (other.y - y) * t)
    }

    /// Linear interpolation from `a` (t = 0) to `b` (t = 1). `t` is not clamped. Handy as a
    /// `SnapshotBuffer` interpolation closure building block.
    @inlinable public static func lerp(_ a: Vec2, _ b: Vec2, _ t: Double) -> Vec2 { a.lerp(to: b, t) }

    /// Distance to another point.
    @inlinable public func distance(to other: Vec2) -> Double { (other - self).length }

    /// Squared distance to another point; cheaper than `distance(to:)` for comparisons.
    @inlinable public func distanceSquared(to other: Vec2) -> Double { (other - self).lengthSquared }

    /// This vector shortened to at most `maxLength` (direction kept). Shorter vectors are returned unchanged;
    /// a non-positive `maxLength` returns `.zero`.
    public func clamped(length maxLength: Double) -> Vec2 {
        guard maxLength > 0 else { return .zero }
        let lsq = lengthSquared
        guard lsq > maxLength * maxLength else { return self }
        return self * (maxLength / lsq.squareRoot())
    }

    /// The component of this vector along `axis` (any non-zero length). `.zero` if `axis` is zero.
    public func projected(onto axis: Vec2) -> Vec2 {
        let lsq = axis.lengthSquared
        guard lsq > 0 else { return .zero }
        return axis * (dot(axis) / lsq)
    }

    /// Mirror reflection off a surface with unit `normal`: `v − 2(v·n)n`. Use for perfectly elastic bounces.
    @inlinable public func reflected(normal: Vec2) -> Vec2 { self - normal * (2 * dot(normal)) }

    /// True when both components are finite (not NaN or infinite).
    @inlinable public var isFinite: Bool { x.isFinite && y.isFinite }

    /// Both components rounded to `places` decimal places (negative counts as 0). Use before putting positions in a
    /// `PublicView` to shrink the JSON (e.g. `0.30000000000000004` → `0.3`). A component too large to scale (or a
    /// `places` beyond `Double` precision) is returned unchanged rather than becoming infinite or NaN.
    public func rounded(toPlaces places: Int) -> Vec2 {
        // Doubles carry ~17 significant digits; beyond ~330 places pow(10, places) is ∞ and 0 × ∞ is NaN.
        let scale = pow(10, Double(min(max(0, places), 330)))
        func round(_ v: Double) -> Double {
            let scaled = v * scale
            guard scaled.isFinite, scale.isFinite else { return v }
            let r = scaled.rounded() / scale
            return r.isFinite ? r : v
        }
        return Vec2(round(x), round(y))
    }

    /// True when every component differs from `other`'s by at most `tolerance`.
    @inlinable public func isApproximatelyEqual(to other: Vec2, tolerance: Double = 1e-9) -> Bool {
        abs(x - other.x) <= tolerance && abs(y - other.y) <= tolerance
    }
}

/// `Vec2` sums like any additive type: `positions.reduce(.zero, +)`.
extension Vec2: AdditiveArithmetic {}

extension Vec2: Codable {
    /// Decodes from a two-element array `[x, y]`.
    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        let x = try c.decode(Double.self)
        let y = try c.decode(Double.self)
        if let count = c.count, count != 2 {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Vec2 expects [x, y], got \(count) elements")
        }
        self.init(x, y)
    }

    /// Encodes as a two-element array `[x, y]`.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(x)
        try c.encode(y)
    }
}

// MARK: - CoreGraphics bridging
// CGPoint/CGSize come from Foundation on Apple platforms and in swift-corelibs-foundation on Linux,
// so this bridging is plain logic and is tested on Linux.

extension Vec2 {
    /// Creates a vector from a `CGPoint` (e.g. a SwiftUI drag location or `Canvas` coordinate).
    @inlinable public init(_ point: CGPoint) { self.init(Double(point.x), Double(point.y)) }

    /// Creates a vector from a `CGSize` (width → x, height → y), e.g. a `GeometryProxy.size`.
    @inlinable public init(_ size: CGSize) { self.init(Double(size.width), Double(size.height)) }

    /// This vector as a `CGPoint`, for `Path`, `.position(_:)` and `Canvas` drawing.
    @inlinable public var cgPoint: CGPoint { CGPoint(x: CGFloat(x), y: CGFloat(y)) }

    /// This vector as a `CGSize` (x → width, y → height), e.g. for `.offset(_:)`.
    @inlinable public var cgSize: CGSize { CGSize(width: CGFloat(x), height: CGFloat(y)) }
}
