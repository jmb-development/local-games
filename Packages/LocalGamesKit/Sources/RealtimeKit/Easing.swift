import Foundation

/// Easing curves and scalar interpolation helpers. Every curve maps `[0, 1] → [0, 1]` with `f(0) = 0` and
/// `f(1) = 1`; input outside `[0, 1]` is clamped.
public enum Easing {
    /// Clamps `t` to `[0, 1]` (NaN → 0).
    @inlinable public static func clamp01(_ t: Double) -> Double {
        t > 0 ? (t < 1 ? t : 1) : 0
    }

    /// Linear interpolation from `a` to `b`. `t` is not clamped.
    @inlinable public static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

    /// Where `value` lies between `a` and `b` as a fraction (0 at `a`, 1 at `b`); unclamped. 0 when `a == b`.
    @inlinable public static func inverseLerp(_ a: Double, _ b: Double, _ value: Double) -> Double {
        a == b ? 0 : (value - a) / (b - a)
    }

    /// Maps `value` from the range `inMin...inMax` to `outMin...outMax` (unclamped).
    @inlinable public static func remap(_ value: Double, from inMin: Double, _ inMax: Double,
                                        to outMin: Double, _ outMax: Double) -> Double {
        lerp(outMin, outMax, inverseLerp(inMin, inMax, value))
    }

    /// Identity curve (clamped).
    public static func linear(_ t: Double) -> Double { clamp01(t) }

    /// Cubic ease-in: starts slow, ends fast (`t³`).
    public static func easeIn(_ t: Double) -> Double {
        let x = clamp01(t)
        return x * x * x
    }

    /// Cubic ease-out: starts fast, ends slow (`1 − (1 − t)³`). Good for things settling into place.
    public static func easeOut(_ t: Double) -> Double {
        let x = 1 - clamp01(t)
        return 1 - x * x * x
    }

    /// Cubic ease-in-out: slow at both ends, symmetric about `(0.5, 0.5)`.
    public static func easeInOut(_ t: Double) -> Double {
        let x = clamp01(t)
        if x < 0.5 { return 4 * x * x * x }
        let y = -2 * x + 2
        return 1 - y * y * y / 2
    }

    /// Hermite smoothstep `3t² − 2t³`: zero slope at both ends.
    public static func smoothStep(_ t: Double) -> Double {
        let x = clamp01(t)
        return x * x * (3 - 2 * x)
    }

    /// GLSL-style smoothstep: 0 below `edge0`, 1 above `edge1`, smooth in between. With `edge0 == edge1` it is a
    /// hard step: 0 below the edge, 1 at or above it.
    public static func smoothStep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        if edge0 == edge1 { return x < edge0 ? 0 : 1 }
        return smoothStep(inverseLerp(edge0, edge1, x))
    }

    /// Perlin's smootherstep `6t⁵ − 15t⁴ + 10t³`: zero first and second derivatives at both ends.
    public static func smootherStep(_ t: Double) -> Double {
        let x = clamp01(t)
        return x * x * x * (x * (6 * x - 15) + 10)
    }

    /// Frame-rate independent exponential approach: moves `current` toward `target`, closing the fraction
    /// `1 − e^(−rate·dt)` of the gap. `rate` is per second (higher = snappier). Same result for one 0.1 s step as for
    /// ten 0.01 s steps.
    public static func damp(_ current: Double, toward target: Double, rate: Double, dt: Double) -> Double {
        guard dt > 0, rate > 0 else { return current }
        return target + (current - target) * exp(-rate * dt)
    }

    /// `damp` for vectors.
    public static func damp(_ current: Vec2, toward target: Vec2, rate: Double, dt: Double) -> Vec2 {
        guard dt > 0, rate > 0 else { return current }
        return target + (current - target) * exp(-rate * dt)
    }
}

