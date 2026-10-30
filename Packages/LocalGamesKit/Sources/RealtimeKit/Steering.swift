import Foundation

/// A top-down car: where it is, which way it points and how fast it is going along that direction.
/// The model is drift-free: velocity always points along `heading`.
public struct CarState: Hashable, Codable, Sendable {
    /// Position in world units.
    public var position: Vec2
    /// Facing direction in radians (RealtimeKit convention: 0 = `+x`, increasing clockwise on a y-down screen),
    /// kept wrapped to `(-π, π]` by `CarModel.step`.
    public var heading: Double
    /// Signed speed along `heading` in units/s (negative = reversing).
    public var speed: Double

    /// Creates a car state.
    public init(position: Vec2 = .zero, heading: Double = 0, speed: Double = 0) {
        self.position = position
        self.heading = heading
        self.speed = speed
    }

    /// Unit vector the car is facing.
    public var forward: Vec2 { Vec2(angle: heading) }
    /// Unit vector to the car's right (on a y-down screen).
    public var right: Vec2 { forward.perpendicular }
    /// World-space velocity (`forward × speed`).
    public var velocity: Vec2 { forward * speed }
}

/// One tick of player input for a car. Values are clamped to `-1...1` on creation; NaN becomes 0.
public struct CarInput: Hashable, Codable, Sendable {
    /// Steering: `-1` full left, `+1` full right, `0` straight.
    public var steer: Double
    /// Throttle: `+1` full forward, `-1` brake / reverse, `0` coast.
    public var throttle: Double

    /// Creates an input, clamping both axes to `-1...1`.
    public init(steer: Double = 0, throttle: Double = 0) {
        self.steer = CarInput.clampAxis(steer)
        self.throttle = CarInput.clampAxis(throttle)
    }

    /// No steering, no throttle.
    public static let none = CarInput()

    private enum CodingKeys: String, CodingKey { case steer, throttle }

    /// Decodes `{"steer": …, "throttle": …}`, clamping like `init` (inputs arrive from other phones as actions).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(steer: try c.decode(Double.self, forKey: .steer), throttle: try c.decode(Double.self, forKey: .throttle))
    }

    /// Clamps to `-1...1`; NaN → 0.
    public static func clampAxis(_ v: Double) -> Double {
        v > -1 ? (v < 1 ? v : 1) : (v <= -1 ? -1 : 0)
    }
}

/// Tuning for `CarModel`. Speeds are units/s, accelerations units/s², turn rates radians/s.
public struct CarParams: Hashable, Codable, Sendable {
    /// Top forward speed (reached at full throttle).
    public var maxSpeed: Double
    /// Top reverse speed (positive number; `0` disables reversing so braking just stops the car).
    public var maxReverseSpeed: Double
    /// Acceleration while speeding up (forward or in reverse).
    public var acceleration: Double
    /// Deceleration while braking (throttle against the direction of motion).
    public var brake: Double
    /// Maximum yaw rate at full steer once at or above `fullTurnSpeed`.
    public var turnRate: Double
    /// Speed at which steering reaches full strength; below it, turning scales linearly with speed (a parked car
    /// cannot spin on the spot). A value <= 0 means full steering at any non-zero speed.
    public var fullTurnSpeed: Double
    /// Deceleration while coasting or easing off the throttle (rolling resistance).
    public var drag: Double

    /// Creates a parameter set. `fullTurnSpeed` defaults to a quarter of `maxSpeed`; `maxReverseSpeed` to a third.
    public init(maxSpeed: Double, acceleration: Double, brake: Double, turnRate: Double, drag: Double,
                maxReverseSpeed: Double? = nil, fullTurnSpeed: Double? = nil) {
        self.maxSpeed = max(0, maxSpeed)
        self.acceleration = max(0, acceleration)
        self.brake = max(0, brake)
        self.turnRate = max(0, turnRate)
        self.drag = max(0, drag)
        self.maxReverseSpeed = max(0, maxReverseSpeed ?? maxSpeed / 3)
        self.fullTurnSpeed = max(1e-6, fullTurnSpeed ?? maxSpeed / 4)
    }

    private enum CodingKeys: String, CodingKey {
        case maxSpeed, maxReverseSpeed, acceleration, brake, turnRate, fullTurnSpeed, drag
    }

