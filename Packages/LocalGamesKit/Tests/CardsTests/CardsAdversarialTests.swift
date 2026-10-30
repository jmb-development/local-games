import XCTest
import Foundation
import GameCore
@testable import Cards

/// Reviewer's edge-case tests: malformed input, non-finite geometry, duplicate cards, very large hands.
final class CardsAdversarialTests: XCTestCase {

    // MARK: Parsing

    func testCardParsingRejectsInteriorWhitespace() {
        // "ignoring surrounding whitespace" must not mean "ignoring whitespace inside the code".
        for bad in ["A S", "A\tS", "Q\u{00A0}C", "10 H", "1 0H", "T  h"] {
            XCTAssertNil(Card(bad), "\"\(bad)\" should not parse")
        }
        XCTAssertEqual(Card("\t AS \n"), Card(.ace, .spades), "surrounding whitespace is still fine")
        XCTAssertThrowsError(try JSONDecoder().decode(Card.self, from: Data("\"A S\"".utf8)))
    }

    func testCardListSplitsOnAnyWhitespace() {
        let expected = [Card(.ace, .spades), Card(.king, .diamonds), Card(.ten, .hearts)]
        XCTAssertEqual(Card.list("AS\r\nKD\r\n10H"), expected, "CRLF is a single Character in Swift")
        XCTAssertEqual(Card.list("AS\u{00A0}KD\u{2003}10H"), expected, "non-breaking and em spaces")
        XCTAssertEqual(Card.list("AS,,KD , 10H,"), expected)
        XCTAssertEqual(Card.list("   "), [])
    }

    func testParsingOddUnicodeAndCase() {
        XCTAssertEqual(Card("10♥\u{FE0F}"), Card(.ten, .hearts))
        XCTAssertEqual(Card("a♠\u{FE0E}"), Card(.ace, .spades))
        XCTAssertEqual(Card("K♤"), Card(.king, .spades))
        for bad in ["♠A", "AS\u{301}", "ＡＳ", "+5H", "010H", "0H", "\u{0}AS"] {
            XCTAssertNil(Card(bad), "\"\(bad)\" should not parse")
        }
        XCTAssertNil(Suit(code: ""))
        XCTAssertNil(Suit(code: "hearts"))
        XCTAssertNil(Rank(short: ""))
        XCTAssertNil(Rank(short: "1 0"))
    }

    func testDecodingRejectsWrongTypesAndRanges() {
        let decoder = JSONDecoder()
        XCTAssertThrowsError(try decoder.decode(Rank.self, from: Data("1".utf8)))
        XCTAssertThrowsError(try decoder.decode(Rank.self, from: Data("15".utf8)))
        XCTAssertThrowsError(try decoder.decode(Suit.self, from: Data("\"Hearts\"".utf8)))
        XCTAssertThrowsError(try decoder.decode(Deck.self, from: Data("{\"cards\":[\"AS\",\"ZZ\"]}".utf8)))
        XCTAssertThrowsError(try decoder.decode(Deck.self, from: Data("{}".utf8)))
        XCTAssertThrowsError(try decoder.decode(PokerHand.self, from: Data(
            "{\"category\":42,\"tiebreakers\":[],\"cards\":[]}".utf8)))
    }

    // MARK: Layout geometry

    func testCardSizeNeverProducesNonFiniteMetrics() {
        for w in [CGFloat.nan, .infinity, -.infinity, -50, 0] {
            let s = CardSize(width: w)
            for metric in [s.width, s.height, s.cornerRadius, s.indexFontSize, s.centerFontSize, s.inset] {
                XCTAssertTrue(metric.isFinite && metric > 0, "width \(w) gave metric \(metric)")
            }
            XCTAssertEqual(s.width, 16, "width \(w) falls back to the drawable minimum")
        }
    }

    func testFanLayoutNeverProducesNonFiniteSteps() {
        let widths: [CGFloat] = [.nan, .infinity, -.infinity, -100, 0, 1e9]
        for available in widths {
            for count in [0, 1, 2, 13, 52] {
                let layout = CardFanLayout(cardWidth: 62, count: count, availableWidth: available)
                XCTAssertTrue(layout.step.isFinite && layout.step > 0, "available \(available) count \(count)")
                XCTAssertTrue(layout.contentWidth.isFinite, "available \(available) count \(count)")
                XCTAssertTrue(layout.spacing.isFinite)
                XCTAssertGreaterThanOrEqual(layout.step, 62 * CardFanLayout.minimumVisibleFraction - 0.001)
            }
        }
        for bad in [CGFloat.nan, .infinity, -10] {
            let layout = CardFanLayout(cardWidth: bad, count: 5, availableWidth: 300)
            XCTAssertTrue(layout.step.isFinite, "cardWidth \(bad)")
            XCTAssertTrue(layout.contentWidth.isFinite, "cardWidth \(bad)")
            XCTAssertTrue(layout.spacing.isFinite, "cardWidth \(bad)")
        }
    }

