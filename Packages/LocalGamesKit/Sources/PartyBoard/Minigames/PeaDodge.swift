import Foundation
import GameCore
import RealtimeKit

/// Pea Roll: peas roll across a square tablecloth from every edge, faster and more often as time goes on. A pea
/// that touches you costs a life (then you blink, safe, for a moment); lose all three and you're out. Survivors
/// rank by lives left, the fallen by how long they lasted.
public struct PeaDodge: Minigame {
    static let kind = MinigameKind.peaDodge
    /// The cloth spans −half…half on both axes.
    public static let half = 100.0
    /// Hit radius of a character: a little under its drawn size (`drawnRadius`), so a pea that only grazes the
    /// edge of the picture doesn't cost a life (forgiving when threading between peas).
    public static let bodyRadius = 6.0
    /// Radius the character is drawn at.
    public static let drawnRadius = 7.0
    public static let peaRadius = 5.0
    public static let maxSpeed = 72.0
    /// High enough that a character stops and turns almost at once, so small corrections land where meant.
    public static let accel = 520.0
    public static let lives = 3
    public static let safeSeconds = 1.2
    public static let maxPeas = 26

    public struct Pea: Codable, Sendable, Hashable {
        public var id: Int
        public var p: Vec2
        public var v: Vec2
    }

    public var order: [PlayerID]
    public var bodies: [PlayerID: Mover]
    public var lives: [PlayerID: Int]
    public var safeUntil: [PlayerID: Double] = [:]
    public var outAt: [PlayerID: Double] = [:]
    public var peas: [Pea] = []
    public var nextID = 1
    public var spawnClock = 0.0
    var duration: TimeInterval { 20 }

    init(players: [PlayerID], rng: inout GameRNG) {
        order = players
        bodies = Dictionary(uniqueKeysWithValues: zip(players, ring(players.count, radius: 30).map { Mover(p: $0) }))
        lives = Dictionary(uniqueKeysWithValues: players.map { ($0, Self.lives) })
        // A quiet second before the first peas arrive.
        spawnClock = -0.6
    }

    /// Seconds between peas at `elapsed`.
    public static func spawnInterval(at elapsed: Double) -> Double { max(0.32, 0.85 - elapsed * 0.028) }
    /// Pea speed at `elapsed` (about 50 at the start, 106 by the 20-second mark).
    public static func peaSpeed(at elapsed: Double) -> Double { 50 + elapsed * 2.8 }

    var alive: [PlayerID] { order.filter { outAt[$0] == nil && bodies[$0] != nil } }

    mutating func apply(_ input: MiniInput, from player: PlayerID, elapsed: TimeInterval) throws {
        guard bodies[player] != nil else { throw GameError("You're not in this minigame") }
        switch input {
        case let .stick(s, seq): bodies[player]?.setStick(s, seq: seq)
        case .dash: return
        default: throw GameError("Use the stick to dodge")
        }
    }

    mutating func spawn(elapsed: Double, rng: inout GameRNG) {
        guard peas.count < Self.maxPeas else { return }
        let edge = rng.int(in: 0...3)
        let along = Double.random(in: -Self.half...Self.half, using: &rng)
        let start: Vec2
        switch edge {
        case 0: start = Vec2(along, -Self.half - 6)
        case 1: start = Vec2(Self.half + 6, along)
        case 2: start = Vec2(along, Self.half + 6)
        default: start = Vec2(-Self.half - 6, along)
        }
        // Aim at a random spot in the middle — or, sometimes, straight at someone.
        var aim = Vec2(Double.random(in: -60...60, using: &rng), Double.random(in: -60...60, using: &rng))
        let targets = alive
        if !targets.isEmpty, Double.random(in: 0..<1, using: &rng) < 0.3, let t = rng.element(of: targets),
           let m = bodies[t] {
            aim = m.p
        }
        let v = (aim - start).normalized * Self.peaSpeed(at: elapsed)
        peas.append(Pea(id: nextID, p: start, v: v))
        nextID += 1
    }

    mutating func tick(dt: TimeInterval, elapsed: TimeInterval, rng: inout GameRNG) {
        let limit = Self.half - Self.bodyRadius
        for id in alive {
            guard var m = bodies[id] else { continue }
            m.steer(dt: dt, maxSpeed: Self.maxSpeed, accel: Self.accel)
            m.p = Vec2(min(max(m.p.x, -limit), limit), min(max(m.p.y, -limit), limit))
            bodies[id] = m
        }
        for i in peas.indices { peas[i].p += peas[i].v * dt }
        let bound = Self.half + 12
        peas.removeAll { abs($0.p.x) > bound || abs($0.p.y) > bound }
        let reach = Self.bodyRadius + Self.peaRadius
        for id in alive {
            guard let m = bodies[id], elapsed >= (safeUntil[id] ?? 0) else { continue }
            if let hit = peas.firstIndex(where: { $0.p.distanceSquared(to: m.p) <= reach * reach }) {
                peas.remove(at: hit)
                let left = (lives[id] ?? 1) - 1
                lives[id] = left
                if left <= 0 { outAt[id] = elapsed } else { safeUntil[id] = elapsed + Self.safeSeconds }
            }
        }
        spawnClock += dt
        let interval = Self.spawnInterval(at: elapsed)
        while spawnClock >= interval {
            spawnClock -= interval
            spawn(elapsed: elapsed, rng: &rng)
        }
    }

    mutating func remove(_ player: PlayerID) {
        order.removeAll { $0 == player }
        bodies[player] = nil
        lives[player] = nil
        outAt[player] = nil
    }

    func isFinished(elapsed: TimeInterval) -> Bool { alive.isEmpty }

    func outcomes() -> [PlayerID: MiniOutcome] {
        var out: [PlayerID: MiniOutcome] = [:]
        for id in order {
            if let t = outAt[id] {
                out[id] = MiniOutcome(score: MiniMath.hundredths(t), detail: "Out at \(String(format: "%.1f", t)) s")
            } else {
                let l = lives[id] ?? 0
                out[id] = MiniOutcome(score: 1000 + Double(l), detail: l == 1 ? "Survived, 1 life left" : "Survived, \(l) lives left")
            }
        }
        return out
    }

    // MARK: View

    public struct Body: Codable, Sendable, Equatable {
        public var id: PlayerID
        public var x: Int
        public var y: Int
        public var lives: Int
        public var safe: Bool
        enum CodingKeys: String, CodingKey { case id = "i", x, y, lives = "l", safe = "s" }
    }

    public struct Ball: Codable, Sendable, Equatable {
        public var id: Int
        public var x: Int
        public var y: Int
        enum CodingKeys: String, CodingKey { case id = "i", x, y }
    }

    public struct View: Codable, Sendable, Equatable {
        public var bodies: [Body]
        public var peas: [Ball]
        enum CodingKeys: String, CodingKey { case bodies = "b", peas = "p" }
    }

    func view(elapsed: TimeInterval, final: Bool) -> MiniView {
        .peaDodge(View(
            bodies: order.compactMap { id in
                bodies[id].map {
                    Body(id: id, x: MiniMath.q($0.p.x), y: MiniMath.q($0.p.y), lives: lives[id] ?? 0,
                         safe: elapsed < (safeUntil[id] ?? -1))
                }
            },
            peas: peas.map { Ball(id: $0.id, x: MiniMath.q($0.p.x), y: MiniMath.q($0.p.y)) }))
    }

    func privateView(for player: PlayerID) -> MiniPrivate? {
        MiniPrivate(picks: [], value: Double(lives[player] ?? 0), done: outAt[player] != nil)
    }
}
