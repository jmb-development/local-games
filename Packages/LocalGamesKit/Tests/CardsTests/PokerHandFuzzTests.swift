import XCTest
import Foundation
import GameCore
@testable import Cards

/// Independent, deliberately naive reference: classify exactly five cards, then brute-force every
/// 5-card subset. Returns (category raw value, tiebreak rank values).
private enum ReferenceEvaluator {
    static func classify5(_ cards: [Card]) -> (Int, [Int]) {
        let values = cards.map { $0.rank.rawValue }.sorted(by: >)
        let isFlush = Set(cards.map(\.suit)).count == 1
        var straightHigh: Int?
        let unique = Array(Set(values)).sorted(by: >)
        if unique.count == 5 {
            if unique[0] - unique[4] == 4 { straightHigh = unique[0] }
            if unique == [14, 5, 4, 3, 2] { straightHigh = 5 }
        }
        var counts: [Int: Int] = [:]
        for v in values { counts[v, default: 0] += 1 }
        let groups = counts.sorted { a, b in a.value != b.value ? a.value > b.value : a.key > b.key }
        let pattern = groups.map(\.value)
        let ordered = groups.map(\.key)
        if let high = straightHigh, isFlush { return (high == 14 ? 9 : 8, [high]) }
        if pattern == [4, 1] { return (7, ordered) }
        if pattern == [3, 2] { return (6, ordered) }
        if isFlush { return (5, values) }
        if let high = straightHigh { return (4, [high]) }
        if pattern == [3, 1, 1] { return (3, ordered) }
        if pattern == [2, 2, 1] { return (2, ordered) }
        if pattern == [2, 1, 1, 1] { return (1, ordered) }
        return (0, values)
    }

    static func best(_ cards: [Card]) -> (Int, [Int]) {
        var best: (Int, [Int]) = (-1, [])
        let n = cards.count
        for a in 0..<n { for b in (a + 1)..<n { for c in (b + 1)..<n { for d in (c + 1)..<n { for e in (d + 1)..<n {
            let r = classify5([cards[a], cards[b], cards[c], cards[d], cards[e]])
            if r.0 > best.0 || (r.0 == best.0 && best.1.lexicographicallyPrecedes(r.1)) {
                best = r
            }
        } } } } }
        return best
    }
}

final class PokerHandFuzzTests: XCTestCase {
    private func randomHand(_ rng: inout GameRNG, count: Int) -> [Card] {
        var deck = Deck.shuffled52(using: &rng)
        return deck.draw(count)
    }

    func testMatchesBruteForceReferenceOnRandomHands() {
        var rng = GameRNG(seed: 2024)
        for i in 0..<3000 {
            let size = 5 + i % 3 // 5, 6 and 7 cards
            let cards = randomHand(&rng, count: size)
            let fast = PokerHandEvaluator.evaluate(cards)
            let ref = ReferenceEvaluator.best(cards)
            XCTAssertEqual(fast.category.rawValue, ref.0, "category for \(cards.codes)")
            XCTAssertEqual(fast.tiebreakers.map(\.rawValue), ref.1, "tiebreakers for \(cards.codes)")
            if fast.category.rawValue != ref.0 || fast.tiebreakers.map(\.rawValue) != ref.1 { return }
        }
    }

    func testPairwiseOrderingMatchesReference() {
        var rng = GameRNG(seed: 77)
        for _ in 0..<1500 {
            let a = randomHand(&rng, count: 7), b = randomHand(&rng, count: 7)
            let fa = PokerHandEvaluator.evaluate(a), fb = PokerHandEvaluator.evaluate(b)
            let ra = ReferenceEvaluator.best(a), rb = ReferenceEvaluator.best(b)
            let refLess = ra.0 != rb.0 ? ra.0 < rb.0 : ra.1.lexicographicallyPrecedes(rb.1)
            let refEqual = ra.0 == rb.0 && ra.1 == rb.1
            XCTAssertEqual(fa < fb, refLess, "\(a.codes) vs \(b.codes)")
            XCTAssertEqual(fa == fb, refEqual, "\(a.codes) vs \(b.codes)")
        }
    }

    func testSanitySweepNeverCrashesAndUsesOwnCards() {
        var rng = GameRNG(seed: 99)
        var seen = Set<PokerHandCategory>()
        for _ in 0..<20_000 {
            let cards = randomHand(&rng, count: 7)
            let h = PokerHandEvaluator.evaluate(cards)
            XCTAssertEqual(h.cards.count, 5)
            XCTAssertTrue(h.cards.hasUniqueCards)
            XCTAssertTrue(cards.contains(allOf: h.cards), "\(h.cards.codes) ⊄ \(cards.codes)")
            XCTAssertFalse(h.name.isEmpty)
            // The five chosen cards on their own are exactly as strong as the seven.
            XCTAssertEqual(PokerHandEvaluator.evaluate(h.cards), h)
            seen.insert(h.category)
        }
        // 20k random 7-card hands reliably hit every category up to quads.
        for c in PokerHandCategory.allCases where c <= .fourOfAKind {
            XCTAssertTrue(seen.contains(c), "never saw \(c)")
        }
    }

    /// Gold standard: category counts over all C(52,5) = 2,598,960 five-card hands.
    /// ~2 s in a release build but ~35 s in a debug build, so debug runs skip it unless
    /// `CARDS_EXHAUSTIVE=1` is set (`CARDS_EXHAUSTIVE=1 swift test --filter CardsTests`).
    func testExhaustiveFiveCardCategoryCounts() throws {
        #if DEBUG
        guard ProcessInfo.processInfo.environment["CARDS_EXHAUSTIVE"] == "1" else {
            throw XCTSkip("Exhaustive 2.6M-hand check is slow in debug builds; set CARDS_EXHAUSTIVE=1 to run it")
        }
        #endif
        let deck = Card.all
        var counts = [Int](repeating: 0, count: PokerHandCategory.allCases.count)
        var hand = [Card](repeating: deck[0], count: 5)
        for a in 0..<48 { hand[0] = deck[a]
            for b in (a + 1)..<49 { hand[1] = deck[b]
                for c in (b + 1)..<50 { hand[2] = deck[c]
                    for d in (c + 1)..<51 { hand[3] = deck[d]
                        for e in (d + 1)..<52 { hand[4] = deck[e]
                            counts[PokerHandEvaluator.evaluate(hand).category.rawValue] += 1
                        }
                    }
                }
            }
        }
        XCTAssertEqual(counts, [1_302_540, 1_098_240, 123_552, 54_912, 10_200, 5_108, 3_744, 624, 36, 4])
    }
}
