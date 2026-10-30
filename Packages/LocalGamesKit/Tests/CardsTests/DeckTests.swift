import XCTest
import Foundation
import GameCore
@testable import Cards

final class DeckTests: XCTestCase {
    func testStandardDeckHas52UniqueCards() {
        let deck = Deck.standard52()
        XCTAssertEqual(deck.count, 52)
        XCTAssertFalse(deck.isEmpty)
        XCTAssertEqual(Set(deck.cards).count, 52)
        XCTAssertEqual(deck.cards, Card.all)
        XCTAssertEqual(deck.top, Card(.two, .clubs))
        for suit in Suit.allCases { XCTAssertEqual(deck.cards.count(of: suit), 13) }
        for rank in Rank.allCases { XCTAssertEqual(deck.cards.count(of: rank), 4) }
    }

    func testDrawTakesFromTop() {
        var deck = Deck(cards: Card.list("AS KH 3D")!)
        XCTAssertEqual(deck.draw(), Card(.ace, .spades))
        XCTAssertEqual(deck.count, 2)
        XCTAssertEqual(deck.draw(5), Card.list("KH 3D")!)
        XCTAssertTrue(deck.isEmpty)
        XCTAssertNil(deck.draw())
        XCTAssertEqual(deck.draw(3), [])
        var full = Deck.standard52()
        XCTAssertEqual(full.draw(0), [])
        XCTAssertEqual(full.draw(-2), [])
        XCTAssertEqual(full.draw(3), Array(Card.all.prefix(3)))
        XCTAssertEqual(full.count, 49)
    }

    func testDealRoundRobin() {
        var deck = Deck.standard52()
        let hands = deck.deal(hands: 4, cardsEach: 5)
        XCTAssertEqual(hands.count, 4)
        XCTAssertEqual(hands.map(\.count), [5, 5, 5, 5])
        XCTAssertEqual(deck.count, 32)
        for h in 0..<4 {
            XCTAssertEqual(hands[h], (0..<5).map { Card.all[$0 * 4 + h] }, "hand \(h) gets every 4th card")
        }
        XCTAssertEqual(Set(hands.flatMap { $0 }).count, 20)
        XCTAssertEqual(deck.top, Card.all[20])
    }

    func testDealStopsWhenDeckRunsOut() {
        var deck = Deck(cards: Card.list("2C 3C 4C 5C 6C")!)
        let hands = deck.deal(hands: 3, cardsEach: 2)
        XCTAssertEqual(hands.map(\.count), [2, 2, 1])
        XCTAssertEqual(hands[0], Card.list("2C 5C")!)
        XCTAssertEqual(hands[2], Card.list("4C")!)
        XCTAssertTrue(deck.isEmpty)

        var other = Deck.standard52()
        XCTAssertEqual(other.deal(hands: 0, cardsEach: 5), [])
        XCTAssertEqual(other.deal(hands: 2, cardsEach: 0), [[], []])
        XCTAssertEqual(other.count, 52)
    }

    func testDealAll() {
        var deck = Deck.standard52()
        let hands = deck.dealAll(hands: 5)
        XCTAssertEqual(hands.map(\.count), [11, 11, 10, 10, 10])
        XCTAssertTrue(deck.isEmpty)
        XCTAssertEqual(Set(hands.flatMap { $0 }), Set(Card.all))
        var deck2 = Deck.standard52()
        XCTAssertEqual(deck2.dealAll(hands: 0), [])
        XCTAssertEqual(deck2.count, 52)
    }

    func testShuffleIsDeterministicPermutation() {
        var rngA = GameRNG(seed: 7), rngB = GameRNG(seed: 7), rngC = GameRNG(seed: 8)
        var a = Deck.standard52(), b = Deck.standard52(), c = Deck.standard52()
        a.shuffle(using: &rngA)
        b.shuffle(using: &rngB)
        c.shuffle(using: &rngC)
        XCTAssertEqual(a, b, "same seed, same order")
        XCTAssertNotEqual(a, c, "different seed, different order")
        XCTAssertNotEqual(a.cards, Card.all)
        XCTAssertEqual(Set(a.cards), Set(Card.all))
        XCTAssertEqual(a.count, 52)

        // The RNG keeps advancing, so a second shuffle differs from the first.
        var again = Deck.standard52()
        again.shuffle(using: &rngA)
        XCTAssertNotEqual(again, a)

        var rngD = GameRNG(seed: 7)
        XCTAssertEqual(Deck.shuffled52(using: &rngD), a)
        var rngE = GameRNG(seed: 7)
        XCTAssertEqual(Deck.standard52().shuffled(using: &rngE), a)
    }

    func testCodableRoundTripAndEquatable() throws {
        var rng = GameRNG(seed: 3)
        var deck = Deck.shuffled52(using: &rng)
        _ = deck.draw(10)
        let decoded = try GameCoding.decode(Deck.self, from: GameCoding.encode(deck))
        XCTAssertEqual(decoded, deck)
        let json = String(data: try JSONEncoder().encode(Deck(cards: Card.list("AS 10H")!)), encoding: .utf8)
        XCTAssertEqual(json, "{\"cards\":[\"AS\",\"10H\"]}")
    }

    func testAddRemoveAndContains() {
        var deck = Deck(cards: Card.list("2C 3C")!)
        deck.addToTop(Card.list("AS KS")!)
        XCTAssertEqual(deck.cards.codes, "AS KS 2C 3C")
        deck.addToBottom(Card.list("4D")!)
        XCTAssertEqual(deck.cards.codes, "AS KS 2C 3C 4D")
        XCTAssertTrue(deck.contains(Card(.king, .spades)))
        XCTAssertTrue(deck.remove(Card(.king, .spades)))
        XCTAssertFalse(deck.remove(Card(.king, .spades)))
        XCTAssertFalse(deck.contains(Card(.king, .spades)))
        XCTAssertEqual(deck.removeAll().codes, "AS 2C 3C 4D")
        XCTAssertTrue(deck.isEmpty)
    }
}
