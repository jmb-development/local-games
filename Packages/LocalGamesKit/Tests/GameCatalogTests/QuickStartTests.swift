import XCTest
import GameCore
@testable import GameCatalog

/// The three-line quick start a 6 to 8 year old reads before playing (lobby and "How to play" sheet).
final class QuickStartTests: XCTestCase {
    /// The shipping games that must have a quick start.
    static let gameIDs = ["racing", "football", "party-board", "splat-pack", "bumper", "baseball",
                          "who-said-it", "sketch", "chess", "memory-match"]

    func testShippingGamesHaveThreeShortPlainSteps() throws {
        for id in Self.gameIDs {
            let info = try XCTUnwrap(GameCatalog.game(id: id), "no game \(id)").info
            XCTAssertEqual(info.quickStart.count, 3, id)
            for step in info.quickStart {
                XCTAssertFalse(step.symbol.trimmingCharacters(in: .whitespaces).isEmpty, id)
                XCTAssertFalse(step.text.trimmingCharacters(in: .whitespaces).isEmpty, id)
                XCTAssertLessThanOrEqual(step.text.count, 64, "\(id): \(step.text)")
                XCTAssertFalse(step.text.contains("\u{2014}") || step.text.contains("\u{2013}"),
                               "\(id): no dashes: \(step.text)")
                XCTAssertEqual(step.text, step.text.trimmingCharacters(in: .whitespacesAndNewlines),
                               "\(id): stray whitespace: \(step.text)")
                XCTAssertTrue(step.text.first?.isUppercase == true, "\(id): sentence case: \(step.text)")
            }
        }
    }

    /// Games without a quick start still show their rules (the sheet falls back to the old layout).
    func testGamesWithoutQuickStartStillHaveRules() {
        for g in GameCatalog.all where g.info.quickStart.isEmpty {
            XCTAssertFalse(g.info.rules.isEmpty, g.id)
        }
    }

    func testQuickStartDefaultsToEmpty() {
        let info = GameInfo(id: "x", title: "X", tagline: "", rules: "r", symbol: "star",
                            categories: [.party], minPlayers: 1, maxPlayers: 2)
        XCTAssertTrue(info.quickStart.isEmpty)
    }
}
