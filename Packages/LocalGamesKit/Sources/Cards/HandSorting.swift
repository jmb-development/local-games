import Foundation

// MARK: - Sorting, grouping and queries on any sequence of cards

public extension Sequence where Element == Card {
    /// Cards sorted by rank, then suit. Aces are high unless `aceLow` is true; `descending` reverses the order.
    func sortedByRank(aceLow: Bool = false, descending: Bool = false) -> [Card] {
        func key(_ card: Card) -> Int {
            let rank = (aceLow && card.rank == .ace) ? 1 : card.rank.rawValue
            return rank * 4 + card.suit.index
        }
        return sorted { descending ? key($0) > key($1) : key($0) < key($1) }
    }

    /// Cards grouped by suit in `suitOrder` (default `Suit.displayOrder`: ♠ ♥ ♣ ♦, so colours alternate),
    /// ascending rank within each suit (`descending` reverses the ranks only). Suits missing from
    /// `suitOrder` go last, in natural order.
    func sortedBySuit(_ suitOrder: [Suit] = Suit.displayOrder, descending: Bool = false) -> [Card] {
        func suitKey(_ suit: Suit) -> Int {
            suitOrder.firstIndex(of: suit) ?? (suitOrder.count + suit.index)
        }
        return sorted { a, b in
            if a.suit != b.suit { return suitKey(a.suit) < suitKey(b.suit) }
            return descending ? a.rank > b.rank : a.rank < b.rank
        }
    }

    /// Cards bucketed by rank (each bucket keeps the input order).
    func groupedByRank() -> [Rank: [Card]] {
        Dictionary(grouping: self, by: \.rank)
    }

    /// Cards bucketed by suit (each bucket keeps the input order).
    func groupedBySuit() -> [Suit: [Card]] {
        Dictionary(grouping: self, by: \.suit)
    }

    /// How many cards of each rank are present (ranks with zero cards are absent).
    func rankCounts() -> [Rank: Int] {
        var counts: [Rank: Int] = [:]
        for card in self { counts[card.rank, default: 0] += 1 }
        return counts
    }

    /// Number of cards with this rank.
    func count(of rank: Rank) -> Int {
        reduce(0) { $0 + ($1.rank == rank ? 1 : 0) }
    }

    /// Number of cards with this suit.
    func count(of suit: Suit) -> Int {
        reduce(0) { $0 + ($1.suit == suit ? 1 : 0) }
    }

    /// The cards with this rank, in input order.
    func cards(of rank: Rank) -> [Card] {
        filter { $0.rank == rank }
    }

    /// The cards with this suit, in input order.
    func cards(of suit: Suit) -> [Card] {
        filter { $0.suit == suit }
    }

    /// True if any card has this rank.
    func contains(rank: Rank) -> Bool {
        contains { $0.rank == rank }
    }

    /// True if any card has this suit.
    func contains(suit: Suit) -> Bool {
        contains { $0.suit == suit }
    }

    /// True if there is at least one card and every card has the same rank (e.g. a legal Cheat claim).
    var allSameRank: Bool {
        var iterator = makeIterator()
        guard let first = iterator.next() else { return false }
        while let card = iterator.next() {
            if card.rank != first.rank { return false }
        }
        return true
    }

    /// True if there is at least one card and every card has the same suit.
    var allSameSuit: Bool {
        var iterator = makeIterator()
        guard let first = iterator.next() else { return false }
        while let card = iterator.next() {
            if card.suit != first.suit { return false }
        }
        return true
    }

    /// Space-separated descriptions, e.g. "A♠ 10♥ 2♣".
    var cardsDescription: String {
        map(\.description).joined(separator: " ")
    }

    /// Space-separated codes, e.g. "AS 10H 2C" (parse back with `Card.parseList`).
    var cardCodes: String {
        map(\.code).joined(separator: " ")
    }
}

// MARK: - Removing and multiset containment on arrays

public extension Array where Element == Card {
    /// A copy without the first occurrence of `card` (unchanged if absent).
    func removing(_ card: Card) -> [Card] {
        var copy = self
        copy.remove(card)
        return copy
    }

    /// A copy with one occurrence removed for each card in `cards` (multiset difference). Cards that are not
    /// present are ignored.
    func removing<S: Sequence>(_ cards: S) -> [Card] where S.Element == Card {
        var copy = self
        for card in cards {
            if let i = copy.firstIndex(of: card) { copy.remove(at: i) }
        }
        return copy
    }

    /// Removes the first occurrence of `card`. Returns false (unchanged) if it is not present.
    @discardableResult
    mutating func remove(_ card: Card) -> Bool {
        guard let i = firstIndex(of: card) else { return false }
        remove(at: i)
        return true
    }

    /// All-or-nothing removal, ideal for reducers ("validate first, mutate second"): if the array contains every
    /// card in `cards` (counting duplicates), removes them and returns true; otherwise changes nothing and
    /// returns false.
    @discardableResult
    mutating func remove(_ cards: [Card]) -> Bool {
        guard containsAll(cards) else { return false }
        self = removing(cards)
        return true
    }

    /// True if this array contains every card in `cards`, counting duplicates (multiset containment).
    /// An empty `cards` is always contained.
    func containsAll<S: Sequence>(_ cards: S) -> Bool where S.Element == Card {
        var available: [Card: Int] = [:]
        for card in self { available[card, default: 0] += 1 }
        for card in cards {
            guard let n = available[card], n > 0 else { return false }
            available[card] = n - 1
        }
        return true
    }

    /// True if no card appears twice.
    var hasUniqueCards: Bool {
        Set(self).count == count
    }
}
