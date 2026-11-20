import Foundation
import RealtimeKit

/// The motion rules shared by the host's simulation and the phone's prediction of its own figurine.
public enum FootballPhysics {
    /// A stick shorter than this doesn't turn the figurine.
    public static let steerThreshold: Double = 0.15

    /// Moves one figurine for `h` simulated seconds under `stick` (no lunge, no stun), keeping it on the board.
    /// `sprint` runs harder (`Football.sprintBoost`).
    public static func move(position p: inout Vec2, velocity v: inout Vec2, stick: Vec2, carrying: Bool, h: Double,
                            sprint: Bool = false) {
        let control = (carrying ? Football.carrierControl : 1) * (sprint ? Football.sprintBoost : 1)
        v += stick.clamped(length: 1) * (Football.accel * control * h)
        v *= exp(-Football.friction * h)
        v = v.clamped(length: Football.maxSpeed)
        p += v * h
        keepOnBoard(&p, &v)
    }

    /// True when a figurine with this stick and stamina sprints: the stick out at (nearly) its rim, stamina left,
    /// and not waiting to get its breath back.
    public static func isSprinting(stick: Vec2, stamina: Double, winded: Bool) -> Bool {
        stick.isFinite && stick.length >= Football.sprintStick && stamina > 0 && !winded
    }

    /// Stamina after `h` simulated seconds: draining while sprinting, refilling otherwise (twice as fast with the
    /// stick at rest). Running dry leaves the figurine winded until it refills to `Football.windedUntil`.
    public static func updateStamina(_ stamina: inout Double, winded: inout Bool, sprinting: Bool, resting: Bool,
                                     h: Double) {
        guard h > 0, h.isFinite else { return }
        if sprinting {
            stamina = max(0, stamina - h / Football.sprintSeconds)
            if stamina <= 0 { winded = true }
        } else {
            stamina = min(1, stamina + h / Football.recoverSeconds * (resting ? 2 : 1))
            if winded && stamina >= Football.windedUntil { winded = false }
        }
    }

    /// The heading for a dive from `from` aimed roughly at `aim` (radians) at a fast ball at `ball` (rolling
    /// or flying with `velocity`, `z` high) coming its way: toward the first point on the ball's path the dive can
    /// reach in time, if that point is within `Football.tackleAssistAngle * 1.4` of the aim (or any heading when
    /// `aim` is nil). `nil` otherwise: the ball is too slow, too high, going away, or out of reach.
    public static func assistedDive(from: Vec2, aim: Double?, ball: Vec2, z: Double, velocity: Vec2) -> Double? {
        guard from.isFinite, ball.isFinite, velocity.isFinite, z.isFinite,
              velocity.length > Football.blockSpeed, z < Football.diveReachHeight + 20 else { return nil }
        guard (from - ball).dot(velocity) > 0 else { return nil }   // coming my way
        let reach = Football.grabDistance + Football.diveReachExtra
        var t = 0.0
        while t <= Football.lungeSeconds + 0.15 {
            let p = ball + velocity * t
            let travel = Football.lungeSpeed * min(t, Football.lungeSeconds)
            let d = p.distance(to: from)
            if d - reach <= travel {
                let heading = d > 0.5 ? (p - from).angle : (aim ?? 0)
                if let aim, abs(AngleMath.shortestDifference(from: aim, to: heading)) > Football.tackleAssistAngle * 1.4 {
                    return nil
                }
                return heading
            }
            t += 1.0 / 60
        }
        return nil
    }

    /// Pushes a figurine back inside the rim, cancelling its speed into the wall.
    public static func keepOnBoard(_ p: inout Vec2, _ v: inout Vec2) {
        let mx = Football.halfLength - Football.figureRadius
        let my = Football.halfWidth - Football.figureRadius
        if p.x > mx { p.x = mx; v.x = min(v.x, 0) }
        if p.x < -mx { p.x = -mx; v.x = max(v.x, 0) }
        if p.y > my { p.y = my; v.y = min(v.y, 0) }
        if p.y < -my { p.y = -my; v.y = max(v.y, 0) }
    }

    /// Facing after `h` seconds of turning toward `stick` (unchanged for a resting stick).
    public static func turn(_ facing: Double, toward stick: Vec2, h: Double) -> Double {
        guard stick.length > steerThreshold else { return facing }
        return AngleMath.rotate(facing, toward: stick.angle, maxDelta: Football.turnRate * h)
    }

    /// The heading for a tackle lunge from `from` aimed at `aim` (radians) when an opposing carrier at `carrier` is
    /// within `Football.tackleAssistRange` and `Football.tackleAssistAngle` of it: straight at them, leading them
    /// a little. `nil` otherwise (lunge where aimed).
    public static func assistedLunge(from: Vec2, aim: Double, carrier: Vec2, carrierVelocity: Vec2,
                                     slide: Bool = false) -> Double? {
        guard from.isFinite, carrier.isFinite, aim.isFinite,
              carrier.distance(to: from) < Football.tackleAssistRange * (slide ? 1.3 : 1) else { return nil }
        let time = slide ? Football.slideSeconds : Football.lungeSeconds
        let lead = carrier + (carrierVelocity.isFinite ? carrierVelocity : .zero) * (time * 0.5)
        let to = lead - from
        guard to.length > 0.001,
              abs(AngleMath.shortestDifference(from: aim, to: to.angle)) < Football.tackleAssistAngle else { return nil }
        return to.angle
    }

    /// Where a dribbled ball sits for a carrier at `position` facing `facing`. It always stays inside the rim:
    /// you can't walk the ball into a goal, you have to kick it in.
    public static func dribbleSpot(position: Vec2, facing: Double) -> Vec2 {
        var b = position + Vec2(angle: facing) * Football.dribbleOffset
        let my = Football.halfWidth - Football.ballRadius - 1
        let mx = Football.halfLength - Football.ballRadius - 1
        b.y = min(max(b.y, -my), my)
        b.x = min(max(b.x, -mx), mx)
        return b
    }

