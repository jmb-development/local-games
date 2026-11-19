import XCTest
import GameCore
@testable import AppUI

final class HomeSectionTests: XCTestCase {
    func testNoIdIsInTwoSections() {
        var seen: [String: HomeSection] = [:]
        for section in HomeSection.allCases {
            for id in section.gameIDs {
                XCTAssertNil(seen[id], "\(id) is in \(seen[id]?.title ?? "") and \(section.title)")
                seen[id] = section
            }
        }
        XCTAssertEqual(HomeSection.experimentalIDs, ["werewolf", "hold-em", "crazy-eights", "cheat", "minefield", "reflex", "tic-tac-toe"])
        XCTAssertEqual(HomeSection.section(for: "racing"), .featured)
        XCTAssertEqual(HomeSection.section(for: "not-a-game"), .more)
    }

    func testUnknownGamesLandInMoreAndLabsHidesUntilAsked() {
        let games = [AnyGame(BumpGame.self), AnyGame(DuelGame.self)]
        let groups = HomeSection.group(games, showExperimental: false)
        XCTAssertEqual(groups.map(\.section), [.more])
        XCTAssertEqual(groups.first?.games.map(\.id), ["bump", "duel"])
        XCTAssertTrue(HomeSection.group([], showExperimental: true).isEmpty, "empty sections are dropped")
    }

    func testSectionTitlesArePlain() {
        for section in HomeSection.allCases {
            XCTAssertFalse(section.title.isEmpty)
            XCTAssertTrue(section.title.unicodeScalars.allSatisfy { $0.isASCII }, "no emoji in \(section.title)")
        }
    }

    @MainActor
    func testExperimentalSwitchIsOffByDefaultAndPersists() async throws {
        let suite = "HomeSectionTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(games: [AnyGame(BumpGame.self)], store: InMemoryProfileStore(), preferences: defaults)
        XCTAssertFalse(model.showsExperimentalGames)
        model.showsExperimentalGames = true
        XCTAssertTrue(defaults.bool(forKey: AppModel.experimentalGamesKey))
        let reopened = AppModel(games: [AnyGame(BumpGame.self)], store: InMemoryProfileStore(), preferences: defaults)
        XCTAssertTrue(reopened.showsExperimentalGames)
        let noPrefs = AppModel(games: [AnyGame(BumpGame.self)], store: InMemoryProfileStore())
        XCTAssertFalse(noPrefs.showsExperimentalGames)
    }
}
