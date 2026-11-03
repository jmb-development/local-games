import Foundation
import GameCore
import RealtimeKit

/// A computer player for Splat Pack. It reads only its public and private views and sends the same inputs and
/// picks a phone sends.
///
/// Every host tick it picks a rival (the nearest one it can see), aims with some lead and some wobble, flicks when
/// it has a clear line, and scores a ring of candidate moves: keep a comfortable range, strafe, stay inside the
/// safe zone, duck behind clutter while reloading and step out of the way of incoming peas. `skill` sets:
///
/// - **Reaction:** it sees rivals and peas as they were up to 9 ticks ago at level 0, 1 tick at expert.
/// - **Aim:** lead from 0 (aims where you are) to full lead; wobble from ±0.4 rad down to ±0.03 rad.
/// - **Trigger discipline:** weak bots also flick at rivals behind cover.
/// - **Evasion:** how much incoming peas weigh in its moves, and how often it rolls out of a pea's way.
/// - **Perk picks:** the same valuation as auto-pick, with noise that shrinks with skill.
public struct PerkDuelBot: GameBot {
    public typealias Game = PerkDuel

    public let me: PlayerID
    public let skill: BotSkill
    private var rng: GameRNG
    private var recent: [PerkDuel.PublicView] = []
    private var seq = 0
    private var dodges = 0
    private var lastDodgeTick = -10_000
    private var strafe: Double = 1
    private var strafeTicks = 0
    private var aimNoise = 0.0
    private var noiseTicks = 0
    private var pickPlan: PickPlan?
    /// Perk lists by seat, from non-combat snapshots.
    private var perkCache = PerkDuel.PerkCache()
    /// The way round clutter on this round's table (rebuilt when the layout changes).
    private var nav: (key: [Int], grid: PerkDuel.NavGrid)?
    /// The last way-finding step and when it was worked out (re-planned every few ticks).
    private var navStep: (tick: Int, dir: Vec2?)?

    private struct PickPlan: Sendable {
        var round: Int
        var perk: PerkDuel.Perk
        var delay: Double
    }

    public init(me: PlayerID, skill: BotSkill, seed: UInt64) {
        self.me = me
        self.skill = skill
        self.rng = GameRNG(seed: seed)
    }

    // MARK: Skill

    public var reactionTicks: Int { skill.scaled(weakest: 9, strongest: 1) }
    public var leadFactor: Double { skill.scaled(weakest: 0, strongest: 1) }
    public var aimWobble: Double { skill.scaled(weakest: 0.4, strongest: 0.03) }
    public var sprayChance: Double { skill.scaled(weakest: 0.6, strongest: 0) }
    public var evasion: Double { skill.scaled(weakest: 0, strongest: 2) }
    public var rollChance: Double { skill.scaled(weakest: 0, strongest: 0.6) }
    public var pickNoise: Double { skill.scaled(weakest: 4, strongest: 0.3) }

    // MARK: Acting

    public mutating func act(_ ctx: BotContext<PerkDuel>) -> BotDecision<PerkDuel.Action> {
        if perkCache.seatPlayers.isEmpty { perkCache.seatPlayers = ctx.players.map(\.id) }
        let view = perkCache.update(ctx.publicView)
        switch view.phase {
        case .picking:
            recent.removeAll()
            let offer = ctx.privateView.offer
            guard !offer.isEmpty, let mine = view.fighter(me) else { return .wait }
            if pickPlan?.round != view.round || !offer.contains(pickPlan!.perk) {
                let perk = choosePerk(offer, owned: mine.perks, context: valueContext(view))
                let delay = Double.random(in: 1.2...3.5, using: &rng)
                pickPlan = PickPlan(round: view.round, perk: perk, delay: delay)
            }
            return .play(.pick(pickPlan!.perk), after: pickPlan!.delay)
        case .countdown, .combat:
            guard let mine = view.fighter(me), mine.alive else { return .wait }
            let input = controls(view, mine: mine)
            seq += 1
            return .play(.input(input, seq: seq))
        case .roundOver, .matchOver, .finished:
            recent.removeAll()
            return .wait
        }
    }

