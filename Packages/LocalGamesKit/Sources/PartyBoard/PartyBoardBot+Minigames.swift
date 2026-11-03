import Foundation
import GameCore
import RealtimeKit

/// How the bot plays each minigame. Everything is measured from the tick on which the bot first saw play go
/// live (`seenAt`), exactly as a phone measures from when its screen went live.
///
/// - Real-time games: the bot re-reads the table every `reactionInterval` (0.45 s at level 0, 0.1 s at expert),
///   aims with an angular error that shrinks with skill and pushes the stick less than all the way when weak.
///   Crumb Grab chases the best value-for-distance crumb; Plate Shove keeps to the middle and rams rivals
///   outward, dashing when lined up; Pea Roll predicts each pea's path (`peaLookahead`) and steers away from
///   near misses while drifting back to the middle.
/// - Timing games: aims at the right moment with a normal error (Pancake 0.45 → 0.04 s, Egg Timer 0.9 → 0.08 s,
///   Ice Cube 0.12 → 0.012 s).
/// - Thinking games: answers right with a probability and speed that rise with skill.
/// - Mashing: taps 5.5 → 12.5 times a second (Whisk Race, Noodle Tug); Bubble Trouble lets go 0.8 s (level 0)
///   to 0.26 s (expert) after the wobble starts.
/// - Cookie Flick: aims each cookie at the plate with an error of 0.09 → 0.012 (a fraction of a full flick).
/// - Icing Trace: pipes along the line with a hand wobble of 0.06 → 0.012 of the cake, weak bots stopping short.
/// - Popcorn Pop: reacts 0.65 → 0.3 s after a pop, misses some (25 % → 2 %) and taps burnt ones by mistake
///   (30 % → 2 %).
/// - Spice Rack: remembers about 4 → 8 jars (with a little day-to-day wobble) and taps 0.6 → 0.3 s apart.
struct MiniMemory: Sendable {
    var seq = 0
    var seenAt: TimeInterval = 0
    /// Timed actions still to send: (seconds after `seenAt`, action maker).
    var schedule: [Scheduled] = []
    // Real-time steering.
    var stick: Vec2 = .zero
    var sentStick: Vec2?
    var sentAt: TimeInterval = -10
    var stickSeq = 0
    var nextLookAt: TimeInterval = 0
    var lastDashAt: TimeInterval = -10
    var peaHistory: [Int: Vec2] = [:]
    var peaVelocity: [Int: Vec2] = [:]
    var lastPeaTime: TimeInterval = 0
    // Mashing.
    var tapRate = 0.0
    /// Bubble Trouble: how long to hold.
    var hold = 0.0
    var lastTapSend: TimeInterval = -10

    enum Kind: Sendable { case mark(Int), answer(Int), taps, fling(Int, Vec2), trace([Int]) }

    struct Scheduled: Sendable {
        var at: TimeInterval
        var kind: Kind
        /// Shopping List: pick-as-you-go (decided when due).
        var shopping = false
    }
}

extension PartyBoardBot {
    var reactionInterval: Double { skill.scaled(weakest: 0.45, strongest: 0.1) }
    var aimError: Double { skill.scaled(weakest: 0.55, strongest: 0.06) }
    var stickStrength: Double { skill.scaled(weakest: 0.7, strongest: 1.0) }
    var peaLookahead: Double { skill.scaled(weakest: 0.35, strongest: 1.1) }

    mutating func playMinigame(_ ctx: BotContext<PartyBoard>) -> BotDecision<PartyBoard.Action> {
        guard let panel = ctx.publicView.mini, let view = panel.view else { return .wait }
        let now = ctx.now
        if mini.seq != panel.seq {
            mini = MiniMemory()
            mini.seq = panel.seq
            mini.seenAt = now
            planMinigame(view, ctx)
        }
        let t = now - mini.seenAt
        switch view {
        case let .crumbGrab(v): return steer(now: now) { bot in bot.crumbGrabAim(v) }
        case let .plateShove(v): return plateShove(v, now: now)
        case let .peaDodge(v): return steer(now: now) { bot in bot.peaDodgeAim(v, now: now) }
        case .whiskRace, .noodleTug:
            let seconds = view.isNoodleTug ? NoodleTug.seconds : WhiskRace.seconds
            guard t <= seconds, now - mini.lastTapSend >= WhiskRace.batchInterval else { return .wait }
            mini.lastTapSend = now
            return .play(.taps(Int(mini.tapRate * t)))
        case .pancakeFlip, .eggTimer, .iceCubeCurl, .sprinkleCount, .shoppingList, .bubbleGum, .cookieFlick,
             .icingTrace, .popcornPop, .spiceRack:
            return runSchedule(t: t, ctx)
        }
    }

