import Foundation
import GameCore
import RealtimeKit

/// Icing Splat: a big biscuit to ice. You leave your colour wherever you run, over anyone else's, and Splat throws a dollop a
/// little way ahead that covers more and trips up any rival it lands on. When time is up, whoever's colour covers the most
/// wins; in teams the two of you share a colour.
public struct IcingSplat: Minigame {
    static let kind = MinigameKind.icingSplat
    /// The biscuit spans −half…half both ways, in `side` by `side` patches.
    public static let half = 100.0
    public static let side = 16
    public static let patch = half * 2 / Double(side)
    public static let bodyRadius = 9.0
    public static let maxSpeed = 66.0, accel = 420.0
    /// How far from someone's middle their icing goes on, and how far from a dollop's.
    public static let trail = 10.0, dollop = 27.0
    /// A dollop lands this far ahead, after this long in the air.
    public static let throwLength = 46.0, throwSeconds = 0.42, throwCooldown = 1.9
    public static let slipSeconds = 0.75, safeSeconds = 1.8

    public struct Dollop: Codable, Sendable, Hashable {
        public var id: Int
        public var from: Vec2
        public var to: Vec2
        public var by: PlayerID
        public var landsAt: Double
    }

    public var order: [PlayerID]
    /// Who shares a colour, by its number.
    public var sides: [[PlayerID]]
    public var bodies: [PlayerID: Mover]
    /// Each patch's colour, 0 for bare biscuit, else the side's number + 1. Row by row from the back.
    public var patches = [Int](repeating: 0, count: side * side)
    public var facing: [PlayerID: Vec2] = [:]
    public var dollops: [Dollop] = []
    public var nextID = 1
    public var throwReadyAt: [PlayerID: Double] = [:]
    public var slipUntil: [PlayerID: Double] = [:]
    public var safeUntil: [PlayerID: Double] = [:]
    var duration: TimeInterval { 25 }

    init(players: [PlayerID], rng: inout GameRNG) { self.init(sides: players.map { [$0] }) }

    /// The teams the board set.
    init(sides: [[PlayerID]]) {
        self.sides = sides
        // Partners start across from each other.
        let players = (0..<(sides.map(\.count).max() ?? 0)).flatMap { k in sides.compactMap { $0.indices.contains(k) ? $0[k] : nil } }
        order = players
        bodies = Dictionary(uniqueKeysWithValues: zip(players, ring(players.count, radius: 62).map { Mover(p: $0) }))
        for id in players { facing[id] = -(bodies[id]?.p.normalized ?? Vec2(0, 1)) }
    }

    func side(of player: PlayerID) -> Int? { sides.firstIndex { $0.contains(player) } }

    /// The middle of patch `k`.
    public static func middle(_ k: Int) -> Vec2 {
        Vec2((Double(k % side) + 0.5) * patch - half, (Double(k / side) + 0.5) * patch - half)
    }

    /// Puts `team`'s colour on every patch whose middle is within `reach` of `p`.
    mutating func ice(_ p: Vec2, reach: Double, for team: Int) {
        let least = { (x: Double) in max(Int(((x - reach + Self.half) / Self.patch).rounded(.down)), 0) }
        let most = { (x: Double) in min(Int(((x + reach + Self.half) / Self.patch).rounded(.down)), Self.side - 1) }
        guard least(p.x) <= most(p.x), least(p.y) <= most(p.y) else { return }
        for row in least(p.y)...most(p.y) {
            for column in least(p.x)...most(p.x) where Self.middle(row * Self.side + column).distanceSquared(to: p) <= reach * reach {
                patches[row * Self.side + column] = team + 1
            }
        }
    }

    mutating func apply(_ input: MiniInput, from player: PlayerID, elapsed: TimeInterval) throws {
        guard let m = bodies[player] else { throw GameError("You're not in this minigame") }
        switch input {
        case let .stick(s, seq):
            bodies[player]?.setStick(s, seq: seq)
            if let way = bodies[player]?.stick, way.length > 0.05 { facing[player] = way.normalized }
        case .dash:
            guard elapsed >= (throwReadyAt[player] ?? 0), elapsed >= (slipUntil[player] ?? 0) else { return }
            throwReadyAt[player] = elapsed + Self.throwCooldown
            var to = m.p + (facing[player] ?? Vec2(0, -1)) * Self.throwLength
            to = Vec2(min(max(to.x, -Self.half + 8), Self.half - 8), min(max(to.y, -Self.half + 8), Self.half - 8))
            dollops.append(Dollop(id: nextID, from: m.p, to: to, by: player, landsAt: elapsed + Self.throwSeconds))
            nextID += 1
        default: throw GameError("Use the stick and Splat")
        }
    }

