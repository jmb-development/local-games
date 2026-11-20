import Foundation
import RealtimeKit

/// How a table piece (a salt shaker or a pepper mill, `FootballPieces`) is drawn on top of where it is: the body
/// language that gives it some weight. Purely visual and per phone (nothing here goes on the wire or changes play).
/// The scene tips each piece on the edge of its foot (`tipOffset`), so a lean reads as a real shaker rocking.
///
/// - **Facing** follows the snapshots at the figurine's real turning speed; anything faster (the host turning a
///   figurine at once for a lunge, a pass or a shot, or a hand-over between prediction and interpolation) becomes
///   an offset that eases away in about a tenth of a second, so the piece swings round instead of snapping.
/// - **Lean** rides a slightly underdamped spring (the `setDown` feel): it tips into a run as the figurine speeds up,
///   leans into turns, rocks back a touch and settles when it pulls up, snaps forward into a tackle or a dive, and
///   winds back while a shot is charged.
/// - **Stride** is a hop whose phase is carried from frame to frame (changing pace never makes it jump) and whose
///   height follows the speed smoothly, with a small side-to-side rock between steps.
/// - **Kick**: a quick forward flick and a short squash (80 ms down, then back on the `setDown` spring), skipped
///   under Reduce Motion like every other squash.
public struct FigureAnimator: Sendable {
    /// What the figurine is doing this frame, as drawn.
    public struct Input: Sendable, Equatable {
        public var position: Vec2
        public var velocity: Vec2
        public var facing: Double
        public var sprinting = false
        public var lunging = false
        public var diving = false
        public var aiming = false
        public var stunned = false
        /// In a slide tackle, or still on the floor after one.
        public var sliding = false

        public init(position: Vec2, velocity: Vec2, facing: Double, sprinting: Bool = false, lunging: Bool = false,
                    diving: Bool = false, aiming: Bool = false, stunned: Bool = false, sliding: Bool = false) {
            self.position = position
            self.velocity = velocity
            self.facing = facing
            self.sprinting = sprinting
            self.lunging = lunging
            self.diving = diving
            self.aiming = aiming
            self.stunned = stunned
            self.sliding = sliding
        }

        public init(_ view: Football.FigureView) {
            self.init(position: view.position, velocity: view.velocity, facing: view.facing,
                      sprinting: view.isSprinting, lunging: view.isLunging, diving: view.isDiving,
                      aiming: view.isAiming, stunned: view.isStunned, sliding: view.isSliding)
        }
    }

    /// The pose to draw.
    public struct Pose: Sendable, Equatable {
        /// The heading to draw (a 2D angle, like `FigureView.facing`).
        public var yaw: Double = 0
        /// Forward lean in radians (positive tips the head toward where it faces).
        public var pitch: Double = 0
        /// Sideways lean in radians (positive tips toward the figurine's left, the 2D `facing + pi/2` side), with
        /// the dizzy wobble folded in.
        public var roll: Double = 0
        /// Lift off the board in scene units (the stride's hop).
        public var bob: Double = 0
        /// Height scale (1: none). Widths scale by `1 + (1 - squash) / 2`.
        public var squash: Double = 1

        public init() {}
    }

    // Tuning. Angles in radians, rates per second.
    /// How much faster than the rules' turning speed the drawn facing may follow before the excess is smoothed.
    public static let turnAllowance: Double = 1.6
    /// How fast a facing snap eases away (about 0.1 s).
    public static let yawEase: Double = 20
    /// The lean spring: natural frequency and damping for running, and a stiffer one for tackles and dives.
    public static let leanFrequency: Double = 15
    public static let leanDamping: Double = 0.74
    public static let lungeFrequency: Double = 32
    public static let lungeDamping: Double = 0.85
    /// Lean per unit of acceleration (scene units per second squared) along and across the facing.
    public static let accelLean: Double = 0.1 / Football.accel
    public static let maxAccelLean: Double = 0.13
    /// Lean at running pace, and the extra while sprinting.
    public static let speedLean: Double = 0.07
    public static let sprintLean: Double = 0.06
    public static let lungeLean: Double = 0.5
    public static let diveLean: Double = 1.2
    /// A slide tackle: the piece tips back onto its heel, feet first along the board, and stays down until it
    /// gets up.
    public static let slideLean: Double = -1.05
    public static let aimLean: Double = -0.13
    /// Running pace for the stride (scene units per second; sprinting reaches about 1.3 of it).
    public static let pace: Double = 230
    public static let hopHeight: Double = 2.2
    public static let waddle: Double = 0.035
    /// The kick: forward flick (rad/s added to the lean spring) and squash depth.
    public static let kickFlick: Double = 5
    public static let kickSquash: Double = 0.9
    public static let squashDown: Double = 0.08
    public static let squashSettle: Double = 0.55

