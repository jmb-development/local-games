import XCTest
@testable import AppUI

/// The shell's measured-width rules (`ScreenLayout.columnInset`, `columnWidth`, Home's grids): the identity on
/// phones, a centred column on iPads that the cards fill edge to edge at readable sizes. Widths are real windows in
/// points: iPhones 320 to 440, iPad mini 744 / 1133, 11-inch 834 / 1194 (and 820 / 1180), 13-inch 1032 / 1376, plus
/// Stage Manager and Split View sizes in between.
final class ShellLayoutTests: XCTestCase {
    private let phones: [Double] = [320, 375, 393, 402, 430, 440]
    private let pads: [Double] = [600, 700, 744, 820, 834, 1032, 1133, 1180, 1194, 1376]
    private let gutter = Double(16)
    private let spacing = Double(12)

    func testColumnsAreTheWholeWidthOnPhones() {
        for width in phones + [0] {
            for maxWidth in [ScreenLayout.readableWidth, ScreenLayout.sheetWidth, ScreenLayout.homeWidth] {
                XCTAssertEqual(ScreenLayout.columnInset(width: width, maxWidth: maxWidth), 0)
                XCTAssertEqual(ScreenLayout.columnWidth(width: width, maxWidth: maxWidth), width)
            }
        }
    }

    func testColumnsAreCentredAndInBoundsOnIPads() {
        for width in pads {
            for maxWidth in [ScreenLayout.readableWidth, ScreenLayout.sheetWidth, ScreenLayout.homeWidth] {
                let inset = ScreenLayout.columnInset(width: width, maxWidth: maxWidth)
                let column = ScreenLayout.columnWidth(width: width, maxWidth: maxWidth)
                XCTAssertGreaterThanOrEqual(inset, 0)
                XCTAssertLessThanOrEqual(column, maxWidth)
                // The column and its two equal margins fill the window exactly: centred, nothing off screen.
                XCTAssertEqual(column + 2 * inset, width, accuracy: 0.001, "width \(width) max \(maxWidth)")
            }
        }
    }

    func testHomeUsesMoreOfAnIPadThanTheTextColumn() {
        // Home is a page of cards: on the biggest iPad sideways its margins are narrower than its content, unlike
        // the 640 pt text column that left two empty bands wider than the cards.
        let width = 1376.0
        let inset = ScreenLayout.columnInset(width: width, maxWidth: ScreenLayout.homeWidth)
        XCTAssertLessThan(2 * inset, ScreenLayout.columnWidth(width: width, maxWidth: ScreenLayout.homeWidth))
        XCTAssertGreaterThan(ScreenLayout.homeWidth, ScreenLayout.readableWidth)
        // The Host / Join bar never stretches wider than the column it sits under.
        XCTAssertLessThanOrEqual(ScreenLayout.homeBarWidth, ScreenLayout.homeWidth)
    }

    func testPhonesKeepTheSidewaysFeaturedRow() {
        for width in phones {
            XCTAssertFalse(ScreenLayout.homeIsWide(width: width))
            for accessibility in [false, true] {
                XCTAssertEqual(ScreenLayout.featuredColumns(contentWidth: width, accessibilityText: accessibility),
                               0, "width \(width)")
            }
            // The shelf: one full-width spine per row on a phone, at any text size.
            XCTAssertEqual(ScreenLayout.shelfColumns(contentWidth: width, accessibilityText: false), 1)
            XCTAssertEqual(ScreenLayout.shelfColumns(contentWidth: width, accessibilityText: true), 1)
        }
    }

    func testIPadGridsFillTheColumnWithReadableCards() {
        for width in pads {
            XCTAssertTrue(ScreenLayout.homeIsWide(width: width))
            let column = ScreenLayout.columnWidth(width: width, maxWidth: ScreenLayout.homeWidth)
            let content = column - 2 * gutter
            for accessibility in [false, true] {
                // The shelf widens: more spines across than a phone's one unless big text asks for fewer, and
                // a spine never narrower than about 280 pt (440 at accessibility sizes).
                let count = ScreenLayout.shelfColumns(contentWidth: column, accessibilityText: accessibility)
                XCTAssertGreaterThanOrEqual(count, 1)
                if !accessibility { XCTAssertGreaterThan(count, 1, "width \(width)") }
                let spine = (content - Double(count - 1) * spacing) / Double(count)
                XCTAssertGreaterThanOrEqual(spine, accessibility ? 440 : 270, "width \(width)")

                // Featured: a grid of at least two across (or the sideways row at big text in a narrower column),
                // each card at least the width the sideways row gives a phone's featured card, near enough.
                let featured = ScreenLayout.featuredColumns(contentWidth: column, accessibilityText: accessibility)
                if featured == 0 {
                    XCTAssertTrue(accessibility, "width \(width)")
                    continue
                }
                XCTAssertGreaterThanOrEqual(featured, 2)
                let featuredCard = (content - Double(featured - 1) * spacing) / Double(featured)
                XCTAssertGreaterThanOrEqual(featuredCard, accessibility ? 320 : 220, "width \(width)")
            }
        }
    }

    func testSixFeaturedGamesMakeFullRowsOnIPads() {
        // Six featured cards in two or three across: every row full, no lone card on the last row.
        for width in pads {
            let column = ScreenLayout.columnWidth(width: width, maxWidth: ScreenLayout.homeWidth)
            let count = ScreenLayout.featuredColumns(contentWidth: column, accessibilityText: false)
            XCTAssertEqual(6 % count, 0, "width \(width)")
        }
    }
}
