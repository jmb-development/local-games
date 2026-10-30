import XCTest
import Foundation
@testable import Cards

final class CardModelTests: XCTestCase {
    func testSuitBasics() {
        XCTAssertEqual(Suit.allCases.map(\.symbol).joined(), "♣♦♥♠")
        XCTAssertEqual(Suit.allCases.map(\.letter).joined(), "CDHS")
        XCTAssertEqual(Suit.allCases.filter(\.isRed), [.diamonds, .hearts])
        XCTAssertTrue(Suit.spades.isBlack)
        XCTAssertEqual(Suit.allCases.sorted(), [.clubs, .diamonds, .hearts, .spades])
        XCTAssertEqual(Suit(code: "h"), .hearts)
        XCTAssertEqual(Suit(code: "♠"), .spades)
        XCTAssertEqual(Suit(code: "♥\u{FE0F}"), .hearts)
        XCTAssertNil(Suit(code: "X"))
        XCTAssertEqual(Suit.hearts.systemImageName, "suit.heart.fill")
        XCTAssertEqual(Set(Suit.displayOrder), Set(Suit.allCases))
    }

    func testRankBasics() {
        XCTAssertEqual(Rank.allCases.count, 13)
        XCTAssertEqual(Rank.allCases.map(\.rawValue), Array(2...14))
        XCTAssertEqual(Rank.allCases.map(\.short), ["2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K", "A"])
        XCTAssertEqual(Rank.jack.name, "Jack")
        XCTAssertEqual(Rank.six.pluralName, "Sixes")
        XCTAssertEqual(Rank.king.pluralName, "Kings")
        XCTAssertTrue(Rank.two < Rank.ace)
        XCTAssertEqual(Rank.allCases.filter(\.isFace), [.jack, .queen, .king])
        XCTAssertEqual(Rank.ace.next, .two)
        XCTAssertEqual(Rank.two.previous, .ace)
        XCTAssertEqual(Rank.nine.next, .ten)
        XCTAssertEqual(Rank(short: "t"), .ten)
        XCTAssertEqual(Rank(short: "10"), .ten)
        XCTAssertNil(Rank(short: "1"))
        XCTAssertNil(Rank(short: "11"))
        XCTAssertNil(Rank(short: "02"))
    }

    func testParsing() {
        XCTAssertEqual(Card("AS"), Card(rank: .ace, suit: .spades))
        XCTAssertEqual(Card("10H"), Card(.ten, .hearts))
        XCTAssertEqual(Card("Th"), Card(.ten, .hearts))
        XCTAssertEqual(Card("qc"), Card(.queen, .clubs))
        XCTAssertEqual(Card(" 7d\n"), Card(.seven, .diamonds))
        XCTAssertEqual(Card("A♠"), Card(.ace, .spades))
        XCTAssertEqual(Card("10♥"), Card(.ten, .hearts))
        XCTAssertEqual(Card("2C"), Card(.two, .clubs))
        for bad in ["", "A", "S", "1S", "11H", "AX", "ASS", "10", "♠", "ZS", "10HH", "1 0H"] {
            XCTAssertNil(Card(bad), "\"\(bad)\" should not parse")
        }
    }

    func testPrintingAndIdentity() {
        let ace = Card(.ace, .spades), ten = Card(.ten, .hearts)
        XCTAssertEqual(ace.description, "A♠")
        XCTAssertEqual(ten.description, "10♥")
        XCTAssertEqual(ace.id, "AS")
        XCTAssertEqual(ten.id, "10H")
        XCTAssertEqual(ten.code, "10H")
        XCTAssertEqual("\(ace)", "A♠")
        XCTAssertEqual(ace.name, "Ace of Spades")
        XCTAssertTrue(Card(.three, .diamonds).isRed)
        XCTAssertFalse(ace.isRed)
        // Every card's code and description parse back to the same card.
        for card in Card.all {
            XCTAssertEqual(Card(card.code), card)
            XCTAssertEqual(Card(card.description), card)
        }
    }

    func testCodableIsCompactAndRoundTrips() throws {
        let card = Card(.ace, .spades)
        let data = try JSONEncoder().encode(card)
        XCTAssertEqual(String(data: data, encoding: .utf8), "\"AS\"")
        XCTAssertEqual(try JSONDecoder().decode(Card.self, from: data), card)

        let hand = Card.list("AS 10H 2C KD")!
        let handData = try JSONEncoder().encode(hand)
        XCTAssertEqual(String(data: handData, encoding: .utf8), "[\"AS\",\"10H\",\"2C\",\"KD\"]")
        XCTAssertEqual(try JSONDecoder().decode([Card].self, from: handData), hand)

        let all = try JSONDecoder().decode([Card].self, from: JSONEncoder().encode(Card.all))
        XCTAssertEqual(all, Card.all)

        XCTAssertThrowsError(try JSONDecoder().decode(Card.self, from: Data("\"ZZ\"".utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(Card.self, from: Data("14".utf8)))

        struct Holder: Codable, Equatable { var suit: Suit; var rank: Rank; var card: Card? }
        let holder = Holder(suit: .hearts, rank: .queen, card: nil)
        XCTAssertEqual(try JSONDecoder().decode(Holder.self, from: JSONEncoder().encode(holder)), holder)
    }

    func testComparableOrdersByRankThenSuit() {
        XCTAssertLessThan(Card(.two, .spades), Card(.three, .clubs))
        XCTAssertLessThan(Card(.ace, .hearts), Card(.ace, .spades))
        XCTAssertLessThan(Card(.king, .spades), Card(.ace, .clubs))
        XCTAssertFalse(Card(.ace, .spades) < Card(.ace, .spades))
        let sorted = Card.list("AS 2C KH 2S 10D AC")!.sorted()
        XCTAssertEqual(sorted.codes, "2C 2S 10D KH AC AS")
        XCTAssertEqual(Card.all.sorted().first, Card(.two, .clubs))
        XCTAssertEqual(Card.all.sorted().last, Card(.ace, .spades))
    }

    func testAllCardsAndIndex() {
        XCTAssertEqual(Card.all.count, 52)
        XCTAssertEqual(Set(Card.all).count, 52)
        XCTAssertEqual(Set(Card.all.map(\.id)).count, 52)
        for (i, card) in Card.all.enumerated() {
            XCTAssertEqual(card.index, i)
            XCTAssertEqual(Card(index: i), card)
        }
        XCTAssertNil(Card(index: -1))
        XCTAssertNil(Card(index: 52))
        XCTAssertEqual(Card(index: 51), Card(.ace, .spades))
    }

    func testListParsing() {
        XCTAssertEqual(Card.list("AS, kd 10h\tTc"), [Card(.ace, .spades), Card(.king, .diamonds),
                                                    Card(.ten, .hearts), Card(.ten, .clubs)])
        XCTAssertEqual(Card.list(""), [])
        XCTAssertNil(Card.list("AS XX"))
    }
}
