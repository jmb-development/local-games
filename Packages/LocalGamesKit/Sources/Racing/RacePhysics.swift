import Foundation
import RealtimeKit

/// One kart's physics step, shared by the host (authoritative, inside `reduce`) and the client (prediction of the
/// local kart), so both run exactly the same rules: driving, drifting and drift mini-boosts, boost pads, the rocket
/// start, spin-outs, bump wobble and knockback, the grass and the outer wall. Kart–kart contact and items are
/// host-only (see `RaceSimulation` and `RaceItems`); their effects reach the client through the `KartState` in the
/// snapshot.
public enum RacePhysics {
    /// Arcade tuning: 0 → 240 in ~1.4 s, ~170°/s at full lock, gentle enough for young drivers.
    public static let params = CarParams(maxSpeed: 240, acceleration: 170, brake: 480, turnRate: 3.0, drag: 90,
                                         maxReverseSpeed: 80, fullTurnSpeed: 60)
    /// Collision radius of a car.
    public static let carRadius: Double = 11
    /// Off the road, speed is capped at this fraction of `params.maxSpeed`.
    public static let offTrackSpeedFactor: Double = 0.4
    /// Extra deceleration (units/s²) while off the road and above the cap.
    public static let offTrackDrag: Double = 420
    /// Width of the grass strip beyond the road edge; an invisible wall stops cars beyond it.
    public static let grassWidth: Double = 70

    /// Result of the plain `step` (no kart extras).
    public struct Output: Hashable, Sendable {
        /// The car after the step.
        public var car: CarState
        /// Nearest centreline segment (pass it back as the next step's hint).
        public var segment: Int
        /// True when the car's centre is off the road.
        public var offTrack: Bool
    }

    /// Result of the kart `step`.
    public struct KartOutput: Hashable, Sendable {
        public var car: CarState
        public var kart: KartState
        public var segment: Int
        public var offTrack: Bool
        /// The kart rolled onto a boost pad this step.
        public var padHit: Bool
        /// A drift was let go this step and gave a mini-boost of this tier (0 = none).
        public var driftBoost: Int
    }

    /// How many segments either side of the hint the projection searches (≈ 300+ units of road).
    public static func window(for track: Track) -> Int {
        max(4, track.centerline.segmentCount / 12)
    }

    /// Advances one plain car by `dt` seconds: `CarModel` driving, then the off-road speed cap and the outer wall
    /// (no drifting, boosts or pads). `segment` is last step's nearest segment (use `nil` for a fresh full search).
    public static func step(_ car: CarState, input: CarInput, track: Track, segment: Int?, dt: Double) -> Output {
        let out = kartStep(car, kart: .none, input: input, track: track, pads: [], segment: segment, dt: dt)
        return Output(car: out.car, segment: out.segment, offTrack: out.offTrack)
    }

    /// Advances one kart by `dt` seconds on `course` (its boost pads included).
    public static func step(_ car: CarState, kart: KartState, input: CarInput, course: RaceCourse, segment: Int?,
                            dt: Double) -> KartOutput {
        kartStep(car, kart: kart, input: input, track: course.track, pads: course.pads, segment: segment, dt: dt)
    }

