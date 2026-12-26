import Foundation
import GameCore
import RealtimeKit

/// The Cake Climb: the match's last minigame, played once and by everyone. A race up the steps of a giant cake while
/// cherries roll down it. Hop over a cherry or run round it; one that hits you knocks you back a step or so, never out.
/// First to the top wins; a few seconds later it is over, and everyone still climbing ranks by how far they got.
///
/// Up the cake is −y: the climb runs from y = `length` / 2 to −`length` / 2, and x is across.
public struct CakeClimb: Minigame {
    static let kind = MinigameKind.cakeClimb
    public static let length = 640.0
    /// Each step of the cake is this deep.
    public static let step = 64.0
    public static let halfWidth = 50.0
    public static let bodyRadius = 9.5
    public static let cherryRadius = 8.5
    public static let maxSpeed = 54.0
    public static let accel = 230.0
    /// A hop: this long in the air, where cherries pass underneath, then a breath before the next.
    public static let hopSeconds = 0.6, hopCooldown = 1.15
    public static let cherrySpeed = 58.0
    public static let maxCherries = 11
    /// Knocked back at this speed for this long, then safe for a moment.
    public static let knockSpeed = 105.0, downSeconds = 0.6, safeSeconds = 1.5
    /// Play goes on this long after the first one is up.
    public static let lastCall = 5.0
    /// Candles to run round, by step and how far across.
    public static let candles: [Vec2] = [(2, -22.0), (3, 24), (4, -4), (5, -30), (5, 26), (6, 6), (7, -24), (8, 22), (8, -12)]
        .map { Vec2($0.1, length / 2 - step * (Double($0.0) + 0.55)) }
    public static let candleRadius = 5.0

    static var bottom: Double { length / 2 }
    static var top: Double { -length / 2 }

    public struct Cherry: Codable, Sendable, Hashable {
        public var id: Int
        public var p: Vec2
        public var v: Vec2
    }

    public var order: [PlayerID]
    public var bodies: [PlayerID: Mover]
    public var cherries: [Cherry] = []
    public var nextID = 1
    public var spawnClock = 0.0
    public var airUntil: [PlayerID: Double] = [:]
    public var hopReadyAt: [PlayerID: Double] = [:]
    public var downUntil: [PlayerID: Double] = [:]
    public var safeUntil: [PlayerID: Double] = [:]
    /// When each player got to the top.
    public var upAt: [PlayerID: Double] = [:]
    var duration: TimeInterval { 40 }

    init(players: [PlayerID], rng: inout GameRNG) {
        order = players
        let gap = min(18.0, 78 / Double(max(players.count - 1, 1)))
        bodies = Dictionary(uniqueKeysWithValues: players.enumerated().map { k, id in
            (id, Mover(p: Vec2((Double(k) - Double(players.count - 1) / 2) * gap, Self.bottom - 14)))
        })
        // Some are on their way when it starts, none of them close.
        for k in 0..<5 { roll(from: Self.top + 40 + Double(k) * 78, rng: &rng) }
    }

    /// Whoever is last sets off this far up, and the rest in between by how they stand (`order` is first to last).
    public static let headStart = step * 1.6

    mutating func giveHeadStarts(_ order: [PlayerID]) {
        for (place, id) in order.enumerated() where order.count > 1 {
            bodies[id]?.p.y -= Self.headStart * Double(place) / Double(order.count - 1)
        }
    }

    /// The cherries come every so often, quicker once people are well up.
    static func spawnInterval(at elapsed: Double) -> Double { max(0.75, 1.15 - elapsed * 0.02) }

    mutating func roll(from y: Double = Self.top - 6, rng: inout GameRNG) {
        guard cherries.count < Self.maxCherries else { return }
        let reach = Self.halfWidth - Self.cherryRadius
        cherries.append(Cherry(id: nextID, p: Vec2(Double.random(in: -reach...reach, using: &rng), y),
                               v: Vec2(Double.random(in: -20...20, using: &rng), Self.cherrySpeed * Double.random(in: 0.88...1.12, using: &rng))))
        nextID += 1
    }

