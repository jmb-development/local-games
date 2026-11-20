import Foundation
import GameCore
import RealtimeKit

/// The computer's football sense, shared by the host's helpers (figurines nobody controls) and by computer players
/// in the lobby (`FootballBot`, which sees only the public view). It reads a `Pitch` (positions any phone can see)
/// and returns what one figurine should do now.
///
/// - **With the ball:** shoot when in range with a decent angle and facing the goal (aiming away from the nearest
///   defender); pass when pressed and the teammate is freer, or when the teammate is clearly better placed;
///   otherwise dribble toward the goal, sidestepping a defender in the way and keeping off the rim.
/// - **Teammate has it:** run into space ahead of them on the other side of the board.
/// - **They have it:** the nearer of the two closes the carrier down to a step away on the goal side (rather than
///   running into them) and tackles when close and facing them, but never in the first moment after the carrier
///   got the ball (`tackleGrace`); the other covers the second attacker, or guards the mouth when the ball is near.
/// - **Loose:** the nearer runs to where it can first meet the rolling ball (`intercept`); the other takes up a
///   sensible spot.
///
/// `skill` (0…1) sets shooting range, aim noise, tackle timing (weak players lunge from too far and whiff),
/// steering noise and how often it passes.
public enum FootballBrain {
    public struct Fig: Sendable, Equatable {
        public var position: Vec2
        public var velocity: Vec2
        public var facing: Double
        public var busy: Bool
    }

    /// What the computer knows about the board.
    public struct Pitch: Sendable, Equatable {
        public var figs: [Fig]
        public var ball: Vec2
        public var ballZ: Double
        public var ballVZ: Double = 0
        public var ballVelocity: Vec2
        public var owner: Int?
        /// The loose ball is a struck shot.
        public var ballShot = false
        /// The host's roll for this shot (nil from a snapshot: a fresh roll each think).
        public var shotRoll: Double?
        /// Seconds the carrier has had the ball (unknown: `.infinity`, no grace).
        public var ownerHeld: Double = .infinity
        /// Seconds of match so far (nil: unknown). Drives the slow steering wander.
        public var clock: Double?
        /// The figurine the loose ball was passed to.
        public var passTarget: Int?

        init(state s: Football.State) {
            figs = s.figures.map { Fig(position: $0.position, velocity: $0.velocity, facing: $0.facing, busy: $0.isBusy) }
            ball = s.ball.position
            ballZ = s.ball.z
            ballVZ = s.ball.vz
            ballVelocity = s.ball.velocity
            owner = s.ball.owner
            ballShot = s.ball.isShot
            shotRoll = s.ball.shotRoll
            ownerHeld = s.carried
            clock = s.played
            passTarget = s.ball.passTarget
        }

        public init(view: Football.PublicView) {
            figs = view.figures.map { Fig(position: $0.position, velocity: $0.velocity, facing: $0.facing, busy: $0.isBusy) }
            ball = view.ball.position
            ballZ = view.ball.z
            ballVZ = view.ball.vz
            ballVelocity = view.ball.velocity
            owner = view.ball.owner
            ballShot = view.ball.isShot
            clock = Double(view.tick) * Football.dt
            passTarget = view.ball.target
        }
    }

    public struct Shot: Sendable, Equatable {
        public var u: Double
        public var v: Double
        /// Real steps to hold Shoot before releasing.
        public var hold: Int
    }

    public struct Intent: Sendable, Equatable {
        public var stick: Vec2 = .zero
        public var pass = false
        /// The pass goes through the air (an opponent stands across the ground line).
        public var lob = false
        public var tackle = false
        /// The tackle is a slide (the carrier is a little out of reach of a standing one).
        public var slide = false
        public var shot: Shot?
        /// The teammate is much better placed to defend (for a player who can switch).
        public var wantsSwitch = false
        /// The tackle is a dive at a shot coming at our goal.
        public var dive = false
    }

    /// A carrier who got the ball less than this long ago (seconds) is not tackled: the computer closes them down
    /// first, so whoever just took a pass or kicks off isn't tackled on the spot.
    public static let tackleGrace: Double = 0.45
    /// How far (centre to centre) a pressing defender stays from the carrier while it waits to tackle: just
    /// clear of touching (`2 * figureRadius`), so it neither shoves into them nor hangs back.
    public static let jockeyDistance: Double = 2 * Football.figureRadius + 6
    /// The top speed the computer plans with when racing to a loose ball (a little under the real ~230, for the
    /// time it takes to get going).
    public static let chaseSpeed: Double = 200
    /// The covering defender keeps at least this far from the one pressing.
    public static let coverGap: Double = 95