    /// What the valuation needs to know about the table, from the public view.
    func valueContext(_ view: PerkDuel.PublicView) -> PerkDuel.ValueContext {
        var c = PerkDuel.ValueContext()
        let rivals = view.fighters.filter { $0.id != me }
        c.players = view.fighters.count
        c.myWins = view.fighter(me)?.wins ?? 0
        c.bestRivalWins = rivals.map(\.wins).max() ?? 0
        c.winsToTake = view.winsToTake
        c.rivalPerks = rivals.map(\.perks)
        c.leaderPerks = rivals.filter { $0.wins == c.bestRivalWins }.flatMap(\.perks)
        c.skill = skill.level
        return c
    }

    /// The perk to take: value plus skill-scaled noise.
    mutating func choosePerk(_ offer: [PerkDuel.Perk], owned: [PerkDuel.Perk],
                             context: PerkDuel.ValueContext = PerkDuel.ValueContext()) -> PerkDuel.Perk {
        var best = offer[0]
        var bestScore = -Double.infinity
        for perk in offer.sorted() {
            let score = PerkDuel.perkValue(perk, owned: owned, context: context)
                + Double.random(in: -1...1, using: &rng) * pickNoise
            if score > bestScore {
                bestScore = score
                best = perk
            }
        }
        return best
    }

    // MARK: Fighting

