import Foundation
import GameCore
import RealtimeKit

/// Kick-Off: a quick match of Table Kickabout on a chopping board, two sides and a cherry tomato. Run into the tomato to push it
/// along, Kick when it is close to send it off. First to three goals wins, or whoever leads when time is up.
///
/// Side 0 keeps the goal at +y and scores at −y; each phone draws its own goal nearest.
public struct KickOff: Minigame {
    static let kind = MinigameKind.kickOff
    public static let halfWidth = 78.0, halfLength = 104.0
    /// Half a goal's width.
    public static let goal = 27.0
    /// The corners are cut off, so the tomato never sits in one.
    public static let corner = 24.0
    public static let bodyRadius = 9.0, ballRadius = 7.5
    public static let maxSpeed = 66.0, accel = 430.0
    /// Kick reaches this far past touching, stays ready this long for the tomato to come, and sends it this fast.
    public static let reach = 9.0, ready = 0.22, cooldown = 0.55, power = 178.0
    public static let ballMass = 0.22
    public static let goals = 3
    /// From a goal to the next kick-off.
    public static let cheer = 1.6

    public var teams: [[PlayerID]]
    public var bodies: [PlayerID: Mover] = [:]
    public var ball = Mover(p: .zero)
    public var score = [0, 0]
    /// Who scored for each side.
    public var scored: [PlayerID: Int] = [:]
    public var lastTouch: PlayerID?
    public var kickUntil: [PlayerID: Double] = [:]
    public var kickReadyAt: [PlayerID: Double] = [:]
    /// After a goal: when they line up again.
    public var restartAt: Double?
    var duration: TimeInterval { 36 }

