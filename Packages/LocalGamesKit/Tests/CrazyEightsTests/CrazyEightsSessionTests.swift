import XCTest
import GameCore
import Cards
import Networking
@testable import CrazyEights

/// Crazy Eights played the way the app plays it: a host and clients over an in-memory network, every move
/// sent through that player's own `GameViewContext`.
@MainActor
final class CrazyEightsSessionTests: XCTestCase {

    private func makeTable(players count: Int) -> (host: HostSession, sessions: [any PlaySession]) {
        let games = [AnyGame(CrazyEights.self)]
        let net = InMemoryNetwork(peerCount: count)
        let people = [PlayerInfo].sample(count)
        let host = HostSession(transport: net[0], me: people[0], sessionName: "Eights", games: games)
        let clients = (1..<count).map { ClientSession(transport: net[$0], me: people[$0], games: games) }
        return (host, [host] + clients.map { $0 as any PlaySession })
    }

    private func contexts(_ sessions: [any PlaySession]) -> [GameViewContext<CrazyEights>] {
        sessions.compactMap { $0.phase.runtime as? GameViewContext<CrazyEights> }
    }

    func testAnyGameWrapsCrazyEights() async throws {
        let game = AnyGame(CrazyEights.self)
        XCTAssertEqual(game.id, "crazy-eights")
        let host = game.makeHostRuntime(players: .sample(3), seed: 4)
        let pub = try host.publicViewData()
        let priv = try host.privateViewData(for: PlayerID("p2"))
        let client = try game.makeClientRuntime(me: PlayerID("p2"), players: .sample(3), isHost: false,
                                                publicView: pub, privateView: priv)
        let ctx = try XCTUnwrap(client as? GameViewContext<CrazyEights>)
        XCTAssertEqual(ctx.privateView.hand.count, 5)
        XCTAssertNil(host.result)
    }

    func testThreePhonesPlayAFullGame() async throws {
        let (host, sessions) = makeTable(players: 3)
        host.selectGame(CrazyEights.info.id)
        XCTAssertTrue(host.startGame(seed: 7))
        let ctxs = contexts(sessions)
        XCTAssertEqual(ctxs.count, 3, "every phone is playing")
        XCTAssertTrue(ctxs.allSatisfy { $0.publicView == ctxs[0].publicView })
        for ctx in ctxs {
            XCTAssertEqual(ctx.privateView.hand.count, 5)
            for other in ctxs where other !== ctx {
                XCTAssertTrue(Set(ctx.privateView.hand).isDisjoint(with: Set(other.privateView.hand)))
            }
        }

        // A rejected move becomes an error toast on that player's phone only.
        let current = try XCTUnwrap(ctxs[0].publicView.currentPlayer)
        let idle = try XCTUnwrap(ctxs.first { $0.me != current })
        let idleSession = try XCTUnwrap(sessions.first { $0.me.id == idle.me })
        idle.send(.draw)
        XCTAssertEqual(idleSession.toasts.last?.message, GameError.notYourTurn.message)
        XCTAssertEqual(idleSession.toasts.last?.style, .error)

        var steps = 0
        while host.phase.result == nil, steps < 3_000 {
            steps += 1
            let view = ctxs[0].publicView
            if view.isOver {
                XCTAssertNotNil(host.debugPendingTick, "the celebration tick is scheduled")
                host.debugFireScheduledTick()
                continue
            }
            let me = try XCTUnwrap(view.currentPlayer)
            let ctx = try XCTUnwrap(ctxs.first { $0.me == me })
            let mine = ctx.privateView
            if let pick = mine.playable.first(where: { $0.rank != .eight }) ?? mine.playable.first {
                ctx.send(.play(pick, declaredSuit: pick.rank == .eight ? .hearts : nil))
            } else if mine.canDraw {
                ctx.send(.draw)
            } else {
                ctx.send(.pass)
            }
            XCTAssertTrue(ctxs.allSatisfy { $0.publicView == ctxs[0].publicView }, "everyone sees the same table")
        }
        let results = sessions.compactMap { $0.phase.result }
        XCTAssertEqual(results.count, 3)
        XCTAssertTrue(results.allSatisfy { $0 == results[0] })
        XCTAssertEqual(results[0].standings.count, 3)
        XCTAssertFalse(results[0].headline.contains("p1"))
    }

    func testClientLeavingMidGameKeepsTheOthersPlaying() async throws {
        let (host, sessions) = makeTable(players: 3)
        host.selectGame(CrazyEights.info.id)
        XCTAssertTrue(host.startGame(seed: 2))
        let ctxs = contexts(sessions)
        let before = ctxs[0].publicView.drawPileCount
        sessions[2].leave()
        let view = ctxs[0].publicView
        XCTAssertEqual(view.seats.count, 2)
        XCTAssertEqual(view.drawPileCount, before + 5, "their cards went back into the pile")
        XCTAssertNil(host.phase.result)
        XCTAssertNotNil(view.currentPlayer)
        XCTAssertTrue(view.seats.contains(view.currentPlayer!))

        // The last opponent leaving hands the host the win.
        sessions[1].leave()
        let result = try XCTUnwrap(host.phase.result)
        XCTAssertEqual(result.winners, [host.me.id])
    }
}