    func testFanIdentitiesAreUniqueEvenWithDuplicateCards() {
        let a = Card(.ace, .spades), k = Card(.king, .hearts)
        let ids = CardFanLayout.identities(for: [a, k, a, a, k])
        XCTAssertEqual(ids.count, 5)
        XCTAssertEqual(Set(ids).count, 5, "ForEach must never see a repeated ID")
        XCTAssertEqual(ids[0], a.id, "a unique card keeps its plain card ID")
        XCTAssertEqual(ids[1], k.id)
        XCTAssertEqual(CardFanLayout.identities(for: Card.all), Card.all.map(\.id))
        XCTAssertEqual(CardFanLayout.identities(for: []), [])
    }

    // MARK: Deck

    func testDeckDealingExtremes() {
        var deck = Deck.standard52()
        let hands = deck.deal(hands: 2, cardsEach: Int.max)
        XCTAssertEqual(hands.map(\.count), [26, 26], "huge cardsEach just empties the deck")
        XCTAssertTrue(deck.isEmpty)
        XCTAssertEqual(deck.deal(hands: 3, cardsEach: 2), [[], [], []], "dealing from an empty deck")
        var full = Deck.standard52()
        XCTAssertEqual(full.deal(hands: 3, cardsEach: -1), [[], [], []])
        XCTAssertEqual(full.deal(hands: -4, cardsEach: 3), [])
        XCTAssertEqual(full.dealAll(hands: -1), [])
        XCTAssertEqual(full.draw(Int.min), [])
        XCTAssertEqual(full.count, 52)
        let many = full.dealAll(hands: 60)
        XCTAssertEqual(many.count, 60)
        XCTAssertEqual(many.prefix(52).map(\.count), Array(repeating: 1, count: 52))
        XCTAssertEqual(many.suffix(8).map(\.count), Array(repeating: 0, count: 8))
    }

    func testDeckOperationsOnEmptyDeck() {
        var deck = Deck()
        XCTAssertNil(deck.top)
        XCTAssertNil(deck.draw())
        XCTAssertFalse(deck.remove(Card(.ace, .spades)))
        XCTAssertEqual(deck.removeAll(), [])
        var rng = GameRNG(seed: 1)
        deck.shuffle(using: &rng)
        XCTAssertTrue(deck.isEmpty)
        deck.addToTop([])
        deck.addToBottom([])
        XCTAssertTrue(deck.isEmpty)
    }

    func testRecycledDiscardPileShufflesDeterministically() {
        // Crazy Eights pattern: keep the top discard, shuffle the rest back under the draw pile.
        var rng1 = GameRNG(seed: 11), rng2 = GameRNG(seed: 11)
        var a = Deck(cards: Card.list("2C 3C")!), b = a
        let discards = Card.list("4D 5D 6D 7D 8D")!
        a.addToBottom(Deck(cards: discards).shuffled(using: &rng1).cards)
        b.addToBottom(Deck(cards: discards).shuffled(using: &rng2).cards)
        XCTAssertEqual(a, b)
        XCTAssertEqual(Array(a.cards.prefix(2)), Card.list("2C 3C")!)
    }

    // MARK: Hand helpers

    func testHandHelpersOnEmptyAndDuplicateHands() {
        let empty: [Card] = []
        XCTAssertEqual(empty.rankGroups(), [])
        XCTAssertEqual(empty.sortedBySuit, [])
        XCTAssertEqual(empty.displayString, "")
        XCTAssertEqual(empty.codes, "")
        XCTAssertTrue(empty.contains(allOf: []))
        XCTAssertFalse(empty.contains(anyOf: []))
        var h = Card.list("AS AS KD")!
        XCTAssertTrue(h.remove([]), "removing nothing succeeds")
        XCTAssertEqual(h.count, 3)
        XCTAssertFalse(h.remove(Card.list("AS AS AS")!), "only two copies")
        XCTAssertEqual(h.count, 3)
        XCTAssertTrue(h.remove(Card.list("AS AS")!))
        XCTAssertEqual(h, [Card(.king, .diamonds)])
        XCTAssertEqual(Card.list("AS AS 2C")!.rankGroups().map(\.count), [2, 1])
    }

    // MARK: Poker evaluator

    func testDuplicateCardsNeverTrapAndOnlyUseGivenCards() {
        var rng = GameRNG(seed: 5)
        for i in 0..<2000 {
            // Two decks mixed: duplicates are likely.
            var deck = Deck(cards: Card.all + Card.all)
            deck.shuffle(using: &rng)
            let cards = deck.draw(1 + i % 12)
            let h = PokerHandEvaluator.evaluate(cards)
            XCTAssertLessThanOrEqual(h.cards.count, 5)
            XCTAssertEqual(h.cards.count, Swift.min(5, cards.count), "\(cards.codes) -> \(h.cards.codes)")
            XCTAssertTrue(cards.contains(allOf: h.cards), "\(h.cards.codes) ⊄ \(cards.codes)")
            XCTAssertFalse(h.name.isEmpty)
        }
        XCTAssertEqual(PokerHandEvaluator.evaluate(Array(repeating: Card(.ace, .spades), count: 7)).category,
                       .fourOfAKind)
    }