    // MARK: - Timed plans

    mutating func planMinigame(_ view: MiniView, _ ctx: BotContext<PartyBoard>) {
        var plan: [MiniMemory.Scheduled] = []
        switch view {
        case let .pancakeFlip(v):
            let sd = skill.scaled(weakest: 0.45, strongest: 0.04)
            let bias = skill.scaled(weakest: 0.15, strongest: 0)
            for (pan, golden) in v.golden.enumerated() {
                if skill.blunders(&rng, weakest: 0.1, strongest: 0) { continue }
                let at = max(0.3, golden + bias + MiniMath.gaussian(&rng, sd: sd))
                plan.append(.init(at: at, kind: .mark(pan)))
            }
        case let .eggTimer(v):
            let at = v.target + MiniMath.gaussian(&rng, sd: skill.scaled(weakest: 0.9, strongest: 0.08))
            plan.append(.init(at: min(max(0.5, at), v.target + EggTimer.overrun - 0.2), kind: .mark(0)))
        case let .iceCubeCurl(v):
            let sd = skill.scaled(weakest: 0.12, strongest: 0.012)
            var earliest = skill.scaled(weakest: 1.2, strongest: 0.5)
            for k in 0..<IceCubeCurl.throwsPerPlayer {
                let ideal = Self.nextTime(atPower: v.target, after: earliest)
                let at = max(earliest, ideal + MiniMath.gaussian(&rng, sd: sd))
                plan.append(.init(at: at, kind: .mark(k)))
                earliest = at + 0.8
            }
        case let .sprinkleCount(v):
            let right = v.options.firstIndex(of: v.counts[v.asked]) ?? 0
            let correct = !skill.blunders(&rng, weakest: 0.45, strongest: 0.03)
            var choice = right
            if !correct, let wrong = rng.element(of: v.options.indices.filter({ $0 != right })) { choice = wrong }
            let think = max(0.4, MiniMath.gaussian(&rng, mean: skill.scaled(weakest: 3.0, strongest: 0.9), sd: 0.35))
            plan.append(.init(at: min(SprinkleCount.showFor + think, SprinkleCount.showFor + SprinkleCount.answerWindow - 0.3),
                              kind: .answer(choice)))
        case .shoppingList:
            var at = ShoppingList.showFor
            for _ in 0..<(ShoppingList.listSize + ShoppingList.maxWrong) {
                at += max(0.2, MiniMath.gaussian(&rng, mean: skill.scaled(weakest: 1.1, strongest: 0.4), sd: 0.15))
                guard at < ShoppingList.showFor + ShoppingList.pickWindow - 0.2 else { break }
                plan.append(.init(at: at, kind: .answer(-1), shopping: true))
            }
        case let .bubbleGum(v):
            // Strong bots let go just inside the safe window after the wobble starts (it never pops sooner
            // than `popGap.lowerBound`); weak ones react late and wobble in their timing.
            let reaction = skill.scaled(weakest: 0.8, strongest: BubbleGum.popGap.lowerBound - 0.04)
            let release = v.wobbleAt + max(0.05, reaction + MiniMath.gaussian(&rng, sd: skill.scaled(weakest: 0.25, strongest: 0.015)))
            let press = 0.3
            let hold = min(release, BubbleGum.maxHold(wobbleAt: v.wobbleAt))
            plan.append(.init(at: press + hold, kind: .mark(0)))
            mini.hold = hold
        case .whiskRace, .noodleTug:
            mini.tapRate = max(1, MiniMath.gaussian(&rng, mean: skill.scaled(weakest: 5.5, strongest: 12.5), sd: 0.6))
        case let .cookieFlick(v):
            plan = planCookieFlick(v)
        case let .icingTrace(v):
            plan = planIcingTrace(v)
        case let .popcornPop(v):
            plan = planPopcorn(v)
        case let .spiceRack(v):
            plan = planSpiceRack(v)
        case .crumbGrab, .plateShove, .peaDodge:
            break
        }
        mini.schedule = plan.sorted { $0.at < $1.at }
    }

