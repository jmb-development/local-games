import Foundation

// MARK: - Category

/// Poker hand categories from weakest to strongest. `royalFlush` is the ace-high straight flush and ranks above
/// every other straight flush.
public enum PokerHandCategory: Int, CaseIterable, Codable, Comparable, Hashable, Sendable, CustomStringConvertible {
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

    /// Orders by strength (`rawValue`).
    public static func < (lhs: PokerHandCategory, rhs: PokerHandCategory) -> Bool { lhs.rawValue < rhs.rawValue }

    /// Same as `name`.
    public var description: String { name }
}

// MARK: - Hand

/// The best five-card poker hand found by `PokerHandEvaluator`.
///
/// **Comparison is by strength only:** `<` compares `category`, then `tiebreakers` lexicographically. `==` means
/// the hands *tie* (split pot) even if their suits differ — compare `cards` if you need card identity.
/// `Hashable` is consistent with that.
///
/// Codable as the array of its five card codes (e.g. `["KS","KH","KD","10C","10S"]`); decoding re-evaluates the
/// cards, so a decoded hand is always internally consistent.
public struct PokerHand: Comparable, Hashable, Codable, Sendable, CustomStringConvertible {
    /// The hand's category.
    public let category: PokerHandCategory
    /// Ranks that decide ties within the category, most significant first:
    /// high card/flush: the 5 ranks; pair: pair + 3 kickers; two pair: high pair, low pair, kicker;
    /// trips: trips + 2 kickers; full house: trips, pair; quads: quads, kicker; straights: the high card only
    /// (five for the A-2-3-4-5 wheel).
    public let tiebreakers: [Rank]
    /// The five cards that make the hand, most significant first (e.g. K K K 10 10; a wheel is 5 4 3 2 A).
    public let cards: [Card]

    init(category: PokerHandCategory, tiebreakers: [Rank], cards: [Card]) {
        self.category = category
        self.tiebreakers = tiebreakers
        self.cards = cards
    }

    /// Human-readable name, e.g. "Full House, Kings over Tens", "Pair of Sixes", "Straight, Five high",
    /// "Royal Flush".
    public var name: String {
        let t = tiebreakers
        guard let first = t.first else { return category.name }
        switch category {
        case .highCard: return "High Card, \(first.name)"
        case .pair: return "Pair of \(first.pluralName)"
        case .twoPair: return "Two Pair, \(first.pluralName) and \(t[1].pluralName)"
        case .threeOfAKind: return "Three of a Kind, \(first.pluralName)"
        case .straight: return "Straight, \(first.name) high"
        case .flush: return "Flush, \(first.name) high"
        case .fullHouse: return "Full House, \(first.pluralName) over \(t[1].pluralName)"
        case .fourOfAKind: return "Four of a Kind, \(first.pluralName)"
        case .straightFlush: return "Straight Flush, \(first.name) high"
        case .royalFlush: return "Royal Flush"
        }
    }

    /// `name` followed by the cards, e.g. "Pair of Sixes (6♠ 6♥ A♦ J♣ 4♣)".
    public var description: String { "\(name) (\(cards.cardsDescription))" }

    /// Hands are equal when they tie (same category and tiebreakers), regardless of suits.
    public static func == (lhs: PokerHand, rhs: PokerHand) -> Bool {
        lhs.category == rhs.category && lhs.tiebreakers == rhs.tiebreakers
    }

    /// Hashes strength only, consistent with `==`.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(category)
        hasher.combine(tiebreakers)
    }

    /// Weaker-than: category first, then tiebreakers lexicographically.
    public static func < (lhs: PokerHand, rhs: PokerHand) -> Bool {
        if lhs.category != rhs.category { return lhs.category < rhs.category }
        return lhs.tiebreakers.lexicographicallyPrecedes(rhs.tiebreakers)
    }

    /// Decodes five card codes and re-evaluates them.
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let cards = try container.decode([Card].self)
        guard cards.count == 5, let hand = PokerHandEvaluator.evaluate(cards) else {
            throw DecodingError.dataCorruptedError(in: container,
                                                   debugDescription: "A poker hand needs 5 distinct cards")
        }
        self = hand
    }

    /// Encodes the five cards as codes.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(cards)
    }
}

// MARK: - Evaluator

/// Finds the best five-card poker hand in 5 or more cards (Hold'em: 2 hole + 5 board = 7).
///
/// Direct, allocation-light algorithm (no combination enumeration), so it is fast for any card count.
public enum PokerHandEvaluator {
    /// The best five-card hand that can be made from `cards`. Returns nil if there are fewer than 5 cards or a
    /// card appears twice. Works for any count ≥ 5 (typically 5, 6 or 7).
    public static func evaluate(_ cards: [Card]) -> PokerHand? {
        guard cards.count >= 5, cards.hasUniqueCards else { return nil }
        return bestHand(cards)
    }

    /// Hold'em convenience: the best hand from hole cards plus board cards (nil if fewer than 5 in total or
    /// a card is duplicated).
    public static func evaluate(hole: [Card], board: [Card]) -> PokerHand? {
        evaluate(hole + board)
    }