    /// Decodes the property names as keys, applying the same clamps as `init` (`maxReverseSpeed` and
    /// `fullTurnSpeed` may be omitted to get their defaults).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(maxSpeed: try c.decode(Double.self, forKey: .maxSpeed),
                  acceleration: try c.decode(Double.self, forKey: .acceleration),
                  brake: try c.decode(Double.self, forKey: .brake),
                  turnRate: try c.decode(Double.self, forKey: .turnRate),
                  drag: try c.decode(Double.self, forKey: .drag),
                  maxReverseSpeed: try c.decodeIfPresent(Double.self, forKey: .maxReverseSpeed),
                  fullTurnSpeed: try c.decodeIfPresent(Double.self, forKey: .fullTurnSpeed))
    }

    /// A lively arcade default for a world measured in points on a phone-sized track:
    /// 0 → 240 in ~1.3 s, stops from top speed in ~0.5 s, ~180°/s at full lock.
    public static let standard = CarParams(maxSpeed: 240, acceleration: 180, brake: 480, turnRate: 3.2, drag: 90)
}

/// Deterministic, drift-free top-down car physics. Pure: the same state, input, params and `dt` always give the
/// same result, so the host can run it in `reduce` and clients can run it for prediction.
///
/// Per step: (1) speed moves toward the throttle's target speed (`throttle × maxSpeed`, or `× maxReverseSpeed` when
/// negative) using `acceleration` to speed up, `brake × |throttle|` (at least `drag`) when the throttle opposes the
/// motion (stopping exactly at 0 before reversing), and `drag` when coasting/easing off; (2) heading turns by
/// `steer × turnRate × clamp(speed / fullTurnSpeed, -1, 1) × dt` (reversing inverts steering, like a real car);
/// (3) position advances along the new heading by `speed × dt`.
public enum CarModel {
    /// Returns the car after `dt` seconds of `input`. `dt <= 0` (or non-finite) returns `car` unchanged.
    public static func step(_ car: CarState, input: CarInput, params: CarParams, dt: Double) -> CarState {
        guard dt > 0, dt.isFinite else { return car }
        var next = car
        next.speed = newSpeed(car.speed, throttle: CarInput.clampAxis(input.throttle), params: params, dt: dt)

        let steer = CarInput.clampAxis(input.steer)
        // `fullTurnSpeed` is a public var, so it may have been set to 0 after init: 0 / 0 would be NaN and wrap the
        // heading to 0. Treat a non-positive value as "full grip at any speed".
        let grip: Double
        if params.fullTurnSpeed > 0 {
            grip = min(max(next.speed / params.fullTurnSpeed, -1), 1)
        } else {
            grip = next.speed > 0 ? 1 : (next.speed < 0 ? -1 : 0)
        }
        next.heading = AngleMath.wrap(car.heading + steer * params.turnRate * grip * dt)

        next.position = car.position + Vec2(angle: next.heading) * (next.speed * dt)
        return next
    }

    /// In-place variant of `step(_:input:params:dt:)`.
    public static func step(_ car: inout CarState, input: CarInput, params: CarParams, dt: Double) {
        car = step(car, input: input, params: params, dt: dt)
    }

    /// The speed after `dt` seconds with the given throttle (see the type's documentation for the rules).
    public static func newSpeed(_ speed: Double, throttle: Double, params: CarParams, dt: Double) -> Double {
        guard dt > 0, dt.isFinite else { return speed }
        let throttle = CarInput.clampAxis(throttle)
        let current = speed.isFinite ? speed : 0
        let target = throttle >= 0 ? throttle * params.maxSpeed : throttle * params.maxReverseSpeed

        // Throttle against the direction of motion: brake (in proportion to the pedal, never weaker than coasting),
        // stopping exactly at zero this step.
        let braking = max(params.brake * abs(throttle), params.drag) * dt
        if current > 0 && throttle < 0 { return max(current - braking, 0) }
        if current < 0 && throttle > 0 { return min(current + braking, 0) }

        if current == target { return current }
        let speedingUp = abs(target) > abs(current) && (throttle != 0)
        let rate = speedingUp ? params.acceleration : params.drag
        if current < target { return min(current + rate * dt, target) }
        return max(current - rate * dt, target)
    }
}
