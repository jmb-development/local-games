import Foundation
import GameCore
import RealtimeKit

/// Bumper Pan: everyone stands on the cool middle of a hot pan, and the middle shrinks. Bodies slide (low friction) and
/// bounce off each other; Dash gives a short heavy burst for ramming. Slide past the edge and it's hot: you hop out and
/// drop back in a moment later with one heart less, safe while you blink. Out of hearts, you're out. Last one in the pan
/// wins; when time runs out the survivors rank by hearts left, and those who are out by how long they lasted.
public struct PlateShove: Minigame {
    static let kind = MinigameKind.plateShove
    public static let startRadius = 100.0
    public static let endRadius = 44.0
    /// The middle shrinks from `startRadius` to `endRadius` over this many seconds.
    public static let shrinkSeconds = 18.0
    public static let bodyRadius = 10.0
    public static let lives = 3
    /// Seconds out of the pan after sliding off, and safe after landing back in it.
    public static let awaySeconds = 1.0, safeSeconds = 1.4
    public static let maxSpeed = 58.0
    public static let accel = 130.0
    public static let dashSpeed = 105.0
    public static let dashCooldown = 1.6
    /// A dashing body is this much heavier for `dashHeavy` seconds.
    public static let dashMass = 2.0
    public static let dashHeavy = 0.35
    public static let restitution = 0.9
    /// A stick at least this long aims Dash. Low on purpose: the phone's stick already has a dead zone and a
    /// gentle curve (`PartyStick`), so even a deliberate small push arrives short (about 0.04 at 20% of the
    /// stick's travel), and any push that reaches the host was meant.
    public static let dashAimThreshold = 0.01

    public var order: [PlayerID]
    public var bodies: [PlayerID: Mover]
    public var lives: [PlayerID: Int]
    /// When each player ran out of hearts (seconds into play).
    public var fellAt: [PlayerID: Double] = [:]
    /// When someone who slid off drops back in, and until when nobody can shove them.
    public var backAt: [PlayerID: Double] = [:]
    public var safeUntil: [PlayerID: Double] = [:]
    public var dashReadyAt: [PlayerID: Double] = [:]
    public var heavyUntil: [PlayerID: Double] = [:]
    /// Players at the start (ending early needs at least two).
    public var starters: Int
    var duration: TimeInterval { 24 }

    init(players: [PlayerID], rng: inout GameRNG) {
        order = players
        starters = players.count
        lives = Dictionary(uniqueKeysWithValues: players.map { ($0, Self.lives) })
        bodies = Dictionary(uniqueKeysWithValues: zip(players, ring(players.count, radius: 50).map { Mover(p: $0) }))
    }

    /// The speed a Dash leaves someone with: a burst where the stick points, or the way they are going, or inward.
    static func dashed(_ v: Vec2, stick: Vec2, at p: Vec2) -> Vec2 {
        let way = stick.length > dashAimThreshold ? stick.normalized : (v.length > 1 ? v.normalized : -p.normalized)
        return (v + way * dashSpeed).clamped(length: dashSpeed * 1.2)
    }

    public static func radius(at elapsed: Double) -> Double {
        let t = min(max(elapsed / shrinkSeconds, 0), 1)
        return startRadius + (endRadius - startRadius) * t
    }

    var standing: [PlayerID] { order.filter { fellAt[$0] == nil && bodies[$0] != nil } }

    mutating func apply(_ input: MiniInput, from player: PlayerID, elapsed: TimeInterval) throws {
        guard bodies[player] != nil else { throw GameError("You're not in this minigame") }
        guard fellAt[player] == nil else { return }       // out: inputs are ignored, not errors
        switch input {
        case let .stick(s, seq): bodies[player]?.setStick(s, seq: seq)
        case .dash:
            guard backAt[player] == nil, elapsed >= (dashReadyAt[player] ?? 0), var m = bodies[player] else { return }
            m.v = Self.dashed(m.v, stick: m.stick, at: m.p)
            bodies[player] = m
            dashReadyAt[player] = elapsed + Self.dashCooldown
            heavyUntil[player] = elapsed + Self.dashHeavy
        default: throw GameError("Use the stick and Dash")
        }
    }

    /// Where someone drops back in: near the middle, a little apart from anyone else landing.
    private func landing(_ id: PlayerID) -> Vec2 { Vec2(angle: Double(order.firstIndex(of: id) ?? 0) * 2.4, length: 14) }