    init(players: [PlayerID], rng: inout GameRNG) {
        let mixed = rng.shuffled(players)
        self.init(teams: [mixed.enumerated().filter { $0.offset % 2 == 0 }.map(\.element), mixed.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)])
    }

    /// The teams the board set.
    init(teams: [[PlayerID]]) {
        self.teams = teams
        lineUp()
    }

    var everyone: [PlayerID] { teams.flatMap { $0 } }
    func team(of player: PlayerID) -> Int? { teams.firstIndex { $0.contains(player) } }

    /// Which way a side plays: −1 is up the screen, for side 0.
    static func way(_ team: Int) -> Double { team == 0 ? -1 : 1 }

    mutating func lineUp() {
        ball = Mover(p: .zero)
        for (t, members) in teams.enumerated() {
            for (k, id) in members.enumerated() {
                let across = (Double(k) - Double(members.count - 1) / 2) * 44
                var m = bodies[id] ?? Mover(p: .zero)
                m.p = Vec2(across * -Self.way(t), -Self.way(t) * 52)
                m.v = .zero
                bodies[id] = m
            }
        }
        lastTouch = nil
    }

    mutating func apply(_ input: MiniInput, from player: PlayerID, elapsed: TimeInterval) throws {
        guard bodies[player] != nil else { throw GameError("You're not in this minigame") }
        switch input {
        case let .stick(s, seq): bodies[player]?.setStick(s, seq: seq)
        case .dash:
            guard elapsed >= (kickReadyAt[player] ?? 0) else { return }
            kickUntil[player] = elapsed + Self.ready
            kickReadyAt[player] = elapsed + Self.cooldown
        default: throw GameError("Use the stick and Kick")
        }
    }

    /// Keeps a body on the board: the sides, the ends and the cut corners. The host and my own phone go by this.
    static func hold(_ m: inout Mover, radius: Double, bounce: Double, opening: Double = 0) {
        let x = halfWidth - radius, y = halfLength - radius
        if abs(m.p.x) > x {
            m.p.x = m.p.x > 0 ? x : -x
            if m.v.x * m.p.x > 0 { m.v.x *= -bounce }
        }
        if abs(m.p.y) > y, abs(m.p.x) >= opening {
            m.p.y = m.p.y > 0 ? y : -y
            if m.v.y * m.p.y > 0 { m.v.y *= -bounce }
        }
        // Across the corner.
        let n = Vec2(m.p.x < 0 ? -1 : 1, m.p.y < 0 ? -1 : 1) * 0.5.squareRoot(), over = m.p.dot(n) - (halfWidth + halfLength - corner) * 0.5.squareRoot() + radius
        if over > 0 {
            m.p -= n * over
            let into = m.v.dot(n)
            if into > 0 { m.v -= n * (into * (1 + bounce)) }
        }
    }

    mutating func tick(dt: TimeInterval, elapsed: TimeInterval, rng: inout GameRNG) {
        if let at = restartAt {
            // The tomato rolls to the back of the net while they cheer.
            ball.v *= max(0, 1 - 6 * dt)
            ball.p += ball.v * dt
            if elapsed >= at, !isDecided {
                restartAt = nil
                lineUp()
            } else {
                for id in everyone {
                    bodies[id]?.v *= max(0, 1 - 6 * dt)
                    if let v = bodies[id]?.v { bodies[id]?.p += v * dt }
                }
                return
            }
        }
        for id in everyone {
            guard var m = bodies[id] else { continue }
            m.steer(dt: dt, maxSpeed: Self.maxSpeed, accel: Self.accel)
            Self.hold(&m, radius: Self.bodyRadius, bounce: 0)
            bodies[id] = m
        }
        let all = everyone
        for i in all.indices {
            for j in all.indices.dropFirst(i + 1) {
                guard var a = bodies[all[i]], var b = bodies[all[j]] else { continue }
                collide(&a, &b, radius: Self.bodyRadius, restitution: 0.4)
                bodies[all[i]] = a
                bodies[all[j]] = b
            }
        }
        ball.v *= max(0, 1 - 0.75 * dt)
        ball.p += ball.v * dt
        for id in all {
            guard let m = bodies[id], let t = team(of: id) else { continue }
            var way = ball.p - m.p
            let gap = way.length - Self.bodyRadius - Self.ballRadius
            way = way.length > 0.01 ? way.normalized : Vec2(0, Self.way(t))
            if elapsed < (kickUntil[id] ?? -1), gap < Self.reach {
                // Where it lies from them, and more where the stick points.
                let aim = m.stick.length > 0.2 ? (way * 0.55 + m.stick.normalized) : way
                ball.v = aim.normalized * Self.power
                kickUntil[id] = nil
                lastTouch = id
            }
            if gap < 0 {
                // Pushed out of the way, and along with them.
                ball.p = m.p + way * (Self.bodyRadius + Self.ballRadius)
                let into = (m.v - ball.v).dot(way)
                if into > 0 { ball.v += way * (into * 1.35) }
                lastTouch = id
            }
        }
        ball.v = ball.v.clamped(length: Self.power * 1.1)
        Self.hold(&ball, radius: Self.ballRadius, bounce: 0.72, opening: Self.goal - Self.ballRadius * 0.5)
        if abs(ball.p.y) > Self.halfLength + 2 {
            let team = ball.p.y < 0 ? 0 : 1
            score[team] += 1
            if let id = lastTouch, self.team(of: id) == team { scored[id, default: 0] += 1 }
            restartAt = elapsed + Self.cheer
        }
    }

    mutating func remove(_ player: PlayerID) {
        for t in teams.indices { teams[t].removeAll { $0 == player } }
        bodies[player] = nil
    }

    private var isDecided: Bool { score.contains { $0 >= Self.goals } }

    func isFinished(elapsed: TimeInterval) -> Bool {
        if teams.contains(where: \.isEmpty) { return elapsed > 1 }
        return isDecided && elapsed >= (restartAt ?? 0)
    }

    func outcomes() -> [PlayerID: MiniOutcome] {
        var out: [PlayerID: MiniOutcome] = [:]
        for (t, members) in teams.enumerated() {
            for id in members {
                let n = scored[id] ?? 0
                // Everyone on a side shares its score, so the side shares its place.
                out[id] = MiniOutcome(score: Double(score[t]), detail: "\(score[t]) to \(score[1 - t])" + (n > 0 ? ", \(n) \(n == 1 ? "goal" : "goals")" : ""),
                                      failed: score == [0, 0])
            }
        }
        return out
    }

    // MARK: View

    public struct Body: Codable, Sendable, Equatable {
        public var id: PlayerID
        public var x: Int
        public var y: Int
        /// Swinging a leg.
        public var kick: Bool
        enum CodingKeys: String, CodingKey { case id = "i", x, y, kick = "k" }
    }

    public struct View: Codable, Sendable, Equatable {
        public var teams: [[PlayerID]]
        public var bodies: [Body]
        public var ball: [Int]
        public var score: [Int]
        /// The side that has just scored.
        public var goal: Int?
        enum CodingKeys: String, CodingKey { case teams = "t", bodies = "b", ball = "o", score = "s", goal = "g" }

        public func team(of player: PlayerID) -> Int? { teams.firstIndex { $0.contains(player) } }
    }

    func view(elapsed: TimeInterval, final: Bool) -> MiniView {
        .kickOff(View(
            teams: teams,
            bodies: everyone.compactMap { id in
                bodies[id].map { Body(id: id, x: MiniMath.q($0.p.x), y: MiniMath.q($0.p.y), kick: elapsed < (kickReadyAt[id] ?? -1) - Self.cooldown + 0.3) }
            },
            ball: [MiniMath.q(ball.p.x), MiniMath.q(ball.p.y)], score: score, goal: restartAt == nil ? nil : ball.p.y < 0 ? 0 : 1))
    }

    func privateView(for player: PlayerID) -> MiniPrivate? { nil }
}
