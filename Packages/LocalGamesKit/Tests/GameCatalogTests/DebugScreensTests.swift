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

    /// CI's pictures need the match to stand still while one is taken, then go on.
    func testAMatchHoldsStillForItsPicture() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        DebugScreens.readyFile = file
        DebugScreens.holds = [2]
        defer { DebugScreens.readyFile = nil; DebugScreens.holds = [] }
        for id in ["bumper", "memory-match", "who-said-it"] {
            let screen = "watch:\(id)", model = makeModel(screen)
            XCTAssertTrue(DebugScreens.open(screen, in: model), id)
            let host = try XCTUnwrap(model.activeSession?.host)
            let deadline = Date.now.addingTimeInterval(60)
            while (try? String(contentsOfFile: file, encoding: .utf8)) != "2", Date.now < deadline {
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTAssertEqual(try? String(contentsOfFile: file, encoding: .utf8), "2", id)
            let held = host.debugStateData()
            try await Task.sleep(for: .seconds(4))
            XCTAssertEqual(host.debugStateData(), held, "\(id) went on")
            XCTAssertTrue(FileManager.default.createFile(atPath: "\(file).2", contents: nil))
            try await Task.sleep(for: .seconds(id == "who-said-it" ? 10 : 4))
            XCTAssertNotEqual(host.debugStateData(), held, "\(id) never went on")
            model.closeSession()
            DebugScreens.reset()
            try FileManager.default.removeItem(atPath: "\(file).2")
            try FileManager.default.removeItem(atPath: file)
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
