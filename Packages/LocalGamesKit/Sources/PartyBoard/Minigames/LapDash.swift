import Foundation
import GameCore
import RealtimeKit

/// Lap Dash: three laps of a baking tray in little tins on cookie wheels, round the loaf in the middle. The stick is the way to
/// go; tins are quick and slow to turn, so they drift. A chilli pepper is a burst of speed and a pat of butter a spin. First
/// over the line wins; a few seconds later it is over, and everyone still driving ranks by how far they got.
///
/// The track is a stadium: two straights and two bends, driven up the right-hand side and back down the left.
public struct LapDash: Minigame {
    static let kind = MinigameKind.lapDash
    public static let laps = 3
    /// The middle of the track: half a straight's length, and the bends' radius.
    public static let straight = 46.0, bend = 54.0
    public static let width = 42.0
    public static let bodyRadius = 8.5
    public static let maxSpeed = 98.0, boostSpeed = 150.0, accel = 215.0
    public static let boostSeconds = 0.9, spinSeconds = 0.8, safeSeconds = 2.0
    public static let butterRadius = 5.0, pepperRadius = 6.5
    /// Play goes on this long after the first one is home.
    public static let lastCall = 6.0

    public static var length: Double { 4 * straight + 2 * .pi * bend }

    public var order: [PlayerID]
    public var bodies: [PlayerID: Mover]
    /// How far each has driven from the line, in track lengths' units; behind the line is negative.
    public var driven: [PlayerID: Double] = [:]
    public var boostUntil: [PlayerID: Double] = [:]
    public var spinUntil: [PlayerID: Double] = [:]
    public var safeUntil: [PlayerID: Double] = [:]
    /// When each player got home.
    public var homeAt: [PlayerID: Double] = [:]
    public var butter: [Vec2] = []
    public var peppers: [Vec2] = []
    var duration: TimeInterval { 38 }

    /// `players` from the front of the grid to the back.
    init(players: [PlayerID], rng: inout GameRNG) {
        order = players
        bodies = [:]
        for (k, id) in players.enumerated() {
            let back = -14 - Double(k / 2) * 20 - Double(k % 2) * 8
            bodies[id] = Mover(p: Self.spot(at: back, off: k % 2 == 0 ? -9 : 9))
            driven[id] = back
        }
        // One thing every so often round the track, never just past the line: something good, then something slippery.
        let gap = (Self.length - 70) / 7
        for k in 0..<7 {
            let at = 60 + gap * (Double(k) + Double.random(in: -0.18...0.18, using: &rng)), side = Double.random(in: 5...13, using: &rng) * (rng.int(in: 0...1) == 0 ? 1 : -1)
            if k % 2 == 0 { butter.append(Self.spot(at: at, off: side)) } else { peppers.append(Self.spot(at: at, off: side)) }
        }
    }

    // MARK: The track

    /// The middle of the track `s` past the line, and which way it goes there.
    public static func line(at s: Double) -> (p: Vec2, way: Vec2) {
        // From the bottom of the right-hand straight.
        var d = (s + straight).truncatingRemainder(dividingBy: length)
        if d < 0 { d += length }
        if d < 2 * straight { return (Vec2(bend, straight - d), Vec2(0, -1)) }
        d -= 2 * straight
        if d < .pi * bend {
            let a = d / bend
            return (Vec2(cos(a) * bend, -straight - sin(a) * bend), Vec2(-sin(a), -cos(a)))
        }
        d -= .pi * bend
        if d < 2 * straight { return (Vec2(-bend, -straight + d), Vec2(0, 1)) }
        let a = (d - 2 * straight) / bend
        return (Vec2(-cos(a) * bend, straight + sin(a) * bend), Vec2(sin(a), cos(a)))
    }

    /// A spot `off` to the outside of the line's middle.
    static func spot(at s: Double, off: Double) -> Vec2 {
        let l = line(at: s)
        return l.p + l.way.perpendicular * off
    }

    /// How far round from the line `p` is (0 to `length`), and how far to the outside of the middle.
    public static func place(of p: Vec2) -> (s: Double, off: Double) {
        var s: Double, off: Double
        if abs(p.y) <= straight {
            s = p.x >= 0 ? straight - p.y : 3 * straight + .pi * bend + p.y
            off = abs(p.x) - bend
        } else if p.y < 0 {
            s = 2 * straight + atan2(-straight - p.y, p.x) * bend
            off = Vec2(p.x, p.y + straight).length - bend
        } else {
            s = 4 * straight + .pi * bend + atan2(p.y - straight, -p.x) * bend
            off = Vec2(p.x, p.y - straight).length - bend
        }
        s -= straight
        return (s < 0 ? s + length : s, off)
    }

    /// Keeps a tin on the tray and off the loaf, by the host and by my own phone (`MiniMotion`).
    static func hold(_ m: inout Mover) {
        let at = place(of: m.p), room = width / 2 - bodyRadius
        guard abs(at.off) > room else { return }
        let out = line(at: at.s).way.perpendicular, side = at.off > 0 ? 1.0 : -1
        m.p = spot(at: at.s, off: room * side)
        let into = m.v.dot(out) * side
        if into > 0 { m.v -= out * (into * side * 1.25) }
    }

    /// The way from one place on the track to another, the short way round.
    static func along(from a: Double, to b: Double) -> Double {
        var d = (b - a).truncatingRemainder(dividingBy: length)
        if d > length / 2 { d -= length }
        if d < -length / 2 { d += length }
        return d
    }

    // MARK: Playing

    private var racing: [PlayerID] { order.filter { homeAt[$0] == nil && bodies[$0] != nil } }