    mutating func controls(_ view: PerkDuel.PublicView, mine: PerkDuel.FighterView) -> PerkDuel.DuelInput {
        if let last = recent.last, last.round != view.round { recent.removeAll() }
        recent.append(view)
        if recent.count > reactionTicks + 2 { recent.removeFirst(recent.count - reactionTicks - 2) }
        let seen = recent.count > reactionTicks ? recent[recent.count - 1 - reactionTicks] : recent[0]
        let previous = recent.count >= 2 ? recent[recent.count - 2] : nil

        let obstacles = view.blockers
        let stats = PerkDuel.Stats(perks: mine.build)
        let pos = mine.position
        let mySeat = view.seat(of: me) ?? -1
        let seats = seen.seats
        var scene = PerkDuel.BotScene(view: view, me: mine, mySeat: mySeat, myPerks: PerkDuel.PerkCounts(mine.build),
                                      stats: stats, skill: skill.level, perksBySeat: perkCache.bySeat, target: nil)

        // Target: the nearest rival, preferring ones in sight and marked ones; hidden ones only up close.
        let rivals = seen.fighters.filter {
            $0.id != me && $0.alive && !($0.isHidden && $0.position.distance(to: pos) > 80)
        }
        func score(_ f: PerkDuel.FighterView) -> Double {
            var s = targetScore(f, from: pos, obstacles)
            if f.has(PerkDuel.FighterFlag.marked) { s -= 40 }
            let seat = seats[f.id] ?? -1
            for p in PerkDuel.perkPackages { s += p.botTargetTerm(scene, rival: f, seat: seat) }
            return s
        }
        guard let target = rivals.min(by: { score($0) < score($1) }) else {
            return PerkDuel.DuelInput(dodges: dodges)
        }
        scene.target = target

        noiseTicks -= 1
        if noiseTicks <= 0 {
            noiseTicks = 8
            aimNoise = Double.random(in: -1...1, using: &rng) * aimWobble
        }
        strafeTicks -= 1
        if strafeTicks <= 0 {
            strafeTicks = rng.int(in: 20...60)
            strafe = rng.int(in: 0...1) == 0 ? -1 : 1
        }

        let toTarget = target.position - pos
        let dist = toTarget.length
        let flight = dist / max(stats.shotSpeed, 1)
        let aimPoint = target.position + target.velocity * (flight * leadFactor)
        let aimAngle = (aimPoint - pos).angle + aimNoise
        var aim = Vec2(angle: aimAngle)

        if view.phase == .countdown { return PerkDuel.DuelInput(aim: aim, dodges: dodges) }

        let clear = PerkDuel.Arena.clearLine(pos, target.position, inflate: stats.shotRadius, obstacles: obstacles)
        let range = stats.shotSpeed * stats.shotLife * 0.9
        var fire = dist < range && (clear || stats.bounces > 0 && dist < range * 0.6)
        if !fire && dist < range && Double.random(in: 0..<1, using: &rng) < sprayChance { fire = true }
        var lead = leadFactor
        var suppressRoll = false
        for p in PerkDuel.perkPackages { p.botAdjustFire(scene, &fire, &lead, &suppressRoll) }
        if lead != leadFactor {
            let adjusted = target.position + target.velocity * (flight * lead)
            aim = Vec2(angle: (adjusted - pos).angle + aimNoise)
        }

        // Incoming peas (from the delayed view, velocities from the two newest views).
        let threats = incoming(seen: seen, latest: view, previous: previous, mySeat: mySeat)
        let reloading = mine.reload != nil || mine.ammo == 0
        let zone = view.arena.zoneRadius(atRoundTime: view.roundTime + 1.5)
        let preferred = 120.0 + 30 * skill.level

        var best = Vec2.zero
        var bestScore = -Double.infinity
        let towardTarget = dist > 0 ? toTarget / dist : Vec2.zero
        let rangeError = min(max((dist - preferred) / 60, -1), 1)
        var want = towardTarget * rangeError + towardTarget.perpendicular * (strafe * 0.7)
        // Out of sight behind clutter on the big table: head round it along the coarse grid instead of pressing
        // into the basket.
        if !clear && dist > 70, let step = wayRound(view, from: pos, to: target.position) {
            want = step * 1.3 + towardTarget.perpendicular * (strafe * 0.2)
        }
        let hazards = hazardSpots(view, mySeat: mySeat)
        for k in 0...16 {
            let dir = k == 16 ? Vec2.zero : Vec2(angle: Double(k) * .pi / 8)
            let probe = pos + dir * 26
            var score = dir.dot(want)
            for h in hazards where probe.distance(to: h.center) < h.radius + stats.radius { score -= 1.5 }
            for p in PerkDuel.perkPackages { score += p.botMoveTerm(scene, probe: probe) }
            if view.arena.isBlocked(probe, radius: stats.radius, obstacles: obstacles) { score -= 3 }
            let margin = zone - probe.distance(to: view.arena.center)
            if margin < 30 { score += (margin - 30) / 15 }
            if reloading && skill.level > 0.35
                && !PerkDuel.Arena.clearLine(probe, target.position, inflate: 0, obstacles: obstacles) {
                score += 0.8
            }
            for threat in threats {
                let (miss, t) = Self.closestApproach(shot: threat.pos, vel: threat.vel, to: probe)
                if miss < stats.radius + threat.radius + 6 { score -= evasion * (1 - t / 0.6) }
            }
            if score > bestScore {
                bestScore = score
                best = dir
            }
        }

        // Roll out of the way of a pea about to land (or out of a freeze or a burn).
        if mine.dodgeWait == nil, stats.canRoll, view.tick - lastDodgeTick > 15 {
            let danger = threats.contains { threat in
                let (miss, t) = Self.closestApproach(shot: threat.pos, vel: threat.vel, to: pos)
                return miss < stats.radius + threat.radius + 2 && t < 0.25
            }
            let stuck = mine.has(PerkDuel.FighterFlag.frozen) || mine.has(PerkDuel.FighterFlag.burning)
            let wants = PerkDuel.perkPackages.contains { $0.botWantsRoll(scene) }
            if stuck || !suppressRoll && (wants || danger && Double.random(in: 0..<1, using: &rng) < rollChance) {
                dodges += 1
                lastDodgeTick = view.tick
                if best == .zero { best = towardTarget.perpendicular * strafe }
            }
        }

        return PerkDuel.DuelInput(move: best, aim: aim, fire: fire, dodges: dodges)
    }

