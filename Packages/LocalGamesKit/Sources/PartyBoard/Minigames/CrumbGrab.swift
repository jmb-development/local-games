import Foundation
import GameCore
import RealtimeKit

/// Crumb Grab: everyone runs around a round plate scooping up crumbs that keep dropping onto it. Golden crumbs
/// are worth 3. Ramming a rival hard knocks a crumb out of their pocket (it lands next to them, up for grabs).
/// Most points after 20 seconds wins.
public struct CrumbGrab: Minigame {
    static let kind = MinigameKind.crumbGrab
    public static let plateRadius = 100.0
    public static let bodyRadius = 7.0
    public static let crumbRadius = 4.0
    public static let maxSpeed = 62.0
    public static let accel = 240.0
    public static let maxCrumbs = 9
    public static let spawnEvery = 0.55
    public static let goldenChance = 0.12
    /// Relative speed at which a bump knocks a crumb loose.
    public static let bumpSpeed = 45.0
    public static let bumpCooldown = 1.0

    public struct Crumb: Codable, Sendable, Hashable {
        public var id: Int
        public var p: Vec2
        public var value: Int
    }

    public var order: [PlayerID]
    public var bodies: [PlayerID: Mover]
    public var points: [PlayerID: Int]
    public var crumbs: [Crumb] = []
    public var nextID = 1
    public var spawnClock = 0.0
    public var bumpedUntil: [PlayerID: Double] = [:]
    var duration: TimeInterval { 20 }

    init(players: [PlayerID], rng: inout GameRNG) {
        order = players
        let spots = ring(players.count, radius: 55)
        bodies = Dictionary(uniqueKeysWithValues: zip(players, spots.map { Mover(p: $0) }))
        points = Dictionary(uniqueKeysWithValues: players.map { ($0, 0) })
        for _ in 0..<5 { spawn(&rng) }
    }

    mutating func spawn(_ rng: inout GameRNG, at point: Vec2? = nil, value: Int? = nil) {
        guard crumbs.count < Self.maxCrumbs + 3 else { return }
        let p: Vec2
        if let point {
            p = point.clamped(length: Self.plateRadius - Self.crumbRadius - 2)
        } else {
            let r = Self.plateRadius * 0.85 * Double.random(in: 0...1, using: &rng).squareRoot()
            p = Vec2(angle: Double.random(in: 0..<(2 * .pi), using: &rng), length: r)
        }
        let v = value ?? (Double.random(in: 0..<1, using: &rng) < Self.goldenChance ? 3 : 1)
        crumbs.append(Crumb(id: nextID, p: p, value: v))
        nextID += 1
    }

    mutating func apply(_ input: MiniInput, from player: PlayerID, elapsed: TimeInterval) throws {
        guard bodies[player] != nil else { throw GameError("You're not in this minigame") }
        switch input {
        case let .stick(s, seq): bodies[player]?.setStick(s, seq: seq)
        case .dash: return
        default: throw GameError("Use the stick to grab crumbs")
        }
    }

    mutating func tick(dt: TimeInterval, elapsed: TimeInterval, rng: inout GameRNG) {
        let limit = Self.plateRadius - Self.bodyRadius
        for id in order {
            guard var m = bodies[id] else { continue }
            m.steer(dt: dt, maxSpeed: Self.maxSpeed, accel: Self.accel)
            if m.p.length > limit {
                let n = m.p.normalized
                m.p = n * limit
                m.v = Collision.bounce(velocity: m.v, normal: -n, restitution: 0.4)
            }
            bodies[id] = m
        }
        // Bumps.
        for i in 0..<order.count {
            for j in (i + 1)..<order.count {
                let a = order[i], b = order[j]
                guard var ma = bodies[a], var mb = bodies[b] else { continue }
                let va = ma.v, vb = mb.v
                let impact = collide(&ma, &mb, radius: Self.bodyRadius, restitution: 0.8)
                bodies[a] = ma
                bodies[b] = mb
                guard impact >= Self.bumpSpeed else { continue }
                // The one who was hit (moving less toward the other) drops a crumb.
                let n = (mb.p - ma.p).normalized
                let victim = va.dot(n) >= -vb.dot(n) ? b : a
                knock(victim, elapsed: elapsed, rng: &rng)
            }
        }
        // Collect.
        let reach = Self.bodyRadius + Self.crumbRadius
        for id in order {
            guard let m = bodies[id] else { continue }
            crumbs.removeAll { crumb in
                guard crumb.p.distanceSquared(to: m.p) <= reach * reach else { return false }
                points[id, default: 0] += crumb.value
                return true
            }
        }
        spawnClock += dt
        while spawnClock >= Self.spawnEvery {
            spawnClock -= Self.spawnEvery
            if crumbs.count < Self.maxCrumbs { spawn(&rng) }
        }
    }

    mutating func knock(_ victim: PlayerID, elapsed: TimeInterval, rng: inout GameRNG) {
        guard (points[victim] ?? 0) > 0, elapsed >= (bumpedUntil[victim] ?? 0), let m = bodies[victim] else { return }
        bumpedUntil[victim] = elapsed + Self.bumpCooldown
        points[victim, default: 0] -= 1
        let offset = Vec2(angle: Double.random(in: 0..<(2 * .pi), using: &rng), length: Self.bodyRadius * 2.6)
        spawn(&rng, at: m.p + offset, value: 1)
    }

    mutating func remove(_ player: PlayerID) {
        order.removeAll { $0 == player }
        bodies[player] = nil
        points[player] = nil
    }

    func isFinished(elapsed: TimeInterval) -> Bool { false }

    func outcomes() -> [PlayerID: MiniOutcome] {
        points.mapValues { MiniOutcome(score: Double($0), detail: $0 == 1 ? "1 crumb" : "\($0) crumbs", failed: $0 <= 0) }
    }

    // MARK: View

    public struct Body: Codable, Sendable, Equatable {
        public var id: PlayerID
        public var x: Int
        public var y: Int
        public var points: Int
        /// True while knocked (flash).
        public var hit: Bool
        enum CodingKeys: String, CodingKey { case id = "i", x, y, points = "n", hit = "h" }
    }

    public struct Bit: Codable, Sendable, Equatable {
        public var id: Int
        public var x: Int
        public var y: Int
        public var gold: Bool
        enum CodingKeys: String, CodingKey { case id = "i", x, y, gold = "g" }
    }

    public struct View: Codable, Sendable, Equatable {
        public var bodies: [Body]
        public var crumbs: [Bit]
        enum CodingKeys: String, CodingKey { case bodies = "b", crumbs = "c" }
    }

    func view(elapsed: TimeInterval, final: Bool) -> MiniView {
        .crumbGrab(View(
            bodies: order.compactMap { id in
                bodies[id].map {
                    Body(id: id, x: MiniMath.q($0.p.x), y: MiniMath.q($0.p.y), points: points[id] ?? 0,
                         hit: elapsed < (bumpedUntil[id] ?? -1))
                }
            },
            crumbs: crumbs.map { Bit(id: $0.id, x: MiniMath.q($0.p.x), y: MiniMath.q($0.p.y), gold: $0.value > 1) }))
    }
}