    public private(set) var pose = Pose()
    private var yawOffset: Double = 0
    private var lastFacing: Double?
    private var lastPosition: Vec2?
    private var lastVelocity: Vec2 = .zero
    private var accel: Vec2 = .zero
    private var pitchVelocity: Double = 0
    private var rollVelocity: Double = 0
    private var lean: Double = 0
    private var tilt: Double = 0
    private var phase: Double = 0
    private var stride: Double = 0
    private var wobbleWeight: Double = 0
    private var time: Double = 0
    private var squashAge: Double?

    public init() {}

    /// Snaps to `input` with no motion left over (a kickoff line-up).
    public mutating func reset(to input: Input) {
        self = FigureAnimator()
        lastFacing = input.facing
        lastPosition = input.position
        lastVelocity = input.velocity
        pose.yaw = input.facing
    }

    /// A kick (pass or shot) from this figurine: the flick and the squash.
    public mutating func kick(reduceMotion: Bool = false) {
        pitchVelocity += Self.kickFlick
        if !reduceMotion { squashAge = 0 }
    }

    /// Advances `dt` seconds (at the time scale `scale`, 1 normal, less in slow motion) to `input`.
    @discardableResult
    public mutating func update(_ input: Input, dt rawDt: Double, scale: Double = 1, reduceMotion: Bool = false) -> Pose {
        guard input.position.isFinite, input.velocity.isFinite, input.facing.isFinite else { return pose }
        if let last = lastPosition, last.distance(to: input.position) > FootballInterpolation.teleportDistance {
            reset(to: input)
            return pose
        }
        if lastPosition == nil { reset(to: input) }
        let dt = min(max(rawDt.isFinite ? rawDt : 0, 0), 0.05)
        time += dt

        // Facing: follow at the rules' turning speed, ease the rest.
        let target = input.facing
        if let last = lastFacing {
            let jump = AngleMath.shortestDifference(from: last, to: target)
            let natural = Football.turnRate * max(scale, 0.05) * dt * Self.turnAllowance + 0.02
            let excess = jump - min(max(jump, -natural), natural)
            yawOffset -= excess
            yawOffset = min(max(yawOffset, -Double.pi), Double.pi)
        }
        lastFacing = target
        yawOffset *= exp(-Self.yawEase * dt)
        if abs(yawOffset) < 1e-4 { yawOffset = 0 }
        pose.yaw = AngleMath.wrap(target + yawOffset)

        // Acceleration, low-passed (the velocity is piecewise linear between snapshots) and capped (a lunge or a
        // hand-over changes the velocity at once).
        if dt > 1e-5 {
            var a = (input.velocity - lastVelocity) / dt
            if a.length > 2.2 * Football.accel { a = a.normalized * (2.2 * Football.accel) }
            accel += (a - accel) * (1 - exp(-10 * dt))
        }
        lastVelocity = input.velocity
        lastPosition = input.position

        let forward = Vec2(angle: input.facing), left = forward.perpendicular
        let speed = input.velocity.length
        let busy = input.lunging || input.stunned || input.diving
        let reach = min(speed / Self.pace, 1.3)

        // Lean targets.
        var pitchTarget: Double
        var rollTarget: Double = 0
        let stiff: Bool
        if input.diving {
            pitchTarget = Self.diveLean
            stiff = true
        } else if input.sliding {
            pitchTarget = Self.slideLean
            stiff = true
        } else if input.lunging {
            pitchTarget = Self.lungeLean
            stiff = true
        } else if input.stunned {
            pitchTarget = 0
            stiff = false
        } else if input.aiming {
            pitchTarget = Self.aimLean
            stiff = false
        } else {
            let along = min(max(accel.dot(forward) * Self.accelLean, -Self.maxAccelLean), Self.maxAccelLean)
            pitchTarget = along + Self.speedLean * min(reach, 1) + (input.sprinting ? Self.sprintLean : 0)
            rollTarget = min(max(accel.dot(left) * Self.accelLean, -Self.maxAccelLean), Self.maxAccelLean)
            stiff = false
        }
        let w = stiff ? Self.lungeFrequency : Self.leanFrequency
        let z = stiff ? Self.lungeDamping : Self.leanDamping
        Self.spring(&lean, &pitchVelocity, toward: pitchTarget, w: w, z: z, dt: dt)
        Self.spring(&tilt, &rollVelocity, toward: rollTarget, w: Self.leanFrequency, z: Self.leanDamping, dt: dt)

        // Stride: a hop with a carried phase, its height following the speed.
        let strideTarget = busy || input.aiming ? 0 : min(reach, 1)
        stride += (strideTarget - stride) * (1 - exp(-8 * dt))
        phase += dt * (9 + 8 * min(reach, 1.3)) * max(scale, 0.05)
        if phase > 2 * Double.pi * 64 { phase = phase.truncatingRemainder(dividingBy: 2 * Double.pi) }
        let hop = abs(sin(phase)) * Self.hopHeight * stride
        let rock = reduceMotion ? 0 : sin(phase) * Self.waddle * stride

        // Dizzy wobble, faded in and out.
        let wobbling = input.stunned && !input.diving
        wobbleWeight += ((wobbling ? 1 : 0) - wobbleWeight) * (1 - exp(-10 * dt))
        let wobble = sin(time * 12) * 0.25 * wobbleWeight

        // The kick's squash: 80 ms down, then back with one small overshoot.
        var squash = 1.0
        if let age = squashAge {
            let depth = 1 - Self.kickSquash
            if age < Self.squashDown {
                squash = 1 - depth * age / Self.squashDown
            } else if age < Self.squashDown + Self.squashSettle {
                let t = age - Self.squashDown
                squash = 1 - depth * exp(-9 * t) * cos(14 * t)
            } else {
                squashAge = nil
            }
            if let a = squashAge { squashAge = a + dt }
        }

        pose.pitch = lean
        pose.roll = tilt + rock + wobble
        pose.bob = hop
        pose.squash = squash
        return pose
    }