    /// Sends every planned action that is due, with the time this bot measured.
    mutating func runSchedule(t: TimeInterval, _ ctx: BotContext<PartyBoard>) -> BotDecision<PartyBoard.Action> {
        var out: [PartyBoard.Action] = []
        while let next = mini.schedule.first, next.at <= t {
            mini.schedule.removeFirst()
            switch next.kind {
            // The bot "tapped" at its planned moment, which has just passed: report that, as a phone reports
            // the touch time (this tick only delivers it).
            case let .mark(i):
                if case .bubbleGum? = ctx.publicView.mini?.view {
                    out.append(.mark(i, t: mini.hold))
                } else {
                    out.append(.mark(i, t: next.at))
                }
            case let .answer(i):
                if next.shopping {
                    guard let cell = shoppingPick(ctx) else { mini.schedule.removeAll(); break }
                    out.append(.answer(cell, t: next.at))
                } else {
                    out.append(.answer(i, t: next.at))
                }
            case let .fling(i, v):
                out.append(.fling(i, x: v.x, y: v.y))
            case let .trace(points):
                out.append(.trace(points))
            case .taps:
                break
            }
        }
        return out.isEmpty ? .wait : BotDecision(actions: out)
    }

    // MARK: - New minigames

    mutating func planCookieFlick(_ v: CookieFlick.View) -> [MiniMemory.Scheduled] {
        let target = Vec2(Double(v.tx) / 10, Double(v.ty) / 10)
        let ideal = (target - CookieFlick.start) / CookieFlick.maxTravel
        let sd = skill.scaled(weakest: 0.09, strongest: 0.012)
        var plan: [MiniMemory.Scheduled] = []
        var at = skill.scaled(weakest: 2.2, strongest: 1.2)
        for k in 0..<CookieFlick.cookies {
            // Later cookies are a little better aimed (the first one showed how far a pull goes).
            let learn = k == 0 ? 1.0 : 0.8
            var flick = ideal + Vec2(MiniMath.gaussian(&rng, sd: sd * 0.6 * learn), MiniMath.gaussian(&rng, sd: sd * learn))
            if flick.length < 0.05 { flick = ideal }
            plan.append(.init(at: at, kind: .fling(k, flick.clamped(length: 1))))
            at += max(0.8, MiniMath.gaussian(&rng, mean: skill.scaled(weakest: 3.0, strongest: 1.8), sd: 0.3))
        }
        return plan
    }

    mutating func planIcingTrace(_ v: IcingTrace.View) -> [MiniMemory.Scheduled] {
        let line = IcingTrace.resample(v.points, count: 40)
        let sd = skill.scaled(weakest: 0.06, strongest: 0.012)
        var plan: [MiniMemory.Scheduled] = []
        var at = skill.scaled(weakest: 2.0, strongest: 1.0)
        for _ in 0..<IcingTrace.tries {
            // Weak bots sometimes lift their finger before the end of the line.
            let reach = skill.blunders(&rng, weakest: 0.5, strongest: 0.02) ? 0.6 + 0.3 * Double.random(in: 0...1, using: &rng) : 1
            let used = max(2, Int(Double(line.count) * reach))
            var drift = Vec2(MiniMath.gaussian(&rng, sd: sd), MiniMath.gaussian(&rng, sd: sd))
            var flat: [Int] = []
            for p in line.prefix(used) {
                drift = drift * 0.7 + Vec2(MiniMath.gaussian(&rng, sd: sd * 0.5), MiniMath.gaussian(&rng, sd: sd * 0.5))
                let q = p + drift
                flat += [Int((min(1.1, max(-0.1, q.x)) * 100).rounded()), Int((min(1.1, max(-0.1, q.y)) * 100).rounded())]
            }
            plan.append(.init(at: at, kind: .trace(flat)))
            at += max(1.5, MiniMath.gaussian(&rng, mean: 3.5, sd: 0.5))
            if at > IcingTrace.seconds - 0.3 { break }
        }
        return plan
    }

    mutating func planPopcorn(_ v: PopcornPop.View) -> [MiniMemory.Scheduled] {
        var plan: [MiniMemory.Scheduled] = []
        let reaction = skill.scaled(weakest: 0.65, strongest: 0.3)
        for (i, pop) in v.pops.enumerated() {
            if pop.burnt {
                guard skill.blunders(&rng, weakest: 0.3, strongest: 0.02) else { continue }
            } else if skill.blunders(&rng, weakest: 0.25, strongest: 0.02) {
                continue
            }
            let delay = max(0.15, MiniMath.gaussian(&rng, mean: reaction, sd: 0.08))
            guard delay < pop.life else { continue }   // too slow: it dropped back
            plan.append(.init(at: pop.at + delay, kind: .answer(i)))
        }
        return plan
    }

