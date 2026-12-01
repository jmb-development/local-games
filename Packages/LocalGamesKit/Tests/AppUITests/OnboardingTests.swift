import XCTest
@testable import AppUI
import GameCore

final class OnboardingTests: XCTestCase {
    private func freshDefaults() -> (UserDefaults, String) {
        let name = "OnboardingTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    // MARK: Intro seen

    func testIntroShowsOnceThenStaysSeen() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertFalse(Onboarding.hasSeenIntro(in: defaults))
        Onboarding.markIntroSeen(in: defaults)
        XCTAssertTrue(Onboarding.hasSeenIntro(in: defaults))
        Onboarding.markIntroSeen(in: defaults)
        XCTAssertTrue(Onboarding.hasSeenIntro(in: defaults))
    }

    func testAnOlderIntroVersionShowsAgain() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(Onboarding.introVersion - 1, forKey: Onboarding.introSeenKey)
        XCTAssertFalse(Onboarding.hasSeenIntro(in: defaults))
        // A phone that saw a newer intro (a later build, then a downgrade) isn't shown this one again.
        defaults.set(Onboarding.introVersion + 1, forKey: Onboarding.introSeenKey)
        XCTAssertTrue(Onboarding.hasSeenIntro(in: defaults))
        Onboarding.markIntroSeen(in: defaults)
        XCTAssertEqual(defaults.integer(forKey: Onboarding.introSeenKey), Onboarding.introVersion + 1)
    }

    func testIntroComesBeforeTheNameAndNeverOverASession() {
        typealias O = Onboarding
        XCTAssertEqual(O.launchStep(introSeen: false, profileConfirmed: false, inSession: false), .intro)
        XCTAssertEqual(O.launchStep(introSeen: false, profileConfirmed: true, inSession: false), .intro)
        XCTAssertEqual(O.launchStep(introSeen: true, profileConfirmed: false, inSession: false), .welcome)
        XCTAssertEqual(O.launchStep(introSeen: true, profileConfirmed: true, inSession: false), .none)
        for seen in [false, true] {
            for confirmed in [false, true] {
                XCTAssertEqual(O.launchStep(introSeen: seen, profileConfirmed: confirmed, inSession: true), .none)
                XCTAssertEqual(O.launchStep(introSeen: seen, profileConfirmed: confirmed, inSession: false,
                                            isScreenshotLaunch: true), .none)
            }
        }
    }

    func testCopyIsShortAndPlain() {
        let cards = Onboarding.introCards
        XCTAssertTrue((2...3).contains(cards.count), "two or three quick cards")
        XCTAssertEqual(Set(cards.map(\.id)).count, cards.count)
        var lines = [Onboarding.hostLine, Onboarding.joinLine]
        for card in cards {
            XCTAssertFalse(card.symbol.isEmpty)
            XCTAssertLessThanOrEqual(card.title.count, 32, card.title)
            XCTAssertLessThanOrEqual(card.text.count, 140, "one or two short sentences: \(card.text)")
            lines += [card.title, card.text]
        }
        // One line under a half-width button on the smallest phone (both buttons the same height).
        XCTAssertLessThanOrEqual(Onboarding.hostLine.count, 24)
        XCTAssertLessThanOrEqual(Onboarding.joinLine.count, 24)
        for line in lines {
            XCTAssertFalse(line.isEmpty)
            XCTAssertTrue(line.unicodeScalars.allSatisfy { $0.isASCII }, "no emoji: \(line)")
            XCTAssertFalse(line.contains("!"), "no exclamation marks: \(line)")
        }
    }

    // MARK: Played games and the lobby's how-to card

    func testHowToOpensOnlyForANewcomerWithStepsAtStandardTextSizes() {
        XCTAssertTrue(LobbyHowTo.startsExpanded(hasQuickStart: true, hasPlayed: false, accessibilityText: false))
        XCTAssertFalse(LobbyHowTo.startsExpanded(hasQuickStart: true, hasPlayed: true, accessibilityText: false))
        XCTAssertFalse(LobbyHowTo.startsExpanded(hasQuickStart: false, hasPlayed: false, accessibilityText: false))
        XCTAssertFalse(LobbyHowTo.startsExpanded(hasQuickStart: true, hasPlayed: false, accessibilityText: true))
    }

    @MainActor
    func testPlayedGamesPersistAcrossLaunches() async throws {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let games = [AnyGame(BumpGame.self), AnyGame(DuelGame.self)]
        let model = AppModel(games: games, store: InMemoryProfileStore(), preferences: defaults)
        XCTAssertFalse(model.hasPlayed(gameID: games[0].id))
        model.markPlayed(gameID: games[0].id)
        model.markPlayed(gameID: games[0].id)
        XCTAssertTrue(model.hasPlayed(gameID: games[0].id))
        XCTAssertFalse(model.hasPlayed(gameID: games[1].id))
        let reopened = AppModel(games: games, store: InMemoryProfileStore(), preferences: defaults)
        XCTAssertTrue(reopened.hasPlayed(gameID: games[0].id))
        XCTAssertFalse(reopened.hasPlayed(gameID: games[1].id))
        // Without preferences (previews, tests) it is remembered for this run only.
        let memory = AppModel(games: games, store: InMemoryProfileStore())
        memory.markPlayed(gameID: games[1].id)
        XCTAssertTrue(memory.hasPlayed(gameID: games[1].id))
        XCTAssertFalse(memory.hasPlayed(gameID: games[0].id))
    }

    func testPlayedGamesStayBounded() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set((0..<(PlayedGames.maxCount * 2)).map { "game-\($0)" }, forKey: PlayedGames.key)
        var played = PlayedGames.load(from: defaults)
        XCTAssertLessThanOrEqual(played.ids.count, PlayedGames.maxCount)
        XCTAssertFalse(played.insert("one-more"))
        XCTAssertFalse(PlayedGames().contains(""))
        var empty = PlayedGames()
        XCTAssertFalse(empty.insert(""))
        // Junk under the key reads as nothing played.
        defaults.set(42, forKey: PlayedGames.key)
        XCTAssertTrue(PlayedGames.load(from: defaults).ids.isEmpty)
    }
}
