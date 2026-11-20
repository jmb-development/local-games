import XCTest
import AppUI
@testable import Sketch

final class SketchLayoutTests: XCTestCase {
    func testPhonesNeverReachTheStageCap() {
        // The widest iPhone is 440 pt; the cap only ever applies on an iPad or a big window.
        XCTAssertGreaterThan(SketchLayout.stageMaxWidth, 440)
        // On an upright 13-inch iPad the page (stage minus 16 pt gutters) is far bigger than the phone's 528 pt.
        XCTAssertLessThan(SketchLayout.stageMaxWidth, 1032)
    }

    func testRevealPaperKeepsThePhoneSizeOnPhones() {
        // iPhone SE to Pro Max tables, upright, with and without a keyboard.
        for (w, h) in [(375.0, 420.0), (393.0, 560.0), (440.0, 700.0), (440.0, 300.0)] {
            XCTAssertEqual(SketchLayout.revealPaperSide(tableWidth: w, tableHeight: h), 250, "\(w)x\(h)")
        }
        // Split View columns and narrow Stage Manager windows on an iPad are phone-like too.
        XCTAssertEqual(SketchLayout.revealPaperSide(tableWidth: 320, tableHeight: 1100), 250)
        XCTAssertEqual(SketchLayout.revealPaperSide(tableWidth: 599, tableHeight: 900), 250)
    }

    func testRevealPaperGrowsOnAnIPadWithinItsCap() {
        // Upright 13-inch (1032 × 1376 frame): plenty of height, so the cap.
        XCTAssertEqual(SketchLayout.revealPaperSide(tableWidth: 1032, tableHeight: 1130), 420)
        // 13-inch held sideways: a 1032 × 1032 column, about 790 pt of table.
        XCTAssertEqual(SketchLayout.revealPaperSide(tableWidth: 1032, tableHeight: 790), 316)
        // Landscape 11-inch: an 820 × 820 column leaves a short table; never smaller than the phone's.
        XCTAssertEqual(SketchLayout.revealPaperSide(tableWidth: 820, tableHeight: 580), 250)
        // A zero size before the first layout pass.
        XCTAssertEqual(SketchLayout.revealPaperSide(tableWidth: 0, tableHeight: 0), 250)
        XCTAssertEqual(SketchLayout.revealPaperSide(tableWidth: 1032, tableHeight: 0), 250)
    }
}
