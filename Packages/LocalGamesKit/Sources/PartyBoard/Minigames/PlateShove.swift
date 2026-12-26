import Foundation
import GameCore
import RealtimeKit

/// Bumper Pan: everyone stands on the cool middle of a hot pan, and the middle shrinks. Bodies slide (low friction) and
/// bounce off each other; Dash gives a short heavy burst for ramming. Slide past the edge and you're out. Last one
/// standing wins; when time runs out every survivor shares first place. Players who fell are ranked by how long they
/// lasted.
public struct PlateShove: Minigame {
    static let kind = MinigameKind.plateShove
    public static let startRadius = 100.0
    public static let endRadius = 44.0
    /// The middle shrinks from `startRadius` to `endRadius` over this many seconds.
    public static let shrinkSeconds = 18.0
    public static let bodyRadius = 10.0
    public static let maxSpeed = 58.0
    public static let accel = 120.0
    public static let dashSpeed = 120.0
    public static let dashCooldown = 1.6
    /// A dashing body is this much heavier for `dashHeavy` seconds.
    public static let dashMass = 2.5
    public static let dashHeavy = 0.35
    public static let restitution = 1.05
    /// A stick at least this long aims Dash. Low on purpose: the phone's stick already has a dead zone and a
    /// gentle curve (`PartyStick`), so even a deliberate small push arrives short (about 0.04 at 20% of the
    /// stick's travel), and any push that reaches the host was meant.
    public static let dashAimThreshold = 0.01

    public var order: [PlayerID]
    public var bodies: [PlayerID: Mover]
    /// When each player fell (seconds into play).
    public var fellAt: [PlayerID: Double] = [:]
    public var dashReadyAt: [PlayerID: Double] = [:]
    public var heavyUntil: [PlayerID: Double] = [:]
    /// Players at the start (ending early needs at least two).
    public var starters: Int
    var duration: TimeInterval { 24 }

    init(players: [PlayerID], rng: inout GameRNG) {
        order = players
        starters = players.count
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
        guard fellAt[player] == nil else { return }       // fell off: inputs are ignored, not errors
        switch input {
        case let .stick(s, seq): bodies[player]?.setStick(s, seq: seq)
        case .dash:
            guard elapsed >= (dashReadyAt[player] ?? 0), var m = bodies[player] else { return }
            m.v = Self.dashed(m.v, stick: m.stick, at: m.p)
            bodies[player] = m
            dashReadyAt[player] = elapsed + Self.dashCooldown
            heavyUntil[player] = elapsed + Self.dashHeavy
        default: throw GameError("Use the stick and Dash")
        }
    }

    mutating func tick(dt: TimeInterval, elapsed: TimeInterval, rng: inout GameRNG) {
        let alive = standing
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
            fellAt[id] = elapsed
        }
    }

    mutating func remove(_ player: PlayerID) {
        order.removeAll { $0 == player }
        bodies[player] = nil
        fellAt[player] = nil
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
                out[id] = MiniOutcome(score: MiniMath.hundredths(t), detail: "Fell off at \(String(format: "%.1f", t)) s")
            } else {
                out[id] = MiniOutcome(score: 1000, detail: "Still in the pan")
            }
        }
        return out
    }

    // MARK: View

    public struct Body: Codable, Sendable, Equatable {
        public var id: PlayerID
        public var x: Int
        public var y: Int
        public var out: Bool
        public var dashing: Bool
        enum CodingKeys: String, CodingKey { case id = "i", x, y, out = "o", dashing = "d" }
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
                Body(id: id, x: MiniMath.q($0.p.x), y: MiniMath.q($0.p.y), out: fellAt[id] != nil,
                     dashing: elapsed < (heavyUntil[id] ?? -1))
            }
        }))
    }

    func privateView(for player: PlayerID) -> MiniPrivate? {
        MiniPrivate(value: nil, done: fellAt[player] != nil)
    }
}