    mutating func planSpiceRack(_ v: SpiceRack.View) -> [MiniMemory.Scheduled] {
        var plan: [MiniMemory.Scheduled] = []
        let span = skill.scaled(weakest: 4, strongest: 8) + MiniMath.gaussian(&rng, sd: 0.7)
        let gap = skill.scaled(weakest: 0.6, strongest: 0.3)
        var t = 0.0
        var length = SpiceRack.startLength
        while length <= min(SpiceRack.maxLength, v.sequence.count) {
            t += SpiceRack.showDuration(length: length)
            // Past its memory span the bot usually slips somewhere in the sequence.
            let slipAt: Int? = Double(length) > span && Double.random(in: 0..<1, using: &rng) < 0.75
                ? rng.int(in: 0...(length - 1)) : nil
            for i in 0..<length {
                t += max(0.15, MiniMath.gaussian(&rng, mean: gap, sd: 0.06))
                guard t < SpiceRack.seconds - 0.2 else { return plan }
                if i == slipAt {
                    plan.append(.init(at: t, kind: .answer((v.sequence[i] + 1 + rng.int(in: 0...2)) % SpiceRack.jars)))
                    return plan
                }
                plan.append(.init(at: t, kind: .answer(v.sequence[i])))
            }
            t += SpiceRack.pause
            length += 1
        }
        return plan
    }

    /// The next shelf cell to tap: a remembered list item, or (weak memory) a decoy.
    mutating func shoppingPick(_ ctx: BotContext<PartyBoard>) -> Int? {
        guard case let .shoppingList(v)? = ctx.publicView.mini?.view else { return nil }
        let mine = ctx.privateView.mini
        if mine?.done == true { return nil }
        let picked = Set(mine?.picks ?? [])
        let open = v.grid.indices.filter { !picked.contains($0) }
        let right = open.filter { v.list.contains(v.grid[$0]) }
        let wrong = open.filter { !v.list.contains(v.grid[$0]) }
        if right.isEmpty { return nil }
        if !wrong.isEmpty, skill.blunders(&rng, weakest: 0.22, strongest: 0.02) { return rng.element(of: wrong) }
        return rng.element(of: right)
    }

    /// The first time at or after `after` when the Ice Cube power bar reads `power`.
    static func nextTime(atPower power: Double, after: Double) -> Double {
        let p = IceCubeCurl.period
        let rising = power / 2 * p
        let falling = (1 - power / 2) * p
        var n = (after / p).rounded(.down) - 1
        while true {
            for c in [rising + n * p, falling + n * p] where c >= after { return c }
            n += 1
        }
    }

    // MARK: - Real-time steering

    /// Re-aims every `reactionInterval` and sends the stick when it changed (or as a heartbeat).
    mutating func steer(now: TimeInterval, aim: (inout PartyBoardBot) -> Vec2?) -> BotDecision<PartyBoard.Action> {
        if now >= mini.nextLookAt {
            mini.nextLookAt = now + reactionInterval * Double.random(in: 0.8...1.2, using: &rng)
            if let dir = aim(&self), dir.length > 1e-6 {
                let wobble = MiniMath.gaussian(&rng, sd: aimError)
                mini.stick = dir.normalized.rotated(by: wobble) * min(1, dir.length) * stickStrength
            } else {
                mini.stick = .zero
            }
        }
        return sendStick(now: now)
    }

    mutating func sendStick(now: TimeInterval, extra: [PartyBoard.Action] = []) -> BotDecision<PartyBoard.Action> {
        let changed = mini.sentStick.map { ($0 - mini.stick).length > 0.08 } ?? true
        guard changed || now - mini.sentAt >= 0.5 || !extra.isEmpty else { return .wait }
        mini.sentStick = mini.stick
        mini.sentAt = now
        mini.stickSeq += 1
        let s = mini.stick
        return BotDecision(actions: [.stick(x: s.x, y: s.y, seq: mini.stickSeq)] + extra)
    }

    static func point(_ x: Int, _ y: Int) -> Vec2 { Vec2(Double(x) / 10, Double(y) / 10) }

