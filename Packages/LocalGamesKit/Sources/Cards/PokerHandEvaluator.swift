import Foundation

/// Poker hand categories, weakest to strongest. A royal flush is modelled as its own top category
/// (it is the ace-high straight flush).
public enum PokerHandCategory: Int, CaseIterable, Codable, Sendable, Hashable, Comparable, CustomStringConvertible {
    /// Categories from weakest (`highCard`) to strongest (`royalFlush`).
    case highCard = 0, pair, twoPair, threeOfAKind, straight, flush, fullHouse, fourOfAKind, straightFlush, royalFlush

    /// Display name, e.g. "Full House".
    public var name: String {
        switch self {
        case .highCard: return "High Card"
        case .pair: return "Pair"
        case .twoPair: return "Two Pair"
        case .threeOfAKind: return "Three of a Kind"
        case .straight: return "Straight"
        case .flush: return "Flush"
        case .fullHouse: return "Full House"
        case .fourOfAKind: return "Four of a Kind"
        case .straightFlush: return "Straight Flush"
        case .royalFlush: return "Royal Flush"
        }
    }

    /// Orders by strength.
    public static func < (lhs: PokerHandCategory, rhs: PokerHandCategory) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The display name.
    public var description: String { name }
}

/// The value of a poker hand: its category, the ranks that break ties, and the (up to) five cards used.
///
/// **Equality and ordering compare strength only** (category, then `tiebreakers` lexicographically), so two
/// hands that would split a pot are `==` even when their cards differ. Compare `cards` for identity.
public struct PokerHand: Comparable, Hashable, Codable, Sendable, CustomStringConvertible {
    /// The hand's category.
    public let category: PokerHandCategory
    /// Ranks compared after the category, most significant first. Examples: full house `[K, 10]`;
    /// two pair `[K, 10, kicker]`; straight `[high card]` (the wheel A-2-3-4-5 is `[5]`);
    /// flush/high card: all five ranks descending; pair: `[pair, k1, k2, k3]`.
    public let tiebreakers: [Rank]
    /// The cards making the hand, most significant first (e.g. the trips, then the pair). Exactly five when
    /// at least five cards were evaluated. The wheel is ordered 5-4-3-2-A.
    public let cards: [Card]

    init(category: PokerHandCategory, tiebreakers: [Rank], cards: [Card]) {
        self.category = category
        self.tiebreakers = tiebreakers
        self.cards = cards
    }

    /// Human-readable description, e.g. "Full House, Kings over Tens", "Pair of Sixes",
    /// "Straight, Five high", "Royal Flush".
    public var name: String {
        let t = tiebreakers
        func r(_ i: Int) -> Rank? { i < t.count ? t[i] : nil }
        guard let first = r(0) else { return category.name }
        switch category {
        case .highCard: return "High Card, \(first.name)"
        case .pair: return "Pair of \(first.pluralName)"
        case .twoPair:
            guard let second = r(1) else { return category.name }
            return "Two Pair, \(first.pluralName) and \(second.pluralName)"
        case .threeOfAKind: return "Three of a Kind, \(first.pluralName)"
        case .straight: return "Straight, \(first.name) high"
        case .flush: return "Flush, \(first.name) high"
        case .fullHouse:
            guard let second = r(1) else { return category.name }
            return "Full House, \(first.pluralName) over \(second.pluralName)"
        case .fourOfAKind: return "Four of a Kind, \(first.pluralName)"
        case .straightFlush: return "Straight Flush, \(first.name) high"
        case .royalFlush: return "Royal Flush"
        }
    }

    /// The display name.
    public var description: String { name }

    /// Weaker-than, by category then tiebreakers (lexicographic).
    public static func < (lhs: PokerHand, rhs: PokerHand) -> Bool {
        if lhs.category != rhs.category { return lhs.category < rhs.category }
        return lhs.tiebreakers.lexicographicallyPrecedes(rhs.tiebreakers)
    }

    /// Same strength (would split the pot).
    public static func == (lhs: PokerHand, rhs: PokerHand) -> Bool {
        lhs.category == rhs.category && lhs.tiebreakers == rhs.tiebreakers
    }

    /// Hashes strength only, consistent with `==`.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(category)
        hasher.combine(tiebreakers)
    }
}

