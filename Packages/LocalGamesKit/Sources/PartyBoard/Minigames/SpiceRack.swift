import Foundation
import GameCore

/// Spice Rack: four spice jars light up one after another; tap them back in the same order. Get it right and the
/// next sequence is one jar longer (it always starts with the one before, like the classic memory toy). One
/// slip and you're out. Everyone plays the same sequence at their own pace, each phone running its own
/// show-then-tap rhythm (`showDuration`, `pause`). Longest sequence wins; whoever got there sooner breaks ties.
public struct SpiceRack: Minigame {
    static let kind = MinigameKind.spiceRack
    public static let jars = 4
    public static let startLength = 3
    public static let maxLength = 12
    public static let seconds: TimeInterval = 24
    /// Before the first jar of a show lights up.
    public static let lead = 0.5
    /// Each jar of a show: lit for `litFor`, then dark for the rest of `perJar`.
    public static let perJar = 0.55
    public static let litFor = 0.38
    /// After a sequence is done, before the next show starts.
    public static let pause = 0.6
    /// `PlayerPalette` index and SF Symbol per jar: chili, saffron, basil, mint.
    public static let colors = [0, 3, 2, 1]
    public static let symbols = ["flame.fill", "sun.max.fill", "leaf.fill", "snowflake"]
    public static let names = ["Chili", "Saffron", "Basil", "Mint"]

    public static func showDuration(length: Int) -> Double { lead + Double(length) * perJar }

    public var sequence: [Int]
    public var order: [PlayerID]
    /// Longest sequence each player has repeated (0: none yet).
    public var level: [PlayerID: Int] = [:]
    /// Jars tapped so far in the current sequence.
    public var entered: [PlayerID: [Int]] = [:]
    /// When the player finished their longest sequence (their phone's clock).
    public var levelAt: [PlayerID: Double] = [:]
    public var out: Set<PlayerID> = []

    init(players: [PlayerID], rng: inout GameRNG) {
        order = players
        var seq: [Int] = []
        while seq.count < Self.maxLength {
            let jar = rng.int(in: 0...(Self.jars - 1))
            // No jar three times running.
            if seq.count >= 2, seq[seq.count - 1] == jar, seq[seq.count - 2] == jar { continue }
            seq.append(jar)
        }
        sequence = seq
    }

    var duration: TimeInterval { Self.seconds }

    /// Length of the sequence the player is on now.
    func current(_ p: PlayerID) -> Int { max(Self.startLength, (level[p] ?? 0) + 1) }
    func isDone(_ p: PlayerID) -> Bool { out.contains(p) || (level[p] ?? 0) >= Self.maxLength }

    mutating func apply(_ input: MiniInput, from player: PlayerID, elapsed: TimeInterval) throws {
        guard order.contains(player) else { throw GameError("You're not in this minigame") }
        guard case let .answer(jar, t) = input else { throw GameError("Tap the jars in order") }
        guard (0..<Self.jars).contains(jar) else { throw GameError("Tap one of the jars") }
        guard !out.contains(player) else { throw GameError("You're out this time") }
        guard !isDone(player) else { throw GameError("You already remembered them all") }
        var mine = entered[player] ?? []
        guard sequence[mine.count] == jar else {
            out.insert(player)
            entered[player] = nil
            return
        }
        mine.append(jar)
        if mine.count >= current(player) {
            level[player] = mine.count
            levelAt[player] = MiniMath.hundredths(t)
            mine = []
        }
        entered[player] = mine
    }

    mutating func remove(_ player: PlayerID) {
        order.removeAll { $0 == player }
        level[player] = nil
        entered[player] = nil
        levelAt[player] = nil
        out.remove(player)
    }

    func isFinished(elapsed: TimeInterval) -> Bool { !order.isEmpty && order.allSatisfy { isDone($0) } }

    func outcomes() -> [PlayerID: MiniOutcome] {
        var result: [PlayerID: MiniOutcome] = [:]
        for id in order {
            let l = level[id] ?? 0
            if l == 0 {
                result[id] = MiniOutcome(score: 0, detail: out.contains(id) ? "Mixed up the first jars" : "No sequence",
                                         failed: true)
            } else {
                let t = levelAt[id] ?? Self.seconds
                // Length first; sooner breaks a tie.
                result[id] = MiniOutcome(score: MiniMath.hundredths(Double(l) * 100 - t), detail: "Remembered \(l) jars")
            }
        }
        return result
    }

    public struct View: Codable, Sendable, Equatable {
        public var sequence: [Int]
        public var players: [PlayerID]
        /// Longest sequence of each of `players`.
        public var levels: [Int]
        /// Players who slipped.
        public var out: [PlayerID]
        enum CodingKeys: String, CodingKey { case sequence = "q", players = "p", levels = "l", out = "o" }
    }

    func view(elapsed: TimeInterval, final: Bool) -> MiniView {
        .spiceRack(View(sequence: sequence, players: order, levels: order.map { level[$0] ?? 0 },
                        out: order.filter { out.contains($0) }))
    }

    /// `picks`: jars tapped in the current sequence; `value`: longest sequence; `done`: out or finished.
    func privateView(for player: PlayerID) -> MiniPrivate? {
        MiniPrivate(picks: entered[player] ?? [], value: Double(level[player] ?? 0), done: isDone(player))
    }
}