    func testWholeDecksEvaluateToRoyalFlush() {
        XCTAssertEqual(PokerHandEvaluator.evaluate(Card.all).category, .royalFlush)
        XCTAssertEqual(PokerHandEvaluator.evaluate(Card.all + Card.all).category, .royalFlush)
        XCTAssertEqual(PokerHandEvaluator.evaluate(Card.all.filter { $0.rank != .ace }).name,
                       "Straight Flush, King high")
    }

    func testTwoFlushSuitsPickTheStronger() {
        let h = PokerHandEvaluator.evaluate(Card.list("AH 9H 7H 5H 3H KS QS JS 9S 2S")!)
        XCTAssertEqual(h.category, .flush)
        XCTAssertEqual(h.tiebreakers.first, .ace)
        XCTAssertTrue(h.cards.allSatisfy { $0.suit == .hearts })
        let sf = PokerHandEvaluator.evaluate(Card.list("AH KH QH JH 9H 6C 5C 4C 3C 2C")!)
        XCTAssertEqual(sf.category, .straightFlush)
        XCTAssertEqual(sf.tiebreakers, [.six])
    }

    func testPartialHandsCategoriesAndNames() {
        func eval(_ s: String) -> PokerHand { PokerHandEvaluator.evaluate(Card.list(s)!) }
        XCTAssertEqual(eval("AS AH AD AC").name, "Four of a Kind, Aces")
        XCTAssertEqual(eval("AS AH AD").name, "Three of a Kind, Aces")
        XCTAssertEqual(eval("AS AH KD KC").name, "Two Pair, Aces and Kings")
        XCTAssertEqual(eval("7S").name, "High Card, Seven")
        XCTAssertEqual(eval("2S 3S 4S 5S").category, .highCard, "no straights or flushes below five cards")
        // Partial hands order sensibly against each other and against complete hands.
        XCTAssertLessThan(eval("AS AH"), eval("AS AH 2C 3D 4H"))
        XCTAssertLessThan(eval("KS KH KD KC"), eval("AS AH AD AC"))
        XCTAssertLessThan(PokerHandEvaluator.evaluate([]), eval("2S"))
        XCTAssertEqual(PokerHandEvaluator.winners(["folded": [], "in": Card.list("2S 3H")!]), ["in"])
    }

    func testNamesForEveryCategory() {
        let expected: [(String, String)] = [
            ("KS 9D 7H 4C 2D", "High Card, King"),
            ("2S 2H 9D 7C 4S", "Pair of Twos"),
            ("AS AH 6D 6C 4S", "Two Pair, Aces and Sixes"),
            ("3S 3H 3D AC KS", "Three of a Kind, Threes"),
            ("10S JH QD KC AS", "Straight, Ace high"),
            ("2H 5H 7H 9H JH", "Flush, Jack high"),
            ("6S 6H 6D 9C 9S", "Full House, Sixes over Nines"),
            ("5S 5H 5D 5C AS", "Four of a Kind, Fives"),
            ("AC 2C 3C 4C 5C", "Straight Flush, Five high"),
            ("10D JD QD KD AD", "Royal Flush"),
        ]
        for (cards, name) in expected {
            let h = PokerHandEvaluator.evaluate(Card.list(cards)!)
            XCTAssertEqual(h.name, name)
            XCTAssertEqual(h.description, name)
            let decoded = try? GameCoding.decode(PokerHand.self, from: GameCoding.encode(h))
            XCTAssertEqual(decoded?.name, name)
            XCTAssertEqual(decoded?.cards, h.cards)
        }
    }

    /// Larger hands (8–11 cards, e.g. future Omaha-style variants) against the brute-force reference.
    func testLargeHandsMatchBruteForce() {
        var rng = GameRNG(seed: 4242)
        for i in 0..<300 {
            var deck = Deck.shuffled52(using: &rng)
            let cards = deck.draw(8 + i % 4)
            let fast = PokerHandEvaluator.evaluate(cards)
            var best: PokerHand?
            forEachFive(cards) { five in
                let h = PokerHandEvaluator.evaluate(five)
                if best.map({ $0 < h }) ?? true { best = h }
            }
            XCTAssertEqual(fast, best, "\(cards.codes)")
            XCTAssertEqual(PokerHandEvaluator.evaluate(fast.cards), fast, "\(cards.codes)")
            XCTAssertTrue(cards.contains(allOf: fast.cards))
        }
    }

    private func forEachFive(_ cards: [Card], _ body: ([Card]) -> Void) {
        let n = cards.count
        for a in 0..<n { for b in (a + 1)..<n { for c in (b + 1)..<n { for d in (c + 1)..<n {
            for e in (d + 1)..<n { body([cards[a], cards[b], cards[c], cards[d], cards[e]]) }
        } } } }
    }
}
