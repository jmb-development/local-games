import Foundation

/// Sorting, grouping, removal and containment helpers for hands (`[Card]`).
///
/// Removal and containment are multiset-aware: `[A♠, A♠].contains(allOf: [A♠, A♠])` is true but
/// `[A♠].contains(allOf: [A♠, A♠])` is false. Reducers should validate with `contains(allOf:)` and then
/// mutate with `remove(_:)`.
public extension Array where Element == Card {

    // MARK: Sorting

    /// Sorted by rank (aces high), then suit, ascending: 2♣ 2♥ 7♦ K♠ A♣.
    var sortedByRank: [Card] { sortedByRank(descending: false) }

    /// Sorted by rank (aces high), then suit. `descending: true` puts the highest card first.
    func sortedByRank(descending: Bool = false) -> [Card] {
        descending ? sorted(by: >) : sorted()
    }

    /// Grouped by suit in `Suit.displayOrder` (♠ ♥ ♣ ♦, alternating colours), each suit sorted by rank
    /// ascending: 3♠ Q♠ 2♥ 9♥ 5♣ A♦.
    var sortedBySuit: [Card] { sortedBySuit(descending: false) }

    /// Grouped by suit in `Suit.displayOrder`; within a suit by rank (highest first when `descending`).
    func sortedBySuit(descending: Bool = false) -> [Card] {
        sorted { a, b in
            if a.suit != b.suit {
                return Suit.displayOrder.firstIndex(of: a.suit)! < Suit.displayOrder.firstIndex(of: b.suit)!
            }
            return descending ? a.rank > b.rank : a.rank < b.rank
        }
    }

    // MARK: Grouping

    /// Groups cards by an arbitrary key, e.g. `hand.grouped(by: \.rank)`. Each group keeps hand order.
    func grouped<Key: Hashable>(by key: (Card) -> Key) -> [Key: [Card]] {
        Dictionary(grouping: self, by: key)
    }

    /// Cards grouped by rank. Each group keeps hand order.
    func groupedByRank() -> [Rank: [Card]] { grouped(by: \.rank) }

    /// Cards grouped by suit. Each group keeps hand order.
    func groupedBySuit() -> [Suit: [Card]] { grouped(by: \.suit) }

    /// Rank groups as an array, largest group first, then highest rank first.
    /// E.g. K♠ 4♥ K♦ 4♣ 9♠ → [[K♠, K♦], [4♥, 4♣], [9♠]].
    func rankGroups() -> [[Card]] {
        groupedByRank().values.sorted { a, b in
            a.count != b.count ? a.count > b.count : a[0].rank > b[0].rank
        }
    }

    // MARK: Filtering and counting

    /// The cards of the given rank, in hand order.
    func cards(of rank: Rank) -> [Card] { filter { $0.rank == rank } }

    /// The cards of the given suit, in hand order.
    func cards(of suit: Suit) -> [Card] { filter { $0.suit == suit } }

    /// How many cards of the given rank.
    func count(of rank: Rank) -> Int { reduce(0) { $0 + ($1.rank == rank ? 1 : 0) } }

    /// How many cards of the given suit.
    func count(of suit: Suit) -> Int { reduce(0) { $0 + ($1.suit == suit ? 1 : 0) } }

    // MARK: Containment

    /// True if any card has this rank.
    func contains(rank: Rank) -> Bool { contains { $0.rank == rank } }

    /// True if any card has this suit.
    func contains(suit: Suit) -> Bool { contains { $0.suit == suit } }

    /// True if this hand holds every card in `other`, counting duplicates (multiset containment).
    func contains(allOf other: [Card]) -> Bool {
        var counts: [Card: Int] = [:]
        for card in self { counts[card, default: 0] += 1 }
        for card in other {
            guard let n = counts[card], n > 0 else { return false }
            counts[card] = n - 1
        }
        return true
    }

    /// True if this hand holds at least one card in `other`.
    func contains(anyOf other: [Card]) -> Bool {
        let set = Set(other)
        return contains { set.contains($0) }
    }

    /// True if no card appears twice.
    var hasUniqueCards: Bool { Set(self).count == count }

    // MARK: Removal

    /// A copy with the first occurrence of `card` removed (unchanged if absent).
    func removing(_ card: Card) -> [Card] {
        var copy = self
        if let i = copy.firstIndex(of: card) { copy.remove(at: i) }
        return copy
    }

    /// A copy with one occurrence of each card in `cards` removed (absent cards are ignored).
    func removing(_ cards: [Card]) -> [Card] {
        var copy = self
        for card in cards {
            if let i = copy.firstIndex(of: card) { copy.remove(at: i) }
        }
        return copy
    }

    /// Removes the first occurrence of `card`. Returns false (and changes nothing) if it is absent.
    @discardableResult
    mutating func remove(_ card: Card) -> Bool {
        guard let i = firstIndex(of: card) else { return false }
        remove(at: i)
        return true
    }

    /// All-or-nothing: removes one occurrence of each card in `cards` if the hand holds all of them and
    /// returns true; otherwise changes nothing and returns false.
    @discardableResult
    mutating func remove(_ cards: [Card]) -> Bool {
        guard contains(allOf: cards) else { return false }
        self = removing(cards)
        return true
    }

    // MARK: Display

    /// Space-separated display form, e.g. "A♠ 10♥ 2♣".
    var displayString: String { map(\.description).joined(separator: " ") }

    /// Space-separated compact codes, e.g. "AS 10H 2C" (parse back with `Card.list(_:)`).
    var codes: String { map(\.code).joined(separator: " ") }
}
