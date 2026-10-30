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
}