    mutating func apply(_ input: MiniInput, from player: PlayerID, elapsed: TimeInterval) throws {
        guard bodies[player] != nil else { throw GameError("You're not in this minigame") }
        switch input {
        case let .stick(s, seq): bodies[player]?.setStick(s, seq: seq)
        case .dash: return
        default: throw GameError("Use the stick to drive")
        }
    }

    mutating func tick(dt: TimeInterval, elapsed: TimeInterval, rng: inout GameRNG) {
        let live = racing, before = bodies.mapValues { Self.place(of: $0.p).s }
        for id in order {
            guard var m = bodies[id] else { continue }
            if homeAt[id] != nil {
                // Rolls on round by itself, out of everyone's way.
                let ahead = Self.spot(at: (before[id] ?? 0) + 26, off: -Self.width / 2 + Self.bodyRadius) - m.p
                m.v += (ahead.normalized * 52 - m.v) * min(1, 4 * dt)
                m.p += m.v * dt
                Self.hold(&m)
                bodies[id] = m
                continue
            }
            if elapsed < (spinUntil[id] ?? 0) {
                m.v *= max(0, 1 - 1.9 * dt)
                m.p += m.v * dt
            } else {
                let isBoosted = elapsed < (boostUntil[id] ?? 0)
                m.steer(dt: dt, maxSpeed: isBoosted ? Self.boostSpeed : Self.maxSpeed, accel: isBoosted ? Self.accel * 1.8 : Self.accel)
            }
            Self.hold(&m)
            bodies[id] = m
        }
        for i in live.indices {
            for j in live.indices.dropFirst(i + 1) {
                guard var a = bodies[live[i]], var b = bodies[live[j]] else { continue }
                collide(&a, &b, radius: Self.bodyRadius, restitution: 0.7)
                bodies[live[i]] = a
                bodies[live[j]] = b
            }
        }
        for id in live {
            // A bump can push someone at the edge.
            guard var m = bodies[id] else { continue }
            Self.hold(&m)
            bodies[id] = m
            // How far it has come this tick, shoves and all: whoever is ahead on the tray is ahead in the race.
            let p = m.p, step = Self.along(from: before[id] ?? 0, to: Self.place(of: p).s), was = driven[id] ?? 0, finish = Self.length * Double(Self.laps)
            driven[id] = was + step
            if was + step >= finish {
                // By when they crossed the line, never two at once: only one can win.
                var when = elapsed - (step > 0 ? dt * (was + step - finish) / step : 0)
                while homeAt.values.contains(when) { when += 1e-6 }
                homeAt[id] = when
                continue
            }
            if elapsed >= (safeUntil[id] ?? 0), butter.contains(where: { $0.distance(to: p) < Self.bodyRadius + Self.butterRadius }) {
                spinUntil[id] = elapsed + Self.spinSeconds
                safeUntil[id] = elapsed + Self.safeSeconds
                boostUntil[id] = nil
            } else if elapsed >= (spinUntil[id] ?? 0), peppers.contains(where: { $0.distance(to: p) < Self.bodyRadius + Self.pepperRadius }) {
                boostUntil[id] = elapsed + Self.boostSeconds
            }
        }
    }

    mutating func remove(_ player: PlayerID) {
        order.removeAll { $0 == player }
        bodies[player] = nil
        homeAt[player] = nil
    }

    func isFinished(elapsed: TimeInterval) -> Bool {
        racing.isEmpty || homeAt.values.min().map { elapsed >= $0 + Self.lastCall } ?? false
    }

    /// 1 for the first lap.
    static func lap(_ driven: Double) -> Int { min(max(Int((driven / length).rounded(.down)) + 1, 1), laps) }

    func outcomes() -> [PlayerID: MiniOutcome] {
        var out: [PlayerID: MiniOutcome] = [:]
        for id in order {
            let far = driven[id] ?? 0
            if let t = homeAt[id] {
                out[id] = MiniOutcome(score: 10_000 - t, detail: "Home in \(String(format: "%.1f", t)) s")
            } else {
                out[id] = MiniOutcome(score: far / Self.length, detail: "On lap \(Self.lap(far))", failed: far < Self.length * 0.1)
            }
        }
        return out
    }

    // MARK: View

    public struct Body: Codable, Sendable, Equatable {
        public var id: PlayerID
        public var x: Int
        public var y: Int
        public var lap: Int
        public var boost: Bool
        public var spin: Bool
        /// 1 for the first one home, and so on; 0 while driving.
        public var place: Int
        enum CodingKeys: String, CodingKey { case id = "i", x, y, lap = "l", boost = "b", spin = "s", place = "n" }
    }

    public struct View: Codable, Sendable, Equatable {
        public var bodies: [Body]
        /// The pats of butter, then the peppers: x and y in turn. They stay where they are.
        public var butter: [Int]
        public var peppers: [Int]
        enum CodingKeys: String, CodingKey { case bodies = "b", butter = "u", peppers = "p" }
    }

    func view(elapsed: TimeInterval, final: Bool) -> MiniView {
        let home = homeAt.sorted { $0.value < $1.value }.map(\.key)
        return .lapDash(View(
            bodies: order.compactMap { id in
                bodies[id].map {
                    Body(id: id, x: MiniMath.q($0.p.x), y: MiniMath.q($0.p.y), lap: Self.lap(driven[id] ?? 0), boost: elapsed < (boostUntil[id] ?? -1),
                         spin: elapsed < (spinUntil[id] ?? -1), place: (home.firstIndex(of: id) ?? -1) + 1)
                }
            },
            butter: butter.flatMap { [MiniMath.q($0.x), MiniMath.q($0.y)] }, peppers: peppers.flatMap { [MiniMath.q($0.x), MiniMath.q($0.y)] }))
    }

    func privateView(for player: PlayerID) -> MiniPrivate? { MiniPrivate(value: nil, done: homeAt[player] != nil) }
}
