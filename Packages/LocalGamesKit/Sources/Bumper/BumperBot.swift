import Foundation
import GameCore
import RealtimeKit

/// Computer player for `Bumper`. Every host tick it reads the public snapshot (what any phone sees) and its own
/// private view (Bonk cooldown), and sends the same numbered `.input(x:y:dash:seq:)` a phone sends: at once when
/// the stick changes or it presses Bonk, and at least every `BumperInputSender.heartbeat` otherwise.
///
/// Strategy:
/// - **Target.** The nearest opponent, weighted (more with skill) toward the one closest to the rim: the easiest
///   to finish off.
/// - **Line up.** Get to the pan's middle side of the target (so a push sends it outward), going round it rather
///   than through it when the bot is on the wrong side.
/// - **Bonk** when close, ready, and lined up so the push points outward (strict alignment at high skill, sloppy
///   at low), aiming a little ahead of a moving target.
/// - **Stay on the pan.** Looks ahead along its own slide and steers back to the middle when that would carry it
///   near the rim; the look-ahead and safety margin grow with skill.
/// - **Dodge.** At higher skill, sidesteps toward the middle when someone bonks straight at it.
/// - **Pickups.** Medium and stronger bots fetch a pickup that is closer than their target.
///
/// Skill (continuous 0…1) scales reaction time (decisions refreshed every 0.32 s down to 0.05 s), aim noise,
/// alignment strictness, rim margin and look-ahead, dodging, pickup interest and how often it dithers.
public struct BumperBot: GameBot {
    public typealias Game = Bumper

    public let me: PlayerID
    public let skill: BotSkill
    private var rng: GameRNG
    private var sender = BumperInputSender()

    /// The planned stick, refreshed every `reaction` seconds.
    private var plan: Vec2 = .zero
    private var planDash = false
    private var nextThink: TimeInterval = 0
    /// Easy bots sometimes dither (stick idle) until this time.
    private var ditherUntil: TimeInterval = 0
    private var round = 0

    public init(me: PlayerID, skill: BotSkill, seed: UInt64) {
        self.me = me
        self.skill = skill
        self.rng = GameRNG(seed: seed)
    }

    // MARK: Skill knobs

    /// Seconds between decisions.
    var reaction: Double { skill.scaled(weakest: 0.32, strongest: 0.05) }
    /// Aim error (radians, ±).
    var aimNoise: Double { skill.scaled(weakest: 0.55, strongest: 0.04) }
    /// How well lined up (radians) the push must be before it bonks.
    var alignTolerance: Double { skill.scaled(weakest: 1.3, strongest: 0.4) }
    /// Seconds of its own slide it looks ahead to stay off the rim.
    var lookAhead: Double { skill.scaled(weakest: 0.05, strongest: 0.45) }
    /// Distance from the rim it tries to keep.
    var rimMargin: Double { skill.scaled(weakest: 6, strongest: 46) }
    /// Chance per decision to notice and dodge an incoming bonk.
    var dodgeChance: Double { max(0, skill.scaled(weakest: -0.3, strongest: 0.9)) }
    /// Chance per decision to dither for a moment.
    var ditherChance: Double { max(0, skill.scaled(weakest: 0.12, strongest: 0)) }
    /// How much nearness to the rim makes an opponent attractive.
    var edgeWeight: Double { skill.scaled(weakest: 0, strongest: 1.4) }

    // MARK: Acting

    public mutating func act(_ ctx: BotContext<Bumper>) -> BotDecision<Bumper.Action> {
        let view = ctx.publicView
        let now = ctx.now
        guard view.phase != .finished, let mine = view.puck(me) else { return .wait }
        if view.round != round {
            round = view.round
            nextThink = 0
            ditherUntil = 0
        }
        guard view.phase == .fight, mine.isActive else { return send(.zero, dash: false, at: now) }
        if now >= nextThink {
            think(view, mine: mine, cooldown: ctx.privateView.cooldown, now: now)
            nextThink = now + reaction * Double.random(in: 0.8...1.2, using: &rng)
        }
        var stick = now < ditherUntil ? .zero : plan
        stick = rimSafety(stick, mine: mine, radius: view.radius)
        let dash = planDash
        planDash = false
        return send(stick, dash: dash, at: now)
    }

    private mutating func send(_ stick: Vec2, dash: Bool, at now: TimeInterval) -> BotDecision<Bumper.Action> {
        if let action = sender.action(stick: stick, dash: dash, at: now) { return .play(action) }
        return .wait
    }

    // MARK: Deciding