    public static func think(_ p: Pitch, me f: Int, skill: Double, rng: inout GameRNG) -> Intent {
        guard p.figs.count == 4, f >= 0, f < 4 else { return Intent() }
        let skill = min(max(skill, 0), 1)
        var intent: Intent
        if p.owner == nil, let heading = dive(p, me: f, skill: skill, rng: &rng) {
            return Intent(stick: Vec2(angle: heading), tackle: true, dive: true)
        } else if p.owner == f {
            intent = withBall(p, me: f, skill: skill, rng: &rng)
        } else if let o = p.owner, Football.team(ofFigure: o) == Football.team(ofFigure: f) {
            intent = Intent(stick: support(p, me: f, carrier: o))
        } else if let o = p.owner {
            intent = defend(p, me: f, carrier: o, skill: skill, rng: &rng)
        } else {
            intent = loose(p, me: f)
        }
        // Steering noise: weaker players wander a little. With a clock it is a slow drift (a fresh roll every
        // think turned the figurine a few degrees back and forth ten times a second, which read as twitching);
        // the roll is still drawn so the rest of the random stream is unchanged.
        let noise = 0.2 * (1 - skill)
        if noise > 0, intent.stick.length > 0.01 {
            let roll = Double.random(in: -noise...noise, using: &rng)
            intent.stick = intent.stick.rotated(by: p.clock.map { noise * wander($0, figure: f) } ?? roll)
        }
        return intent
    }

    /// A smooth value in -1...1 that drifts over a few seconds, different for each figurine.
    static func wander(_ t: Double, figure f: Int) -> Double {
        guard t.isFinite else { return 0 }
        let k = Double(f)
        return 0.6 * sin(t * 1.7 + k * 2.3) + 0.4 * sin(t * 0.73 + k * 5.1)
    }

    // MARK: Pieces

    static func opponents(of f: Int) -> [Int] { Football.figures(ofTeam: 1 - Football.team(ofFigure: f)) }

    static func goals(for f: Int) -> (attack: Vec2, own: Vec2) {
        let sign = Football.attackSign(team: Football.team(ofFigure: f))
        return (Vec2(sign * Football.halfLength, 0), Vec2(-sign * Football.halfLength, 0))
    }

    /// Inside this distance of where it is going the computer stops sprinting (a sprinting figurine needs
    /// further to pull up, and would barge into the carrier it is closing down).
    static let sprintBrake: Double = 100
    /// The stick the computer runs with when it is not sprinting.
    static let cruise: Double = Football.sprintStick - 0.005

    /// Full stick toward `target` (a sprint while further than `sprintBrake`), easing off inside `slowWithin`.
    static func steer(from position: Vec2, to target: Vec2, slowWithin: Double = 24) -> Vec2 {
        let d = target - position
        let len = d.length
        guard len > 3 else { return .zero }
        return d / len * min(len > sprintBrake ? 1 : cruise, len / slowWithin)
    }

    static func clampToBoard(_ p: Vec2, margin: Double = 40) -> Vec2 {
        Vec2(min(max(p.x, -Football.halfLength + margin), Football.halfLength - margin),
             min(max(p.y, -Football.halfWidth + margin), Football.halfWidth - margin))
    }