    /// Where someone who is up stands: beside the golden spoon, in the order they came.
    static func podium(_ place: Int) -> Vec2 { Vec2([-16.0, 16, -32, 32, -44, 44][min(place, 5)], top - 26) }

    /// Nobody runs through a candle. My own phone goes by this too (`MiniMotion`).
    static func roundCandles(_ m: inout Mover) {
        for candle in candles where m.p.distance(to: candle) < bodyRadius + candleRadius {
            let away = m.p - candle, n = away.length > 0.01 ? away.normalized : Vec2(1, 0)
            m.p = candle + n * (bodyRadius + candleRadius)
            m.v -= n * min(0, m.v.dot(n))
        }
    }

    /// Between the cake's sides, off its candles, and no further than the top.
    static func hold(_ m: inout Mover) {
        roundCandles(&m)
        let side = halfWidth - bodyRadius
        m.p = Vec2(min(max(m.p.x, -side), side), min(max(m.p.y, top), bottom - bodyRadius))
    }

    private var climbing: [PlayerID] { order.filter { upAt[$0] == nil && bodies[$0] != nil } }

    mutating func apply(_ input: MiniInput, from player: PlayerID, elapsed: TimeInterval) throws {
        guard bodies[player] != nil else { throw GameError("You're not in this minigame") }
        switch input {
        case let .stick(s, seq): bodies[player]?.setStick(s, seq: seq)
        case .dash:
            guard upAt[player] == nil, elapsed >= (hopReadyAt[player] ?? 0), elapsed >= (downUntil[player] ?? 0) else { return }
            airUntil[player] = elapsed + Self.hopSeconds
            hopReadyAt[player] = elapsed + Self.hopCooldown
        default: throw GameError("Use the stick and Hop")
        }
    }

    mutating func tick(dt: TimeInterval, elapsed: TimeInterval, rng: inout GameRNG) {
        let side = Self.halfWidth - Self.bodyRadius
        for id in climbing {
            guard var m = bodies[id] else { continue }
            if elapsed < (downUntil[id] ?? 0) {
                m.p += m.v * dt
                m.v *= max(0, 1 - 1.6 * dt)
            } else {
                m.steer(dt: dt, maxSpeed: Self.maxSpeed, accel: Self.accel)
            }
            Self.roundCandles(&m)
            m.p = Vec2(min(max(m.p.x, -side), side), min(m.p.y, Self.bottom - Self.bodyRadius))
            if m.p.y <= Self.top {
                // By when they crossed the line, not by tick, and never two at once: only one can win.
                var when = elapsed - min(dt, (Self.top - m.p.y) / max(1, -m.v.y))
                while upAt.values.contains(when) { when += 1e-6 }
                m.p = Self.podium((0..<6).first { k in !upAt.keys.contains { bodies[$0]?.p == Self.podium(k) } } ?? 5)
                upAt[id] = when
                m.v = .zero
            }
            bodies[id] = m
        }
        let racing = climbing
        for i in racing.indices {
            for j in racing.indices.dropFirst(i + 1) {
                let a = racing[i], b = racing[j]
                guard elapsed >= (airUntil[a] ?? 0), elapsed >= (airUntil[b] ?? 0), var ma = bodies[a], var mb = bodies[b] else { continue }
                collide(&ma, &mb, radius: Self.bodyRadius, restitution: 0.5)
                bodies[a] = ma
                bodies[b] = mb
            }
        }
        roll(dt: dt)
        for id in racing {
            guard let m = bodies[id], elapsed >= (airUntil[id] ?? 0), elapsed >= (safeUntil[id] ?? 0),
                  let hit = cherries.firstIndex(where: { $0.p.distance(to: m.p) < Self.bodyRadius + Self.cherryRadius }) else { continue }
            let across = (m.p.x - cherries[hit].p.x) * 2
            cherries.remove(at: hit)
            bodies[id]?.v = Vec2(across, Self.knockSpeed)
            downUntil[id] = elapsed + Self.downSeconds
            safeUntil[id] = elapsed + Self.safeSeconds
        }
        spawnClock += dt
        let interval = Self.spawnInterval(at: elapsed)
        while spawnClock >= interval {
            spawnClock -= interval
            roll(rng: &rng)
        }
    }