    mutating func tick(dt: TimeInterval, elapsed: TimeInterval, rng: inout GameRNG) {
        let edge = Self.half - Self.bodyRadius
        for id in order {
            guard var m = bodies[id] else { continue }
            if elapsed < (slipUntil[id] ?? 0) {
                m.v *= max(0, 1 - 3 * dt)
                m.p += m.v * dt
            } else {
                m.steer(dt: dt, maxSpeed: Self.maxSpeed, accel: Self.accel)
            }
            m.p = Vec2(min(max(m.p.x, -edge), edge), min(max(m.p.y, -edge), edge))
            bodies[id] = m
        }
        for i in order.indices {
            for j in order.indices.dropFirst(i + 1) {
                guard var a = bodies[order[i]], var b = bodies[order[j]] else { continue }
                collide(&a, &b, radius: Self.bodyRadius, restitution: 0.6)
                bodies[order[i]] = a
                bodies[order[j]] = b
            }
        }
        for id in order where elapsed >= (slipUntil[id] ?? 0) {
            if let team = side(of: id), let p = bodies[id]?.p { ice(p, reach: Self.trail, for: team) }
        }
        for d in dollops where elapsed >= d.landsAt {
            guard let team = side(of: d.by) else { continue }
            ice(d.to, reach: Self.dollop, for: team)
            for id in order where side(of: id) != team && elapsed >= (safeUntil[id] ?? 0) {
                guard let p = bodies[id]?.p, p.distance(to: d.to) < Self.dollop else { continue }
                slipUntil[id] = elapsed + Self.slipSeconds
                safeUntil[id] = elapsed + Self.safeSeconds
                bodies[id]?.v = (p - d.to).normalized * 60
            }
        }
        dollops.removeAll { elapsed >= $0.landsAt }
    }

    mutating func remove(_ player: PlayerID) {
        order.removeAll { $0 == player }
        for k in sides.indices { sides[k].removeAll { $0 == player } }
        bodies[player] = nil
        dollops.removeAll { $0.by == player }
    }

    func isFinished(elapsed: TimeInterval) -> Bool { sides.filter { !$0.isEmpty }.count < 2 && elapsed > 1 }

    /// How much of the biscuit each side has, in patches.
    func covered(_ team: Int) -> Int { patches.reduce(0) { $0 + ($1 == team + 1 ? 1 : 0) } }

    func outcomes() -> [PlayerID: MiniOutcome] {
        var out: [PlayerID: MiniOutcome] = [:]
        for (k, members) in sides.enumerated() {
            let n = covered(k)
            for id in members { out[id] = MiniOutcome(score: Double(n), detail: "\(Self.percent(n))% of the biscuit", failed: n == 0) }
        }
        return out
    }

    public static func percent(_ patches: Int) -> Int { Int((Double(patches) / Double(side * side) * 100).rounded()) }

    // MARK: View

    public struct Body: Codable, Sendable, Equatable {
        public var id: PlayerID
        public var x: Int
        public var y: Int
        /// Which colour is theirs, 1 and up as in `View.patches`.
        public var side: Int
        /// Off their feet.
        public var slip: Bool
        enum CodingKeys: String, CodingKey { case id = "i", x, y, side = "c", slip = "s" }
    }

    public struct Flight: Codable, Sendable, Equatable {
        public var id: Int
        public var x: Int
        public var y: Int
        /// How much of the way it has come, 0 to 100.
        public var part: Int
        /// Where it comes down, and whose colour.
        public var toX: Int
        public var toY: Int
        public var side: Int
        enum CodingKeys: String, CodingKey { case id = "i", x, y, part = "t", toX = "u", toY = "v", side = "c" }
    }

    public struct View: Codable, Sendable, Equatable {
        public var bodies: [Body]
        public var dollops: [Flight]
        /// A digit for each patch, row by row from the back.
        public var patches: String
        enum CodingKeys: String, CodingKey { case bodies = "b", dollops = "d", patches = "p" }

        /// The percentage of the biscuit in someone's colour.
        public func share(of side: Int) -> Int {
            let mark = UInt8(48 + side)
            return IcingSplat.percent(patches.utf8.reduce(0) { $0 + ($1 == mark ? 1 : 0) })
        }
    }

    func view(elapsed: TimeInterval, final: Bool) -> MiniView {
        .icingSplat(View(
            bodies: order.compactMap { id in
                bodies[id].map { Body(id: id, x: MiniMath.q($0.p.x), y: MiniMath.q($0.p.y), side: (side(of: id) ?? -1) + 1, slip: elapsed < (slipUntil[id] ?? -1)) }
            },
            dollops: dollops.map { d in
                let t = min(max(1 - (d.landsAt - elapsed) / Self.throwSeconds, 0), 1), p = d.from.lerp(to: d.to, t)
                return Flight(id: d.id, x: MiniMath.q(p.x), y: MiniMath.q(p.y), part: Int(t * 100), toX: MiniMath.q(d.to.x), toY: MiniMath.q(d.to.y), side: (side(of: d.by) ?? -1) + 1)
            },
            patches: patches.map(String.init).joined()))
    }

    func privateView(for player: PlayerID) -> MiniPrivate? { nil }
}