    static func withBall(_ p: Pitch, me f: Int, skill: Double, rng: inout GameRNG) -> Intent {
        let me = p.figs[f]
        let pos = me.position
        let goal = goals(for: f).attack
        let toGoal = goal - pos
        let dGoal = toGoal.length
        let opps = opponents(of: f).map { p.figs[$0] }
        let nearest = opps.min { $0.position.distance(to: pos) < $1.position.distance(to: pos) }!
        let dOpp = nearest.position.distance(to: pos)
        let mate = p.figs[Football.teammate(of: f)]
        var intent = Intent()

        // Shoot: in range, not from too wide, facing the goal.
        let range = 170 + 120 * skill
        let wide = abs(pos.y) > abs(goal.x - pos.x) * 1.1 + 30
        if dGoal < range && !wide {
            let facingError = abs(AngleMath.shortestDifference(from: me.facing, to: toGoal.angle))
            if facingError < 0.55 {
                // Aim at the side away from the nearest defender (the shooter's right is +y when attacking +x).
                let sign = Football.attackSign(team: Football.team(ofFigure: f))
                let defenderRight = (nearest.position.y - pos.y) * sign > 0
                var u = defenderRight ? -0.45 : 0.45
                u += Double.random(in: -1...1, using: &rng) * 0.55 * (1 - skill)
                let v = Double.random(in: -0.55...0.1, using: &rng) + Double.random(in: -1...1, using: &rng) * 0.3 * (1 - skill)
                let hold = Int((10 + 10 * skill + Double.random(in: 0...4, using: &rng)).rounded())
                intent.shot = Shot(u: u, v: v, hold: hold)
                intent.stick = toGoal.normalized * 0.2
                return intent
            }
            intent.stick = toGoal.normalized
            return intent
        }

        // Pass: under pressure with a freer teammate, or the teammate is clearly better placed.
        let sign = Football.attackSign(team: Football.team(ofFigure: f))
        let mateFree = opps.map { $0.position.distance(to: mate.position) }.min() ?? 999
        let mateAhead = (mate.position.x - pos.x) * sign
        let toMate = mate.position - pos
        let blockerInFront = dOpp < 60 && (nearest.position - pos).normalized.dot(toGoal.normalized) > 0.2
        let passiness = 0.25 + 0.5 * skill
        // Never a little square ball to a teammate right beside you; back only when someone blocks the way.
        let worthPassing = toMate.length > 80 && (mateAhead > -40 || blockerInFront)
        let wantsPass = worthPassing && (blockerInFront && mateFree > 60 && !mate.busy)
            || (mateAhead > 110 && mateFree > 110 && toMate.length < 480 && Double.random(in: 0..<1, using: &rng) < passiness * 0.3)
        if wantsPass {
            let facingError = abs(AngleMath.shortestDifference(from: me.facing, to: toMate.angle))
            if facingError < 0.9 {
                intent.pass = true
                // Over the top when someone stands across the ground line (or the teammate is far away).
                intent.lob = FootballPhysics.laneBlocked(opponents: opps.map(\.position), from: p.ball,
                                                         dir: toMate.normalized, distance: toMate.length)
                    || toMate.length > 380
                intent.stick = toMate.normalized
                return intent
            }
            intent.stick = toMate.normalized
            return intent
        }

        // Dribble toward the goal, round a defender in the way, off the rim.
        var dir = toGoal.normalized
        if dOpp < 100 {
            let toOpp = (nearest.position - pos).normalized
            if toOpp.dot(dir) > 0.3 {
                var side: Double = dir.cross(toOpp) > 0 ? -1 : 1
                // Never sidestep into the rim (a carrier pinned in a corner would stay there).
                let probe = pos + dir.perpendicular * (side * 50)
                if abs(probe.x) > Football.halfLength - 20 || abs(probe.y) > Football.halfWidth - 20 { side = -side }
                dir = (dir + dir.perpendicular * (side * (0.6 + 0.5 * skill))).normalized
            }
        }
        if abs(pos.y) > Football.halfWidth - 45 { dir.y -= (pos.y > 0 ? 1 : -1) * 0.7 }
        intent.stick = dir.normalized
        return intent
    }

    /// Ahead of the carrier and well across the board from them (so a pass has somewhere to go and the two never
    /// bunch up), short of the goal line, inside the rim.
    static func support(_ p: Pitch, me f: Int, carrier o: Int) -> Vec2 {
        let sign = Football.attackSign(team: Football.team(ofFigure: f))
        let c = p.figs[o].position
        let x = min(max(c.x + sign * 150, -Football.halfLength + 80), Football.halfLength - 80)
        let y = c.y > 0 ? min(-70, c.y - 160) : max(70, c.y + 160)
        let spot = clampToBoard(Vec2(x, y), margin: 45)
        return spaced(steer(from: p.figs[f].position, to: spot, slowWithin: 40), me: p.figs[f].position, mate: c)
    }

    /// A teammate closer than this is too close: an off-ball figurine eases away from them on its way.
    static let personalSpace: Double = 55

    /// `stick` with a push away from the teammate at `mate` when closer than `personalSpace` (an off-ball run
    /// never brushes past the one on the ball or pressing).
    static func spaced(_ stick: Vec2, me: Vec2, mate: Vec2) -> Vec2 {
        let away = me - mate
        let d = away.length
        guard d < personalSpace else { return stick }
        let push = d > 0.5 ? away / d : Vec2(0, me.y > 0 ? -1 : 1)
        return (stick + push * (0.9 * (1 - d / personalSpace) + 0.3)).clamped(length: 1)
    }

