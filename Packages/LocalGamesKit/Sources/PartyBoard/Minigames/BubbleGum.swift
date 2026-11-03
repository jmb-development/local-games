import Foundation
import GameCore

/// Bubble Trouble: press and hold to blow a bubble-gum bubble; the longer you hold, the bigger it gets. Let go
/// before it pops. Everyone's gum pops at the same hidden moment, `popAt` seconds of holding; the bubble starts
/// to wobble at `wobbleAt` (public), somewhere between 0.3 and 0.75 seconds before the pop. The biggest
/// unpopped bubble wins: let go quickly once it wobbles, but a little greed pays. Each phone measures its own hold; the host clamps it to the time it has seen.
public struct BubbleGum: Minigame {
    static let kind = MinigameKind.bubbleGum
    public static let popGap: ClosedRange<Double> = 0.3...0.75
    /// A hold shorter than this is a slip of the finger, not a bubble: it is refused and the player presses
    /// again (phones don't even send it). Far below the earliest wobble, so it never blocks a real bubble.
    public static let minHold = 0.15

    public var wobbleAt: Double
    /// Hidden from everyone until the results.
    public var popAt: Double
    public var order: [PlayerID]
    public var holds: [PlayerID: Double] = [:]

    init(players: [PlayerID], rng: inout GameRNG) {
        order = players
        wobbleAt = MiniMath.hundredths(Double.random(in: 1.6...4.0, using: &rng))
        popAt = MiniMath.hundredths(wobbleAt + Double.random(in: Self.popGap, using: &rng))
    }

    var duration: TimeInterval { 8 }

    /// The longest a phone lets anyone hold (it pops for sure by then).
    public static func maxHold(wobbleAt: Double) -> Double { wobbleAt + popGap.upperBound + 0.1 }

    mutating func apply(_ input: MiniInput, from player: PlayerID, elapsed: TimeInterval) throws {
        guard order.contains(player) else { throw GameError("You're not in this minigame") }
        guard case let .mark(index, hold) = input, index == 0 else { throw GameError("Hold, then let go") }
        guard holds[player] == nil else { throw GameError("You already blew your bubble") }
        guard hold >= Self.minHold else { throw GameError("Hold it down to blow, then let go") }
        holds[player] = MiniMath.hundredths(hold)
    }

    mutating func remove(_ player: PlayerID) {
        order.removeAll { $0 == player }
        holds[player] = nil
    }

    func isFinished(elapsed: TimeInterval) -> Bool { !order.isEmpty && order.allSatisfy { holds[$0] != nil } }

    func popped(_ hold: Double) -> Bool { hold >= popAt }

    func outcomes() -> [PlayerID: MiniOutcome] {
        var out: [PlayerID: MiniOutcome] = [:]
        for id in order {
            if let h = holds[id] {
                if popped(h) {
                    out[id] = MiniOutcome(score: 0, detail: "Popped at \(MiniMath.seconds(h))!", failed: true)
                } else {
                    out[id] = MiniOutcome(score: h, detail: "Held \(MiniMath.seconds(h))", failed: h <= 0)
                }
            } else {
                out[id] = MiniOutcome(score: 0, detail: "No bubble", failed: true)
            }
        }
        return out
    }

    public struct Bubble: Codable, Sendable, Equatable {
        public var player: PlayerID
        public var hold: Double
        /// Only known in the final view.
        public var popped: Bool?
        enum CodingKeys: String, CodingKey { case player = "p", hold = "h", popped = "x" }
    }

    public struct View: Codable, Sendable, Equatable {
        public var wobbleAt: Double
        /// Revealed in the final view only.
        public var popAt: Double?
        public var bubbles: [Bubble]
        enum CodingKeys: String, CodingKey { case wobbleAt = "w", popAt = "p", bubbles = "b" }
    }

    func view(elapsed: TimeInterval, final: Bool) -> MiniView {
        .bubbleGum(View(wobbleAt: wobbleAt, popAt: final ? popAt : nil, bubbles: order.compactMap { id in
            holds[id].map { Bubble(player: id, hold: $0, popped: final ? popped($0) : nil) }
        }))
    }

    func privateView(for player: PlayerID) -> MiniPrivate? {
        MiniPrivate(picks: [], value: holds[player], done: holds[player] != nil)
    }
}
