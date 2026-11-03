import XCTest
import GameCore
@testable import GameCatalog

final class GameCatalogTests: XCTestCase {
    func testIDsAreUniqueAndWellFormed() {
        let ids = GameCatalog.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        for id in ids {
            XCTAssertTrue(id.allSatisfy { $0.isLowercase || $0.isNumber || $0 == "-" }, "bad id \(id)")
        }
        XCTAssertNotNil(GameCatalog.game(id: "tic-tac-toe"))
    }

    func testPlayerCountsAreSane() {
        for g in GameCatalog.all {
            XCTAssertGreaterThanOrEqual(g.info.minPlayers, 1, g.id)
            XCTAssertGreaterThanOrEqual(g.info.maxPlayers, g.info.minPlayers, g.id)
            XCTAssertLessThanOrEqual(g.info.maxPlayers, PlayerPalette.count, g.id)
            XCTAssertFalse(g.info.rules.isEmpty, g.id)
        }
    }

    /// A game icon that matches a category chip reads as that category, not as the game.
    func testGameSymbolsDifferFromCategoryChips() {
        let chips = Set(GameCategory.allCases.map(\.symbol))
        for g in GameCatalog.all {
            XCTAssertFalse(chips.contains(g.info.symbol), g.id)
        }
    }

    /// Only games that send nothing but heartbeat-re-sent inputs may drop actions.
    func testOnlyHeartbeatInputGamesSendActionsUnreliably() {
        let lossy = Set(GameCatalog.all.filter(\.info.sendsActionsUnreliably).map(\.id))
        XCTAssertEqual(lossy, ["racing", "bumper", "football"])
        for g in GameCatalog.all where g.info.sendsActionsUnreliably {
            XCTAssertNotNil(g.info.tickRate, g.id)
        }
    }
}
