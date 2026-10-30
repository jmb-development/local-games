import XCTest
import Foundation
import GameCore
@testable import Cards

/// Evaluates a space-separated hand like "AS KD 10H".
private func hand(_ s: String, file: StaticString = #filePath, line: UInt = #line) -> PokerHand {
    guard let cards = Card.list(s) else {
        XCTFail("bad test hand \(s)", file: file, line: line)
        return PokerHandEvaluator.evaluate([])
    }
    return PokerHandEvaluator.evaluate(cards)
}

private func ranks(_ s: String) -> [Rank] { s.split(separator: " ").compactMap { Rank(short: String($0)) } }

final class PokerHandCategoryTests: XCTestCase {
    func testHighCard() {
        let h = hand("AS KD 9H 7C 3D")
        XCTAssertEqual(h.category, .highCard)
        XCTAssertEqual(h.tiebreakers, ranks("A K 9 7 3"))
        XCTAssertEqual(h.name, "High Card, Ace")
    }

    func testPair() {
        let h = hand("6S AD 9C 6H 2D")
        XCTAssertEqual(h.category, .pair)
        XCTAssertEqual(h.tiebreakers, ranks("6 A 9 2"))
        XCTAssertEqual(h.name, "Pair of Sixes")
        XCTAssertEqual(h.cards.codes, "6S 6H AD 9C 2D", "pair first, then kickers high to low")
    }

    func testTwoPair() {
        let h = hand("10D KS 4S KH 10C")
        XCTAssertEqual(h.category, .twoPair)
        XCTAssertEqual(h.tiebreakers, ranks("K 10 4"))
        XCTAssertEqual(h.name, "Two Pair, Kings and Tens")
    }

    func testThreeOfAKind() {
        let h = hand("QS 7C QH 2S QD")
        XCTAssertEqual(h.category, .threeOfAKind)
        XCTAssertEqual(h.tiebreakers, ranks("Q 7 2"))
        XCTAssertEqual(h.name, "Three of a Kind, Queens")
    }

    func testStraight() {
        let h = hand("5S 8H 9S 7D 6C")
        XCTAssertEqual(h.category, .straight)
        XCTAssertEqual(h.tiebreakers, [.nine])
        XCTAssertEqual(h.name, "Straight, Nine high")
        XCTAssertEqual(h.cards.map(\.rank), ranks("9 8 7 6 5"))
        XCTAssertEqual(hand("AS KH QD JC 10S").tiebreakers, [.ace], "Broadway")
    }

    func testWheelStraightIsFiveHigh() {
        let h = hand("AS 2H 3D 4C 5S")
        XCTAssertEqual(h.category, .straight)
        XCTAssertEqual(h.tiebreakers, [.five])
        XCTAssertEqual(h.name, "Straight, Five high")
        XCTAssertEqual(h.cards.codes, "5S 4C 3D 2H AS")
        XCTAssertLessThan(h, hand("2S 3H 4D 5C 6S"), "the wheel is the lowest straight")
        XCTAssertGreaterThan(h, hand("AS AH AD KC QS"), "but still beats trips")
        XCTAssertEqual(hand("QS KH AD 2C 3S").category, .highCard, "no wrap-around straights")
    }

    func testFlush() {
        let h = hand("AH 4H JH 2H 8H")
        XCTAssertEqual(h.category, .flush)
        XCTAssertEqual(h.tiebreakers, ranks("A J 8 4 2"))
        XCTAssertEqual(h.name, "Flush, Ace high")
    }

    func testFullHouse() {
        let h = hand("10C KS 10S KH KD")
        XCTAssertEqual(h.category, .fullHouse)
        XCTAssertEqual(h.tiebreakers, [.king, .ten])
        XCTAssertEqual(h.name, "Full House, Kings over Tens")
        XCTAssertEqual(h.cards.map(\.rank), ranks("K K K 10 10"))
    }

    func testFourOfAKind() {
        let h = hand("9S 2S 9H 9D 9C")
        XCTAssertEqual(h.category, .fourOfAKind)
        XCTAssertEqual(h.tiebreakers, [.nine, .two])
        XCTAssertEqual(h.name, "Four of a Kind, Nines")
    }

    func testStraightFlushAndSteelWheel() {
        let h = hand("9H 8H 7H 6H 5H")
        XCTAssertEqual(h.category, .straightFlush)
        XCTAssertEqual(h.name, "Straight Flush, Nine high")
        let steel = hand("AD 2D 3D 4D 5D")
        XCTAssertEqual(steel.category, .straightFlush)
        XCTAssertEqual(steel.tiebreakers, [.five])
        XCTAssertLessThan(steel, h)
        XCTAssertGreaterThan(steel, hand("AS AH AD AC KS"))
    }

