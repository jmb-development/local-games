import XCTest
import GameCore
import Networking
@testable import MazeChase

/// Runs Maze Chase the way the app does: `HostSession.solo`, type-erased runtimes and JSON views.
@MainActor
final class SessionTests: XCTestCase {
    func testSoloSessionPlaysToTheEnd() async throws {
        let me = PlayerInfo(id: PlayerID("zoe-7f3a"), name: "Zoe", avatar: "hare.fill", colorIndex: 2)
        let solo = HostSession.solo(me: me, games: [AnyGame(MazeChase.self)])
        defer { solo.leave() }
        XCTAssertEqual(solo.lobby.selectedGameID, "maze-chase")
        XCTAssertTrue(solo.startGame(seed: 7))
        await solo.settle()
        let ctx = try XCTUnwrap(solo.phase.runtime as? GameViewContext<MazeChase>)
        XCTAssertTrue(ctx.isSolo)
        XCTAssertEqual(ctx.publicView.phase, .ready)
        XCTAssertEqual(ctx.privateView, MC.PrivateView())

        // A rejected action reaches the player as an error toast (the view never shows it itself).
        ctx.send(.resume)
        XCTAssertEqual(ctx.lastError, "The game isn't paused")
        XCTAssertTrue(solo.toasts.contains { $0.message == "The game isn't paused" })

        ctx.send(.pause)
        XCTAssertTrue(ctx.publicView.paused)
        ctx.send(.resume)
        XCTAssertFalse(ctx.publicView.paused)

        let turns: [MC.Direction] = [.up, .left, .down, .right]
        let firstUpdate = ctx.updateCount
        var ticks = 0
        while solo.phase.result == nil && ticks < 30_000 {
            if ticks % 23 == 0, ctx.publicView.phase != .gameOver {
                ctx.send(.turn(turns[(ticks / 23) % turns.count]))
            }
            solo.debugTick(elapsed: 1.0 / 30)
            ticks += 1
        }
        XCTAssertGreaterThan(ctx.updateCount, firstUpdate + 100, "views kept arriving")
        let result = try XCTUnwrap(solo.phase.result)
        XCTAssertEqual(result.standings.map(\.playerID), [me.id])
        XCTAssertTrue(result.headline.contains("Zoe"))
        XCTAssertFalse(result.headline.contains("zoe-7f3a"))
        XCTAssertNotNil(result.standings.first?.score)
    }
}
