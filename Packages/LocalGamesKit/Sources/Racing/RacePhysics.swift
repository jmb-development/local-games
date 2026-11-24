import Foundation
import RealtimeKit

/// One kart's physics step, shared by the host (authoritative, inside `reduce`) and the client (prediction of the
/// local kart), so both run exactly the same rules: driving, drifting and drift mini-boosts, boost pads, the rocket
/// start, spin-outs, bump wobble and knockback, the grass and the outer wall. Kart–kart contact and items are
/// host-only (see `RaceSimulation` and `RaceItems`); their effects reach the client through the `KartState` in the
/// snapshot.
public enum RacePhysics {
    /// Arcade tuning: ~170°/s at full lock when slow, gentle enough for young drivers. With the grip and
    /// acceleration curves below: 0 → 216 (90%) in ~1.4 s, 0 → 240 in ~1.7 s, ~146°/s at full lock at 240.
    public static let params = CarParams(maxSpeed: 240, acceleration: 170, brake: 480, turnRate: 3.0, drag: 90,
                                         maxReverseSpeed: 80, fullTurnSpeed: 60)
    /// Collision radius of a car, sized to the kart as drawn (about 22 long and 14 wide, see
    /// `KartModel.displayScale`): between its half-width and half-length, so karts side by side stop a little apart
    /// and a nose sinks a little into whatever it hits.
    public static let carRadius: Double = 8.8
    /// Off the road, speed is capped at this fraction of `params.maxSpeed`.
    public static let offTrackSpeedFactor: Double = 0.4
    /// Extra deceleration (units/s²) while off the road and above the cap.
    public static let offTrackDrag: Double = 420
    /// Width of the grass strip beyond the road edge; an invisible wall stops cars beyond it.
    public static let grassWidth: Double = 70

    // MARK: Grip and momentum
    //
    // The car model itself (`CarModel`) turns at the same rate at any speed and accelerates evenly all the way
    // to top speed, which let every corner be taken flat out. These two curves give the kart a little weight:
    // fast karts run wider (so a lift, a dab of brake or a drift through the tightest bends pays off), and the
    // last stretch to top speed takes a moment (so a bump, the grass or a spin-out costs real time, and boosts,
    // which are exempt, matter more).

    /// Full grip (turn rate) up to this speed (units/s)...
    public static let gripFadeFrom: Double = 140
    /// ...then the turn rate drops by this share for every unit/s above it (15% less at the 240 top speed)...
    public static let gripFadePerSpeed: Double = 0.0015
    /// ...but never by more than this (reached at ~273 units/s, so boosting keeps 80% of the grip).
    public static let maxGripLoss: Double = 0.2
    /// Acceleration is full up to this share of the kart's current top speed...
    public static let accelTaperFrom: Double = 0.5
    /// ...and eases down linearly to this share of it at top speed (not while boosting).
    public static let accelAtTop: Double = 0.5

    /// The share of the full turn rate a kart has at `speed` (1 when slow, 0.85 at 240, 0.8 from ~273).
    public static func grip(atSpeed speed: Double) -> Double {
        guard speed.isFinite else { return 1 }
        return 1 - min(maxGripLoss, max(0, abs(speed) - gripFadeFrom) * gripFadePerSpeed)
    }

    /// The turn rate (rad/s at full lock) of kart `kart` at `speed`. A Toaster Rocket keeps the grip it would have
    /// at normal top speed (it is the comeback item, so it should stay easy to steer).
    public static func turnRate(atSpeed speed: Double, kart: KartState = .none) -> Double {
        let gripSpeed = kart.rocket > 0 ? min(abs(speed), params.maxSpeed) : speed
        return RaceKart.params(for: kart).turnRate * grip(atSpeed: gripSpeed)
    }

    /// The share of the full acceleration a kart has at `speed` when its top speed is `top`.
    public static func accelerationScale(speed: Double, top: Double) -> Double {
        guard speed.isFinite, top > 0 else { return 1 }
        let x = (speed / top - accelTaperFrom) / (1 - accelTaperFrom)
        return 1 - (1 - accelAtTop) * min(max(x, 0), 1)
    }

