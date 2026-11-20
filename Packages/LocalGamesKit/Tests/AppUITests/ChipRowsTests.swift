import XCTest
import Foundation
@testable import AppUI

final class ChipRowsTests: XCTestCase {
    /// Six perk chips about as wide as the ones on the Splat Pack scoreboard wrap inside a 400 pt row.
    func testChipsWrapInsideTheRow() {
        let sizes = [150, 120, 120, 140, 150, 140].map { CGSize(width: $0, height: 24) }
        let out = ChipRows.arrange(sizes: sizes, width: 400, spacing: 4, lineSpacing: 4)
        XCTAssertLessThanOrEqual(out.size.width, 400)
        for f in out.frames { XCTAssertLessThanOrEqual(f.maxX, 400) }
        XCTAssertEqual(out.frames[0].minY, 0)
        XCTAssertEqual(out.frames[3].minX, 0, "the fourth chip starts a new row")
        XCTAssertEqual(out.frames[5].minX, 0, "and the sixth a third")
        XCTAssertEqual(out.size.height, 24 * 3 + 4 * 2)
    }

    func testAChipWiderThanTheRowGetsTheRowsWidth() {
        let out = ChipRows.arrange(sizes: [CGSize(width: 50, height: 20), CGSize(width: 500, height: 20)],
                                   width: 300, spacing: 4, lineSpacing: 2) { _ in CGSize(width: 290, height: 40) }
        XCTAssertEqual(out.frames[1], CGRect(x: 0, y: 22, width: 290, height: 40))
        XCTAssertEqual(out.size.height, 62)
    }
}
