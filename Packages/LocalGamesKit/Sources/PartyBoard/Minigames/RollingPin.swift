import Foundation
import GameCore
import RealtimeKit

/// Rolling Pin: one against everyone. One player balances on a rolling pin, slides it across the end of a sheet of dough and
/// sends it rolling down to the other end, over and over. The rest run round its ends or hop over it; under it, they are
/// flattened for a moment and lose a heart. Flatten everyone for good and the roller wins; any runner left at the end
/// and all the runners do.
///
/// The pin lies across x and rolls along y.
public struct RollingPin: Minigame {
    static let kind = MinigameKind.rollingPin
    public static let halfWidth = 74.0, halfLength = 104.0
    /// Half the pin's length, and how thick it is.
    public static let halfSpan = 36.0, pinRadius = 9.0
    public static let bodyRadius = 9.0
    public static let maxSpeed = 62.0, accel = 420.0
    public static let hopSeconds = 0.55, hopCooldown = 1.05
    /// The pin: sliding along its end, a shiver that says it is coming, and rolling.
    public static let slideSpeed = 78.0, slideAccel = 330.0, windup = 0.42, rollSpeed = 176.0
    /// By the end it is all this much quicker.
    public static let hurry = 0.5
    /// How long it lies at an end before it can go again, and before it goes by itself.
    public static let rest = 0.45, patience = 3.2
    public static let downSeconds = 1.0, safeSeconds = 1.7
    /// How far under the pin counts as under it.
    static let bite = 5.5

    public enum Move: String, Codable, Sendable { case lying, shivering, rolling }

    public var solo: PlayerID
    public var runners: [PlayerID]
    public var bodies: [PlayerID: Mover] = [:]
    public var hearts: [PlayerID: Int] = [:]
    public var outAt: [PlayerID: Double] = [:]
    public var pin: Mover
    /// Which end it lies at or is making for: 1 is the near one (+y).
    public var end = 1.0
    /// The hearts they started with.
    public var most = 3
    public var move = Move.lying
    /// When what it is doing began.
    public var since = 0.0
    public var flattened = 0
    public var airUntil: [PlayerID: Double] = [:]
    public var hopReadyAt: [PlayerID: Double] = [:]
    public var downUntil: [PlayerID: Double] = [:]
    public var safeUntil: [PlayerID: Double] = [:]
    var duration: TimeInterval { 26 }

    init(players: [PlayerID], rng: inout GameRNG) {
        let mixed = rng.shuffled(players)
        self.init(solo: mixed.first ?? PlayerID(""), runners: Array(mixed.dropFirst()))
    }

    init(solo: PlayerID, runners: [PlayerID]) {
        self.solo = solo
        self.runners = runners
        pin = Mover(p: Vec2(0, Self.line))
        most = Self.startHearts(runners: runners.count)
        for (k, id) in runners.enumerated() {
            bodies[id] = Mover(p: Vec2((Double(k) - Double(runners.count - 1) / 2) * 30, -20 - Double(k % 2) * 24))
            hearts[id] = most
        }
    }

    /// The more of them there are to catch, the fewer hearts each.
    public static func startHearts(runners: Int) -> Int { runners <= 2 ? 3 : 2 }

    /// How much quicker the pin is by now.
    static func pace(at elapsed: Double) -> Double { 1 + hurry * min(elapsed / 26, 1) }

    /// Where the pin lies, from the middle.
    static var line: Double { halfLength - pinRadius - 2 }

    var running: [PlayerID] { runners.filter { outAt[$0] == nil && bodies[$0] != nil } }

    mutating func apply(_ input: MiniInput, from player: PlayerID, elapsed: TimeInterval) throws {
        if player == solo {
            switch input {
            case let .stick(s, seq): pin.setStick(s, seq: seq)
            case .dash: if isReady(elapsed) { set(.shivering, elapsed) }
            default: throw GameError("Use the stick and Roll")
            }
            return
        }
        guard bodies[player] != nil else { throw GameError("You're not in this minigame") }
        guard outAt[player] == nil else { return }
        switch input {
        case let .stick(s, seq): bodies[player]?.setStick(s, seq: seq)
        case .dash:
            guard elapsed >= (hopReadyAt[player] ?? 0), elapsed >= (downUntil[player] ?? 0) else { return }
            airUntil[player] = elapsed + Self.hopSeconds
            hopReadyAt[player] = elapsed + Self.hopCooldown
        default: throw GameError("Use the stick and Hop")
        }
    }

    /// It can be sent off again.
    private func isReady(_ elapsed: Double) -> Bool { move == .lying && elapsed >= since + Self.rest / Self.pace(at: elapsed) }

    private mutating func set(_ move: Move, _ elapsed: Double) {
        self.move = move
        since = elapsed
    }

    /// Runners stay on the dough, off the ends where the pin lies. My own phone goes by this too.
    static func holdRunner(_ m: inout Mover) {
        let x = halfWidth - bodyRadius, y = line - pinRadius - bodyRadius
        m.p = Vec2(min(max(m.p.x, -x), x), min(max(m.p.y, -y), y))
    }

    static func holdPin(_ m: inout Mover) {
        let x = halfWidth - halfSpan
        if abs(m.p.x) > x {
            m.p.x = min(max(m.p.x, -x), x)
            m.v.x = 0
        }
    }