    /// Indices of the strongest hands in `hands` (more than one on a tie). Empty if `hands` is empty.
    public static func winningIndices(_ hands: [PokerHand]) -> [Int] {
        guard let best = hands.max() else { return [] }
        return hands.indices.filter { hands[$0] == best }
    }

    /// Core evaluation. Precondition: at least 5 distinct cards.
    static func bestHand(_ input: [Card]) -> PokerHand {
        // Strongest first: rank descending, then suit descending (deterministic choice among equal ranks).
        let sorted = input.sorted(by: >)

        // Suits: straight flushes and flushes.
        var bySuit = [[Card]](repeating: [], count: 4)
        for card in sorted { bySuit[card.suit.index].append(card) }
        var straightFlush: (high: Rank, cards: [Card])?
        var flush: [Card]?
        for suited in bySuit where suited.count >= 5 {
            if let run = bestStraight(in: suited), run.high > (straightFlush?.high ?? .two) {
                straightFlush = run
            }
            let top = Array(suited.prefix(5))
            if let current = flush, !current.map(\.rank).lexicographicallyPrecedes(top.map(\.rank)) { continue }
            flush = top
        }
        if let sf = straightFlush {
            return PokerHand(category: sf.high == .ace ? .royalFlush : .straightFlush,
                             tiebreakers: [sf.high], cards: sf.cards)
        }

        // Rank groups, highest rank first (cards within a group keep suit-descending order).
        var groups: [[Card]] = []
        for card in sorted {
            if let last = groups.last, last[0].rank == card.rank {
                groups[groups.count - 1].append(card)
            } else {
                groups.append([card])
            }
        }
        func kickers(excluding ranks: [Rank], count: Int) -> [Card] {
            Array(sorted.lazy.filter { !ranks.contains($0.rank) }.prefix(count))
        }

        if let quads = groups.first(where: { $0.count >= 4 }) {
            let rank = quads[0].rank
            let kicker = kickers(excluding: [rank], count: 1)
            return PokerHand(category: .fourOfAKind, tiebreakers: [rank] + kicker.map(\.rank),
                             cards: Array(quads.prefix(4)) + kicker)
        }

        let trips = groups.first(where: { $0.count >= 3 })
        if let trips, let pair = groups.first(where: { $0[0].rank != trips[0].rank && $0.count >= 2 }) {
            return PokerHand(category: .fullHouse, tiebreakers: [trips[0].rank, pair[0].rank],
                             cards: Array(trips.prefix(3)) + Array(pair.prefix(2)))
        }

        if let flush {
            return PokerHand(category: .flush, tiebreakers: flush.map(\.rank), cards: flush)
        }

        if let run = bestStraight(in: sorted) {
            return PokerHand(category: .straight, tiebreakers: [run.high], cards: run.cards)
        }

        if let trips {
            let rank = trips[0].rank
            let rest = kickers(excluding: [rank], count: 2)
            return PokerHand(category: .threeOfAKind, tiebreakers: [rank] + rest.map(\.rank),
                             cards: Array(trips.prefix(3)) + rest)
        }

        let pairs = groups.filter { $0.count >= 2 }
        if pairs.count >= 2 {
            let high = pairs[0], low = pairs[1]
            let rest = kickers(excluding: [high[0].rank, low[0].rank], count: 1)
            return PokerHand(category: .twoPair, tiebreakers: [high[0].rank, low[0].rank] + rest.map(\.rank),
                             cards: Array(high.prefix(2)) + Array(low.prefix(2)) + rest)
        }
        if let pair = pairs.first {
            let rest = kickers(excluding: [pair[0].rank], count: 3)
            return PokerHand(category: .pair, tiebreakers: [pair[0].rank] + rest.map(\.rank),
                             cards: Array(pair.prefix(2)) + rest)
        }

        let top = Array(sorted.prefix(5))
        return PokerHand(category: .highCard, tiebreakers: top.map(\.rank), cards: top)
    }

    /// The highest five-card straight in `cards` (which must be sorted strongest first), including the
    /// A-2-3-4-5 wheel (high card five; the ace is listed last).
    static func bestStraight(in cards: [Card]) -> (high: Rank, cards: [Card])? {
        var byValue = [Card?](repeating: nil, count: 15)   // indexed by rank raw value 2...14
        for card in cards where byValue[card.rank.rawValue] == nil {
            byValue[card.rank.rawValue] = card
        }
        for high in stride(from: 14, through: 5, by: -1) {
            var run: [Card] = []
            for value in stride(from: high, through: high - 4, by: -1) {
                guard let card = byValue[value == 1 ? 14 : value] else { break }
                run.append(card)
            }
            if run.count == 5, let rank = Rank(rawValue: high) { return (rank, run) }
        }
        return nil
    }
}

// MARK: - Convenience

public extension Array where Element == Card {
    /// The best five-card poker hand in these cards (nil if fewer than 5 or duplicated cards).
    var bestPokerHand: PokerHand? { PokerHandEvaluator.evaluate(self) }
}
