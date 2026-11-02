import Foundation
import GameCore

/// Whisk Race: tap as fast as you can for eight seconds; every tap whisks the batter higher. Phones send their
/// running total in batches; the host keeps the highest count, capped at a humanly possible rate.
public struct WhiskRace: Minigame {
    static let kind = MinigameKind.whiskRace
    /// Taps per second nobody can beat (the cap).
    public static let maxRate = 16.0
    public static let hardCap = 400
    /// Phones batch their count this often.
    public static let batchInterval = 0.25
    /// Seconds of whisking (phones stop counting and send their final total at this moment).
    public static let seconds: TimeInterval = 8

    public var order: [PlayerID]
    public var taps: [PlayerID: Int] = [:]

    init(players: [PlayerID], rng: inout GameRNG) { order = players }

    var duration: TimeInterval { Self.seconds }

    mutating func apply(_ input: MiniInput, from player: PlayerID, elapsed: TimeInterval) throws {
        guard order.contains(player) else { throw GameError("You're not in this minigame") }
        guard case let .taps(n) = input else { throw GameError("Tap the whisk!") }
        guard n >= 0, n <= Self.hardCap else { throw GameError("That tap count doesn't add up") }
        let allowed = Int(Self.maxRate * (min(elapsed, duration) + 0.5))
        taps[player] = max(taps[player] ?? 0, min(n, allowed))
    }

    mutating func remove(_ player: PlayerID) {
        order.removeAll { $0 == player }
        taps[player] = nil
    }

    func isFinished(elapsed: TimeInterval) -> Bool { false }

    func outcomes() -> [PlayerID: MiniOutcome] {
        var out: [PlayerID: MiniOutcome] = [:]
        for id in order {
            let n = taps[id] ?? 0
            out[id] = MiniOutcome(score: Double(n), detail: n == 1 ? "1 whisk" : "\(n) whisks", failed: n == 0)
        }
        return out
    }

    public struct View: Codable, Sendable, Equatable {
        public var players: [PlayerID]
        public var taps: [Int]
        enum CodingKeys: String, CodingKey { case players = "p", taps = "t" }
    }

    func view(elapsed: TimeInterval, final: Bool) -> MiniView {
        .whiskRace(View(players: order, taps: order.map { taps[$0] ?? 0 }))
    }

    func privateView(for player: PlayerID) -> MiniPrivate? {
        MiniPrivate(picks: [], value: Double(taps[player] ?? 0), done: false)
    }
}
