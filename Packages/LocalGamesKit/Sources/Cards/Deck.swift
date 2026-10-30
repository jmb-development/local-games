import Foundation
import GameCore

/// An ordered pile of cards. `cards[0]` is the **top** of the deck; `draw()` takes from the top.
///
/// Keep a `Deck` inside your game `State` and shuffle it with the state's `GameRNG` so games stay
/// deterministic and Codable. Encodes compactly as `{"cards":["AS","10H",…]}`.
public struct Deck: Codable, Equatable, Hashable, Sendable {
    /// The cards, top first.
    public private(set) var cards: [Card]

    /// Creates a deck from cards listed top first.
    public init(cards: [Card] = []) {
        self.cards = cards
    }

    /// A fresh, unshuffled 52-card deck in `Card.all` order (2♣ on top, A♠ at the bottom).
    public static func standard52() -> Deck {
        Deck(cards: Card.all)
    }

    /// A fresh 52-card deck shuffled with `rng`.
    public static func shuffled52(using rng: inout GameRNG) -> Deck {
        var deck = standard52()
        deck.shuffle(using: &rng)
        return deck
    }

    /// Number of cards left.
    public var count: Int { cards.count }

    /// True when no cards are left.
    public var isEmpty: Bool { cards.isEmpty }

    /// The top card without removing it.
    public var top: Card? { cards.first }

    /// True if the deck holds `card`.
    public func contains(_ card: Card) -> Bool { cards.contains(card) }

    /// Shuffles in place with the deterministic game RNG (Fisher–Yates).
    public mutating func shuffle(using rng: inout GameRNG) {
        rng.shuffle(&cards)
    }

    /// Returns a shuffled copy.
    public func shuffled(using rng: inout GameRNG) -> Deck {
        var copy = self
        copy.shuffle(using: &rng)
        return copy
    }

    /// Removes and returns the top card, or nil if the deck is empty.
    @discardableResult
    public mutating func draw() -> Card? {
        cards.isEmpty ? nil : cards.removeFirst()
    }

    /// Removes and returns up to `n` cards from the top, in draw order. Returns fewer if the deck runs out
    /// (check `count` first when a short draw matters). Negative `n` draws nothing.
    public mutating func draw(_ n: Int) -> [Card] {
        let k = Swift.max(0, Swift.min(n, cards.count))
        let drawn = Array(cards.prefix(k))
        cards.removeFirst(k)
        return drawn
    }

    /// Deals `cardsEach` cards to each of `hands` hands round-robin (hand 0 gets the 1st, (hands+1)th, …
    /// card drawn). Stops early if the deck runs out, so later hands may be one card short.
    /// Always returns exactly `max(hands, 0)` arrays.
    public mutating func deal(hands: Int, cardsEach: Int) -> [[Card]] {
        let handCount = Swift.max(0, hands)
        var result = Array(repeating: [Card](), count: handCount)
        guard handCount > 0, cardsEach > 0 else { return result }
        for _ in 0..<cardsEach {
            for h in 0..<handCount {
                guard let card = draw() else { return result }
                result[h].append(card)
            }
        }
        return result
    }

    /// Deals the whole deck round-robin into `hands` hands (earlier hands get the extra cards when the
    /// count does not divide evenly). The deck is empty afterwards unless `hands` ≤ 0, in which case nothing
    /// is dealt and `[]` is returned.
    public mutating func dealAll(hands: Int) -> [[Card]] {
        let handCount = Swift.max(0, hands)
        var result = Array(repeating: [Card](), count: handCount)
        guard handCount > 0 else { return result }
        var h = 0
        while let card = draw() {
            result[h].append(card)
            h = (h + 1) % handCount
        }
        return result
    }

    /// Puts cards on top of the deck; `cards[0]` becomes the new top card.
    public mutating func addToTop(_ newCards: [Card]) {
        cards.insert(contentsOf: newCards, at: 0)
    }

    /// Puts cards at the bottom of the deck (e.g. a discard pile being recycled before a shuffle).
    public mutating func addToBottom(_ newCards: [Card]) {
        cards.append(contentsOf: newCards)
    }

    /// Removes the first copy of `card` from anywhere in the deck. Returns false if it was not there.
    @discardableResult
    public mutating func remove(_ card: Card) -> Bool {
        guard let i = cards.firstIndex(of: card) else { return false }
        cards.remove(at: i)
        return true
    }

    /// Removes every card. Returns what was removed (top first).
    @discardableResult
    public mutating func removeAll() -> [Card] {
        defer { cards.removeAll() }
        return cards
    }
}
