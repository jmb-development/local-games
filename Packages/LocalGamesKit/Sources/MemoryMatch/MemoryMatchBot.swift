import Foundation
import GameCore

/// Computer player for Memory Match. It watches every flip at the table (its own and everyone else's), like a
/// player paying attention, and remembers what it saw with a memory whose quality is set by `skill`:
///
/// - **Noticing:** each card seen face up is only memorised with some chance (58% at level 0, always at expert).
/// - **Capacity:** it holds at most a few cards (2 at level 0, the whole grid at expert); the oldest go first.
/// - **Forgetting:** after every completed turn each remembered card may slip away (30% at level 0, never at
///   expert).
/// - **Slips:** now and then it flips a random card even though it knew better (25% at level 0, never at expert).
///
/// On its turn it takes a pair it remembers, otherwise turns up a card it hasn't seen and, when the second card's
/// partner is remembered, takes it. Only the public view is read: face-down cards carry no picture.
public struct MemoryMatchBot: GameBot {
    public typealias Game = MemoryMatch

    public let me: PlayerID
    public let skill: BotSkill
    private var rng: GameRNG
    /// Remembered face-down cards: index to picture.
    private(set) var memory: [Int: String] = [:]
    /// Indices in the order they were memorised (oldest first), for the capacity limit.
    private var memoryOrder: [Int] = []
    /// `PublicView.moves` when memory last aged.
    private var seenMoves: Int?
    /// Face-up cards already looked at (so a card showing over several view changes is "seen" once).
    private var noticed: Set<Int> = []

    public init(me: PlayerID, skill: BotSkill, seed: UInt64) {
        self.me = me
        self.skill = skill
        self.rng = GameRNG(seed: seed)
    }

    /// Chance to memorise a card it sees.
    public var noticeChance: Double { skill.scaled(weakest: 0.58, strongest: 1) }
    /// Most cards it can hold in mind at once.
    public var capacity: Int { skill.scaled(weakest: 2, strongest: 30) }
    /// Chance that each remembered card is forgotten after a completed turn.
    public var forgetChance: Double { skill.scaled(weakest: 0.30, strongest: 0) }
    /// Chance of flipping a random card instead of the sensible one.
    public var slipChance: Double { skill.scaled(weakest: Self.slipAtLevelZero, strongest: 0) }
    static let slipAtLevelZero = 0.25

    public mutating func act(_ context: BotContext<MemoryMatch>) -> BotDecision<MemoryMatch.Action> {
        let view = context.publicView
        observe(view)
        guard view.currentPlayer == me, !view.isComplete else { return .wait }
        // A mismatch is showing: wait for it to flip back (unless we're the only one left and may skip it).
        guard !view.pendingFlipBack || view.canSkipFlipBack else { return .wait }

        // Cards that may be flipped: not matched, and not the first card of this turn (a pending mismatch turns
        // back over first, so both of its cards count as face down again).
        let firstUp: Int? = view.pendingFlipBack ? nil : view.cells.indices.first { view.cells[$0].faceUp }
        let candidates = view.cells.indices.filter { view.cells[$0].matchedBy == nil && $0 != firstUp }
        guard !candidates.isEmpty else { return .wait }
        let unknown = candidates.filter { memory[$0] == nil }

        if let first = firstUp, let symbol = view.cells[first].symbol {
            // Second card: its partner if remembered, otherwise a card not seen yet.
            if let partner = candidates.first(where: { memory[$0] == symbol }),
               !slips() {
                return .play(.flip(partner), after: BotThinkTime.delay(BotThinkTime.obvious, using: &rng))
            }
            let pick = pickUnknown(unknown, otherwise: candidates)
            return .play(.flip(pick), after: BotThinkTime.delay(using: &rng, weight: 0.45))
        }

        // First card: one half of a remembered pair, otherwise a fresh card.
        if let pair = knownPair(among: candidates), !slips() {
            return .play(.flip(pair), after: BotThinkTime.delay(using: &rng, weight: 0.3))
        }
        let pick = pickUnknown(unknown, otherwise: candidates)
        return .play(.flip(pick), after: BotThinkTime.delay(using: &rng, weight: 0.55))
    }

    // MARK: - Memory

    /// Learns face-up cards, drops matched ones and ages memory once per completed turn.
    private mutating func observe(_ view: MemoryMatch.PublicView) {
        if let last = seenMoves, view.moves > last, forgetChance > 0 {
            for _ in last..<min(view.moves, last + 4) {
                for index in memoryOrder where Double.random(in: 0..<1, using: &rng) < forgetChance {
                    forget(index)
                }
            }
        }
        seenMoves = view.moves
        for (index, cell) in view.cells.enumerated() {
            if cell.matchedBy != nil {
                forget(index)
                noticed.remove(index)
            } else if cell.faceUp, let symbol = cell.symbol {
                guard noticed.insert(index).inserted else { continue }
                if memory[index] == symbol { continue }
                if Double.random(in: 0..<1, using: &rng) < noticeChance { remember(index, symbol) }
            } else {
                noticed.remove(index)
            }
        }
    }

    private mutating func remember(_ index: Int, _ symbol: String) {
        forget(index)
        memory[index] = symbol
        memoryOrder.append(index)
        while memoryOrder.count > max(1, capacity) { forget(memoryOrder[0]) }
    }

    private mutating func forget(_ index: Int) {
        guard memory.removeValue(forKey: index) != nil else { return }
        memoryOrder.removeAll { $0 == index }
    }

    /// One card of a remembered pair among `candidates` (the most recently learned pair first).
    private func knownPair(among candidates: [Int]) -> Int? {
        let open = Set(candidates)
        for index in memoryOrder.reversed() where open.contains(index) {
            if let symbol = memory[index],
               candidates.contains(where: { $0 != index && memory[$0] == symbol }) { return index }
        }
        return nil
    }

    private mutating func slips() -> Bool {
        skill.blunders(&rng, weakest: Self.slipAtLevelZero, strongest: 0)
    }

    private mutating func pickUnknown(_ unknown: [Int], otherwise all: [Int]) -> Int {
        rng.element(of: unknown.isEmpty ? all : unknown) ?? all[0]
    }
}

extension MemoryMatch: BotPlayable {
    public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> MemoryMatchBot {
        MemoryMatchBot(me: me, skill: skill, seed: seed)
    }

    /// One opponent by default: with three bots the person gets about one turn in four and mostly watches.
    public static var botSupport: BotSupport {
        BotSupport.standard(for: info, defaultOpponents: 1) ?? BotSupport(opponents: 1...1, defaultOpponents: 1)
    }
}
