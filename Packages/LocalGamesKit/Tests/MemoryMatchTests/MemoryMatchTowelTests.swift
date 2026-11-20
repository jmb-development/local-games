import XCTest
import AppUI
@testable import MemoryMatch

/// The tea towel under the grid (`MemoryMatchPresentation.towelSize`): it fills the space on a phone, as it always
/// has, and hugs the grid plus its margin on an iPad, where the cards stop at `maxCardSide`.
final class MemoryMatchTowelTests: XCTestCase {
    private let spacing = 8.0, marginX = 24.0, marginY = 28.0

    private func towel(_ width: Double, _ height: Double, _ columns: Int, _ rows: Int,
                       _ device: DeviceKind) -> (width: Double, height: Double) {
        MemoryMatchPresentation.towelSize(width: width, height: height, columns: columns, rows: rows,
                                          spacing: spacing, marginX: marginX, marginY: marginY, device: device)
    }

    func testPhoneTowelFillsTheSpace() {
        for (w, h) in [(382.0, 560.0), (424.0, 700.0), (1000.0, 800.0)] {
            let t = towel(w, h, 4, 4, .phone)
            XCTAssertEqual(t.width, w)
            XCTAssertEqual(t.height, h)
        }
    }

    func testIPadTowelHugsTheCappedGrid() {
        // A 4 x 4 grid in a 1000 x 800 space: cards capped at 180, so the grid is 744 square.
        let t = towel(1000, 800, 4, 4, .pad)
        XCTAssertEqual(t.width, 744 + marginX)
        XCTAssertEqual(t.height, 744 + marginY)
        // Laid out on the towel, the grid gets the same cards.
        XCTAssertEqual(MemoryMatchPresentation.cardSide(width: t.width - marginX, height: t.height - marginY,
                                                        columns: 4, rows: 4, spacing: spacing),
                       MemoryMatchPresentation.maxCardSide)
    }

    func testIPadTowelHugsAGridBoundByOneSide() {
        // 5 x 6 in 736 x 928: 136 pt cards, bound by the width, so the towel only shrinks in height.
        let t = towel(736, 928, 5, 6, .pad)
        XCTAssertEqual(t.width, 736)
        XCTAssertEqual(t.height, 136 * 6 + 8 * 5 + marginY)
        XCTAssertEqual(MemoryMatchPresentation.cardSide(width: t.width - marginX, height: t.height - marginY,
                                                        columns: 5, rows: 6, spacing: spacing), 136)
    }

    func testDegenerateSpacesFallBackToTheWholeSpace() {
        let none = towel(10, 10, 4, 4, .pad)
        XCTAssertEqual(none.width, 10)
        XCTAssertEqual(none.height, 10)
        let noColumns = towel(800, 800, 0, 4, .pad)
        XCTAssertEqual(noColumns.width, 800)
        XCTAssertEqual(noColumns.height, 800)
    }
}
