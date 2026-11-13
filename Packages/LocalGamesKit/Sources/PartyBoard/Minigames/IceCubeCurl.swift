import Foundation
import GameCore

/// Ice Cube Curl: a power bar swings up and down; tap to slide your ice cube down the table with that power.
/// Stop it nearest the target mark. Two tries, the better one counts. The power at any moment is a public
/// function of time, so the host turns each phone's measured tap time into a distance itself.
public struct IceCubeCurl: Minigame {
    static let kind = MinigameKind.iceCubeCurl
    public static let throwsPerPlayer = 2
    /// One full swing of the power bar (0 → 1 → 0).
    public static let period = 1.6
    /// Table length in centimetres (full power).
    public static let tableLength = 120.0

    /// Target as a fraction of the table (0.3…0.9).
    public var target: Double
    public var order: [PlayerID]
    /// Tap times per player, in order.
    public var throwsAt: [PlayerID: [Double]] = [:]

    init(players: [PlayerID], rng: inout GameRNG) {
        order = players
        target = MiniMath.hundredths(Double.random(in: 0.3...0.9, using: &rng))
    }

    var duration: TimeInterval { 9 }

    /// The power bar at `t` seconds: a triangle wave starting at 0.
    public static func power(at t: Double) -> Double {
        let phase = (max(0, t) / period).truncatingRemainder(dividingBy: 1)
        return phase < 0.5 ? phase * 2 : 2 - phase * 2
    }

    /// Centimetres between where a cube thrown at `t` stops and the target.
    public static func miss(at t: Double, target: Double) -> Double {
        abs(power(at: t) - target) * tableLength
    }

    mutating func apply(_ input: MiniInput, from player: PlayerID, elapsed: TimeInterval) throws {
        guard order.contains(player) else { throw GameError("You're not in this minigame") }
        guard case let .mark(index, t) = input else { throw GameError("Tap to slide your ice cube") }
        let done = throwsAt[player] ?? []
        guard done.count < Self.throwsPerPlayer else { throw GameError("You've used both ice cubes") }
        guard index == done.count else { throw GameError("Slide your ice cubes in order") }
        guard t >= (done.last ?? 0) else { throw GameError("That throw is out of order") }
        throwsAt[player] = done + [MiniMath.hundredths(t)]
    }

    mutating func remove(_ player: PlayerID) {
        order.removeAll { $0 == player }
        throwsAt[player] = nil
    }

    func isFinished(elapsed: TimeInterval) -> Bool {
        !order.isEmpty && order.allSatisfy { (throwsAt[$0]?.count ?? 0) >= Self.throwsPerPlayer }
    }

    func best(_ player: PlayerID) -> Double? {
        throwsAt[player]?.map { Self.miss(at: $0, target: target) }.min()
    }

    func outcomes() -> [PlayerID: MiniOutcome] {
        var out: [PlayerID: MiniOutcome] = [:]
        for id in order {
            if let b = best(id) {
                let cm = b.rounded()
                out[id] = MiniOutcome(score: -cm, detail: cm == 0 ? "On the mark" : "\(Int(cm)) cm from the mark")
            } else {
                out[id] = MiniOutcome(score: -999, detail: "No slide", failed: true)
            }
        }
        return out
    }

    public struct Slide: Codable, Sendable, Equatable {
        public var player: PlayerID
        /// Stopping point as a fraction of the table.
        public var at: Double
        enum CodingKeys: String, CodingKey { case player = "p", at = "a" }
    }

    public struct View: Codable, Sendable, Equatable {
        public var target: Double
        public var slides: [Slide]
        enum CodingKeys: String, CodingKey { case target = "t", slides = "s" }
    }

    func view(elapsed: TimeInterval, final: Bool) -> MiniView {
        var slides: [Slide] = []
        for id in order {
            for t in throwsAt[id] ?? [] { slides.append(Slide(player: id, at: MiniMath.hundredths(Self.power(at: t)))) }
        }
        return .iceCubeCurl(View(target: target, slides: slides))
    }

    func privateView(for player: PlayerID) -> MiniPrivate? {
        let n = throwsAt[player]?.count ?? 0
        return MiniPrivate(picks: Array(0..<n), value: best(player), done: n >= Self.throwsPerPlayer)
    }
}
