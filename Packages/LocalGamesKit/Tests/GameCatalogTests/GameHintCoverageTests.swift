import XCTest
import AppUI
@testable import GameCatalog

/// Every 1.0 game teaches its controls with at least one first-time hint, filed under its catalog id.
@MainActor
final class GameHintCoverageTests: XCTestCase {
    func testEveryLaunchGameDeclaresAHint() {
        for id in DroppedPhoneAcrossGamesTests.launchGames {
            XCTAssertFalse(GameHintCatalog.steps(for: id).isEmpty, "\(id) has no first-time hints")
        }
    }

    func testHintsAreFiledUnderRealGames() {
        let ids = Set(GameCatalog.all.map(\.id))
        for id in GameHintCatalog.gameIDs {
            XCTAssertTrue(ids.contains(id), "hints for \(id), which isn't in the catalog")
        }
    }
}