    static func defend(_ p: Pitch, me f: Int, carrier o: Int, skill: Double, rng: inout GameRNG) -> Intent {
        let me = p.figs[f]
        let mate = p.figs[Football.teammate(of: f)]
        let carrier = p.figs[o]
        let dMe = me.position.distance(to: carrier.position)
        let dMate = mate.position.distance(to: carrier.position)
        var intent = Intent()
        let own = goals(for: f).own
        // Near ties go to the lower-numbered figurine, so the two teammates (thinking at different moments)
        // never both decide to press.
        let mateIndex = Football.teammate(of: f)
        let presses = abs(dMe - dMate) < 15 ? f < mateIndex : dMe < dMate
        if presses || mate.busy {
            // Press: close the carrier down to a step away on the goal side (running into them only shoves both
            // about), and lunge when close and facing them, once they have had the ball a moment.
            let ahead = carrier.position + carrier.velocity * 0.15
            let goalSide = (own - ahead).normalized
            var target = ahead + goalSide * jockeyDistance
            // Coming from behind: go round the carrier, not through them.
            let toTarget = target - me.position, toCarrier = carrier.position - me.position
            if toTarget.length > 1, toCarrier.length < toTarget.length, toCarrier.dot(toTarget) > 0 {
                let line = toTarget.normalized
                let side = line.cross(toCarrier)
                if abs(side) < jockeyDistance {
                    target = carrier.position + line.perpendicular * (side > 0 ? -jockeyDistance : jockeyDistance)
                }
            }
            // Never aim through the rim (pinned against it, a defender can't turn to face the ball).
            target = clampToBoard(target, margin: Football.figureRadius + 2)
            if me.position.distance(to: target) < 14 {
                // In position: shuffle round to face the carrier, ready to lunge.
                intent.stick = (carrier.position - me.position).normalized * 0.25
            } else {
                intent.stick = steer(from: me.position, to: target, slowWithin: 22)
            }
            let reach = 44 + 30 * (1 - skill)
            let facingError = abs(AngleMath.shortestDifference(from: me.facing, to: (carrier.position - me.position).angle))
            if p.ownerHeld >= tackleGrace, dMe < reach + 40, facingError < 0.85 - 0.25 * (1 - skill), !me.busy {
                let roll = Double.random(in: 0..<1, using: &rng)
                if dMe < reach, roll < 0.1 + 0.6 * skill {
                    intent.tackle = true
                    intent.stick = (carrier.position - me.position).normalized
                } else if dMe >= reach, roll < 0.04 + 0.08 * skill {
                    // Just out of reach: now and then a slide (a miss leaves it on the floor).
                    intent.tackle = true
                    intent.slide = true
                    intent.stick = (carrier.position - me.position).normalized
                }
            }
        } else {
            // Cover: with the carrier near our goal, guard its mouth; further out, mark the other attacker from
            // the goal side, leaning toward the ball; in between, blend (no sudden swaps). Never stand on top of
            // the presser: two defenders in one spot cover nothing.
            let mouthSpot = own + (carrier.position - own).normalized * (Football.figureRadius + 32)
            let other = p.figs[Football.teammate(of: o)].position
            let mark = own + (other - own) * 0.6
            let shade = own + (carrier.position - own) * 0.45
            let markSpot = mark * 0.7 + shade * 0.3
            let t = min(max((carrier.position.distance(to: own) - 230) / 160, 0), 1)
            var spot = mouthSpot + (markSpot - mouthSpot) * t
            let gap = spot - mate.position
            if gap.length < coverGap {
                let away = gap.length > 1 ? gap.normalized : (own - mate.position).normalized.perpendicular
                spot = mate.position + away * coverGap
            }
            intent.stick = spaced(steer(from: me.position, to: clampToBoard(spot, margin: 24), slowWithin: 30),
                                  me: me.position, mate: mate.position)
            intent.wantsSwitch = dMate + 50 < dMe
        }
        if !intent.wantsSwitch && dMate + 60 < dMe && !mate.busy { intent.wantsSwitch = true }
        return intent
    }

