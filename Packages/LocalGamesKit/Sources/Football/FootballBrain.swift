import Foundation
import GameCore
import RealtimeKit

/// The computer's football sense, shared by the host's helpers (figurines nobody controls) and by computer players
/// in the lobby (`FootballBot`, which sees only the public view). It reads a `Pitch` (positions any phone can see)
/// and returns what one figurine should do now.
///
/// - **With the ball:** shoot when in range with a decent angle and facing the mug (aiming away from the nearest
///   defender); pass when pressed and the teammate is freer, or when the teammate is clearly better placed;
///   otherwise dribble toward the mug, sidestepping a defender in the way and keeping off the rim.
/// - **Teammate has it:** run into space ahead of them on the other side of the board.
/// - **They have it:** the nearer of the two presses and tackles when close and facing the carrier; the other
///   covers the second attacker from the goal side.
/// - **Loose:** the nearer chases where the ball is going; the other takes up a sensible spot.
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
        public var ballVelocity: Vec2
        public var owner: Int?

        init(state s: Football.State) {
            figs = s.figures.map { Fig(position: $0.position, velocity: $0.velocity, facing: $0.facing, busy: $0.isBusy) }
            ball = s.ball.position
            ballZ = s.ball.z
            ballVelocity = s.ball.velocity
            owner = s.ball.owner
        }

        public init(view: Football.PublicView) {
            figs = view.figures.map { Fig(position: $0.position, velocity: $0.velocity, facing: $0.facing, busy: $0.isBusy) }
            ball = view.ball.position
            ballZ = view.ball.z
            ballVelocity = view.ball.velocity
            owner = view.ball.owner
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
        public var tackle = false
        public var shot: Shot?
        /// The teammate is much better placed to defend (for a player who can switch).
        public var wantsSwitch = false
    }

    public static func think(_ p: Pitch, me f: Int, skill: Double, rng: inout GameRNG) -> Intent {
        guard p.figs.count == 4, f >= 0, f < 4 else { return Intent() }
        let skill = min(max(skill, 0), 1)
        var intent: Intent
        if p.owner == f {
            intent = withBall(p, me: f, skill: skill, rng: &rng)
        } else if let o = p.owner, Football.team(ofFigure: o) == Football.team(ofFigure: f) {
            intent = Intent(stick: support(p, me: f, carrier: o))
        } else if let o = p.owner {
            intent = defend(p, me: f, carrier: o, skill: skill, rng: &rng)
        } else {
            intent = loose(p, me: f)
        }
        // Steering noise (weaker players wander a little).
        let noise = 0.35 * (1 - skill)
        if noise > 0, intent.stick.length > 0.01 {
            intent.stick = intent.stick.rotated(by: Double.random(in: -noise...noise, using: &rng))
        }
        return intent
    }

    // MARK: Pieces

    static func opponents(of f: Int) -> [Int] { Football.figures(ofTeam: 1 - Football.team(ofFigure: f)) }

    static func goals(for f: Int) -> (attack: Vec2, own: Vec2) {
        let sign = Football.attackSign(team: Football.team(ofFigure: f))
        return (Vec2(sign * Football.halfLength, 0), Vec2(-sign * Football.halfLength, 0))
    }

    /// Full stick toward `target`, easing off inside `slowWithin`.
    static func steer(from position: Vec2, to target: Vec2, slowWithin: Double = 24) -> Vec2 {
        let d = target - position
        let len = d.length
        guard len > 3 else { return .zero }
        return d / len * min(1, len / slowWithin)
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

        // Shoot: in range, not from too wide, facing the mug.
        let range = 120 + 100 * skill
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
        let wantsPass = (blockerInFront && mateFree > 60 && !mate.busy)
            || (mateAhead > 90 && mateFree > 95 && toMate.length < 360 && Double.random(in: 0..<1, using: &rng) < passiness * 0.3)
        if wantsPass {
            let facingError = abs(AngleMath.shortestDifference(from: me.facing, to: toMate.angle))
            if facingError < 0.9 {
                intent.pass = true
                intent.stick = toMate.normalized
                return intent
            }
            intent.stick = toMate.normalized
            return intent
        }

        // Dribble toward the mug, round a defender in the way, off the rim.
        var dir = toGoal.normalized
        if dOpp < 100 {
            let toOpp = (nearest.position - pos).normalized
            if toOpp.dot(dir) > 0.3 {
                let side: Double = dir.cross(toOpp) > 0 ? -1 : 1
                dir = (dir + dir.perpendicular * (side * (0.6 + 0.5 * skill))).normalized
            }
        }
        if abs(pos.y) > Football.halfWidth - 45 { dir.y -= (pos.y > 0 ? 1 : -1) * 0.7 }
        intent.stick = dir.normalized
        return intent
    }

    /// Ahead of the carrier, on the other side of the board, inside the rim.
    static func support(_ p: Pitch, me f: Int, carrier o: Int) -> Vec2 {
        let sign = Football.attackSign(team: Football.team(ofFigure: f))
        let c = p.figs[o].position
        let spot = clampToBoard(Vec2(c.x + sign * 110, c.y > 0 ? -75 : 75), margin: 50)
        return steer(from: p.figs[f].position, to: spot, slowWithin: 40)
    }

    static func defend(_ p: Pitch, me f: Int, carrier o: Int, skill: Double, rng: inout GameRNG) -> Intent {
        let me = p.figs[f]
        let mate = p.figs[Football.teammate(of: f)]
        let carrier = p.figs[o]
        let dMe = me.position.distance(to: carrier.position)
        let dMate = mate.position.distance(to: carrier.position)
        var intent = Intent()
        let own = goals(for: f).own
        if dMe <= dMate || mate.busy {
            // Press: come at the carrier from the goal side, lunge when close and facing them.
            let goalSide = (own - carrier.position).normalized * 14
            let target = carrier.position + carrier.velocity * 0.15 + goalSide
            intent.stick = steer(from: me.position, to: target, slowWithin: 10)
            let reach = 46 + 40 * (1 - skill)
            let facingError = abs(AngleMath.shortestDifference(from: me.facing, to: (carrier.position - me.position).angle))
            if dMe < reach, facingError < 0.6 - 0.25 * (1 - skill) + 0.25, !me.busy,
               Double.random(in: 0..<1, using: &rng) < 0.25 + 0.55 * skill {
                intent.tackle = true
                intent.stick = (carrier.position - me.position).normalized
            }
        } else {
            // Cover: close to the carrier, guard the mouth of our mug; further out, sit between the other
            // attacker and our mug, leaning toward the ball.
            let spot: Vec2
            if carrier.position.distance(to: own) < 260 {
                spot = own + (carrier.position - own).normalized * (Football.figureRadius + 32)
            } else {
                let other = p.figs[Football.teammate(of: o)].position
                let mark = own + (other - own) * 0.6
                let shade = own + (carrier.position - own) * 0.45
                spot = (mark + shade) * 0.5
            }
            intent.stick = steer(from: me.position, to: clampToBoard(spot, margin: 24), slowWithin: 30)
            intent.wantsSwitch = dMate + 50 < dMe
        }
        if !intent.wantsSwitch && dMate + 60 < dMe && !mate.busy { intent.wantsSwitch = true }
        return intent
    }

    static func loose(_ p: Pitch, me f: Int) -> Intent {
        let me = p.figs[f]
        let mate = p.figs[Football.teammate(of: f)]
        let landing = p.ball + p.ballVelocity * 0.3
        let dMe = me.position.distance(to: landing)
        let dMate = mate.position.distance(to: landing)
        var intent = Intent()
        if dMe <= dMate || mate.busy {
            intent.stick = steer(from: me.position, to: clampToBoard(landing, margin: 12), slowWithin: 8)
        } else {
            let (attack, own) = goals(for: f)
            let attacking = (p.ball - own).length > (p.ball - attack).length
            let spot = attacking
                ? clampToBoard(Vec2(p.ball.x + (attack.x > 0 ? 90 : -90), p.ball.y > 0 ? -70 : 70), margin: 50)
                : clampToBoard(own + (p.ball - own) * 0.45, margin: 30)
            intent.stick = steer(from: me.position, to: spot, slowWithin: 30)
            intent.wantsSwitch = dMate + 60 < dMe
        }
        return intent
    }
}
