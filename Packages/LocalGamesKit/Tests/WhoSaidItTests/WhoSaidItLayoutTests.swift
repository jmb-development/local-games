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

    func testFourPlayersGoSideBySideInARevealOnAPhone() {
        for phone in [375.0, 390, 402, 440] {
            let room = phone - 2 * 16 - 2 * 16   // the screen's margins, then the plate's
            let tile = Double(WhoSaidIt.tallyTileWidth(players: 4))
            XCTAssertLessThanOrEqual(4 * tile + 3 * 8, room, "\(phone)")
            // Up to three small picks (22 pt, overlapping by 7) fit in it.
            XCTAssertGreaterThanOrEqual(tile - 2 * 6, 3 * 22 - 2 * 7)
        }
        XCTAssertEqual(WhoSaidIt.tallyTileWidth(players: 5), 92, "more picks a tile: they need the width")
    }
}
