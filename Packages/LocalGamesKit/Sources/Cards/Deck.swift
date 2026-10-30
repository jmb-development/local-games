import Foundation
import GameCore

/// An ordered stack of cards. `cards.first` is the **top** of the deck (the next card `draw()` returns).
///
/// Keep a `Deck` in your game `State` together with a `GameRNG`; never put the whole deck in a public view
/// (send `count` instead). Codable as `{"cards":["AS","KD",…]}`.
public struct Deck: Codable, Hashable, Sendable {
    /// The cards from top (`first`) to bottom (`last`).
    public private(set) var cards: [Card]

    /// Creates a deck from cards listed top first.
    public init(cards: [Card] = []) {
        self.cards = cards
    }

    /// A fresh, unshuffled 52-card deck in `Card.all` order (top card is the 2♣).
    public static func standard52() -> Deck {
        Deck(cards: Card.all)
    }

    /// A fresh 52-card deck shuffled with `rng`.
    public static func shuffled(using rng: inout GameRNG) -> Deck {
        var deck = standard52()
        deck.shuffle(using: &rng)
        return deck
    }

    /// Number of cards left.
    public var count: Int { cards.count }

    /// True when no cards are left.
    public var isEmpty: Bool { cards.isEmpty }

    /// The top card without removing it, or nil when empty.
    public var top: Card? { cards.first }

    /// Shuffles in place (Fisher–Yates) with the deterministic game RNG.
    public mutating func shuffle(using rng: inout GameRNG) {
        rng.shuffle(&cards)
    }

    /// Removes and returns the top card, or nil when the deck is empty.
    @discardableResult
    public mutating func draw() -> Card? {
        cards.isEmpty ? nil : cards.removeFirst()
    }

    /// Removes and returns up to `n` cards from the top, in the order they were drawn. Returns fewer than `n`
    /// (possibly none) when the deck runs out; returns `[]` for `n <= 0`.
    @discardableResult
    public mutating func draw(_ n: Int) -> [Card] {
        let k = min(max(n, 0), cards.count)
        let drawn = Array(cards.prefix(k))
        cards.removeFirst(k)
        return drawn
    }

    /// Deals `cardsEach` cards to each of `hands` hands **round-robin** (one card to hand 0, one to hand 1, …,
    /// then round again), like a real dealer. If the deck runs out, dealing stops and later hands may have one
    /// card fewer. Returns `hands` arrays (each in the order received); `[]` if `hands <= 0`.
    public mutating func deal(hands: Int, cardsEach: Int) -> [[Card]] {
        guard hands > 0 else { return [] }
        var result = [[Card]](repeating: [], count: hands)
        let total = min(max(cardsEach, 0) * hands, cards.count)
        for i in 0..<total {
            result[i % hands].append(cards[i])
        }
        cards.removeFirst(total)
        return result
    }

    /// Deals the whole deck round-robin into `hands` hands (earlier hands get the extra cards when it does not
    /// divide evenly). Returns `[]` and leaves the deck untouched if `hands <= 0`.
    public mutating func dealAll(hands: Int) -> [[Card]] {
        guard hands > 0 else { return [] }
        return deal(hands: hands, cardsEach: (cards.count + hands - 1) / hands)
    }

    /// Puts cards on top of the deck; `cards.first` becomes the new top card.
    public mutating func putOnTop(_ newCards: [Card]) {
        cards.insert(contentsOf: newCards, at: 0)
    }

    /// Puts cards on the bottom of the deck, in order (the last element ends up at the very bottom).
    /// Typical use: refill from a discard pile, then `shuffle(using:)`.
    public mutating func putOnBottom(_ newCards: [Card]) {
        cards.append(contentsOf: newCards)
    }

    /// Removes the first occurrence of `card`. Returns false (and changes nothing) if it is not in the deck.
    @discardableResult
    public mutating func remove(_ card: Card) -> Bool {
        guard let i = cards.firstIndex(of: card) else { return false }
        cards.remove(at: i)
        return true
    }

    /// True if the deck holds `card`.
    public func contains(_ card: Card) -> Bool {
        cards.contains(card)
    }
}
