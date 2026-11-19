import XCTest
import GameCore
import AppUI
@testable import GameCatalog

final class HomeSectionCatalogTests: XCTestCase {
    func testEveryCatalogGameIsInExactlyOneNamedSection() {
        let ids = GameCatalog.all.map(\.id)
        let named = HomeSection.allCases.flatMap(\.gameIDs)
        XCTAssertEqual(named.count, Set(named).count, "an id is listed twice")
        XCTAssertEqual(Set(ids), Set(named), "sections and catalog disagree")
        let groups = HomeSection.group(GameCatalog.all, showExperimental: true)
        XCTAssertFalse(groups.contains { $0.section == .more }, "no catalog game falls through to More")
        XCTAssertEqual(groups.flatMap(\.games).count, ids.count)
        XCTAssertEqual(groups.map(\.section), [.featured, .cardsAndTable, .call, .labs])
    }

    func testMazeChaseIsNoLongerOffered() {
        XCTAssertNil(GameCatalog.game(id: "maze-chase"))
    }

    /// The 1.0 lineup: what Home shows with experimental games off.
    func testOneZeroLineup() {
        let shown = HomeSection.group(GameCatalog.all, showExperimental: false).flatMap(\.games).map(\.id)
        XCTAssertEqual(shown, ["racing", "splat-pack", "party-board", "bumper", "baseball", "football",
                               "chess", "memory-match", "sketch", "who-said-it"])
    }

    @MainActor
    func testExperimentalGamesAreHiddenFromBrowsingAndHostingButStillJoinable() async {
        let model = AppModel(games: GameCatalog.all, store: InMemoryProfileStore())
        XCTAssertFalse(model.visibleGames.contains { $0.id == "werewolf" })
        XCTAssertFalse(model.filteredGames.contains { $0.id == "werewolf" })
        XCTAssertFalse(model.botGames.contains { $0.id == "werewolf" })
        XCTAssertFalse(model.homeSections.contains { $0.section == .labs })
        XCTAssertNotNil(model.game(id: "werewolf"), "a friend's Werewolf lobby can still be joined")
        model.filter = CatalogFilter(category: .socialDeduction)
        XCTAssertFalse(model.filteredGames.contains { $0.id == "werewolf" })

        model.showsExperimentalGames = true
        XCTAssertTrue(model.visibleGames.contains { $0.id == "werewolf" })
        XCTAssertTrue(model.filteredGames.contains { $0.id == "werewolf" })
        XCTAssertEqual(model.homeSections.last?.section, .labs)
    }
}