    func testRoyalFlushIsTopStraightFlush() {
        let royal = hand("AS KS QS JS 10S")
        XCTAssertEqual(royal.category, .royalFlush)
        XCTAssertEqual(royal.name, "Royal Flush")
        XCTAssertGreaterThan(royal, hand("KH QH JH 10H 9H"))
        XCTAssertEqual(royal, hand("AD KD QD JD 10D"), "royal flushes tie")
    }

    func testCategoriesOrderStrictly() {
        let ladder = ["AS KD 9H 7C 3D", "6S 6H AD 9C 2D", "KS KH 10D 10C 4S", "QS QH QD 7C 2S",
                      "9S 8H 7D 6C 5S", "AH JH 8H 4H 2H", "KS KH KD 10C 10S", "9S 9H 9D 9C 2S",
                      "9H 8H 7H 6H 5H", "AS KS QS JS 10S"].map { hand($0) }
        XCTAssertEqual(ladder.map(\.category), PokerHandCategory.allCases)
        for i in 1..<ladder.count { XCTAssertLessThan(ladder[i - 1], ladder[i]) }
        XCTAssertEqual(ladder.reversed().sorted(), ladder)
        XCTAssertEqual(PokerHandCategory.allCases.map(\.name).last, "Royal Flush")
    }
}

final class PokerHandComparisonTests: XCTestCase {
    func testIdenticalStrengthTiesRegardlessOfSuits() {
        let a = hand("AS KD 9H 7C 3D"), b = hand("AH KC 9S 7D 3C")
        XCTAssertEqual(a, b)
        XCTAssertFalse(a < b)
        XCTAssertFalse(b < a)
        XCTAssertEqual(Set([a, b]).count, 1, "hash matches equality")
        XCTAssertNotEqual(a.cards, b.cards)
    }

    func testPairKickers() {
        XCTAssertGreaterThan(hand("AS AH KD 7C 2S"), hand("AD AC QH JS 10D"))
        XCTAssertGreaterThan(hand("AS AH KD QC 5S"), hand("AD AC KH QS 4D"), "third kicker decides")
        XCTAssertGreaterThan(hand("3S 3H 4D 5C 7S"), hand("2S 2H AD KC QS"), "pair rank beats kickers")
    }

    func testTwoPairComparisons() {
        XCTAssertLessThan(hand("KS KH 10D 10C 4S"), hand("KD KC 10H 10S 5D"), "kicker")
        XCTAssertGreaterThan(hand("KS KH 10D 10C 2S"), hand("KD KC 9H 9S AD"), "second pair")
        XCTAssertGreaterThan(hand("AS AH 3D 3C 2S"), hand("KD KC QH QS JD"), "top pair")
    }

    func testFlushComparesAllFiveCards() {
        XCTAssertGreaterThan(hand("AH JH 8H 4H 3H"), hand("AS JS 8S 4S 2S"))
        XCTAssertGreaterThan(hand("KH QH 9H 4H 3H"), hand("KS JS 10S 8S 7S"))
    }

    func testHighCardComparesAllFiveCards() {
        XCTAssertGreaterThan(hand("AS KD 9H 7C 3D"), hand("AH KC 9S 7D 2C"))
        XCTAssertLessThan(hand("KS QD JH 9C 8D"), hand("AS 2D 3H 4C 6D"))
    }

    func testFullHouseTripsDecideThenPair() {
        XCTAssertGreaterThan(hand("KS KH KD 2C 2S"), hand("QS QH QD AC AS"))
        XCTAssertGreaterThan(hand("4S 4H 4D 3C 3S"), hand("4S 4H 4D 2C 2S"))
    }

    func testQuadsAndTripsKickers() {
        XCTAssertGreaterThan(hand("9S 9H 9D 9C KS"), hand("9S 9H 9D 9C QS"))
        XCTAssertGreaterThan(hand("7S 7H 7D AC 2S"), hand("7S 7H 7D KC QS"))
    }

    func testCodableRoundTrip() throws {
        let h = hand("10C KS 10S KH KD 2C 3D")
        let decoded = try GameCoding.decode(PokerHand.self, from: GameCoding.encode(h))
        XCTAssertEqual(decoded, h)
        XCTAssertEqual(decoded.cards, h.cards)
        XCTAssertEqual(decoded.name, h.name)
    }
}

final class PokerBestOfSevenTests: XCTestCase {
    func testFlushBeatsStraightInSeven() {
        let h = hand("2H 5H 9H JH 3H 4C 6D")
        XCTAssertEqual(h.category, .flush)
        XCTAssertEqual(h.tiebreakers, ranks("J 9 5 3 2"))
        XCTAssertTrue(h.cards.allSatisfy { $0.suit == .hearts })
    }