    /// A unit step along the shortest way from `from` to `to` round this table's clutter (nil when the grid
    /// finds none). The grid is built once per layout and the step re-planned every 6 ticks.
    private mutating func wayRound(_ view: PerkDuel.PublicView, from: Vec2, to: Vec2) -> Vec2? {
        let key = [view.tableSeats, view.layout, view.mirror ? 1 : 0]
        if nav?.key != key {
            nav = (key, PerkDuel.NavGrid(arena: view.arena, obstacles: view.obstacles, radius: 14))
            navStep = nil
        }
        if let cached = navStep, view.tick - cached.tick < 6, view.tick >= cached.tick { return cached.dir }
        let dir = nav?.grid.step(from: from, toward: to)
        navStep = (view.tick, dir)
        return dir
    }

    /// Rivals' armed mines (30 px), whirlpools (70 px) and garlic auras to keep out of.
    private func hazardSpots(_ view: PerkDuel.PublicView, mySeat: Int) -> [(center: Vec2, radius: Double)] {
        var out: [(center: Vec2, radius: Double)] = []
        for o in view.objects where o.seat != mySeat {
            switch o.objectKind {
            case .mineArmed: out.append((o.position, 30))
            case .whirlpool: out.append((o.position, 70))
            default: break
            }
        }
        for (f, seat) in zip(view.fighters, view.seatList) where seat != mySeat && f.alive {
            let garlic = perkCache.perks(seat: seat).filter { $0 == .garlicBreath }.count
            if garlic > 0 { out.append((f.position, f.radius + 44 + 8 * Double(garlic - 1))) }
        }
        return out
    }

    private func targetScore(_ f: PerkDuel.FighterView, from pos: Vec2, _ obstacles: [PerkDuel.Obstacle]) -> Double {
        let d = f.position.distance(to: pos)
        return d + (PerkDuel.Arena.clearLine(pos, f.position, obstacles: obstacles) ? 0 : 120)
    }

    struct Threat {
        var pos: Vec2
        var vel: Vec2
        var radius: Double
    }

    /// Rivals' peas with velocities estimated from the two newest snapshots, positioned as seen `reaction` ago.
    private func incoming(seen: PerkDuel.PublicView, latest: PerkDuel.PublicView, previous: PerkDuel.PublicView?,
                          mySeat: Int) -> [Threat] {
        guard let previous, latest.tick > previous.tick else { return [] }
        let elapsed = Double(latest.tick - previous.tick) * PerkDuel.Tuning.dt
        var before: [Int: Vec2] = [:]
        for s in previous.shots { before[s.id] = s.position }
        var seenPos: [Int: Vec2] = [:]
        for s in seen.shots { seenPos[s.id] = s.position }
        var out: [Threat] = []
        for s in latest.shots where s.owner != mySeat {
            guard let old = before[s.id], let at = seenPos[s.id] else { continue }
            out.append(Threat(pos: at, vel: (s.position - old) / elapsed, radius: s.radius))
        }
        return out
    }

    /// How close a pea moving from `shot` at `vel` comes to `point` within the next 0.6 s, and when.
    static func closestApproach(shot: Vec2, vel: Vec2, to point: Vec2) -> (distance: Double, time: Double) {
        let vsq = vel.lengthSquared
        guard vsq > 1 else { return (shot.distance(to: point), 0) }
        let t = min(max((point - shot).dot(vel) / vsq, 0), 0.6)
        return ((shot + vel * t).distance(to: point), t)
    }
}

extension PerkDuel: BotPlayable {
    public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> PerkDuelBot {
        PerkDuelBot(me: me, skill: skill, seed: seed)
    }

    public static var botSupport: BotSupport { BotSupport(opponents: 1...3, defaultOpponents: 1) }
}
