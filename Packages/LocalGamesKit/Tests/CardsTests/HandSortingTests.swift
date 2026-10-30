import XCTest
@testable import Cards

final class HandSortingTests: XCTestCase {
    private let hand = Card.list("9H AS 2C KD 9S 2H QC")!

    func testSortedByRank() {
        XCTAssertEqual(hand.sortedByRank.codes, "2C 2H 9H 9S QC KD AS")
        XCTAssertEqual(hand.sortedByRank().codes, "2C 2H 9H 9S QC KD AS")
        XCTAssertEqual(hand.sortedByRank(descending: true).codes, "AS KD QC 9S 9H 2H 2C")
    }

    func testSortedBySuitAlternatesColours() {
        XCTAssertEqual(hand.sortedBySuit.codes, "9S AS 2H 9H 2C QC KD")
        XCTAssertEqual(hand.sortedBySuit(descending: true).codes, "AS 9S 9H 2H QC 2C KD")
    }

    func testGrouping() {
        let byRank = hand.groupedByRank()
        XCTAssertEqual(byRank[.nine], Card.list("9H 9S")!)
        XCTAssertEqual(byRank[.two], Card.list("2C 2H")!)
        XCTAssertNil(byRank[.five])
        XCTAssertEqual(hand.grouped(by: \.rank), byRank)
        let bySuit = hand.groupedBySuit()
        XCTAssertEqual(bySuit[.clubs], Card.list("2C QC")!)
        XCTAssertEqual(bySuit[.diamonds], Card.list("KD")!)
        XCTAssertEqual(hand.grouped(by: \.isRed)[true]?.count, 3)
        XCTAssertEqual(hand.rankGroups().map { $0[0].rank }, [.nine, .two, .ace, .king, .queen])
    }

    func testFilteringAndCounting() {
        XCTAssertEqual(hand.cards(of: .nine), Card.list("9H 9S")!)
        XCTAssertEqual(hand.cards(of: .hearts), Card.list("9H 2H")!)
        XCTAssertEqual(hand.count(of: .two), 2)
        XCTAssertEqual(hand.count(of: .spades), 2)
        XCTAssertTrue(hand.contains(rank: .queen))
        XCTAssertFalse(hand.contains(rank: .jack))
        XCTAssertTrue(hand.contains(suit: .diamonds))
        XCTAssertFalse(Card.list("AS 2S")!.contains(suit: .hearts))
    }

    func testContainsIsMultisetAware() {
        let a = Card(.ace, .spades)
        XCTAssertTrue(hand.contains(allOf: Card.list("AS 2C")!))
        XCTAssertTrue(hand.contains(allOf: []))
        XCTAssertFalse(hand.contains(allOf: Card.list("AS 3C")!))
        XCTAssertFalse(hand.contains(allOf: [a, a]))
        XCTAssertTrue([a, a].contains(allOf: [a, a]))
        XCTAssertTrue(hand.contains(anyOf: Card.list("3C KD")!))
        XCTAssertFalse(hand.contains(anyOf: Card.list("3C 4D")!))
        XCTAssertTrue(hand.hasUniqueCards)
        XCTAssertFalse([a, a].hasUniqueCards)
    }

    func testRemoving() {
        XCTAssertEqual(hand.removing(Card(.ace, .spades)).codes, "9H 2C KD 9S 2H QC")
        XCTAssertEqual(hand.removing(Card(.three, .spades)), hand)
        XCTAssertEqual(hand.removing(Card.list("9H QC 3D")!).codes, "AS 2C KD 9S 2H")
        let a = Card(.ace, .spades)
        XCTAssertEqual([a, a, a].removing(a), [a, a])
    }

    func testMutatingRemoveIsAllOrNothing() {
        var h = hand
        XCTAssertTrue(h.remove(Card(.king, .diamonds)))
        XCTAssertFalse(h.remove(Card(.king, .diamonds)))
        XCTAssertEqual(h.count, 6)
        XCTAssertFalse(h.remove(Card.list("AS 3C")!), "3C is missing so nothing is removed")
        XCTAssertEqual(h.count, 6)
        XCTAssertTrue(h.remove(Card.list("AS 2C")!))
        XCTAssertEqual(h.codes, "9H 9S 2H QC")
    }

    func testDisplayStrings() {
        XCTAssertEqual(Card.list("AS 10H")!.displayString, "A♠ 10♥")
        XCTAssertEqual(Card.list(hand.codes), hand)
    }
}