    mutating func tick(dt: TimeInterval, elapsed: TimeInterval, rng: inout GameRNG) {
        for (id, time) in backAt where elapsed >= time {
            backAt[id] = nil
            safeUntil[id] = elapsed + Self.safeSeconds
            let spot = landing(id)
            bodies[id]?.p = spot
            bodies[id]?.v = Vec2(0, 0)
        }
        let alive = standing.filter { backAt[$0] == nil }
        for id in alive {
            guard var m = bodies[id] else { continue }
            // Slippery: weak steering, a little drag so bodies coast.
            m.steer(dt: dt, maxSpeed: Self.maxSpeed, accel: Self.accel)
            m.v *= max(0, 1 - 0.6 * dt)
            bodies[id] = m
        }
        for i in 0..<alive.count {
            for j in (i + 1)..<alive.count {
                let a = alive[i], b = alive[j]
                guard elapsed >= (safeUntil[a] ?? 0), elapsed >= (safeUntil[b] ?? 0) else { continue }
                guard var ma = bodies[a], var mb = bodies[b] else { continue }
                let massA = elapsed < (heavyUntil[a] ?? -1) ? Self.dashMass : 1
                let massB = elapsed < (heavyUntil[b] ?? -1) ? Self.dashMass : 1
                collide(&ma, &mb, radius: Self.bodyRadius, massA: massA, massB: massB, restitution: Self.restitution)
                bodies[a] = ma
                bodies[b] = mb
            }
        }
        let r = Self.radius(at: elapsed)
        for id in alive where (bodies[id]?.p.length ?? 0) > r {
            let left = (lives[id] ?? 1) - 1
            lives[id] = left
            if left <= 0 { fellAt[id] = elapsed } else { backAt[id] = elapsed + Self.awaySeconds }
        }
    }

    mutating func remove(_ player: PlayerID) {
        order.removeAll { $0 == player }
        bodies[player] = nil
        fellAt[player] = nil
        backAt[player] = nil
        lives[player] = nil
        starters = max(0, starters - 1)
    }

    func isFinished(elapsed: TimeInterval) -> Bool {
        let left = standing.count
        return left == 0 || (starters >= 2 && left <= 1)
    }

    func outcomes() -> [PlayerID: MiniOutcome] {
        var out: [PlayerID: MiniOutcome] = [:]
        for id in order {
            if let t = fellAt[id] {
                out[id] = MiniOutcome(score: MiniMath.hundredths(t), detail: "Out at \(String(format: "%.1f", t)) s")
            } else {
                let l = lives[id] ?? 0
                out[id] = MiniOutcome(score: 1000 + Double(l), detail: l == 1 ? "Survived, 1 heart left" : "Survived, \(l) hearts left")
            }
        }
        return out
    }

    // MARK: View

    public struct Body: Codable, Sendable, Equatable {
        public var id: PlayerID
        public var x: Int
        public var y: Int
        /// Out of the pan, for a moment or for good.
        public var out: Bool
        public var dashing: Bool
        public var lives: Int
        /// Nobody can shove them yet (they blink).
        public var safe: Bool
        enum CodingKeys: String, CodingKey { case id = "i", x, y, out = "o", dashing = "d", lives = "l", safe = "s" }
    }

    public struct View: Codable, Sendable, Equatable {
        /// The radius left ×10.
        public var radius: Int
        public var bodies: [Body]
        enum CodingKeys: String, CodingKey { case radius = "r", bodies = "b" }
    }

    func view(elapsed: TimeInterval, final: Bool) -> MiniView {
        .plateShove(View(radius: MiniMath.q(Self.radius(at: elapsed)), bodies: order.compactMap { id in
            bodies[id].map {
                // Time ran out with someone on their way back: they are in.
                let isBack = final && backAt[id] != nil, p = isBack ? landing(id) : $0.p
                return Body(id: id, x: MiniMath.q(p.x), y: MiniMath.q(p.y), out: fellAt[id] != nil || backAt[id] != nil && !final,
                     dashing: elapsed < (heavyUntil[id] ?? -1), lives: lives[id] ?? 0, safe: elapsed < (safeUntil[id] ?? -1))
            }
        }))
    }

    func privateView(for player: PlayerID) -> MiniPrivate? {
        MiniPrivate(value: nil, done: fellAt[player] != nil)
    }
}
