import Foundation
import RealtimeKit

/// The motion rules shared by the host's simulation and the phone's prediction of its own figurine.
public enum FootballPhysics {
    /// A stick shorter than this doesn't turn the figurine.
    public static let steerThreshold: Double = 0.15

    /// Moves one figurine for `h` simulated seconds under `stick` (no lunge, no stun), keeping it on the board.
    public static func move(position p: inout Vec2, velocity v: inout Vec2, stick: Vec2, carrying: Bool, h: Double) {
        let control = carrying ? Football.carrierControl : 1
        v += stick.clamped(length: 1) * (Football.accel * control * h)
        v *= exp(-Football.friction * h)
        v = v.clamped(length: Football.maxSpeed)
        p += v * h
        keepOnBoard(&p, &v)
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
    public static func assistedLunge(from: Vec2, aim: Double, carrier: Vec2, carrierVelocity: Vec2) -> Double? {
        guard from.isFinite, carrier.isFinite, aim.isFinite,
              carrier.distance(to: from) < Football.tackleAssistRange else { return nil }
        let lead = carrier + (carrierVelocity.isFinite ? carrierVelocity : .zero) * (Football.lungeSeconds * 0.5)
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

    /// True when a ball at side offset `y` and height `z` (its bottom) fits through a goal's mouth.
    public static func inMouth(y: Double, z: Double) -> Bool {
        let dh = z + Football.ballRadius - Football.goalCenterHeight
        let r = Football.goalRadius - Football.ballRadius
        return y * y + dh * dh < r * r
    }

    /// Half-width of the mouth for a ball rolling on the board (about 32).
    public static var groundMouthHalfWidth: Double {
        let dh = Football.ballRadius - Football.goalCenterHeight
        let r = Football.goalRadius - Football.ballRadius
        return (r * r - dh * dh).squareRoot()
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
