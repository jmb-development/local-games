import XCTest
import Foundation
@testable import Cards

final class CardHandPlanTests: XCTestCase {
    func testShortHandKeepsPreferredSizeInOneRow() {
        let plan = CardHandPlan(count: 7, preferredWidth: 92, minimumWidth: 50, availableWidth: 337, allowsTwoRows: true)
        XCTAssertEqual(plan.rows, 1)
        XCTAssertEqual(plan.cardWidth, 92)
        XCTAssertFalse(plan.needsScrolling)
        XCTAssertEqual(plan.backRowCount, 7)
        XCTAssertEqual(plan.rowOffset, 0)
        XCTAssertEqual(plan.contentHeight, CardSize(width: 92).height)
    }

    func testMediumHandShrinksALittleBeforeSplitting() {
        // 13 cards on an SE-width hand: one row of slightly smaller cards.
        let plan = CardHandPlan(count: 13, preferredWidth: 62, minimumWidth: 44, availableWidth: 328, allowsTwoRows: true)
        XCTAssertEqual(plan.rows, 1)
        XCTAssertLessThan(plan.cardWidth, 62)
        XCTAssertGreaterThanOrEqual(plan.cardWidth, 62 * CardHandPlan.singleRowShrink)
        XCTAssertFalse(plan.needsScrolling)
    }

    func testLongHandSplitsIntoTwoRowsOnASmallPhone() {
        // Two-player Cheat: 26 cards on the narrowest phone.
        let plan = CardHandPlan(count: 26, preferredWidth: 62, minimumWidth: 44, availableWidth: 328, allowsTwoRows: true)
        XCTAssertEqual(plan.rows, 2)
        XCTAssertEqual(plan.backRowCount, 13)
        XCTAssertEqual(plan.count(inRow: 0), 13)
        XCTAssertEqual(plan.count(inRow: 1), 13)
        XCTAssertGreaterThanOrEqual(plan.cardWidth, 44)
        XCTAssertFalse(plan.needsScrolling, "two rows of 13 fit without scrolling")
        XCTAssertLessThanOrEqual(plan.contentWidth, 328.5)
        XCTAssertGreaterThan(plan.rowOffset, 0)
        XCTAssertEqual(plan.contentHeight, plan.cardHeight + plan.rowOffset)
        // Every card in the back row shows at least its corner index above the front row.
        XCTAssertGreaterThanOrEqual(plan.rowOffset, CardSize(width: plan.cardWidth).indexFontSize * 1.8)
    }

    func testTwoRowsNeverUseCardsWiderThanTheCap() {
        let plan = CardHandPlan(count: 14, preferredWidth: 92, minimumWidth: 50, availableWidth: 337, allowsTwoRows: true)
        XCTAssertEqual(plan.rows, 2)
        XCTAssertLessThanOrEqual(plan.cardWidth, CardHandPlan.twoRowMaximumWidth)
    }

    func testOddHandPutsTheExtraCardInTheBackRowAndCentresTheFront() {
        let plan = CardHandPlan(count: 21, preferredWidth: 62, minimumWidth: 44, availableWidth: 328, allowsTwoRows: true)
        XCTAssertEqual(plan.rows, 2)
        XCTAssertEqual(plan.backRowCount, 11)
        XCTAssertEqual(plan.count(inRow: 1), 10)
        XCTAssertEqual(plan.position(of: 10).row, 0)
        XCTAssertEqual(plan.position(of: 11).row, 1)
        XCTAssertEqual(plan.position(of: 11).column, 0)
        // The shorter front row is centred: half a step in from the back row's first card.
        XCTAssertEqual(plan.x(of: 11) - plan.x(of: 0), plan.step / 2, accuracy: 0.001)
        XCTAssertEqual(plan.x(of: 0), 0, accuracy: 0.001)
    }

