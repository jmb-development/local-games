import XCTest
@testable import AppUI

/// The words a table waiting for a dropped phone shows.
final class AwayCopyTests: XCTestCase {
    func testNamesReadAsAList() {
        XCTAssertEqual(AwayCopy.list([]), "")
        XCTAssertEqual(AwayCopy.list(["Dad"]), "Dad")
        XCTAssertEqual(AwayCopy.list(["Dad", "Ava"]), "Dad and Ava")
        XCTAssertEqual(AwayCopy.list(["Dad", "Ava", "Ben"]), "Dad, Ava and Ben")
    }

    func testTheButtonSaysWhenItEndsTheGame() {
        XCTAssertEqual(AwayCopy.keepPlayingTitle(endsGame: false), "Keep playing without them")
        XCTAssertEqual(AwayCopy.keepPlayingTitle(endsGame: true), "End the game")
    }

    func testTheConfirmationSaysWhoWins() {
        XCTAssertEqual(AwayCopy.endGameTitle, "End the game?")
        XCTAssertEqual(AwayCopy.endGameMessage(away: ["Ben"], winners: ["You"]),
                       "Ben isn't back, and there aren't enough players to go on. You win.")
        XCTAssertEqual(AwayCopy.endGameMessage(away: ["Ben"], winners: ["Ava"]),
                       "Ben isn't back, and there aren't enough players to go on. Ava wins.")
        XCTAssertEqual(AwayCopy.endGameMessage(away: ["Ben", "Cam"], winners: ["You", "Dad"]),
                       "Ben and Cam aren't back, and there aren't enough players to go on. You and Dad win.")
        XCTAssertEqual(AwayCopy.endGameMessage(away: ["Ben"], winners: []),
                       "Ben isn't back, and there aren't enough players to go on. Nobody wins.")
    }
}