/// Critically damped smooth follow (no spring constants to tune): eases a value toward a moving target without
/// overshooting, reaching it in roughly `smoothTime` seconds. Use it for cameras following a car, score counters,
/// and UI that tracks a game object. Stable for any `dt` (Game Programming Gems 4, "Critically Damped Ease-In/Out
/// Smoothing"). Keeps its own velocity between frames, so store the struct and call `update` every frame.
public struct SmoothFollow: Hashable, Codable, Sendable {
    /// The current (smoothed) value.
    public var position: Vec2
    /// The current rate of change, carried between updates.
    public var velocity: Vec2
    /// Approximate time to reach the target. Smaller is snappier; `0` snaps immediately.
    public var smoothTime: Double
    /// Optional speed limit (units/s) on the follow.
    public var maxSpeed: Double?

    /// Starts at rest at `position`.
    public init(position: Vec2, smoothTime: Double = 0.25, maxSpeed: Double? = nil) {
        self.position = position
        self.velocity = .zero
        self.smoothTime = smoothTime
        self.maxSpeed = maxSpeed
    }

    /// Advances by `dt` seconds toward `target` and returns the new position.
    @discardableResult
    public mutating func update(target: Vec2, dt: Double) -> Vec2 {
        position = SmoothFollow.smoothDamp(current: position, target: target, velocity: &velocity,
                                           smoothTime: smoothTime, dt: dt, maxSpeed: maxSpeed)
        return position
    }

    /// Jumps straight to `point` and stops (e.g. after a respawn).
    public mutating func snap(to point: Vec2) {
        position = point
        velocity = .zero
    }

    /// Scalar critically damped smoothing. Updates `velocity` in place; never overshoots `target`.
    /// `dt <= 0` returns `current` unchanged; `smoothTime <= 0` snaps to `target`.
    public static func smoothDamp(current: Double, target: Double, velocity: inout Double,
                                  smoothTime: Double, dt: Double, maxSpeed: Double? = nil) -> Double {
        guard dt > 0, dt.isFinite else { return current }
        guard smoothTime > 0 else { velocity = 0; return target }
        let omega = 2 / smoothTime
        let x = omega * dt
        let decay = 1 / (1 + x + 0.48 * x * x + 0.235 * x * x * x)
        var change = current - target
        if let maxSpeed, maxSpeed >= 0 {
            let maxChange = maxSpeed * smoothTime
            change = min(max(change, -maxChange), maxChange)
        }
        let goal = current - change
        let temp = (velocity + omega * change) * dt
        velocity = (velocity - omega * temp) * decay
        var output = goal + (change + temp) * decay
        // Never overshoot the original target. Already on it counts too: leftover velocity must not carry it past
        // (the classic `(target - current > 0) == (output > target)` test only caught one direction of that).
        let toTarget = target - current
        if (toTarget > 0 && output > target) || (toTarget < 0 && output < target) || (toTarget == 0 && output != target) {
            output = target
            velocity = 0
        }
        return output
    }

    /// Vector critically damped smoothing (see the scalar version). Never overshoots `target`.
    public static func smoothDamp(current: Vec2, target: Vec2, velocity: inout Vec2,
                                  smoothTime: Double, dt: Double, maxSpeed: Double? = nil) -> Vec2 {
        guard dt > 0, dt.isFinite else { return current }
        guard smoothTime > 0 else { velocity = .zero; return target }
        let omega = 2 / smoothTime
        let x = omega * dt
        let decay = 1 / (1 + x + 0.48 * x * x + 0.235 * x * x * x)
        var change = current - target
        if let maxSpeed, maxSpeed >= 0 { change = change.clamped(length: maxSpeed * smoothTime) }
        let goal = current - change
        let temp = (velocity + change * omega) * dt
        velocity = (velocity - temp * omega) * decay
        var output = goal + (change + temp) * decay
        // Never overshoot: if we passed the target (or were already on it and would drift off), stop on it.
        let toTarget = target - current
        if toTarget.dot(output - target) > 0 || (toTarget == .zero && output != target) {
            output = target
            velocity = .zero
        }
        return output
    }
}