/// Finds the best five-card poker hand in a set of cards (typically 5, 6 or 7, e.g. Hold'em hole cards +
/// board). Works directly on rank counts and per-suit rank bitmasks instead of trying every 5-card subset,
/// so a 7-card evaluation costs about the same as a 5-card one.
public enum PokerHandEvaluator {
    /// The best hand that can be made from `cards`.
    ///
    /// With fewer than five cards only high card / pair / two pair / trips / quads are possible and the result
    /// holds fewer than five cards (handy for "you have a pair" hints pre-flop). Empty input yields an empty
    /// High Card that loses to everything. Never traps.
    public static func evaluate(_ cards: [Card]) -> PokerHand {
        let sorted = cards.sorted(by: >)
        var counts = [Int](repeating: 0, count: 15)     // indexed by rank raw value 2...14
        var rankBits: UInt16 = 0
        var suitBits = [UInt16](repeating: 0, count: 4) // indexed by Suit.order
        var suitCounts = [Int](repeating: 0, count: 4)
        for card in sorted {
            let r = card.rank.rawValue, s = card.suit.order
            counts[r] += 1
            rankBits |= 1 << r
            suitBits[s] |= 1 << r
            suitCounts[s] += 1
        }

        // Flushes and straight flushes (two flush suits only happen with 10+ cards; keep the best).
        var bestFlush: PokerHand?
        for suit in Suit.allCases where suitCounts[suit.order] >= 5 {
            let candidate: PokerHand
            if let high = straightHigh(suitBits[suit.order]) {
                candidate = PokerHand(category: high == 14 ? .royalFlush : .straightFlush,
                                      tiebreakers: [rank(high)], cards: run(high, suit: suit, in: sorted))
            } else {
                let top = Array(sorted.lazy.filter { $0.suit == suit }.prefix(5))
                candidate = PokerHand(category: .flush, tiebreakers: top.map(\.rank), cards: top)
            }
            if bestFlush.map({ $0 < candidate }) ?? true { bestFlush = candidate }
        }
        if let flush = bestFlush, flush.category >= .straightFlush { return flush }

        // Highest quads, the two highest trips and the two highest pairs.
        var quad = 0, trip1 = 0, trip2 = 0, pair1 = 0, pair2 = 0
        for r in stride(from: 14, through: 2, by: -1) {
            let n = counts[r]
            if n >= 4 && quad == 0 {
                quad = r
            } else if n >= 3 {
                if trip1 == 0 { trip1 = r } else if trip2 == 0 { trip2 = r }
            } else if n == 2 {
                if pair1 == 0 { pair1 = r } else if pair2 == 0 { pair2 = r }
            }
        }

        if quad != 0 {
            return grouped(.fourOfAKind, [(quad, 4)], kickers: 1, from: sorted)
        }
        if trip1 != 0, max(trip2, pair1) != 0 {
            return grouped(.fullHouse, [(trip1, 3), (max(trip2, pair1), 2)], kickers: 0, from: sorted)
        }
        if let flush = bestFlush { return flush }
        if let high = straightHigh(rankBits) {
            return PokerHand(category: .straight, tiebreakers: [rank(high)], cards: run(high, suit: nil, in: sorted))
        }
        if trip1 != 0 { return grouped(.threeOfAKind, [(trip1, 3)], kickers: 2, from: sorted) }
        if pair2 != 0 { return grouped(.twoPair, [(pair1, 2), (pair2, 2)], kickers: 1, from: sorted) }
        if pair1 != 0 { return grouped(.pair, [(pair1, 2)], kickers: 3, from: sorted) }
        let top = Array(sorted.prefix(5))
        return PokerHand(category: .highCard, tiebreakers: top.map(\.rank), cards: top)
    }

    /// The keys whose cards make the strongest hand. More than one key means a split pot.
    /// Returns an empty set for empty input.
    public static func winners<Key: Hashable>(_ hands: [Key: [Card]]) -> Set<Key> {
        let evaluated = hands.mapValues(evaluate)
        guard let best = evaluated.values.max() else { return [] }
        return Set(evaluated.filter { $0.value == best }.keys)
    }

    // MARK: - Helpers

    private static func rank(_ value: Int) -> Rank { Rank(rawValue: value) ?? .two }

    /// High card of the best five-in-a-row in a rank bitmask (bit n = rank n), 5 for the wheel, or nil.
    static func straightHigh(_ bits: UInt16) -> Int? {
        for high in stride(from: 14, through: 6, by: -1) {
            let mask: UInt16 = 0b11111 << UInt16(high - 4)
            if bits & mask == mask { return high }
        }
        let wheel: UInt16 = (1 << 14) | (1 << 5) | (1 << 4) | (1 << 3) | (1 << 2)
        return bits & wheel == wheel ? 5 : nil
    }

    /// The five cards of the straight with this high card (5 means the wheel, ordered 5-4-3-2-A), taking the
    /// highest-suited card of each rank (optionally restricted to one suit). `sorted` is descending.
    private static func run(_ high: Int, suit: Suit?, in sorted: [Card]) -> [Card] {
        let values = high == 5 ? [5, 4, 3, 2, 14] : Array(stride(from: high, through: high - 4, by: -1))
        return values.compactMap { value in
            sorted.first { $0.rank.rawValue == value && (suit == nil || $0.suit == suit) }
        }
    }

    /// A rank-group hand: the given (rank, how many) groups in order, then the best `kickers` other cards.
    private static func grouped(_ category: PokerHandCategory, _ groups: [(rank: Int, count: Int)],
                                kickers: Int, from sorted: [Card]) -> PokerHand {
        var used: [Card] = []
        for group in groups {
            used += sorted.lazy.filter { $0.rank.rawValue == group.rank }.prefix(group.count)
        }
        let rest = sorted.lazy.filter { card in !groups.contains { $0.rank == card.rank.rawValue } }.prefix(kickers)
        used += rest
        return PokerHand(category: category, tiebreakers: groups.map { rank($0.rank) } + rest.map(\.rank),
                         cards: used)
    }
}
