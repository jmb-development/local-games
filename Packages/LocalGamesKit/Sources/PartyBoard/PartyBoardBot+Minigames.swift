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
        case .noodleTug:
            let t = now - mini.seenAt
            guard t <= NoodleTug.seconds, now - mini.lastTapSend >= NoodleTug.batchInterval else { return .wait }
            mini.lastTapSend = now
            return .play(.taps(Int(mini.tapRate * t)))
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
