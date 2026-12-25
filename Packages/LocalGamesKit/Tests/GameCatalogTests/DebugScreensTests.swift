#if DEBUG
import XCTest
@testable import AppUI
import GameCatalog
import GameCore
import Networking

/// The screens CI takes pictures of open, and the ones that play themselves get somewhere.
@MainActor
private func makeModel(_ screen: String) -> AppModel {
    AppModel(games: GameCatalog.all, store: InMemoryProfileStore(), hostTransport: DebugScreens.hostTransport(for: screen))
}

private var games: [AnyGame] { GameCatalog.all.filter { !$0.info.isExperimental } }

@MainActor
final class DebugScreensTests: XCTestCase {
    func testEveryGameOpensItsLobbyWithFriends() async {
        for game in games {
            let model = makeModel("friends:\(game.id)")
            XCTAssertTrue(DebugScreens.open("friends:\(game.id)", in: model), game.id)
            XCTAssertEqual(model.activeSession?.session.lobby.players.count, 4, game.id)
            model.closeSession()
            DebugScreens.reset()
        }
    }

    func testAnUnknownScreenDoesNotOpen() async {
        for screen in ["play:nope", "nope", "play:sketch", "watch"] {
            XCTAssertFalse(DebugScreens.open(screen, in: makeModel(screen)), screen)
        }
    }
}

/// Whole matches, so in the slow tier (`scripts/test.sh`).
@MainActor
final class DebugScreensSoakTests: XCTestCase {
    func testEveryGamePlaysItself() async throws {
        for game in games {
            let screen = "watch:\(game.id)", model = makeModel(screen)
            XCTAssertTrue(DebugScreens.open(screen, in: model), game.id)
            let host = try XCTUnwrap(model.activeSession?.host)
            let start = host.debugStateData()
            try await Task.sleep(for: .seconds(2))
            XCTAssertNotEqual(host.debugStateData(), start, "\(game.id) stood still")
            model.closeSession()
            DebugScreens.reset()
        }
    }

    func testEveryGameReachesResults() async throws {
        for game in games {
            let screen = "over:\(game.id)", model = makeModel(screen)
            XCTAssertTrue(DebugScreens.open(screen, in: model), game.id)
            let host = try XCTUnwrap(model.activeSession?.host)
            let deadline = ContinuousClock.now + .seconds(120)
            while host.phase.kind != .gameOver, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(100)) }
            guard case let .gameOver(_, result) = host.phase else { XCTFail("\(game.id) never ended"); continue }
            XCTAssertEqual(Set(result.standings.map(\.playerID)), Set(host.lobby.players.map(\.id)), game.id)
            model.closeSession()
            DebugScreens.reset()
        }
    }
}
#endif
