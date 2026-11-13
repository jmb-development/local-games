import Foundation
import RealtimeKit

/// How a drawn kart moves on its springs: wheels that roll with its speed, front wheels that steer into the turn
/// it is making, a body that leans out of bends, squats when it pulls away (most of all on a boost) and dips when
/// it brakes, and squashes and settles when it lands or is bumped.
///
/// Purely visual and worked out on each phone from where the kart is drawn, frame to frame (its position,
/// heading, speed and height), so it needs nothing new from the host and costs nothing on the wire. Platform
/// independent and unit-tested; `Race3DScene` applies it to each kart's wheel, steering and body entities.
///
/// Signs (the kart's own frame: +x forward, +y up, +z to its right):
/// - `spin`: the wheels' turn about +z; negative while rolling forward (the tyre's top moves forward).
/// - `steer`: the front wheels' angle, positive steering right (to draw, turn them by `-steer` about +y).
/// - `roll`: the body's turn about +x; negative leans its top to the left (out of a right-hand bend).
/// - `pitch`: the body's turn about +z; positive lifts the nose.
/// - `squash`: 0 at rest; positive is squashed down.
public struct KartMotion: Sendable {
    /// The wheels' radius (units), for how fast they turn.
    public static let wheelRadius = 4.0
    /// Front to rear axle (units), for the steering angle a turn needs.
    public static let wheelbase = 17.0
    /// The most the front wheels turn either way (radians, about 29 degrees).
    public static let maxSteer = 0.5
    /// The fastest the wheels are drawn turning (radians per second, about 4 turns a second). Faster reads as
    /// a strobe on a 60 Hz screen; at this rate their marks still move smoothly.
    public static let maxSpinRate = 26.0
    /// Lean per unit of sideways acceleration, and the most it leans (radians, about 6 degrees).
    public static let rollPerAccel = 1.7e-4
    public static let maxRoll = 0.1
    /// Nose lift per unit of forward acceleration, and the most it pitches either way (about 4 degrees).
    public static let pitchPerAccel = 2.2e-4
    public static let maxPitch = 0.07

    public private(set) var spin: Double = 0
    public private(set) var steer: Double = 0
    public private(set) var roll: Double = 0
    public private(set) var pitch: Double = 0
    public private(set) var squash: Double = 0

    private var rollRate: Double = 0
    private var pitchRate: Double = 0
    private var squashRate: Double = 0
    private var last: (heading: Double, speed: Double, height: Double)?
    private var smoothedAccel: Double = 0

    public init() {}

    /// Moves the springs on by `dt` seconds for a kart drawn at `heading` (radians, the 2D convention: increasing
    /// turns right), going `speed` (units/s, negative in reverse), `height` above the road (in the air off a
    /// ramp). `spinning` (an item spin-out) leaves the steering alone; `bumped` (a knock from another kart) gives
    /// the body a jolt.
    public mutating func advance(heading: Double, speed: Double, height: Double, dt: Double, spinning: Bool = false,
                                 bumped: Bool = false) {
        guard dt > 0, dt.isFinite else { return }
        let step = min(dt, 0.1)
        defer { last = (heading, speed, height) }

        // Wheels: roll with the road, never faster than reads.
        let rate = min(max(speed / Self.wheelRadius, -Self.maxSpinRate), Self.maxSpinRate)
        spin = (spin - rate * step).truncatingRemainder(dividingBy: 2 * .pi)

        guard let last else { return }
        let yawRate = AngleMath.shortestDifference(from: last.heading, to: heading) / step
        let accel = (speed - last.speed) / step
        // Snapshots step speed unevenly: smooth the acceleration a little before the body reacts to it.
        smoothedAccel += (accel - smoothedAccel) * min(1, step * 14)
        let airborne = height > 0.5

        // Steering: the angle that would make the turn the kart is making.
        var target = 0.0
        if !spinning, !airborne, abs(speed) > 8 {
            let curvature = yawRate / speed
            target = min(max(atan(Self.wheelbase * curvature), -Self.maxSteer), Self.maxSteer)
        }
        steer += (target - steer) * min(1, step * 14)

        // Lean out of the turn (sideways acceleration is speed x yaw rate), squat and dive on the springs.
        let lateral = airborne || spinning ? 0 : speed * yawRate
        let rollTarget = min(max(-lateral * Self.rollPerAccel, -Self.maxRoll), Self.maxRoll)
        let pitchTarget = airborne ? 0 : min(max(smoothedAccel * Self.pitchPerAccel, -Self.maxPitch), Self.maxPitch)
        // Landing and knocks: a kick into the squash spring, which settles with a bounce.
        if last.height > 1.5 && height <= 0.5 { squashRate += min(4 + last.height * 0.25, 9) }
        if bumped { squashRate += 3 }
        // Springs step at no more than 1/60 s, so a long frame (a hitch) never makes them blow up.
        let substeps = max(1, Int((step * 60).rounded(.up)))
        let h = step / Double(substeps)
        for _ in 0..<substeps {
            Self.spring(&roll, &rollRate, toward: rollTarget, stiffness: 160, damping: 14, dt: h)
            Self.spring(&pitch, &pitchRate, toward: pitchTarget, stiffness: 140, damping: 12, dt: h)
            Self.spring(&squash, &squashRate, toward: 0, stiffness: 260, damping: 11, dt: h)
        }
        squash = min(max(squash, -0.6), 0.8)
    }

    /// One semi-implicit step of a damped spring.
    private static func spring(_ x: inout Double, _ v: inout Double, toward target: Double, stiffness: Double,
                               damping: Double, dt: Double) {
        v += (stiffness * (target - x) - damping * v) * dt
        x += v * dt
    }
}
