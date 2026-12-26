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

    func testUpToFourPlayersGoSideBySideInAReveal() {
        for players in [3, 4] { XCTAssertEqual(WhoSaidIt.tallyColumns(players: players, largeText: false), players) }
        XCTAssertNil(WhoSaidIt.tallyColumns(players: 4, largeText: true), "names need the width")
        XCTAssertNil(WhoSaidIt.tallyColumns(players: 5, largeText: false), "more picks on a tile")
        // On the smallest phone, up to three small picks (22 pt, overlapping by 7) still fit in one of four tiles.
        let margins: Double = 32 + 32, gaps: Double = 3 * 8, picks: Double = 3 * 22 - 2 * 7
        let tile: Double = (375 - margins - gaps) / 4
        XCTAssertGreaterThanOrEqual(tile - 12, picks)
    }

    func testTheHintWaitsWhereThePromptNeedsTheRoom() {
        // iPhone SE and iPad mini sideways, then a usual iPhone and a big iPad.
        for height in [603.0, 674] {
            XCTAssertTrue(WhoSaidIt.hintWaitsWhileTyping(typing: true, height: height, largeText: false))
            XCTAssertFalse(WhoSaidIt.hintWaitsWhileTyping(typing: false, height: height, largeText: false))
        }
        for height in [719.0, 1300] {
            XCTAssertFalse(WhoSaidIt.hintWaitsWhileTyping(typing: true, height: height, largeText: false))
        }
        XCTAssertTrue(WhoSaidIt.hintWaitsWhileTyping(typing: true, height: 760, largeText: true))
    }
}
