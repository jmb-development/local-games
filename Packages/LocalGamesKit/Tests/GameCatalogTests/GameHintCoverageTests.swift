import XCTest
import AppUI
@testable import GameCatalog

/// Every 1.0 game teaches its controls with at least one first-time hint, filed under its catalog id.
@MainActor
final class GameHintCoverageTests: XCTestCase {
    func testEveryLaunchGameDeclaresAHint() async {
        for id in DroppedPhoneAcrossGamesTests.launchGames {
            XCTAssertFalse(GameHintCatalog.steps(for: id).isEmpty, "\(id) has no first-time hints")
        }
    }

    func testHintsAreFiledUnderRealGames() async {
        let ids = Set(GameCatalog.all.map(\.id))
        for id in GameHintCatalog.gameIDs {
            XCTAssertTrue(ids.contains(id), "hints for \(id), which isn't in the catalog")
        }
    }
}

/// Every 1.0 game has a Learn lesson that can be played: steps, and computer players or a walk-through.
@MainActor
final class LessonCoverageTests: XCTestCase {
    func testEveryLaunchGameHasALesson() async {
        for id in DroppedPhoneAcrossGamesTests.launchGames {
            let steps = LessonCatalog.steps(for: id)
            XCTAssertGreaterThanOrEqual(steps.count, 3, "\(id) has no lesson")
            XCTAssertEqual(Set(steps.map(\.id)).count, steps.count, "\(id): a step id twice")
            #if os(iOS)
            // A walk-through is a view, so it is only there on iOS.
            guard let game = GameCatalog.all.first(where: { $0.id == id }) else { continue }
            XCTAssertTrue(game.supportsBots || game.hasLessonDemo, "\(id): no way to play its lesson")
            #endif
        }
    }

    func testLessonsAreFiledUnderRealGames() async {
        let ids = Set(GameCatalog.all.map(\.id))
        for id in LessonCatalog.gameIDs {
            XCTAssertTrue(ids.contains(id), "a lesson for \(id), which isn't in the catalog")
        }
    }
}