    func crumbGrabAim(_ v: CrumbGrab.View) -> Vec2? {
        guard let body = v.bodies.first(where: { $0.id == me }) else { return nil }
        let p = Self.point(body.x, body.y)
        let rivals = v.bodies.filter { $0.id != me }.map { Self.point($0.x, $0.y) }
        var best: Vec2?
        var bestScore = -Double.infinity
        for c in v.crumbs {
            let cp = Self.point(c.x, c.y)
            let d = p.distance(to: cp)
            // Skip crumbs a rival will clearly reach first (strong bots only notice this).
            let rivalD = rivals.map { $0.distance(to: cp) }.min() ?? .infinity
            let contested = skill.level > 0.5 && rivalD + 12 < d ? 0.4 : 1
            let score = Double(c.gold ? 3 : 1) * contested / (d + 15)
            if score > bestScore { bestScore = score; best = cp }
        }
        guard let target = best else { return -p * 0.01 }   // drift to the middle while waiting for crumbs
        return (target - p)
    }

    mutating func plateShove(_ v: PlateShove.View, now: TimeInterval) -> BotDecision<PartyBoard.Action> {
        guard let body = v.bodies.first(where: { $0.id == me }), !body.out else { return .wait }
        let p = Self.point(body.x, body.y)
        let radius = Double(v.radius) / 10
        var dash = false
        if now >= mini.nextLookAt {
            mini.nextLookAt = now + reactionInterval * Double.random(in: 0.8...1.2, using: &rng)
            let rivals = v.bodies.filter { $0.id != me && !$0.out }.map { Self.point($0.x, $0.y) }
            var dir: Vec2
            if p.length > radius * skill.scaled(weakest: 0.85, strongest: 0.55) || rivals.isEmpty {
                dir = -p                                          // back toward the middle
            } else {
                let target = rivals.min { $0.distance(to: p) < $1.distance(to: p) }!
                // Come at them from the middle so the push sends them outward.
                let behind = target - target.normalized * 10
                dir = p.distance(to: target) > 22 ? behind - p : target - p
                let lined = (target - p).normalized.dot(target.normalized) > 0.6
                if p.distance(to: target) < 28, lined || skill.level < 0.4,
                   now - mini.lastDashAt > PlateShove.dashCooldown + 0.1 {
                    dash = !skill.blunders(&rng, weakest: 0.5, strongest: 0)
                }
            }
            if skill.blunders(&rng, weakest: 0.25, strongest: 0) {
                dir = Vec2(angle: Double.random(in: 0..<(2 * .pi), using: &rng))
            }
            mini.stick = dir.length > 1e-6
                ? dir.normalized.rotated(by: MiniMath.gaussian(&rng, sd: aimError)) * stickStrength : .zero
        }
        if dash { mini.lastDashAt = now }
        return sendStick(now: now, extra: dash ? [.dash] : [])
    }

    mutating func peaDodgeAim(_ v: PeaDodge.View, now: TimeInterval) -> Vec2? {
        guard let body = v.bodies.first(where: { $0.id == me }), body.lives > 0 else { return nil }
        let p = Self.point(body.x, body.y)
        // Velocities from the last look.
        let dt = now - mini.lastPeaTime
        var positions: [Int: Vec2] = [:]
        for pea in v.peas {
            let q = Self.point(pea.x, pea.y)
            positions[pea.id] = q
            if let old = mini.peaHistory[pea.id], dt > 0.01 { mini.peaVelocity[pea.id] = (q - old) / dt }
        }
        mini.peaHistory = positions
        mini.lastPeaTime = now
        var push = -p * 0.004                                   // drift back toward the middle
        let danger = PeaDodge.bodyRadius + PeaDodge.peaRadius + 6
        for pea in v.peas {
            guard let q = positions[pea.id] else { continue }
            let vel = mini.peaVelocity[pea.id] ?? .zero
            // Closest approach within the lookahead.
            let rel = p - q
            let speed2 = vel.lengthSquared
            let tc = speed2 > 1e-6 ? min(max(rel.dot(vel) / speed2, 0), peaLookahead) : 0
            let closest = q + vel * tc
            let away = p - closest
            let d = away.length
            guard d < danger * 2.2 else { continue }
            let dirAway = d > 1e-6 ? away / d : vel.perpendicular.normalized
            push += dirAway * ((danger * 2.2 - d) / danger) * (1.5 - tc / max(peaLookahead, 0.1))
        }
        return push
    }
}

extension MiniView {
    var isNoodleTug: Bool { if case .noodleTug = self { return true } else { return false } }
}
