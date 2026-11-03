import Foundation
import GameCore

/// Popcorn Pop: a pan with nine spots. Kernels pop up one after another, a little faster as the pan heats up:
/// tap each fluffy one before it drops back (+1), and leave the burnt ones alone (−1). Everyone sees the same
/// pops (the whole schedule is public and drawn on each phone's clock) and taps on their own screen, so it's a
/// race against the pan, not a fight over kernels. Each tap carries the time this phone measured; it must fall
/// inside that pop's window.
public struct PopcornPop: Minigame {
    static let kind = MinigameKind.popcornPop
    public static let seconds: TimeInterval = 12
    public static let spots = 9
    /// A tap may land this much before a pop shows / after it drops (touch and frame timing).
    public static let earlySlack = 0.15
    public static let lateSlack = 0.35

    /// One pop: which spot, when (seconds since play went live), how long it stays up, burnt or fluffy. Sent as
    /// `[spot, at, life, burnt]` with times in hundredths.
    public struct Pop: Sendable, Hashable, Codable {
        public var spot: Int
        public var at: Double
        public var life: Double
        public var burnt: Bool

        public init(spot: Int, at: Double, life: Double, burnt: Bool) {
            self.spot = spot
            self.at = MiniMath.hundredths(at)
            self.life = MiniMath.hundredths(life)
            self.burnt = burnt
        }

        public init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            let spot = try c.decode(Int.self), at = try c.decode(Int.self), life = try c.decode(Int.self)
            let burnt = try c.decode(Int.self)
            self.init(spot: spot, at: Double(at) / 100, life: Double(life) / 100, burnt: burnt != 0)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.unkeyedContainer()
            try c.encode(spot)
            try c.encode(Int((at * 100).rounded()))
            try c.encode(Int((life * 100).rounded()))
            try c.encode(burnt ? 1 : 0)
        }

        public func isUp(at t: Double) -> Bool { t >= at && t < at + life }
    }

    public var pops: [Pop]
    public var order: [PlayerID]
    /// Pops each player has tapped (indices into `pops`).
    public var tapped: [PlayerID: [Int]] = [:]

    init(players: [PlayerID], rng: inout GameRNG) {
        order = players
        pops = Self.schedule(rng: &rng)
    }

    /// About 20 pops over the game, never two on one spot at once, getting quicker toward the end.
    static func schedule(rng: inout GameRNG) -> [Pop] {
        var out: [Pop] = []
        var t = 0.8
        while t < seconds - 1.3 {
            let heat = t / seconds
            let life = 1.3 - 0.45 * heat + 0.05 * Double(rng.int(in: -2...2))
            let busy = Set(out.filter { $0.at + $0.life + 0.15 > t }.map(\.spot))
            let free = (0..<spots).filter { !busy.contains($0) }
            let spot = rng.element(of: free) ?? rng.int(in: 0...(spots - 1))
            // The first two are always fluffy so everyone learns what to tap.
            let burnt = out.count >= 2 && rng.int(in: 0...99) < 28
            out.append(Pop(spot: spot, at: t, life: life, burnt: burnt))
            // Now and then two pop together.
            let gap = rng.int(in: 0...5) == 0 ? 0.12 : 0.36 + 0.04 * Double(rng.int(in: 0...9))
            t += gap * (1 - 0.3 * heat)
        }
        return out
    }

    var duration: TimeInterval { Self.seconds }

    mutating func apply(_ input: MiniInput, from player: PlayerID, elapsed: TimeInterval) throws {
        guard order.contains(player) else { throw GameError("You're not in this minigame") }
        guard case let .answer(index, t) = input else { throw GameError("Tap the popcorn") }
        guard pops.indices.contains(index) else { throw GameError("There's no popcorn there") }
        guard !(tapped[player] ?? []).contains(index) else { throw GameError("You already got that one") }
        let pop = pops[index]
        guard t >= pop.at - Self.earlySlack, t <= pop.at + pop.life + Self.lateSlack else {
            throw GameError("That one isn't up right now")
        }
        tapped[player, default: []].append(index)
    }

    mutating func remove(_ player: PlayerID) {
        order.removeAll { $0 == player }
        tapped[player] = nil
    }

    func isFinished(elapsed: TimeInterval) -> Bool { false }

    func tally(_ player: PlayerID) -> (good: Int, burnt: Int) {
        let mine = tapped[player] ?? []
        let burnt = mine.filter { pops[$0].burnt }.count
        return (mine.count - burnt, burnt)
    }

    func outcomes() -> [PlayerID: MiniOutcome] {
        var out: [PlayerID: MiniOutcome] = [:]
        for id in order {
            let (good, burnt) = tally(id)
            let score = good - burnt
            var detail = good == 1 ? "1 popped" : "\(good) popped"
            if burnt > 0 { detail += ", \(burnt) burnt" }
            out[id] = MiniOutcome(score: Double(score), detail: detail, failed: score <= 0)
        }
        return out
    }

    public struct View: Codable, Sendable, Equatable {
        public var pops: [Pop]
        public var players: [PlayerID]
        /// Each of `players`' score so far (fluffy minus burnt).
        public var scores: [Int]
        enum CodingKeys: String, CodingKey { case pops = "k", players = "p", scores = "s" }
    }

    func view(elapsed: TimeInterval, final: Bool) -> MiniView {
        .popcornPop(View(pops: pops, players: order, scores: order.map { let t = tally($0); return t.good - t.burnt }))
    }

    func privateView(for player: PlayerID) -> MiniPrivate? {
        let t = tally(player)
        return MiniPrivate(picks: tapped[player] ?? [], value: Double(t.good - t.burnt), done: false)
    }
}
