import XCTest
import GameCore
@testable import AppUI

final class CatalogTests: XCTestCase {
    let infos = [
        info("ttt", min: 2, max: 2, categories: [.kids, .party]),
        info("poker", min: 2, max: 8, categories: [.cards]),
        info("maze", min: 1, max: 4, categories: [.realtime, .kids]),
        info("patience", min: 1, max: 1, categories: [.cards]),
        info("wolf", min: 5, max: 8, categories: [.socialDeduction, .party]),
    ]

    func ids(_ filter: CatalogFilter) -> [String] { filter.apply(to: infos).map(\.id) }

    func testEmptyFilterMatchesEverythingInOrder() {
        XCTAssertTrue(CatalogFilter().isEmpty)
        XCTAssertEqual(ids(CatalogFilter()), ["ttt", "poker", "maze", "patience", "wolf"])
    }

    func testCategoryFilter() {
        XCTAssertEqual(ids(CatalogFilter(category: .kids)), ["ttt", "maze"])
        XCTAssertEqual(ids(CatalogFilter(category: .cards)), ["poker", "patience"])
        XCTAssertEqual(ids(CatalogFilter(category: .party)), ["ttt", "wolf"])
    }

    func testSoloCategoryIncludesAnythingPlayableAlone() {
        XCTAssertEqual(ids(CatalogFilter(category: .solo)), ["maze", "patience"])
    }

    func testPlayerCountFilter() {
        XCTAssertEqual(ids(CatalogFilter(playerCount: 1)), ["maze", "patience"])
        XCTAssertEqual(ids(CatalogFilter(playerCount: 2)), ["ttt", "poker", "maze"])
        XCTAssertEqual(ids(CatalogFilter(playerCount: 6)), ["poker", "wolf"])
        XCTAssertEqual(ids(CatalogFilter(playerCount: 9)), [])
    }

    func testCombinedFilter() {
        XCTAssertEqual(ids(CatalogFilter(category: .kids, playerCount: 3)), ["maze"])
        XCTAssertEqual(ids(CatalogFilter(category: .party, playerCount: 5)), ["wolf"])
    }

    func testFilterOnAnyGames() {
        let games = [AnyGame(BumpGame.self), AnyGame(DuelGame.self)]
        XCTAssertEqual(CatalogFilter(category: .solo).apply(to: games).map(\.id), ["bump"])
        XCTAssertEqual(CatalogFilter(playerCount: 2).apply(to: games).map(\.id), ["bump", "duel"])
    }

    /// A game that declares no phone settings has none through `AnyGame` (so the lobby row and the in-match menu
    /// show nothing for it), whatever the host picked.
    func testAGameWithoutPhoneSettingsHasNone() {
        for game in [AnyGame(BumpGame.self), AnyGame(DuelGame.self)] {
            XCTAssertEqual(game.phoneSettings(lobby: [:]), [], game.id)
            XCTAssertEqual(game.phoneSettings(lobby: ["difficulty": "pro"]), [], game.id)
        }
    }

    func testCategoriesShownAreThosePresentInCanonicalOrder() {
        XCTAssertEqual(CatalogFilter.categories(in: infos), [.cards, .party, .socialDeduction, .realtime, .kids, .solo])
        XCTAssertEqual(CatalogFilter.categories(in: [infos[0]]), [.party, .kids])
        XCTAssertEqual(CatalogFilter.categories(in: []), [])
    }

    func testInfoTexts() {
        XCTAssertEqual(infos[0].playersText, "2 players")
        XCTAssertEqual(infos[1].playersText, "2–8 players")
        XCTAssertEqual(infos[2].playersText, "1–4 players")
        XCTAssertEqual(infos[3].playersText, "Solo")
        XCTAssertEqual(infos[1].playersShortText, "2–8")
        XCTAssertEqual(infos[0].playersShortText, "2")
        XCTAssertEqual(infos[0].minutesText, "~10 min")
        XCTAssertEqual(infos[0].ageText, "7+")
        XCTAssertTrue(infos[2].supportsSolo && infos[2].supportsMultiplayer)
        XCTAssertTrue(infos[3].supportsSolo && !infos[3].supportsMultiplayer)
        XCTAssertTrue(!infos[0].supportsSolo && infos[0].supportsMultiplayer)
    }

    func testRulesParagraphs() {
        let g = GameInfo(id: "r", title: "R", tagline: "", rules: "One.\n\n  Two.\r\n\r\nThree.\n\n\n\n", symbol: "star.fill",
                         categories: [], minPlayers: 1, maxPlayers: 1)
        XCTAssertEqual(g.rulesParagraphs, ["One.", "Two.", "Three."])
    }

    func testPlayerCountProblem() {
        XCTAssertEqual(infos[4].playerCountProblem(3), "Waiting for 2 more players")
        XCTAssertEqual(infos[0].playerCountProblem(1), "Waiting for 1 more player")
        XCTAssertNil(infos[0].playerCountProblem(2))
        XCTAssertEqual(infos[0].playerCountProblem(3), "Ttt is for at most 2 players")
    }
}

final class PaletteTests: XCTestCase {
    func testTintsMatchThePalette() {
        for i in 0..<PlayerPalette.count {
            let t = PlayerTint(index: i), c = PlayerPalette.colors[i]
            XCTAssertEqual([t.red, t.green, t.blue], [c.r, c.g, c.b])
        }
        XCTAssertEqual(PlayerTint.all.count, PlayerPalette.count)
        XCTAssertEqual(Set(PlayerTint.all).count, PlayerPalette.count, "palette colours are distinct")
    }

    func testOutOfRangeIndicesWrap() {
        let n = PlayerPalette.count
        XCTAssertEqual(PlayerTint(index: n), PlayerTint(index: 0))
        XCTAssertEqual(PlayerTint(index: n + 3), PlayerTint(index: 3))
        XCTAssertEqual(PlayerTint(index: -1), PlayerTint(index: n - 1))
        XCTAssertEqual(PlayerTint.wrappedIndex(-n * 3 - 2), n - 2)
        XCTAssertEqual(PlayerTint.wrappedIndex(Int.min), PlayerTint.wrappedIndex(Int.min % n + n))
    }

    func testPlayerColourComesFromColorIndex() {
        let p = PlayerInfo(id: PlayerID("a"), name: "A", avatar: "hare.fill", colorIndex: 2)
        XCTAssertEqual(PlayerTint(player: p), PlayerTint(index: 2))
    }

    func testReadableTextChoice() {
        XCTAssertTrue(PlayerTint(index: 3).prefersDarkText, "yellow wants dark text")
        XCTAssertFalse(PlayerTint(index: 4).prefersDarkText, "purple wants light text")
        let lum = PlayerTint.all.map(\.luminance)
        XCTAssertTrue(lum.allSatisfy { (0...1).contains($0) })
    }
}

final class PaletteNameTests: XCTestCase {
    func testColourNames() {
        XCTAssertEqual(PlayerTint.names.count, PlayerPalette.count)
        XCTAssertEqual(PlayerTint.name(forIndex: 0), "Red")
        XCTAssertEqual(PlayerTint.name(forIndex: 3), "Yellow")
        XCTAssertEqual(PlayerTint.name(forIndex: -1), "Pink")
    }
}