    /// The cherries go on down, off the sides and round the candles.
    private mutating func roll(dt: Double) {
        let side = Self.halfWidth - Self.cherryRadius
        for i in cherries.indices {
            cherries[i].p += cherries[i].v * dt
            if abs(cherries[i].p.x) > side {
                cherries[i].p.x = min(max(cherries[i].p.x, -side), side)
                cherries[i].v.x *= -1
            }
            for candle in Self.candles {
                let away = cherries[i].p - candle
                guard away.length < Self.cherryRadius + Self.candleRadius else { continue }
                cherries[i].p.x += (away.x < 0 ? -1 : 1) * (Self.cherryRadius + Self.candleRadius - abs(away.x)) * min(1, dt * 12)
                cherries[i].v.x = abs(cherries[i].v.x) * (away.x < 0 ? -1 : 1)
            }
        }
        cherries.removeAll { $0.p.y > Self.bottom + 14 }
    }

    mutating func remove(_ player: PlayerID) {
        order.removeAll { $0 == player }
        bodies[player] = nil
        upAt[player] = nil
    }

    func isFinished(elapsed: TimeInterval) -> Bool {
        climbing.isEmpty || upAt.values.min().map { elapsed >= $0 + Self.lastCall } ?? false
    }

    /// How far up someone is, 0 to 1.
    static func height(_ y: Double) -> Double { min(max((bottom - y) / length, 0), 1) }

    func outcomes() -> [PlayerID: MiniOutcome] {
        var out: [PlayerID: MiniOutcome] = [:]
        for id in order {
            if let t = upAt[id] {
                out[id] = MiniOutcome(score: 10_000 - t, detail: "Up in \(String(format: "%.1f", t)) s")
            } else {
                let far = Self.height(bodies[id]?.p.y ?? Self.bottom)
                out[id] = MiniOutcome(score: far * 100, detail: "\(Int(far * 100))% of the way up")
            }
        }
        return out
    }

    // MARK: View

    public struct Body: Codable, Sendable, Equatable {
        public var id: PlayerID
        public var x: Int
        public var y: Int
        /// In the air.
        public var hop: Bool
        /// Tumbling back down a step.
        public var down: Bool
        /// Nothing can hit them yet.
        public var safe: Bool
        /// 1 for the first at the top, and so on; 0 while climbing.
        public var place: Int
        enum CodingKeys: String, CodingKey { case id = "i", x, y, hop = "h", down = "d", safe = "s", place = "n" }
    }

    public struct View: Codable, Sendable, Equatable {
        public var bodies: [Body]
        public var cherries: [PeaDodge.Ball]
        enum CodingKeys: String, CodingKey { case bodies = "b", cherries = "c" }
    }

    func view(elapsed: TimeInterval, final: Bool) -> MiniView {
        let ups = upAt.sorted { $0.value < $1.value }.map(\.key)
        return .cakeClimb(View(
            bodies: order.compactMap { id in
                bodies[id].map {
                    Body(id: id, x: MiniMath.q($0.p.x), y: MiniMath.q($0.p.y), hop: elapsed < (airUntil[id] ?? -1),
                         down: elapsed < (downUntil[id] ?? -1), safe: elapsed < (safeUntil[id] ?? -1), place: (ups.firstIndex(of: id) ?? -1) + 1)
                }
            },
            cherries: cherries.map { .init(id: $0.id, x: MiniMath.q($0.p.x), y: MiniMath.q($0.p.y)) }))
    }

    func privateView(for player: PlayerID) -> MiniPrivate? { MiniPrivate(value: nil, done: upAt[player] != nil) }
}