    /// The car tuning for kart `kart` moving at `speed`: `RaceKart.params(for:)` with the grip and acceleration
    /// curves applied. Everything that moves a kart (the step, the client's between-step render) goes through it.
    public static func tuning(speed: Double, kart: KartState) -> CarParams {
        var p = RaceKart.params(for: kart)
        p.turnRate = turnRate(atSpeed: speed, kart: kart)
        if !kart.isBoosting { p.acceleration *= accelerationScale(speed: speed, top: p.maxSpeed) }
        return p
    }

    /// The fastest steady speed (no boost) round a bend of `curvature` (1 / radius) at full lock: the speed at
    /// which the grip-limited turn rate just matches it. `.infinity` for a straight.
    public static func cornerSpeed(curvature: Double) -> Double {
        guard curvature > 1e-9, curvature.isFinite else { return .infinity }
        // `turnRate(v) - v * curvature` falls as v rises: bisect for where it crosses zero.
        var lo = 0.0, hi = max(params.turnRate / curvature, 1)
        if params.turnRate * grip(atSpeed: hi) - hi * curvature > 0 { return hi }
        for _ in 0..<40 {
            let mid = (lo + hi) / 2
            if params.turnRate * grip(atSpeed: mid) - mid * curvature > 0 { lo = mid } else { hi = mid }
        }
        return lo
    }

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
        /// The kart flew off a spoon ramp this step.
        public var launched = false
        /// The kart came down from a jump this step.
        public var landed = false
        /// The kart bounced off a meatball this step.
        public var bonked = false
        /// The kart went over a scene's open edge or into a gap this step (`KartState.fall` has started).
        public var fell = false
    }

    /// How many segments either side of the hint the projection searches (≈ 300+ units of road).
    public static func window(for track: Track) -> Int {
        max(4, track.centerline.segmentCount / 12)
    }

    /// Advances one plain car by `dt` seconds: `CarModel` driving, then the off-road speed cap and the outer wall
    /// (no drifting, boosts or pads). `segment` is last step's nearest segment (use `nil` for a fresh full search).
    public static func step(_ car: CarState, input: CarInput, track: Track, segment: Int?, dt: Double) -> Output {
        let out = kartStep(car, kart: .none, input: input, drift: false, track: track, pads: [], features: [],
                           segment: segment, dt: dt)
        return Output(car: out.car, segment: out.segment, offTrack: out.offTrack)
    }

    /// Advances one kart by `dt` seconds on `course` (its boost pads included). `drift` is the Drift button:
    /// held while turning at speed it starts a drift, and letting go of it ends one (see `RaceKart`).
    /// On a scene track, `moment` says which scene events are on and how many laps the kart has done (for the road
    /// surface under it: `RaceSceneCourse.surface`).
    public static func step(_ car: CarState, kart: KartState, input: CarInput, drift: Bool = false,
                            course: RaceCourse, segment: Int?, dt: Double, moment: RaceSceneMoment = .none)
        -> KartOutput {
        kartStep(car, kart: kart, input: input, drift: drift, track: course.track, pads: course.pads,
                 features: course.obstacles, segment: segment, dt: dt, scene: course.scene, moment: moment)
    }

    /// What a scene's road does to a kart beyond grip and drag (`RaceScene.Surface`), after a step from `car` to
    /// `next` on it: on a skiddy surface (flour, icing) some of the sideways momentum the turn would have shed
    /// carries on as a slide (knockback, so it decays as a shove does and the kart drifts wide of where it points);
    /// on a bumpy one (sprinkles, a rack's wires) the nose shimmies either way over the bumps, more the faster it
    /// goes. The shimmy is a function of where the kart is (it never builds up into a turn), so the host and my
    /// phone agree on it exactly.
    static func surfaceFeel(_ surface: RaceScene.Surface, from car: CarState, to next: inout CarState,
                            kart k: inout KartState) {
        if surface.slide > 0 {
            let side = next.forward.perpendicular
            let carried = (car.forward * car.speed).dot(side) * min(surface.slide, 0.9)
            var push = k.push + side * carried
            if push.length > RaceKart.maxPush { push = push.normalized * RaceKart.maxPush }
            if push.isFinite { k.push = push }
        }
        if surface.shimmy > 0 {
            let wave = 2 * Double.pi / surface.bumpSpacing
            func bumps(_ p: Vec2) -> Double { 0.5 * (sin(p.x * wave) + sin(p.y * wave)) }
            let pace = min(1, abs(next.speed) / params.maxSpeed)
            let nudge = surface.shimmy * pace * (bumps(next.position) - bumps(car.position))
            if nudge.isFinite { next.heading = AngleMath.wrap(next.heading + nudge) }
        }
    }

    /// One step of a fall (`KartState.fall`): no control, no motion; as the drop ends the tongs pick the kart up and
    /// carry it to where it goes back on the road (`RaceSceneCourse.respawn`), facing along it.
    static func fallStep(_ car: CarState, kart: KartState, track: Track, segment: Int?, scene: RaceSceneCourse?)
        -> KartOutput {
        var k = kart
        var next = car
        next.speed = 0
        k.fall -= 1
        if k.fall == RaceSceneRules.liftSteps {
            next = scene?.respawn(from: car.position) ?? {
                let proj = track.closestPoint(to: car.position)
                let pose = track.pose(atDistance: proj.distanceAlong)
                return CarState(position: pose.position, heading: pose.heading, speed: 0)
            }()
        }
        let proj = project(next.position, track: track, segment: k.fall == RaceSceneRules.liftSteps ? nil : segment)
        return KartOutput(car: next, kart: k, segment: proj.segmentIndex, offTrack: false, padHit: false,
                          driftBoost: 0)
    }

    /// The kart step. In order: the rocket start window, driving with the kart's current tuning (boosts, syrup,
    /// drift, a butter slick's slip) or flying straight on in the air, the spin-out slowdown and nose swing, bump
    /// wobble, knockback, the grass (not in the air), steaks and meatballs, the wall, the boost and syrup timers,
    /// the drift (start, build, let go for a mini-boost; frozen in the air), boost pads and butter, spoon ramp
    /// take-offs and landings.
    static func kartStep(_ car: CarState, kart: KartState, input rawInput: CarInput, drift driftHeld: Bool,
                         track: Track, pads: [BoostPad], features: [CourseFeature], segment: Int?,
                         dt: Double, scene: RaceSceneCourse? = nil, moment: RaceSceneMoment = .none) -> KartOutput {
        var k = kart
        if k.fall > 0 { return fallStep(car, kart: k, track: track, segment: segment, scene: scene) }
        var input = rawInput
        let wasAir = k.air > 0
        // Riding a scene's drifting platform: it carries the kart with it (host and my phone alike).
        var car = car
        if let scene, !wasAir {
            car.position = scene.carry(car.position, proj: project(car.position, track: track, segment: segment),
                                       step: moment.step)
        }
        // A scene's road surface: soap suds and melting ice cream slip, gravy and lawn drag.
        var surface = RaceScene.Surface.deck
        if let scene, !wasAir {
            surface = scene.surface(atDistance: project(car.position, track: track, segment: segment).distanceAlong,
                                    events: moment)
        }
        // What the kart is sitting on as the step starts (nothing while flying).
        var onButter = false, onSteak = false
        if !wasAir {
            for f in features where f.covers(car.position) {
                if f.kind == .butter { onButter = true } else if f.kind == .steak { onSteak = true }
            }
        }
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
        var next: CarState
        if wasAir {
            // In the air: on in a straight line at the take-off speed, whatever the controls say.
            next = car
            next.position += car.forward * (car.speed * dt)
        } else {
            var tuned = tuning(speed: car.speed, kart: k)
            if onButter { tuned.turnRate *= RaceKart.butterGrip }
            tuned.turnRate *= surface.grip(lap: moment.lap)
            next = CarModel.step(car, input: RaceKart.effectiveInput(input, kart: k), params: tuned, dt: dt)
            if k.rocket == 0 { surfaceFeel(surface, from: car, to: &next, kart: &k) }
        }
        if !next.position.isFinite || !next.speed.isFinite || !next.heading.isFinite {
            // Never let a bad number escape into a snapshot: put the car back on the road, stopped.
            let proj = track.closestPoint(to: car.position.isFinite ? car.position : .zero)
            let pose = track.pose(atDistance: proj.distanceAlong)
            return KartOutput(car: CarState(position: pose.position, heading: pose.heading, speed: 0),
                              kart: KartState(build: k.build),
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
        if offTrack && !wasAir {
            let cap = params.maxSpeed * offTrackSpeedFactor
            if next.speed > cap {
                next.speed = max(cap, next.speed - offTrackDrag * dt)
            } else if next.speed < -cap {
                next.speed = min(-cap, next.speed + offTrackDrag * dt)
            }
        }
        // Draggy going on a scene's gravy or lawn (a Toaster Rocket doesn't notice).
        if surface.speed < 1 && k.rocket == 0 && !wasAir {
            let cap = params.maxSpeed * surface.speed
            if next.speed > cap { next.speed = max(cap, next.speed - RaceKart.steakDrag * dt) }
        }
        // A steak is chewy going (a Toaster Rocket doesn't notice).
        if onSteak && k.rocket == 0 {
            let cap = params.maxSpeed * RaceKart.steakSpeedFactor
            if next.speed > cap { next.speed = max(cap, next.speed - RaceKart.steakDrag * dt) }
        }
        // Meatballs: bonk and bounce off (flying karts sail over them). The bounce is all knockback, so
        // the nose and the chase camera never snap round.
        var bonked = false
        if !wasAir {
            let reach = CourseFeature.meatballRadius + carRadius
            for f in features where f.kind == .meatball {
                let away = next.position - f.center
                let gap2 = away.lengthSquared
                guard gap2 < reach * reach else { continue }
                let normal = gap2 > 1e-9 ? away.normalized : next.forward * -1
                next.position = f.center + normal * reach
                let into = (next.forward * next.speed + k.push).dot(normal)
                guard into < 0 else { continue }
                let headOn = abs(next.forward.dot(normal))
                next.speed *= 1 - RaceKart.meatballSpeedLoss * headOn
                var push = k.push + normal * (-into * RaceKart.meatballBounce)
                if push.length > RaceKart.maxPush { push = push.normalized * RaceKart.maxPush }
                k.push = push.isFinite ? push : .zero
                bonked = true
            }
        }
        wall(&next, &k, proj: proj, track: track)

        if k.boost > 0 { k.boost -= 1 }
        if k.rocket > 0 { k.rocket -= 1 }
        if k.sticky > 0 { k.sticky -= 1 }

        // Drift: hold Drift while turning at speed to start one, keep holding it to build charge, and let go of it
        // for a mini-boost. Braking, the grass, a spin-out or slowing right down ends it too (no boost off the road).
        // In the air the drift is frozen: it neither builds nor ends until the kart is back down.
        var released = 0
        let side = input.steer > 0 ? 1 : (input.steer < 0 ? -1 : 0)
        let canDrift = driftHeld && k.spin == 0 && !offTrack && input.throttle > 0
            && next.speed >= RaceKart.driftMinSpeed
        if wasAir {
            // frozen
        } else if k.driftSide != 0 {
            if canDrift {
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
        } else if canDrift && side != 0 && abs(input.steer) >= RaceKart.driftStartSteer {
            k.driftSide = side
            k.drift = 1
        }

        var padHit = false
        if !wasAir, !offTrack, !pads.isEmpty, pads.contains(where: { $0.contains(next.position) }) {
            padHit = k.boost < RaceKart.padBoostSteps - 1
            k.boost = max(k.boost, RaceKart.padBoostSteps)
        }
        if onButter && !offTrack {
            padHit = padHit || k.boost < RaceKart.butterBoostSteps - 1
            k.boost = max(k.boost, RaceKart.butterBoostSteps)
        }

        // Spoon ramps: rolling off a lip at speed takes off; a flight counts down to the landing.
        var launched = false, landed = false
        if wasAir {
            k.air -= 1
            if k.air <= 0 {
                k.air = 0
                k.airSteps = 0
                landed = true
                if !offTrack { k.boost = max(k.boost, RaceKart.landingBoostSteps) }
            }
        } else if next.speed >= RaceKart.rampMinSpeed {
            for f in features where f.kind == .ramp {
                let lip = CourseFeature.rampHalfLength
                let before = f.local(car.position), after = f.local(next.position)
                guard before.x < lip, after.x >= lip, before.x > -lip - 20, abs(after.y) <= CourseFeature.rampHalfWidth,
                      next.forward.dot(Vec2(angle: f.heading)) > 0.3 else { continue }
                // The spoon's handle guides the take-off: a crooked kart is straightened half way (a little at most).
                let error = AngleMath.shortestDifference(from: next.heading, to: f.heading)
                let fix = min(max(error * RaceKart.rampGuide, -RaceKart.rampGuideMax), RaceKart.rampGuideMax)
                next.heading = AngleMath.wrap(next.heading + fix)
                let steps = RaceKart.flightSteps(speed: next.speed)
                k.air = steps
                k.airSteps = steps
                launched = true
                break
            }
        }
        // Over a scene's open edge or into a gap with nothing under it: down it goes, and the tongs come for it.
        if let scene, k.air == 0, scene.dropsOff(next.position, proj: proj, step: moment.step) {
            var fallen = KartState(build: k.build)
            fallen.fall = RaceSceneRules.fallSteps
            next.speed = 0
            var out = KartOutput(car: next, kart: fallen, segment: proj.segmentIndex, offTrack: false, padHit: false,
                                 driftBoost: 0)
            out.fell = true
            return out
        }
        var out = KartOutput(car: next, kart: k, segment: proj.segmentIndex, offTrack: offTrack, padHit: padHit,
                             driftBoost: released)
        out.launched = launched
        out.landed = landed
        out.bonked = bonked
        return out
    }

    /// Moves a kart `dt` seconds on between simulation steps for drawing: like the step's driving (straight on
    /// while it is in the air), without the course.
    public static func coast(_ car: CarState, kart: KartState, input: CarInput, dt: Double) -> CarState {
        if kart.fall > 0 { return car }
        var next: CarState
        if kart.isAirborne {
            next = car
            next.position += car.forward * (car.speed * dt)
        } else {
            next = CarModel.step(car, input: kart.spin > 0 ? .none : RaceKart.effectiveInput(input, kart: kart),
                                 params: tuning(speed: car.speed, kart: kart), dt: dt)
        }
        next.position += kart.push * dt
        return next
    }

    /// The heading change for one step of a wobble with `left` steps to go.
    static func swing(left: Int, total: Int, amplitude: Double, cycles: Double) -> Double {
        RaceKart.wobbleOffset(left: left - 1, total: total, amplitude: amplitude, cycles: cycles)
            - RaceKart.wobbleOffset(left: left, total: total, amplitude: amplitude, cycles: cycles)
    }

    /// The invisible wall at the far edge of the grass (`proj` is the kart's nearest centreline point): push back
    /// and lose speed in proportion to how head-on it was; a knock that was carrying the kart outward bounces back
    /// off it. Shared by the kart step and my phone's picture of a rival (`Rival.step`), which must never carry a
    /// kart through it.
    static func wall(_ next: inout CarState, _ k: inout KartState, proj: PathProjection, track: Track) {
        let limit = track.halfWidth + grassWidth - carRadius
        guard proj.distance > limit else { return }
        let normal = (proj.point - next.position).normalized
        next.position += normal * (proj.distance - limit)
        let headOn = abs(next.forward.dot(normal))
        next.speed *= 1 - 0.6 * headOn
        let outward = k.push.dot(normal)
        if outward < 0 { k.push -= normal * (1.6 * outward) }
    }

    /// Nearest centreline point, searching near `segment` when given (so close-together sections never swap).
    public static func project(_ p: Vec2, track: Track, segment: Int?) -> PathProjection {
        if let segment { return track.closestPoint(to: p, nearSegment: segment, window: window(for: track)) }
        return track.closestPoint(to: p)
    }
}