    /// A heading to dive along at a fast loose ball heading into our goal's mouth that this figurine can reach
    /// in time, or nil. The computer doesn't always see it coming (more often with skill), so shots stay beatable.
    static func dive(_ p: Pitch, me f: Int, skill: Double, rng: inout GameRNG) -> Double? {
        let me = p.figs[f]
        let v = p.ballVelocity
        guard p.ballShot, !me.busy, v.isFinite, v.length > Football.blockSpeed, abs(v.x) > 1 else { return nil }
        let own = goals(for: f).own
        guard (own.x - p.ball.x) * v.x > 0 else { return nil }   // heading for our end
        let t = (own.x - p.ball.x) / v.x
        guard abs(p.ball.y + v.y * t) < Football.goalHalfWidth + 8 else { return nil }   // on target
        guard let heading = FootballPhysics.assistedDive(from: me.position, aim: nil, ball: p.ball, z: p.ballZ,
                                                         velocity: v) else { return nil }
        // One read per shot and figurine (the computer thinks many times while a shot flies; a fresh roll each
        // time would almost always end in a dive).
        let roll = p.shotRoll.map { ($0 + Double(f) * 0.618_034).truncatingRemainder(dividingBy: 1) }
            ?? Double.random(in: 0..<1, using: &rng)
        guard roll < 0.15 + 0.45 * skill else { return nil }
        return heading
    }

    static func loose(_ p: Pitch, me f: Int) -> Intent {
        let me = p.figs[f]
        let matef = Football.teammate(of: f)
        let mate = p.figs[matef]
        // A ball in the air is met where it comes down.
        var ball = p.ball, velocity = p.ballVelocity, extra = 0.0
        if p.ballZ > 1 || p.ballVZ > 1 {
            let land = FootballPhysics.landing(position: p.ball, z: p.ballZ, velocity: p.ballVelocity, vz: p.ballVZ)
            ball = land.point
            velocity = p.ballVelocity * exp(-Football.airDrag * land.time) * 0.85
            extra = land.time
        }
        var mine = intercept(ball: ball, velocity: velocity, from: me.position)
        var theirs = intercept(ball: ball, velocity: velocity, from: mate.position)
        mine.time = max(mine.time, extra)
        theirs.time = max(theirs.time, extra)
        var intent = Intent()
        // The one a pass is meant for goes to meet it; the passer leaves it to them.
        let chases = p.passTarget == f ? true
            : p.passTarget == matef ? false
            : abs(mine.time - theirs.time) < 0.08 ? f < matef : mine.time < theirs.time
        if chases || mate.busy {
            intent.stick = steer(from: me.position, to: clampToBoard(mine.point, margin: 12), slowWithin: 8)
        } else {
            let (attack, own) = goals(for: f)
            let attacking = (p.ball - own).length > (p.ball - attack).length
            let spot = attacking
                ? clampToBoard(Vec2(p.ball.x + (attack.x > 0 ? 120 : -120), p.ball.y > 0 ? -90 : 90), margin: 50)
                : clampToBoard(own + (p.ball - own) * 0.45, margin: 30)
            intent.stick = spaced(steer(from: me.position, to: spot, slowWithin: 30), me: me.position, mate: mate.position)
            intent.wantsSwitch = theirs.time + 0.3 < mine.time
        }
        return intent
    }

    /// The first point where a figurine at `from` (running at `chaseSpeed`) can meet a ball rolling from `ball`
    /// at `velocity`, and when (seconds), looking up to 1.5 s ahead; after that, where the ball comes to rest.
    /// Chasing this instead of the ball itself means running into its path rather than trailing behind it.
    public static func intercept(ball: Vec2, velocity: Vec2, from: Vec2) -> (point: Vec2, time: Double) {
        let k = Football.rollFriction
        let slack = Football.grabDistance * 0.6
        func spot(_ t: Double) -> Vec2 { clampToBoard(ball + velocity * ((1 - exp(-k * t)) / k), margin: 12) }
        guard velocity.isFinite, velocity.length > 20 else {
            return (ball, max(0, from.distance(to: ball) - slack) / chaseSpeed)
        }
        var t = 0.0
        while t <= 1.5 {
            let p = spot(t)
            if from.distance(to: p) - slack <= chaseSpeed * t { return (p, t) }
            t += 0.05
        }
        let rest = spot(4)
        return (rest, max(1.5, max(0, from.distance(to: rest) - slack) / chaseSpeed))
    }
}