    private mutating func think(_ view: Bumper.PublicView, mine: Bumper.PuckView, cooldown: Double, now: TimeInterval) {
        let pos = mine.position
        let r = view.radius
        let others = view.pucks.filter { $0.id != me && $0.isActive }
        if Double.random(in: 0..<1, using: &rng) < ditherChance {
            ditherUntil = now + Double.random(in: 0.2...0.6, using: &rng)
        }
        guard !others.isEmpty else {
            plan = steerToward(.zero, from: pos, slowWithin: 30)
            return
        }

        // Dodge a bonk coming straight at me.
        if let threat = others.first(where: { isThreat($0, to: mine) }),
           Double.random(in: 0..<1, using: &rng) < dodgeChance {
            let side = threat.velocity.normalized.perpendicular
            let inward = -pos.normalized
            plan = (side.dot(inward) >= 0 ? side : -side)
            return
        }

        // Pick a victim: near, and (with skill) near the rim.
        let target = others.min { a, b in score(a, from: pos, radius: r) < score(b, from: pos, radius: r) }!
        let tDist = pos.distance(to: target.position)

        // Fetch a pickup that is handier than the fight.
        if let pickup = view.pickup, skill.level >= 0.35, pickup.position.length < r - 30,
           pos.distance(to: pickup.position) < tDist * 0.7 {
            plan = steerToward(pickup.position, from: pos, slowWithin: 0)
            return
        }

        // Where to push from: the middle side of the target, so the push points outward.
        let outward = target.position.length > 8 ? target.position.normalized : (target.position - pos).normalized
        let attack = target.position - outward * (2 * Bumper.puckRadius + 4)
        let toTarget = target.position - pos
        let alignment = acos(max(-1, min(1, toTarget.normalized.dot(outward))))

        // Lined up and close: bonk, aiming a little ahead of where it is going.
        if cooldown <= 0, tDist < 190, alignment < alignTolerance {
            let lead = target.position + target.velocity * 0.12 - pos
            plan = noisy(lead.normalized)
            planDash = true
            return
        }

        var goal = attack
        // On the rim side of the target: go round it, not through it (which would push me outward).
        if pos.length > target.position.length - 6, tDist < 120 {
            let around = toTarget.normalized.perpendicular
            let inwardSide = around.dot(-pos.normalized) >= 0 ? around : -around
            goal = pos + inwardSide * 80 + (-pos.normalized) * 30
        }
        // Lined up but recharging: keep shoving.
        if alignment < alignTolerance, tDist < 2 * Bumper.puckRadius + 30 {
            goal = target.position + outward * 20
        }
        plan = steerToward(goal, from: pos, slowWithin: 0)
    }

    /// Lower is a better target.
    private func score(_ o: Bumper.PuckView, from pos: Vec2, radius: Double) -> Double {
        let toRim = max(0, radius - o.position.length)
        return pos.distance(to: o.position) + edgeWeight * toRim
    }

    /// True when `o` is bonking toward me and close.
    private func isThreat(_ o: Bumper.PuckView, to mine: Bumper.PuckView) -> Bool {
        guard o.isDashing else { return false }
        let rel = mine.position - o.position
        let d = rel.length
        guard d < 170, d > 1 else { return false }
        let v = o.velocity - mine.velocity
        return v.length > 150 && v.normalized.dot(rel / d) > 0.85
    }

    /// Full stick toward `goal`, easing off inside `slowWithin`.
    private mutating func steerToward(_ goal: Vec2, from pos: Vec2, slowWithin: Double) -> Vec2 {
        let d = goal - pos
        let len = d.length
        guard len > 1 else { return .zero }
        let strength = slowWithin > 0 ? min(1, len / slowWithin) : 1
        return noisy(d / len) * strength
    }

    private mutating func noisy(_ dir: Vec2) -> Vec2 {
        dir.rotated(by: Double.random(in: -aimNoise...aimNoise, using: &rng))
    }

    /// Overrides the stick when my slide would carry me close to the rim: steer back toward the middle.
    private func rimSafety(_ stick: Vec2, mine: Bumper.PuckView, radius: Double) -> Vec2 {
        let ahead = mine.position + mine.velocity * lookAhead
        let limit = radius - rimMargin - Bumper.puckRadius * 0.5
        guard ahead.length > limit, mine.position.length > 1 else { return stick }
        let inward = -ahead.normalized
        let urgency = min(1, (ahead.length - limit) / 40)
        let blended = stick * (1 - urgency) + inward * (urgency + 0.3)
        return blended.clamped(length: 1)
    }
}

extension Bumper: BotPlayable {
    public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> BumperBot {
        BumperBot(me: me, skill: skill, seed: seed)
    }

    public static var botSupport: BotSupport {
        BotSupport(opponents: 1...5, defaultOpponents: 3)
    }
}
