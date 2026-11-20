import XCTest
@testable import AppUI

/// The shell's measured-width rules (`ScreenLayout.columnInset`, `columnWidth`): the identity on phones, a centred
/// readable column on iPads. Widths are real windows in points.
final class ShellLayoutTests: XCTestCase {
    func testColumnInsetIsZeroOnPhones() {
        // Every iPhone (and a Split View third) is narrower than the column: no extra margin, the whole width.
        for width in [320.0, 375, 402, 440] {
            XCTAssertEqual(ScreenLayout.columnInset(width: width), 0)
            XCTAssertEqual(ScreenLayout.columnWidth(width: width), width)
        }
        XCTAssertEqual(ScreenLayout.columnInset(width: 0), 0)
        XCTAssertEqual(ScreenLayout.columnWidth(width: 0), 0)
    }

    func testColumnInsetCentresTheColumnOnIPads() {
        // 13-inch upright 1032: (1032 - 640) / 2 = 196 each side; sideways 1376: 368.
        XCTAssertEqual(ScreenLayout.columnInset(width: 1032), 196)
        XCTAssertEqual(ScreenLayout.columnInset(width: 1376), 368)
        XCTAssertEqual(ScreenLayout.columnWidth(width: 1376), ScreenLayout.readableWidth)
        // A Stage Manager window just over the column: a small margin.
        XCTAssertEqual(ScreenLayout.columnInset(width: 700), 30)
        // A sheet-width column.
        XCTAssertEqual(ScreenLayout.columnInset(width: 760, maxWidth: ScreenLayout.sheetWidth), 100)
    }

    func testHomeGetsThreeColumnsOnIPadsAndTwoOnPhones() {
        for width in [1032.0, 1376, 1133, 834, 744, 600] {
            XCTAssertEqual(ScreenLayout.homeColumns(contentWidth: ScreenLayout.columnWidth(width: width),
                                                    accessibilityText: false), 3, "width \(width)")
        }
        for width in [375.0, 402, 440, 500] {
            XCTAssertEqual(ScreenLayout.homeColumns(contentWidth: ScreenLayout.columnWidth(width: width),
                                                    accessibilityText: false), 2, "width \(width)")
        }
    }
}