    /// Where to move a piece with a round foot of `radius` so that, leaned by `pitch` and `roll` (as drawn: the
    /// body turned by `pitch` about local -Z, after `roll` about local +X), it rests on the lowest point of its
    /// rim instead of turning about the foot's centre (which would sink the leading edge into the board). A
    /// shaker or a mill tips on its edge like a real one; the offset is (forward, up, left) in the piece's own
    /// frame, `up` is never negative, and it is zero when the piece stands straight.
    public static func tipOffset(pitch: Double, roll: Double, radius: Double) -> (forward: Double, up: Double, left: Double) {
        guard pitch.isFinite, roll.isFinite, radius.isFinite, radius > 0 else { return (0, 0, 0) }
        let sp = sin(pitch), cp = cos(pitch), sr = sin(roll), cr = cos(roll)
        // The turned body's matrix R = Rz(-pitch) * Rx(roll). A rim point r(cos a, 0, sin a) ends at height
        // -r(sp cos a + cp sr sin a), lowest along (sp, cp sr).
        let n = (sp * sp + cp * cp * sr * sr).squareRoot()
        guard n > 1e-9 else { return (0, 0, 0) }
        let px = radius * sp / n, pz = radius * cp * sr / n
        // Keep that rim point where it was: offset = pivot - R * pivot.
        let rx = cp * px - sp * sr * pz
        let ry = -sp * px - cp * sr * pz
        let rz = cr * pz
        return (px - rx, -ry, pz - rz)
    }

    /// One step of a damped spring (semi-implicit Euler, stable at frame-sized steps for these frequencies).
    static func spring(_ x: inout Double, _ v: inout Double, toward target: Double, w: Double, z: Double, dt: Double) {
        guard dt > 0 else { return }
        // Sub-step so a long frame never overshoots wildly.
        let steps = max(1, Int((dt / 0.01).rounded(.up)))
        let h = dt / Double(steps)
        for _ in 0..<steps {
            v += (w * w * (target - x) - 2 * z * w * v) * h
            x += v * h
        }
    }
}
