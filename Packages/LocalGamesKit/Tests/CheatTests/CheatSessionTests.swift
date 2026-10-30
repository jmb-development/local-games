import XCTest
import GameCore
import Cards
import Networking
@testable import Cheat

/// Cheat running through the real session layer: a host and two clients over an in-memory network.
@MainActor
final class CheatSessionTests: XCTestCase {
    func testMatchOverTheWire() async throws {
        let games = [AnyGame(Cheat.self)]
        let net = InMemoryNetwork(peerCount: 3)
        let people = [PlayerInfo].sample(3)
        let host = HostSession(transport: net[0], me: people[0], sessionName: "Cheat night", games: games)
        let clients = (1..<3).map { ClientSession(transport: net[$0], me: people[$0], games: games) }
        await host.settle()
        host.selectGame(Cheat.info.id)
        XCTAssertTrue(host.startGame(seed: 3), host.startBlockedReason ?? "")
        await host.settle()

        let sessions: [any PlaySession] = [host] + clients.map { $0 as any PlaySession }
        func contexts() -> [GameViewContext<Cheat>] { sessions.compactMap { $0.phase.runtime as? GameViewContext<Cheat> } }
        var ctxs = contexts()
        XCTAssertEqual(ctxs.count, 3)
        XCTAssertTrue(ctxs.allSatisfy { $0.publicView == ctxs[0].publicView })
        XCTAssertEqual(ctxs.map(\.privateView.hand.count).reduce(0, +), 52)

        // The current player plays one card; everyone else may now call.
        let current = try XCTUnwrap(ctxs[0].publicView.currentPlayer)
        let player = try XCTUnwrap(ctxs.first { $0.me == current })
        let card = player.privateView.hand[0]
        player.send(.play([card]))
        XCTAssertTrue(ctxs.allSatisfy { $0.publicView.phase == .challengeWindow(seconds: 6) })
        XCTAssertEqual(host.debugPendingTick, 6)
        XCTAssertFalse(player.privateView.canCall)
        let others = ctxs.filter { $0.me != current }
        XCTAssertTrue(others.allSatisfy(\.privateView.canCall))

        // Calling your own play is rejected with a toast on your own device only.
        player.send(.callCheat)
        let playerSession = try XCTUnwrap(sessions.first { $0.me.id == current })
        XCTAssertEqual(playerSession.toasts.last?.style, .error)
        XCTAssertEqual(playerSession.toasts.last?.message, "You can't call Cheat on your own play")

        // Someone calls: everyone feels it and hears the verdict.
        others[0].send(.callCheat)
        XCTAssertTrue(ctxs.allSatisfy { $0.publicView.phase.showdown?.revealed == [card] })
        XCTAssertTrue(sessions.allSatisfy { $0.lastHaptic?.kind == .medium })
        let verdict = ctxs[0].publicView.lastOutcome
        XCTAssertNotNil(verdict)
        XCTAssertTrue(sessions.allSatisfy { $0.toasts.contains { $0.message == verdict } })
        XCTAssertEqual(host.debugPendingTick, 3)

        // After the showdown the next player is up with Twos.
        host.debugFireScheduledTick()
        await host.settle()
        XCTAssertTrue(ctxs.allSatisfy { $0.publicView.phase == .playing && $0.publicView.currentRank == .two })
        XCTAssertEqual(ctxs.map(\.privateView.hand.count).reduce(0, +), 52)

        // The next player plays and both others say "I believe you": the window closes without waiting 6 s.
        let second = try XCTUnwrap(ctxs.first { $0.me == ctxs[0].publicView.currentPlayer })
        second.send(.play([second.privateView.hand[0]]))
        let judges = ctxs.filter { $0.me != second.me }
        XCTAssertTrue(judges.allSatisfy(\.privateView.canPass))
        judges[0].send(.pass)
        await host.settle()
        XCTAssertTrue(ctxs.allSatisfy { $0.publicView.passed == [judges[0].me] })
        XCTAssertEqual(ctxs[0].publicView.phase, .challengeWindow(seconds: 6))
        judges[1].send(.pass)
        await host.settle()
        XCTAssertTrue(ctxs.allSatisfy { $0.publicView.phase == .playing && $0.publicView.currentRank == .three })
        // The window's own timer is now stale: firing it changes nothing.
        let settled = ctxs[0].publicView
        host.debugFireScheduledTick()
        await host.settle()
        XCTAssertEqual(ctxs[0].publicView, settled)

        // A client leaves mid-game: the other two carry on.
        clients[1].leave()
        await host.settle()
        ctxs = contexts()
        XCTAssertEqual(host.phase.kind, .playing)
        XCTAssertEqual(ctxs[0].publicView.seats.count, 2)
        XCTAssertFalse(ctxs[0].publicView.seats.contains { $0.id == people[2].id })

        // Then the last client leaves: the host wins.
        clients[0].leave()
        await host.settle()
        XCTAssertEqual(host.phase.result?.winners, [people[0].id])
    }
}
