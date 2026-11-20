import XCTest
@testable import WhoSaidIt

/// When the writing stage folds while typing (`WhoSaidIt.compactsWhileTyping`). Sizes are the game's space with
/// the keyboard down.
final class WhoSaidItLayoutTests: XCTestCase {
    func testPhonesFoldWhileTypingAsBefore() {
        for (w, h) in [(375.0, 667.0), (402.0, 874.0), (440.0, 956.0)] {
            XCTAssertTrue(WhoSaidIt.compactsWhileTyping(typing: true, width: w, height: h))
            XCTAssertFalse(WhoSaidIt.compactsWhileTyping(typing: false, width: w, height: h))
        }
        // Not measured yet: the phone behaviour.
        XCTAssertTrue(WhoSaidIt.compactsWhileTyping(typing: true, width: 0, height: 0))
    }

    func testIPadKeepsThePromptFullSizeWhileTyping() {
        // 13-inch upright, 13-inch sideways (a square-at-most column), iPad mini sideways.
        for (w, h) in [(1032.0, 1300.0), (1000.0, 1000.0), (744.0, 700.0)] {
            XCTAssertFalse(WhoSaidIt.compactsWhileTyping(typing: true, width: w, height: h))
        }
        // A narrow Split View column is phone-sized and folds like a phone.
        XCTAssertTrue(WhoSaidIt.compactsWhileTyping(typing: true, width: 320, height: 1000))
    }
}