    func testTwoTripsMakeAFullHouse() {
        let h = hand("7C KS 7S KH 2D KD 7H")
        XCTAssertEqual(h.category, .fullHouse)
        XCTAssertEqual(h.name, "Full House, Kings over Sevens")
        XCTAssertEqual(h.cards.count, 5)
    }

    func testThreePairsUseBestTwoAndBestKicker() {
        let h = hand("AS AH 9D 9C 4S 4H 3D")
        XCTAssertEqual(h.category, .twoPair)
        XCTAssertEqual(h.tiebreakers, ranks("A 9 4"), "kicker comes from the third pair")
    }

    func testLongRunUsesHighestStraight() {
        XCTAssertEqual(hand("4S 5H 6D 7C 8S 9H 2D").tiebreakers, [.nine])
        XCTAssertEqual(hand("AS 2H 3D 4C 5S 6H KD").tiebreakers, [.six], "six-high beats the wheel")
        XCTAssertEqual(hand("AS 2H 3D 4C 5S 5H 5D").category, .straight, "wheel beats trips")
    }

    func testQuadsTakeBestKickerFromBoard() {
        let h = hand("9S 2S 9H KH 9D 3D 9C")
        XCTAssertEqual(h.tiebreakers, [.nine, .king])
        XCTAssertEqual(hand("9S 9H 9D 9C KS KH KD").tiebreakers, [.nine, .king])
    }

    func testStraightFlushBeatsTripsAndFlushInSeven() {
        let h = hand("8H 7H 6H 5H 4H 8S 8D")
        XCTAssertEqual(h.category, .straightFlush)
        XCTAssertEqual(h.tiebreakers, [.eight])
        let higher = hand("3H 4H 5H 6H 7H 8H 2H")
        XCTAssertEqual(higher.tiebreakers, [.eight], "highest of several straight flushes")
        XCTAssertEqual(hand("AS KS QS JS 10S 9S 8S").category, .royalFlush)
    }

    func testPairPicksThreeBestKickers() {
        let h = hand("2S 2H 9D JC 4S KH 7D")
        XCTAssertEqual(h.tiebreakers, ranks("2 K J 9"))
        XCTAssertEqual(h.cards.count, 5)
    }

    func testSixCards() {
        let h = hand("AS KS QS JS 9S 10D")
        XCTAssertEqual(h.category, .flush, "flush beats the Broadway straight")
        XCTAssertEqual(h.tiebreakers, ranks("A K Q J 9"))
    }

    func testBoardPlaysSplitsThePot() {
        let board = "AS KS QS JS 10S"
        let p1 = hand(board + " 2H 3D"), p2 = hand(board + " AH AD")
        XCTAssertEqual(p1, p2)
        let winners = PokerHandEvaluator.winners(["ava": Card.list(board + " 2H 3D")!,
                                                  "ben": Card.list(board + " AH AD")!])
        XCTAssertEqual(winners, ["ava", "ben"])
    }

    func testWinners() {
        let board = "KH 8D 4C 2S 9H"
        let hands: [String: [Card]] = [
            "ava": Card.list(board + " KS 3D")!,  // pair of kings
            "ben": Card.list(board + " 8S 8C")!,  // trips
            "cleo": Card.list(board + " AH QH")!, // ace high
        ]
        XCTAssertEqual(PokerHandEvaluator.winners(hands), ["ben"])
        XCTAssertEqual(PokerHandEvaluator.winners([String: [Card]]()), [])
        let tied: [Int: [Card]] = [1: Card.list(board + " KS 3D")!, 2: Card.list(board + " KC 3H")!,
                                   3: Card.list(board + " KD 3C")!]
        XCTAssertEqual(PokerHandEvaluator.winners(tied), [1, 2, 3], "board kickers play")
    }

    func testPartialAndEmptyHands() {
        let pocket = hand("AS AH")
        XCTAssertEqual(pocket.category, .pair)
        XCTAssertEqual(pocket.name, "Pair of Aces")
        XCTAssertEqual(pocket.cards.count, 2)
        XCTAssertEqual(hand("AS KH").category, .highCard)
        XCTAssertEqual(hand("AS KS QS JS").category, .highCard, "four to a royal is nothing yet")
        let empty = PokerHandEvaluator.evaluate([])
        XCTAssertEqual(empty.category, .highCard)
        XCTAssertTrue(empty.cards.isEmpty)
        XCTAssertEqual(empty.name, "High Card")
        XCTAssertLessThan(empty, hand("2S"))
    }
}
