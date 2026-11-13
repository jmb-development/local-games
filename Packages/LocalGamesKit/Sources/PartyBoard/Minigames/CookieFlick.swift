import Foundation
import GameCore
import RealtimeKit

/// Cookie Flick: a plate sits somewhere across the table. Pull back on your cookie like a slingshot and let go:
/// it slides the way you flicked it, as far as you pulled. Three cookies each. The plate's middle scores 5, the
/// plate 3, the placemat around it 1; off the table scores nothing. Most points wins; closeness breaks ties.
/// The phone sends the flick (a vector of length 0…1); the host works out where it lands, so it's the same for
/// everyone.
public struct CookieFlick: Minigame {
    static let kind = MinigameKind.cookieFlick
    public static let cookies = 3
    public static let seconds: TimeInterval = 15

    // Table units: x across (−halfWidth…halfWidth), y away from the player (0 at the near edge).
    public static let halfWidth = 50.0
    public static let length = 150.0
    /// Where every cookie starts.
    public static let start = Vec2(0, 12)
    /// How far a full-strength flick slides.
    public static let maxTravel = 150.0
    /// Zone radii around the plate's centre: middle, plate, placemat.
    public static let zones: [(radius: Double, points: Int)] = [(6, 5), (15, 3), (26, 1)]

    public var target: Vec2
    public var order: [PlayerID]
    /// Where each player's cookies stopped, in throw order.
    public var landed: [PlayerID: [Vec2]] = [:]

    init(players: [PlayerID], rng: inout GameRNG) {
        order = players
        target = Vec2(Double(rng.int(in: -24...24)), Double(rng.int(in: 85...125)))
    }

    var duration: TimeInterval { Self.seconds }

    /// Where a flick stops (rounded to tenths, as views carry it).
    public static func landing(_ flick: Vec2) -> Vec2 {
        let p = start + flick.clamped(length: 1) * maxTravel
        return Vec2(Double(MiniMath.q(p.x)) / 10, Double(MiniMath.q(p.y)) / 10)
    }

    public static func onTable(_ p: Vec2) -> Bool { abs(p.x) <= halfWidth && p.y >= 0 && p.y <= length }

    /// Points for a cookie that stopped at `p`.
    public static func points(_ p: Vec2, target: Vec2) -> Int {
        guard onTable(p) else { return 0 }
        let d = p.distance(to: target)
        return zones.first { d <= $0.radius }?.points ?? 0
    }

    mutating func apply(_ input: MiniInput, from player: PlayerID, elapsed: TimeInterval) throws {
        guard order.contains(player) else { throw GameError("You're not in this minigame") }
        guard case let .fling(index, v) = input else { throw GameError("Pull back and let go to flick") }
        let mine = landed[player] ?? []
        guard mine.count < Self.cookies else { throw GameError("You've flicked all your cookies") }
        guard index == mine.count else { throw GameError("Flick your cookies one at a time") }
        guard v.isFinite, v.length >= 0.03 else { throw GameError("Pull back further to flick") }
        landed[player] = mine + [Self.landing(v)]
    }

    mutating func remove(_ player: PlayerID) {
        order.removeAll { $0 == player }
        landed[player] = nil
    }

    func isFinished(elapsed: TimeInterval) -> Bool {
        !order.isEmpty && order.allSatisfy { (landed[$0]?.count ?? 0) >= Self.cookies }
    }

    func outcomes() -> [PlayerID: MiniOutcome] {
        var out: [PlayerID: MiniOutcome] = [:]
        for id in order {
            let mine = landed[id] ?? []
            guard !mine.isEmpty else {
                out[id] = MiniOutcome(score: 0, detail: "No cookies flicked", failed: true)
                continue
            }
            let points = mine.map { Self.points($0, target: target) }.reduce(0, +)
            // Closeness (0…0.9) only separates equal points.
            let gaps = mine.map { Self.onTable($0) ? min(100, $0.distance(to: target)) : 100 }
            let closeness = 0.9 * (1 - gaps.reduce(0, +) / Double(Self.cookies * 100))
            let detail = points == 1 ? "1 point" : "\(points) points"
            out[id] = MiniOutcome(score: MiniMath.hundredths(Double(points) + closeness), detail: detail,
                                  failed: points == 0)
        }
        return out
    }

    public struct Cookie: Codable, Sendable, Equatable {
        public var player: PlayerID
        /// Tenths of a table unit.
        public var x: Int
        public var y: Int
        public var points: Int
        enum CodingKeys: String, CodingKey { case player = "p", x, y, points = "s" }
    }

    public struct View: Codable, Sendable, Equatable {
        /// The plate's centre, tenths of a table unit.
        public var tx: Int
        public var ty: Int
        public var cookies: [Cookie]
        public var players: [PlayerID]
        enum CodingKeys: String, CodingKey { case tx = "x", ty = "y", cookies = "c", players = "p" }

        public func thrown(_ player: PlayerID) -> Int { cookies.filter { $0.player == player }.count }
        public func points(_ player: PlayerID) -> Int {
            cookies.filter { $0.player == player }.map(\.points).reduce(0, +)
        }
    }

    func view(elapsed: TimeInterval, final: Bool) -> MiniView {
        var list: [Cookie] = []
        for id in order {
            for p in landed[id] ?? [] {
                list.append(Cookie(player: id, x: MiniMath.q(p.x), y: MiniMath.q(p.y),
                                   points: Self.points(p, target: target)))
            }
        }
        return .cookieFlick(View(tx: MiniMath.q(target.x), ty: MiniMath.q(target.y), cookies: list, players: order))
    }

    func privateView(for player: PlayerID) -> MiniPrivate? {
        let mine = landed[player] ?? []
        return MiniPrivate(picks: Array(mine.indices),
                           value: Double(mine.map { Self.points($0, target: target) }.reduce(0, +)),
                           done: mine.count >= Self.cookies)
    }
}
