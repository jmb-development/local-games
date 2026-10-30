import XCTest
import Foundation
@testable import Cards

final class CardLayoutTests: XCTestCase {
    func testPresetsKeepAspectRatioAndGrow() {
        let sizes: [CardSize] = [.small, .medium, .large]
        for s in sizes {
            XCTAssertEqual(s.height, (s.width * 1.4).rounded())
            XCTAssertGreaterThan(s.cornerRadius, 0)
            XCTAssertGreaterThan(s.centerFontSize, s.indexFontSize)
            XCTAssertLessThan(s.indexFontSize * 1.6, s.width, "corner index fits")
        }
        XCTAssertLessThan(CardSize.small.width, CardSize.medium.width)
        XCTAssertLessThan(CardSize.medium.width, CardSize.large.width)
        XCTAssertFalse(CardSize.small.showsBottomIndex)
        XCTAssertTrue(CardSize.large.showsBottomIndex)
        XCTAssertEqual(CardSize(width: 1).width, 16, "clamped to a drawable minimum")
    }

    func testFanUsesPreferredOverlapWhenThereIsRoom() {
        let layout = CardFanLayout(cardWidth: 60, count: 3, availableWidth: 400)
        XCTAssertEqual(layout.step, 60 * CardFanLayout.preferredVisibleFraction, accuracy: 0.001)
        XCTAssertEqual(layout.contentWidth, 60 + 2 * layout.step, accuracy: 0.001)
        XCTAssertFalse(layout.needsScrolling)
        XCTAssertEqual(layout.spacing, layout.step - 60, accuracy: 0.001)
        XCTAssertEqual(layout.offset(at: 2), 2 * layout.step, accuracy: 0.001)
    }

    func testFanTightensToFit() {
        let layout = CardFanLayout(cardWidth: 60, count: 9, availableWidth: 300)
        XCTAssertEqual(layout.contentWidth, 300, accuracy: 0.001)
        XCTAssertFalse(layout.needsScrolling)
        XCTAssertLessThan(layout.step, 60 * CardFanLayout.preferredVisibleFraction)
    }

    func testFanScrollsWhenTooManyCards() {
        let layout = CardFanLayout(cardWidth: 60, count: 26, availableWidth: 300)
        XCTAssertEqual(layout.step, 60 * CardFanLayout.minimumVisibleFraction, accuracy: 0.001)
        XCTAssertTrue(layout.needsScrolling)
        XCTAssertGreaterThan(layout.contentWidth, 300)
    }

    func testFanEdgeCases() {
        XCTAssertEqual(CardFanLayout(cardWidth: 60, count: 0, availableWidth: 300).contentWidth, 0)
        XCTAssertEqual(CardFanLayout(cardWidth: 60, count: 1, availableWidth: 300).contentWidth, 60)
        XCTAssertEqual(CardFanLayout(cardWidth: 60, count: -3, availableWidth: 300).count, 0)
        // Zero width (first layout pass) must not produce NaN or negative steps.
        let zero = CardFanLayout(cardWidth: 60, count: 5, availableWidth: 0)
        XCTAssertFalse(zero.step.isNaN)
        XCTAssertGreaterThan(zero.step, 0)
    }
}
