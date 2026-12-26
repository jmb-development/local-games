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
///   near misses while drifting back to the middle. Lap Dash follows the middle of the track round the butter and over
///   the peppers; Icing Splat makes for the nearest icing that isn't its own and throws at rivals; Kick-Off's nearest player
///   goes for the tomato from behind it while a partner hangs back. On the Rolling Pin it lines up whoever it would catch
///   most of and rolls; under it, it steps round the nearer end or hops when that is too far.
/// - Cake Climb: runs up and round what is coming, hopping the cherries it notices in time.
/// - Noodle Tug: taps 5.5 to 12.5 times a second.
struct MiniMemory: Sendable {
    var seq = 0
    var seenAt: TimeInterval = 0
    // Real-time steering.
    var stick: Vec2 = .zero
    var sentStick: Vec2?
    var sentAt: TimeInterval = -10
    var stickSeq = 0
    var nextLookAt: TimeInterval = 0
    var lastDashAt: TimeInterval = -10
    var nextHopAt: TimeInterval = 0
    var lastPinY: Double?
    var peaHistory: [Int: Vec2] = [:]
    var peaVelocity: [Int: Vec2] = [:]
    var lastPeaTime: TimeInterval = 0
    // Mashing.
    var tapRate = 0.0
    var lastTapSend: TimeInterval = -10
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
            mini.tapRate = max(1, MiniMath.gaussian(&rng, mean: skill.scaled(weakest: 5.5, strongest: 12.5), sd: 0.6))
        }
        switch view {
        case let .crumbGrab(v): return steer(now: now) { bot in bot.crumbGrabAim(v) }
        case let .plateShove(v): return plateShove(v, now: now)
        case let .peaDodge(v): return steer(now: now) { bot in bot.peaDodgeAim(v, now: now) }
        case let .cakeClimb(v): return cakeClimb(v, now: now)
        case let .lapDash(v): return steer(now: now, steadiness: 0.45) { bot in bot.lapDashAim(v) }
        case let .icingSplat(v): return icingSplat(v, now: now)
        case let .kickOff(v): return kickOff(v, now: now)
        case let .rollingPin(v): return v.solo == me ? rollPin(v, now: now) : dodgePin(v, now: now)
        case .noodleTug:
            let t = now - mini.seenAt
            guard t <= NoodleTug.seconds, now - mini.lastTapSend >= NoodleTug.batchInterval else { return .wait }
            mini.lastTapSend = now
            return .play(.taps(Int(mini.tapRate * t)))
        }
    }

    // MARK: - Real-time steering

    /// Re-aims every `reactionInterval` and sends the stick when it changed (or as a heartbeat).
    /// Below 1, `steadiness` has it look oftener and aim truer than it would at something small.
    mutating func steer(now: TimeInterval, steadiness: Double = 1, aim: (inout PartyBoardBot) -> Vec2?) -> BotDecision<PartyBoard.Action> {
        if now >= mini.nextLookAt {
            mini.nextLookAt = now + reactionInterval * steadiness * Double.random(in: 0.8...1.2, using: &rng)
            if let dir = aim(&self), dir.length > 1e-6 {
                let wobble = MiniMath.gaussian(&rng, sd: aimError * steadiness)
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

    /// Up, round whatever is in the way, hopping what can't be gone round in time.
    mutating func cakeClimb(_ v: CakeClimb.View, now: TimeInterval) -> BotDecision<PartyBoard.Action> {
        guard let body = v.bodies.first(where: { $0.id == me }), body.place == 0 else { return .wait }
        let p = Self.point(body.x, body.y), wide = CakeClimb.bodyRadius + CakeClimb.cherryRadius
        // A cherry about to arrive: closing at both speeds.
        let near = v.cherries.map { Self.point($0.x, $0.y) }.filter { abs($0.x - p.x) < wide && $0.y < p.y && p.y - $0.y < 40 }
        var hop = false
        if !near.isEmpty, !body.hop, !body.down, now - mini.lastDashAt > CakeClimb.hopCooldown, now >= mini.nextHopAt {
            // A weak player sees it late or not at all.
            mini.nextHopAt = now + 0.35
            hop = !skill.blunders(&rng, weakest: 0.65, strongest: 0.08)
        }
        if now >= mini.nextLookAt {
            mini.nextLookAt = now + reactionInterval * Double.random(in: 0.8...1.2, using: &rng)
            var dir = Vec2(0, -1)
            let ahead = v.cherries.map { Self.point($0.x, $0.y) }.map { ($0, wide + 5, 95.0) }
                + CakeClimb.candles.map { ($0, CakeClimb.bodyRadius + CakeClimb.candleRadius + 4, 42.0) }
            for (q, clear, reach) in ahead where q.y < p.y + 4 && p.y - q.y < reach && abs(q.x - p.x) < clear {
                let side = abs(p.x - q.x) < 1 ? (q.x > 0 ? -1.0 : 1) : (p.x < q.x ? -1 : 1)
                // Away from it, unless that is off the edge.
                let room = side < 0 ? p.x + CakeClimb.halfWidth : CakeClimb.halfWidth - p.x
                dir.x += (room > CakeClimb.bodyRadius + 6 ? side : -side) * (1 - (p.y - q.y) / reach * 0.4) * skill.scaled(weakest: 0.5, strongest: 1.3)
            }
            mini.stick = dir.normalized.rotated(by: MiniMath.gaussian(&rng, sd: aimError * 0.6)) * max(0.82, stickStrength)
        }
        if hop { mini.lastDashAt = now }
        return sendStick(now: now, extra: hop ? [.dash] : [])
    }

    /// Along the track, looking a little way ahead: over to a pepper, round the butter.
    func lapDashAim(_ v: LapDash.View) -> Vec2? {
        guard let body = v.bodies.first(where: { $0.id == me }), body.place == 0 else { return nil }
        let p = Self.point(body.x, body.y), here = LapDash.place(of: p), room = LapDash.width / 2 - LapDash.bodyRadius
        var off = -room * skill.scaled(weakest: 0, strongest: 0.6)   // the inside is shorter
        func ahead(_ list: [Int], reach: Double) -> [Double] {
            stride(from: 0, to: list.count - 1, by: 2).compactMap { k in
                let at = LapDash.place(of: Self.point(list[k], list[k + 1])), gap = LapDash.along(from: here.s, to: at.s)
                return gap > -6 && gap < reach ? at.off : nil
            }
        }
        if let pepper = ahead(v.peppers, reach: 90).first, skill.level > 0.3 { off = pepper }
        for butter in ahead(v.butter, reach: 75) where abs(butter - off) < LapDash.bodyRadius + LapDash.butterRadius + 4 {
            let clear = LapDash.bodyRadius + LapDash.butterRadius + 5
            off = butter > 0 ? butter - clear : butter + clear
        }
        off = min(max(off, -room), room)
        return (LapDash.spot(at: here.s + skill.scaled(weakest: 34, strongest: 46), off: off) - p).normalized
    }

    /// To the nearest patches worth icing, throwing at whoever is in the way or where there is most to gain.
    mutating func icingSplat(_ v: IcingSplat.View, now: TimeInterval) -> BotDecision<PartyBoard.Action> {
        guard let body = v.bodies.first(where: { $0.id == me }) else { return .wait }
        let p = Self.point(body.x, body.y), mark = UInt8(48 + body.side), patches = Array(v.patches.utf8)
        guard patches.count == IcingSplat.side * IcingSplat.side else { return .wait }
        func gain(at q: Vec2, reach: Double) -> Double {
            patches.indices.reduce(0) { sum, k in
                guard IcingSplat.middle(k).distanceSquared(to: q) < reach * reach, patches[k] != mark else { return sum }
                // Taking a rival's counts twice.
                return sum + (patches[k] == 48 ? 1 : 1.5)
            }
        }
        var splat = false
        if now >= mini.nextLookAt {
            mini.nextLookAt = now + reactionInterval * Double.random(in: 0.8...1.2, using: &rng)
            // The best of a ring of ways to go, and not back and forth between them.
            var best = Vec2.zero, most = -Double.infinity
            for k in 0..<12 {
                let way = Vec2(angle: Double(k) / 12 * 2 * .pi), near = p + way * 26, far = p + way * 58
                guard max(abs(near.x), abs(near.y)) < IcingSplat.half else { continue }
                let worth = gain(at: near, reach: 20) + gain(at: far, reach: 26) * 0.55 + way.dot(mini.stick) * skill.scaled(weakest: 0.5, strongest: 2.2)
                if worth > most { (best, most) = (way, worth) }
            }
            mini.stick = best.rotated(by: MiniMath.gaussian(&rng, sd: aimError)) * stickStrength
            if now - mini.lastDashAt > IcingSplat.throwCooldown + skill.scaled(weakest: 1.6, strongest: 0.05), !body.slip {
                let lands = p + best * IcingSplat.throwLength
                let rival = v.bodies.contains { $0.side != body.side && Self.point($0.x, $0.y).distance(to: lands) < IcingSplat.dollop }
                splat = (rival || gain(at: lands, reach: IcingSplat.dollop) > 6) && !skill.blunders(&rng, weakest: 0.4, strongest: 0)
            }
        }
        if splat { mini.lastDashAt = now }
        return sendStick(now: now, extra: splat ? [.dash] : [])
    }

    /// Whoever of a side is nearest gets behind the tomato and drives it at the goal; anyone else waits between it and their own.
    mutating func kickOff(_ v: KickOff.View, now: TimeInterval) -> BotDecision<PartyBoard.Action> {
        guard let team = v.team(of: me), let body = v.bodies.first(where: { $0.id == me }), v.ball.count == 2 else { return .wait }
        let p = Self.point(body.x, body.y), ball = Self.point(v.ball[0], v.ball[1]), up = KickOff.way(team)
        var kick = false
        if now >= mini.nextLookAt {
            mini.nextLookAt = now + reactionInterval * 0.6 * Double.random(in: 0.8...1.2, using: &rng)
            let mates = v.teams[team].filter { $0 != me }.compactMap { id in v.bodies.first { $0.id == id } }.map { Self.point($0.x, $0.y) }
            // At the middle of the goal, or whichever side of the keeper is open.
            let mouth = Vec2(skill.blunders(&rng, weakest: 0.5, strongest: 0) ? (p.x > 0 ? 40 : -40) : -ball.x * 0.15, up * (KickOff.halfLength + 6))
            let shot = (mouth - ball).normalized, touching = KickOff.bodyRadius + KickOff.ballRadius
            var goal: Vec2
            if mates.contains(where: { $0.distance(to: ball) + 6 < p.distance(to: ball) }) {
                goal = Vec2(ball.x * 0.4, ball.y - up * 58)
                goal.y = min(max(goal.y, -KickOff.halfLength + 16), KickOff.halfLength - 16)
            } else {
                let isBehind = (ball - p).normalized.dot(shot) > 0.55
                goal = isBehind ? ball + shot * 6 : ball - shot * (touching + 8)
                // Not through the tomato to get behind it.
                if !isBehind, (ball - p).length < touching + 12 { goal += shot.perpendicular * (shot.perpendicular.dot(p - ball) < 0 ? -22 : 22) }
                let close = p.distance(to: ball) < touching + KickOff.reach
                if close, isBehind || (ball.y - p.y) * up > 4, now - mini.lastDashAt > KickOff.cooldown {
                    kick = !skill.blunders(&rng, weakest: 0.55, strongest: 0.05)
                }
            }
            let way = goal - p
            mini.stick = way.length > 2 ? way.normalized.rotated(by: MiniMath.gaussian(&rng, sd: aimError * 0.7)) * stickStrength * min(1, way.length / 10) : .zero
        }
        if kick { mini.lastDashAt = now }
        return sendStick(now: now, extra: kick ? [.dash] : [])
    }

    /// On the pin: across to where it would catch the most, then off it goes.
    mutating func rollPin(_ v: RollingPin.View, now: TimeInterval) -> BotDecision<PartyBoard.Action> {
        var roll = false
        let x = Double(v.x) / 10, room = RollingPin.halfWidth - RollingPin.halfSpan
        if now >= mini.nextLookAt {
            mini.nextLookAt = now + reactionInterval * Double.random(in: 0.8...1.2, using: &rng)
            // Those already flat get up in time to be worth waiting for, not aiming at.
            let targets = v.bodies.filter { $0.hearts > 0 && !$0.safe }.map { Double($0.x) / 10 }
            func caught(at spot: Double) -> Double {
                targets.reduce(0) { $0 + max(0, 1 - max(abs($1 - spot) - RollingPin.halfSpan * 0.35, 0) / (RollingPin.halfSpan * 0.65)) }
            }
            let best = stride(from: -room, through: room, by: 4).max { caught(at: $0) - abs($0 - x) * 0.002 < caught(at: $1) - abs($1 - x) * 0.002 } ?? 0
            mini.stick = Vec2(min(max((best - x) / 10, -1), 1) * stickStrength, 0)
            if v.move == .lying, now - mini.lastDashAt > RollingPin.windup + RollingPin.rest, abs(best - x) < 9, caught(at: x) > 0.4 {
                roll = !skill.blunders(&rng, weakest: 0.6, strongest: 0.15)
            }
        }
        if roll { mini.lastDashAt = now }
        return sendStick(now: now, extra: roll ? [.dash] : [])
    }

    mutating func dodgePin(_ v: RollingPin.View, now: TimeInterval) -> BotDecision<PartyBoard.Action> {
        guard let body = v.bodies.first(where: { $0.id == me }), body.hearts > 0, !body.down else { return .wait }
        let p = Self.point(body.x, body.y), pin = Self.point(v.x, v.y), reach = RollingPin.halfSpan + RollingPin.bodyRadius + 2
        let toward = v.move == .rolling ? (mini.lastPinY.map { pin.y - $0 } ?? 0) : pin.y > 0 ? -1 : 1
        mini.lastPinY = pin.y
        let gap = (p.y - pin.y) * (toward < 0 ? -1 : 1), isUnder = abs(p.x - pin.x) < reach
        var hop = false
        if v.move == .rolling, isUnder, gap > 0, !body.hop, now >= mini.nextHopAt {
            // Up just before it arrives, sooner or later by how good they are.
            let due = gap / RollingPin.rollSpeed - RollingPin.hopSeconds * 0.45
            if due < 0.06 {
                mini.nextHopAt = now + 0.6
                hop = !skill.blunders(&rng, weakest: 0.75, strongest: 0.2)
            }
        }
        if now >= mini.nextLookAt {
            mini.nextLookAt = now + reactionInterval * Double.random(in: 0.8...1.2, using: &rng)
            // Round the nearer end that has room.
            let ends = [pin.x - reach - 4, pin.x + reach + 4].filter { abs($0) < RollingPin.halfWidth - RollingPin.bodyRadius }
            var goal = Vec2(p.x, 0)
            if isUnder, let end = ends.min(by: { abs($0 - p.x) < abs($1 - p.x) }) { goal.x = end }
            // In the middle, there is time whichever end it comes from.
            let way = goal - p
            mini.stick = way.length > 4 ? way.normalized.rotated(by: MiniMath.gaussian(&rng, sd: aimError * 0.8)) * stickStrength : .zero
        }
        if hop { mini.lastDashAt = now }
        return sendStick(now: now, extra: hop ? [.dash] : [])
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