    mutating func tick(dt: TimeInterval, elapsed: TimeInterval, rng: inout GameRNG) {
        for id in running {
            guard var m = bodies[id] else { continue }
            if elapsed < (downUntil[id] ?? 0) { m.v = .zero } else { m.steer(dt: dt, maxSpeed: Self.maxSpeed, accel: Self.accel) }
            Self.holdRunner(&m)
            bodies[id] = m
        }
        let live = running
        for i in live.indices {
            for j in live.indices.dropFirst(i + 1) where elapsed >= (airUntil[live[i]] ?? 0) && elapsed >= (airUntil[live[j]] ?? 0) {
                guard var a = bodies[live[i]], var b = bodies[live[j]] else { continue }
                collide(&a, &b, radius: Self.bodyRadius, restitution: 0.4)
                bodies[live[i]] = a
                bodies[live[j]] = b
            }
        }
        switch move {
        case .lying:
            let thumb = pin.stick
            pin.stick = Vec2(thumb.x, 0)
            pin.steer(dt: dt, maxSpeed: Self.slideSpeed, accel: Self.slideAccel)
            pin.stick = thumb
            Self.holdPin(&pin)
            pin.p.y = end * Self.line
            if elapsed >= since + Self.patience { set(.shivering, elapsed) }
        case .shivering:
            pin.v = .zero
            if elapsed >= since + Self.windup / Self.pace(at: elapsed) { set(.rolling, elapsed) }
        case .rolling:
            pin.v = Vec2(0, -end * Self.rollSpeed * Self.pace(at: elapsed))
            pin.p.y += pin.v.y * dt
            for id in live where elapsed >= (airUntil[id] ?? 0) && elapsed >= (safeUntil[id] ?? 0) {
                guard let p = bodies[id]?.p, abs(p.y - pin.p.y) < Self.pinRadius + Self.bite, abs(p.x - pin.p.x) < Self.halfSpan + Self.bite else { continue }
                flattened += 1
                let left = (hearts[id] ?? 1) - 1
                hearts[id] = left
                downUntil[id] = elapsed + Self.downSeconds
                if left <= 0 { outAt[id] = elapsed } else { safeUntil[id] = elapsed + Self.safeSeconds }
            }
            if pin.p.y * -end >= Self.line {
                end = -end
                pin.p.y = end * Self.line
                pin.v = .zero
                set(.lying, elapsed)
            }
        }
    }

    mutating func remove(_ player: PlayerID) {
        runners.removeAll { $0 == player }
        bodies[player] = nil
        hearts[player] = nil
        outAt[player] = nil
        if player == solo { hasRoller = false }
    }

    /// The roller is still here.
    public var hasRoller = true

    func isFinished(elapsed: TimeInterval) -> Bool { running.isEmpty || !hasRoller }

    func outcomes() -> [PlayerID: MiniOutcome] {
        let isClean = running.isEmpty
        var out: [PlayerID: MiniOutcome] = [:]
        if hasRoller { out[solo] = MiniOutcome(score: isClean ? 1 : 0, detail: "Flattened \(flattened) \(flattened == 1 ? "time" : "times")") }
        for id in runners {
            let left = hearts[id] ?? 0
            out[id] = MiniOutcome(score: isClean ? 0 : 1, detail: outAt[id].map { "Out at \(String(format: "%.1f", $0)) s" } ?? (left == 1 ? "1 heart left" : "\(left) hearts left"))
        }
        return out
    }

    // MARK: View

    public struct Body: Codable, Sendable, Equatable {
        public var id: PlayerID
        public var x: Int
        public var y: Int
        public var hearts: Int
        public var hop: Bool
        public var down: Bool
        public var safe: Bool
        enum CodingKeys: String, CodingKey { case id = "i", x, y, hearts = "l", hop = "h", down = "d", safe = "s" }
    }

    public struct View: Codable, Sendable, Equatable {
        /// Who is on the pin (nil once they have left).
        public var solo: PlayerID?
        public var bodies: [Body]
        public var x: Int
        public var y: Int
        public var move: Move
        /// The pin can be sent off.
        public var ready: Bool
        /// The hearts everyone started with.
        public var most: Int
        enum CodingKeys: String, CodingKey { case solo = "o", bodies = "b", x, y, move = "m", ready = "r", most = "n" }
    }

    func view(elapsed: TimeInterval, final: Bool) -> MiniView {
        .rollingPin(View(
            solo: hasRoller ? solo : nil,
            bodies: runners.compactMap { id in
                bodies[id].map {
                    Body(id: id, x: MiniMath.q($0.p.x), y: MiniMath.q($0.p.y), hearts: hearts[id] ?? 0, hop: elapsed < (airUntil[id] ?? -1),
                         down: elapsed < (downUntil[id] ?? -1), safe: elapsed < (safeUntil[id] ?? -1))
                }
            },
            x: MiniMath.q(pin.p.x), y: MiniMath.q(pin.p.y), move: move, ready: isReady(elapsed), most: most))
    }

    func privateView(for player: PlayerID) -> MiniPrivate? { MiniPrivate(value: nil, done: outAt[player] != nil) }
}