    /// How far either side of the middle the ball's centre can pass between the posts (41).
    public static var mouthHalfWidth: Double { Football.goalHalfWidth - Football.ballRadius }
    /// The highest the ball's bottom can be and still pass under the bar (36).
    public static var mouthTop: Double { Football.goalHeight - 2 * Football.ballRadius }

    /// True when a ball at side offset `y` and height `z` (its bottom) fits through a goal's mouth.
    public static func inMouth(y: Double, z: Double) -> Bool {
        abs(y) < mouthHalfWidth && z < mouthTop
    }

    /// Half-width of the mouth for a ball rolling on the board (the same as anywhere under the bar: the mouth is
    /// a rectangle).
    public static var groundMouthHalfWidth: Double { mouthHalfWidth }

    // MARK: Passing

    /// How fast a lunge runs: a slide tackle further and faster than a standing one.
    public static func lungeSpeed(sliding: Bool) -> Double {
        sliding ? Football.slideSpeed : Football.lungeSpeed
    }

    /// The speed to strike a ground pass at so it still rolls at `Football.passArriveSpeed` after `distance`
    /// (rolling friction takes `rollFriction` off the speed per unit travelled), within the pass limits.
    public static func passSpeed(distance: Double) -> Double {
        guard distance.isFinite else { return Football.passMinSpeed }
        let v = Football.passArriveSpeed + Football.rollFriction * max(0, distance)
        return min(max(v, Football.passMinSpeed), Football.passMaxSpeed)
    }

    /// Seconds a lofted pass of `distance` spends in the air.
    public static func lobFlightTime(distance: Double) -> Double {
        guard distance.isFinite else { return Football.lobBaseTime }
        return min(Football.lobBaseTime + max(0, distance) / Football.lobTimePerUnit, Football.lobMaxTime)
    }

    /// Ground speed and upward speed for a lofted pass that comes down `Football.lobLanding` of `distance` away
    /// (air drag slows it a little on the way).
    public static func lobVelocity(distance: Double) -> (Double, Double) {
        let t = lobFlightTime(distance: distance)
        let k = Football.airDrag
        let carry = Football.lobLanding * max(0, distance.isFinite ? distance : 0)
        let ground = carry * k / (1 - exp(-k * t))
        return (min(ground, Football.passMaxSpeed), Football.gravity * t / 2)
    }

    /// Where a ball in flight from `position` (`z` up, moving `velocity`, `vz`) comes down on the board.
    public static func landing(position: Vec2, z: Double, velocity: Vec2, vz: Double) -> (point: Vec2, time: Double) {
        guard z > 0 || vz > 0, position.isFinite, velocity.isFinite, z.isFinite, vz.isFinite else { return (position, 0) }
        let g = Football.gravity
        let t = (vz + (vz * vz + 2 * g * max(0, z)).squareRoot()) / g
        let k = Football.airDrag
        return (clampedToBoard(position + velocity * ((1 - exp(-k * t)) / k), margin: Football.ballRadius), t)
    }

    /// True when one of `opponents` stands across a ground pass from `from` along `dir` for `distance` (close
    /// enough to the line to take it, past the passer's feet and short of the target).
    public static func laneBlocked(opponents: [Vec2], from: Vec2, dir: Vec2, distance: Double) -> Bool {
        for o in opponents {
            let rel = o - from
            let along = rel.dot(dir)
            guard along > Football.figureRadius, along < distance - Football.figureRadius else { continue }
            if abs(dir.cross(rel)) < Football.laneBlockDistance { return true }
        }
        return false
    }

    /// `p` kept `margin` inside the rim.
    public static func clampedToBoard(_ p: Vec2, margin: Double) -> Vec2 {
        Vec2(min(max(p.x, -Football.halfLength + margin), Football.halfLength - margin),
             min(max(p.y, -Football.halfWidth + margin), Football.halfWidth - margin))
    }

    public enum BallEvent: Equatable {
        case none
        /// Crossed into the goal at that end (+1 = the +x end).
        case goal(side: Int)
        /// Bounced off the rim.
        case wall
    }

    /// Moves a loose ball for `h` simulated seconds: flight, bounces, rolling friction, the rim and the goals.
    public static func moveBall(position p: inout Vec2, z: inout Double, velocity v: inout Vec2, vz: inout Double,
                                h: Double) -> BallEvent {
        var event = BallEvent.none
        if z > 0 || vz > 0 {
            vz -= Football.gravity * h
            z += vz * h
            v *= exp(-Football.airDrag * h)
            if z <= 0 {
                z = 0
                if vz < -80 {
                    vz = -vz * Football.floorBounce
                    v *= 0.85
                } else {
                    vz = 0
                }
            }
        } else {
            v *= exp(-Football.rollFriction * h)
            if v.length < 4 { v = .zero }
        }
        p += v * h
        let my = Football.halfWidth - Football.ballRadius
        if p.y > my { p.y = my; v.y = -abs(v.y) * Football.wallBounce; event = .wall }
        if p.y < -my { p.y = -my; v.y = abs(v.y) * Football.wallBounce; event = .wall }
        let mx = Football.halfLength - Football.ballRadius
        if abs(p.x) > mx {
            let side = p.x > 0 ? 1 : -1
            if inMouth(y: p.y, z: z) {
                if abs(p.x) > Football.halfLength + Football.ballRadius { return .goal(side: side) }
            } else {
                p.x = Double(side) * mx
                v.x = -Double(side) * abs(v.x) * Football.wallBounce
                event = .wall
            }
        }
        return event
    }
}