    func testWithoutTwoRowsALongHandShrinksToTheMinimumThenScrolls() {
        let plan = CardHandPlan(count: 26, preferredWidth: 62, minimumWidth: 44, availableWidth: 328)
        XCTAssertEqual(plan.rows, 1)
        XCTAssertEqual(plan.cardWidth, 44)
        XCTAssertTrue(plan.needsScrolling)
    }

    func testNoMinimumMeansTheOldBehaviour() {
        // HandView's use: fixed size, tighter overlap, then scroll.
        let plan = CardHandPlan(count: 9, preferredWidth: 60, minimumWidth: 60, availableWidth: 300)
        let old = CardFanLayout(cardWidth: 60, count: 9, availableWidth: 300)
        XCTAssertEqual(plan.cardWidth, 60)
        XCTAssertEqual(plan.step, old.step, accuracy: 0.001)
        XCTAssertEqual(plan.needsScrolling, old.needsScrolling)
    }

    func testDegenerateInputsStayFinite() {
        for room in [CGFloat.nan, -10, 0, .infinity] {
            let plan = CardHandPlan(count: 12, preferredWidth: 62, minimumWidth: 44, availableWidth: room,
                                    allowsTwoRows: true)
            XCTAssertTrue(plan.cardWidth.isFinite)
            XCTAssertTrue(plan.step.isFinite)
            XCTAssertTrue(plan.contentWidth.isFinite)
        }
        let empty = CardHandPlan(count: 0, preferredWidth: 62, minimumWidth: 44, availableWidth: 300)
        XCTAssertEqual(empty.contentHeight, 0)
        let one = CardHandPlan(count: 1, preferredWidth: 62, minimumWidth: 44, availableWidth: 10)
        XCTAssertEqual(one.cardWidth, 62)
    }

    func testArcIsSymmetricAndGentle() {
        let n = 9
        let h: CGFloat = 87
        let middle = CardFanArc.pose(column: 4, count: n, cardHeight: h)
        XCTAssertEqual(middle.angle, 0, accuracy: 0.0001)
        XCTAssertEqual(middle.drop, 0, accuracy: 0.0001)
        let left = CardFanArc.pose(column: 0, count: n, cardHeight: h)
        let right = CardFanArc.pose(column: n - 1, count: n, cardHeight: h)
        XCTAssertEqual(left.angle, -right.angle, accuracy: 0.0001)
        XCTAssertEqual(left.drop, right.drop, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(abs(left.angle), CardFanArc.maxAngle)
        XCTAssertLessThan(left.angle, 0, "the left end tilts left")
        XCTAssertLessThanOrEqual(left.drop, h * CardFanArc.maxDropFraction)
        XCTAssertEqual(CardFanArc.maxDrop(count: n, cardHeight: h), left.drop, accuracy: 0.0001)
        // A pair barely curves; a single card not at all.
        XCTAssertLessThan(abs(CardFanArc.pose(column: 0, count: 2, cardHeight: h).angle), 1)
        XCTAssertEqual(CardFanArc.pose(column: 0, count: 1, cardHeight: h).angle, 0)
    }

    func testPileScatterIsRepeatableBoundedAndVaried() {
        var angles = Set<Int>()
        for position in 1...40 {
            let a = CardPileScatter.pose(position: position, cardWidth: 80)
            let b = CardPileScatter.pose(position: position, cardWidth: 80)
            XCTAssertEqual(a.angle, b.angle)
            XCTAssertEqual(a.dx, b.dx)
            XCTAssertLessThanOrEqual(abs(a.angle), CardPileScatter.maxAngle)
            XCTAssertLessThanOrEqual(abs(a.dx), 80 * CardPileScatter.maxNudge + 0.001)
            XCTAssertLessThanOrEqual(abs(a.dy), 80 * CardPileScatter.maxNudge + 0.001)
            angles.insert(Int(a.angle.rounded()))
        }
        XCTAssertGreaterThan(angles.count, 8, "cards lie at many different angles")
    }
}
