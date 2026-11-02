import Foundation
import GameCore

/// Pancake Flip: three pans sizzle side by side, each pancake browning at its own pace (the golden moment of
/// each pan is public; phones draw the browning from it). Tap a pan when its pancake is golden. Your score is
/// the total time you were off over all three pans (an unflipped pancake counts as `missPenalty`). Lowest wins.
public struct PancakeFlip: Minigame {
    static let kind = MinigameKind.pancakeFlip
    public static let pans = 3
    public static let missPenalty = 2.5
    /// The browning is drawn as burnt from `golden * burntFactor`.
    public static let burntFactor = 1.45

    /// Seconds after play starts at which each pan's pancake is perfectly golden.
    public var golden: [Double]
    public var order: [PlayerID]
    /// Flip times per player and pan (nil = not flipped).
    public var flips: [PlayerID: [Double?]]

    init(players: [PlayerID], rng: inout GameRNG) {
        order = players
        let bands: [ClosedRange<Double>] = [2.2...3.0, 3.6...4.6, 5.2...6.4]
        golden = rng.shuffled(bands.map { MiniMath.hundredths(Double.random(in: $0, using: &rng)) })
        flips = Dictionary(uniqueKeysWithValues: players.map { ($0, Array(repeating: nil, count: Self.pans)) })
    }

    var duration: TimeInterval { ((golden.max() ?? 6) * Self.burntFactor + 0.5).rounded(.up) }

    mutating func apply(_ input: MiniInput, from player: PlayerID, elapsed: TimeInterval) throws {
        guard var mine = flips[player] else { throw GameError("You're not in this minigame") }
        guard case let .mark(pan, t) = input else { throw GameError("Tap a pan to flip its pancake") }
        guard (0..<Self.pans).contains(pan) else { throw GameError("There's no pan there") }
        guard mine[pan] == nil else { throw GameError("That pancake is already flipped") }
        mine[pan] = MiniMath.hundredths(t)
        flips[player] = mine
    }

    mutating func remove(_ player: PlayerID) {
        order.removeAll { $0 == player }
        flips[player] = nil
    }

    func isFinished(elapsed: TimeInterval) -> Bool {
        !flips.isEmpty && flips.values.allSatisfy { $0.allSatisfy { $0 != nil } }
    }

    /// Total seconds off for one player's flips.
    static func error(_ flips: [Double?], golden: [Double]) -> Double {
        var total = 0.0
        for (i, g) in golden.enumerated() {
            if let t = i < flips.count ? flips[i] : nil { total += abs(t - g) } else { total += missPenalty }
        }
        return MiniMath.hundredths(total)
    }

    func outcomes() -> [PlayerID: MiniOutcome] {
        var out: [PlayerID: MiniOutcome] = [:]
        for (id, f) in flips {
            let e = Self.error(f, golden: golden)
            let flipped = f.compactMap { $0 }.count
            let detail = flipped == 0 ? "No flips" : "Off by \(MiniMath.seconds(e)) in total"
            out[id] = MiniOutcome(score: -e, detail: detail, failed: flipped == 0)
        }
        return out
    }

    public struct View: Codable, Sendable, Equatable {
        public var golden: [Double]
        public var players: [PlayerID]
        /// How many pancakes each of `players` has flipped.
        public var flipped: [Int]
        enum CodingKeys: String, CodingKey { case golden = "g", players = "p", flipped = "f" }
    }

    func view(elapsed: TimeInterval, final: Bool) -> MiniView {
        .pancakeFlip(View(golden: golden, players: order,
                          flipped: order.map { (flips[$0] ?? []).compactMap { $0 }.count }))
    }

    func privateView(for player: PlayerID) -> MiniPrivate? {
        guard let f = flips[player] else { return nil }
        return MiniPrivate(picks: f.indices.filter { f[$0] != nil }, value: nil, done: f.allSatisfy { $0 != nil })
    }
}
