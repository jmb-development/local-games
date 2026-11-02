import Foundation
import GameCore

/// Blind Egg Timer: a kitchen timer starts counting up and the target time is shown. The numbers vanish after
/// `visibleFor` seconds; tap Stop as close to the target as you can. Closest wins.
public struct EggTimer: Minigame {
    static let kind = MinigameKind.eggTimer
    public static let visibleFor = 2.0
    /// Stopping after `target + overrun` is impossible (the play clock runs out).
    public static let overrun = 4.0

    public var target: Double
    public var order: [PlayerID]
    public var stops: [PlayerID: Double] = [:]

    init(players: [PlayerID], rng: inout GameRNG) {
        order = players
        target = 5.0 + 0.5 * Double(rng.int(in: 0...8))
    }

    var duration: TimeInterval { target + Self.overrun }

    mutating func apply(_ input: MiniInput, from player: PlayerID, elapsed: TimeInterval) throws {
        guard order.contains(player) else { throw GameError("You're not in this minigame") }
        guard case let .mark(index, t) = input, index == 0 else { throw GameError("Tap Stop to stop the timer") }
        guard stops[player] == nil else { throw GameError("You already stopped your timer") }
        stops[player] = MiniMath.hundredths(t)
    }

    mutating func remove(_ player: PlayerID) {
        order.removeAll { $0 == player }
        stops[player] = nil
    }

    func isFinished(elapsed: TimeInterval) -> Bool { !order.isEmpty && order.allSatisfy { stops[$0] != nil } }

    func outcomes() -> [PlayerID: MiniOutcome] {
        var out: [PlayerID: MiniOutcome] = [:]
        for id in order {
            if let t = stops[id] {
                let e = MiniMath.hundredths(abs(t - target))
                out[id] = MiniOutcome(score: -e, detail: "\(MiniMath.seconds(t)) (off by \(MiniMath.seconds(e)))")
            } else {
                out[id] = MiniOutcome(score: -99, detail: "Didn't stop it", failed: true)
            }
        }
        return out
    }

    public struct View: Codable, Sendable, Equatable {
        public var target: Double
        public var stopped: [PlayerID]
        enum CodingKeys: String, CodingKey { case target = "t", stopped = "s" }
    }

    func view(elapsed: TimeInterval, final: Bool) -> MiniView {
        .eggTimer(View(target: target, stopped: order.filter { stops[$0] != nil }))
    }

    func privateView(for player: PlayerID) -> MiniPrivate? {
        MiniPrivate(picks: [], value: stops[player], done: stops[player] != nil)
    }
}
