import Foundation

/// Angle helpers, all in radians. Named `AngleMath` (not `Angle`) so it never collides with SwiftUI's `Angle`.
///
/// Angles follow the RealtimeKit convention (see `Vec2`): measured from `+x` toward `+y`, which is clockwise on a
/// y-down screen.
public enum AngleMath {
    /// 2π.
    public static let twoPi = 2 * Double.pi

    /// Wraps any angle into `(-π, π]`. `π` and `-π` both map to `π`. Non-finite input returns `0` so a bad value
    /// cannot poison a heading forever.
    public static func wrap(_ radians: Double) -> Double {
        guard radians.isFinite else { return 0 }
        if radians > -Double.pi && radians <= Double.pi { return radians }
        var r = fmod(radians + Double.pi, twoPi)   // (-2π, 2π)
        if r <= 0 { r += twoPi }                  // (0, 2π]
        return r - Double.pi                      // (-π, π]
    }

    /// The signed shortest rotation that takes angle `from` to angle `to`, in `(-π, π]`.
    /// Positive means turning toward `+y` (clockwise on screen).
    public static func shortestDifference(from: Double, to: Double) -> Double {
        wrap(to - from)
    }

    /// Interpolates from `a` (t = 0) to `b` (t = 1) along the shorter arc; the result is wrapped to `(-π, π]`.
    /// `t` is not clamped. Use this (never plain lerp) for headings in snapshot interpolation, so a heading
    /// crossing ±π does not spin the long way round.
    public static func lerpAngle(_ a: Double, _ b: Double, _ t: Double) -> Double {
        wrap(a + shortestDifference(from: a, to: b) * t)
    }

    /// Rotates `current` toward `target` by at most `maxDelta` radians (along the shorter arc), result wrapped.
    /// Useful for AI turning and turret aiming at a fixed turn speed.
    public static func rotate(_ current: Double, toward target: Double, maxDelta: Double) -> Double {
        let diff = shortestDifference(from: current, to: target)
        let step = max(0, maxDelta)
        if abs(diff) <= step { return wrap(target) }
        return wrap(current + (diff > 0 ? step : -step))
    }

    /// Degrees → radians.
    @inlinable public static func radians(fromDegrees degrees: Double) -> Double { degrees * .pi / 180 }

    /// Radians → degrees.
    @inlinable public static func degrees(fromRadians radians: Double) -> Double { radians * 180 / .pi }
}