    /// The kart step. In order: the rocket start window, driving with the kart's current tuning (boosts, syrup,
    /// drift), the spin-out slowdown and nose swing, bump wobble, knockback, the grass and the wall, the boost and
    /// syrup timers, the drift (start, build, let go for a mini-boost) and the boost pads.
    static func kartStep(_ car: CarState, kart: KartState, input rawInput: CarInput, track: Track, pads: [BoostPad],
                         segment: Int?, dt: Double) -> KartOutput {
        var k = kart
        var input = rawInput
        // Rocket start: let go of the brake just after "GO".
        if k.launch > 0 {
            if input.throttle > 0 {
                k.boost = max(k.boost, RaceKart.launchBoostSteps)
                k.launch = 0
            } else {
                k.launch -= 1
            }
        }
        if k.spin > 0 {
            // No control while spinning; the kart keeps rolling at the spin-out floor speed (never a dead stop).
            input = CarInput(steer: 0, throttle: car.speed >= 0 ? RaceKart.spinFloorSpeed / params.maxSpeed : 0)
            k.drift = 0
            k.driftSide = 0
        }
        var next = CarModel.step(car, input: input, params: RaceKart.params(for: k), dt: dt)
        if !next.position.isFinite || !next.speed.isFinite || !next.heading.isFinite {
            // Never let a bad number escape into a snapshot: put the car back on the road, stopped.
            let proj = track.closestPoint(to: car.position.isFinite ? car.position : .zero)
            let pose = track.pose(atDistance: proj.distanceAlong)
            return KartOutput(car: CarState(position: pose.position, heading: pose.heading, speed: 0), kart: .none,
                              segment: proj.segmentIndex, offTrack: false, padHit: false, driftBoost: 0)
        }
        if k.spin > 0 {
            let floor = RaceKart.spinFloorSpeed, slow = RaceKart.spinDeceleration * dt
            if next.speed > floor { next.speed = max(floor, next.speed - slow) }
            if next.speed < -floor { next.speed = min(-floor, next.speed + slow) }
            next.heading = AngleMath.wrap(next.heading + swing(left: k.spin, total: RaceKart.spinSteps,
                                                              amplitude: RaceKart.spinWobble, cycles: 2))
            k.spin -= 1
        }
        if k.wobble > 0 {
            next.heading = AngleMath.wrap(next.heading + swing(left: k.wobble, total: RaceKart.wobbleSteps,
                                                              amplitude: RaceKart.bumpWobble, cycles: 1.5))
            k.wobble -= 1
        }
        if k.push != .zero {
            next.position += k.push * dt
            k.push = k.push * RaceKart.pushDecay
            if !k.push.isFinite || k.push.length < 2 { k.push = .zero }
        }

        let proj = project(next.position, track: track, segment: segment)
        let offTrack = proj.distance > track.halfWidth
        if offTrack {
            let cap = params.maxSpeed * offTrackSpeedFactor
            if next.speed > cap {
                next.speed = max(cap, next.speed - offTrackDrag * dt)
            } else if next.speed < -cap {
                next.speed = min(-cap, next.speed + offTrackDrag * dt)
            }
        }
        // Invisible wall at the far edge of the grass: push back and lose speed in proportion to how head-on it was;
        // a knock that was carrying the kart outward bounces back off it.
        let limit = track.halfWidth + grassWidth - carRadius
        if proj.distance > limit {
            let normal = (proj.point - next.position).normalized
            next.position += normal * (proj.distance - limit)
            let headOn = abs(next.forward.dot(normal))
            next.speed *= 1 - 0.6 * headOn
            let outward = k.push.dot(normal)
            if outward < 0 { k.push -= normal * (1.6 * outward) }
        }

        if k.boost > 0 { k.boost -= 1 }
        if k.rocket > 0 { k.rocket -= 1 }
        if k.sticky > 0 { k.sticky -= 1 }

        // Drift: steer hard at speed to start one, keep the steering over to that side to build charge, and
        // straighten up (or turn the other way) to let it go for a mini-boost.
        var released = 0
        let side = input.steer > 0 ? 1 : (input.steer < 0 ? -1 : 0)
        let canDrift = k.spin == 0 && !offTrack && input.throttle > 0 && next.speed >= RaceKart.driftMinSpeed
        if k.driftSide != 0 {
            if canDrift && side == k.driftSide && abs(input.steer) >= RaceKart.driftHoldSteer {
                k.drift += 1
            } else {
                let tier = k.driftTier
                if tier > 0 && !offTrack && k.spin == 0 {
                    k.boost = max(k.boost, RaceKart.driftBoostSteps[tier - 1])
                    released = tier
                }
                k.drift = 0
                k.driftSide = 0
            }
        } else if canDrift && abs(input.steer) >= RaceKart.driftStartSteer {
            k.driftSide = side
            k.drift = 1
        }

        var padHit = false
        if !offTrack, !pads.isEmpty, pads.contains(where: { $0.contains(next.position) }) {
            padHit = k.boost < RaceKart.padBoostSteps - 1
            k.boost = max(k.boost, RaceKart.padBoostSteps)
        }
        return KartOutput(car: next, kart: k, segment: proj.segmentIndex, offTrack: offTrack, padHit: padHit,
                          driftBoost: released)
    }

    /// The heading change for one step of a wobble with `left` steps to go.
    static func swing(left: Int, total: Int, amplitude: Double, cycles: Double) -> Double {
        RaceKart.wobbleOffset(left: left - 1, total: total, amplitude: amplitude, cycles: cycles)
            - RaceKart.wobbleOffset(left: left, total: total, amplitude: amplitude, cycles: cycles)
    }

    /// Nearest centreline point, searching near `segment` when given (so close-together sections never swap).
    public static func project(_ p: Vec2, track: Track, segment: Int?) -> PathProjection {
        if let segment { return track.closestPoint(to: p, nearSegment: segment, window: window(for: track)) }
        return track.closestPoint(to: p)
    }
}
