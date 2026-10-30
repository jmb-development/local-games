import XCTest
import GameCore
@testable import Networking

/// Reconnect grace (a dropped player keeps their seat and drops back into the running match), deliberate
/// leaves, and the real-time input path (unreliable actions, inputs coalesced into the next tick).
@MainActor
final class ReconnectTests: XCTestCase {
    private func startTally(_ t: Table) -> [GameViewContext<TallyGame>] {
        t.host.selectGame("tally")
        t.host.startGame(seed: 1)
        return t.contexts(TallyGame.self)
    }

    private func hostState(_ t: Table) throws -> TallyGame.State {
        try GameCoding.decode(TallyGame.State.self, from: XCTUnwrap(t.host.debugStateData()))
    }

    // MARK: Reconnect grace

    func testDroppedPlayerKeepsSeatAndRejoinsTheRunningMatch() async throws {
        let t = Table(clients: 2, reconnectGrace: 30)
        let ctxs = startTally(t)
        let dropped = t.clients[0]
        ctxs[1].send(.bump)

        t.network.disconnect(t.network[1])
        XCTAssertEqual(t.host.awayPlayers, [dropped.me.id])
        XCTAssertTrue(dropped.isReconnecting)
        XCTAssertEqual(dropped.phase.kind, .playing, "the client keeps its screen while it reconnects")
        XCTAssertEqual(t.host.phase.kind, .playing)
        XCTAssertEqual(t.host.lobby.players.count, 3, "the seat is held")
        XCTAssertEqual(try hostState(t).left, [], "the game is not told about a drop it may never see")
        XCTAssertTrue(t.clients[1].toasts.contains { $0.message.contains("lost connection") })

        ctxs[2].send(.bump)   // the match goes on without them meanwhile
        t.network.connect(t.network[1], to: t.network[0])

        XCTAssertFalse(dropped.isReconnecting)
        XCTAssertTrue(t.host.awayPlayers.isEmpty)
        let back = try XCTUnwrap(dropped.phase.runtime as? GameViewContext<TallyGame>)
        XCTAssertFalse(back === ctxs[1], "a fresh runtime built from the current views")
        XCTAssertEqual(back.publicView.counts, [0, 1, 1])
        XCTAssertEqual(back.privateView.myCount, 1)
        back.send(.bump)
        XCTAssertEqual(back.publicView.counts, [0, 2, 1], "actions from the new link are accepted")
        XCTAssertTrue(t.host.toasts.contains { $0.message.hasSuffix("is back") })
    }

    func testGraceExpiryCommitsTheLeave() async throws {
        let t = Table(clients: 2, reconnectGrace: 0.05)
        _ = startTally(t)
        let pid = t.clients[0].me.id
        t.network.disconnect(t.network[1])
        XCTAssertEqual(t.host.awayPlayers, [pid])
        let gone = await waitUntil { t.host.awayPlayers.isEmpty && t.host.lobby.players.count == 2 }
        XCTAssertTrue(gone)
        XCTAssertEqual(try hostState(t).left, [pid])
        let ended = await waitUntil { t.clients[0].phase == .disconnected }
        XCTAssertTrue(ended)
        XCTAssertEqual(t.clients[0].connectionError, "Lost connection to the host")
    }

    func testReturningAfterTheSeatWasGivenUpWaitsInTheLobby() async throws {
        let t = Table(clients: 2, reconnectGrace: 30)
        _ = startTally(t)
        t.host.reconnectGrace = 0   // the host drops them at once; the client still tries to get back
        let client = t.clients[0]
        t.network.disconnect(t.network[1])
        XCTAssertTrue(client.isReconnecting)
        XCTAssertEqual(t.host.lobby.players.count, 2)

        t.network.connect(t.network[1], to: t.network[0])
        XCTAssertFalse(client.isReconnecting)
        XCTAssertEqual(client.phase, .lobby, "not part of the running match any more")
        XCTAssertTrue(client.lobby.isGameInProgress)
        XCTAssertEqual(t.host.lobby.players.count, 3)
    }

    func testDropOutsideAMatchRemovesAtOnce() async {
        let t = Table(clients: 1, reconnectGrace: 30)
        t.network.disconnect(t.network[1])
        XCTAssertTrue(t.host.awayPlayers.isEmpty)
        XCTAssertEqual(t.host.lobby.players.count, 1)
    }

    func testDeliberateLeaveFreesTheSeatAtOnce() async throws {
        let t = Table(clients: 2, reconnectGrace: 30)
        _ = startTally(t)
        let pid = t.clients[0].me.id
        t.clients[0].leave()
        XCTAssertTrue(t.host.awayPlayers.isEmpty)
        XCTAssertEqual(t.host.lobby.players.count, 2)
        XCTAssertEqual(try hostState(t).left, [pid])
        XCTAssertNil(t.clients[0].connectionError)
    }

    func testKickingAnAwayPlayerGivesUpTheSeat() async throws {
        let t = Table(clients: 2, reconnectGrace: 30)
        _ = startTally(t)
        let pid = t.clients[0].me.id
        t.network.disconnect(t.network[1])
        t.host.kick(pid)
        XCTAssertTrue(t.host.awayPlayers.isEmpty)
        XCTAssertNil(t.host.lobby.player(pid))
        XCTAssertEqual(try hostState(t).left, [pid])
    }

    func testRejoinAfterTheMatchEndedShowsTheResult() async throws {
        let t = Table(clients: 2, reconnectGrace: 30)
        let ctxs = startTally(t)
        t.network.disconnect(t.network[1])
        for _ in 0..<TallyGame.target { ctxs[2].send(.bump) }
        XCTAssertEqual(t.host.phase.kind, .gameOver)
        t.network.connect(t.network[1], to: t.network[0])
        XCTAssertEqual(t.clients[0].phase.kind, .gameOver)
        XCTAssertFalse(t.clients[0].isReconnecting)
    }

    func testNextMatchDoesNotDealInAPlayerStillAway() async throws {
        let t = Table(clients: 2, reconnectGrace: 30)
        let ctxs = startTally(t)
        let away = t.clients[0].me.id
        t.network.disconnect(t.network[1])
        for _ in 0..<TallyGame.target { ctxs[2].send(.bump) }
        XCTAssertEqual(t.host.phase.kind, .gameOver)
        XCTAssertTrue(t.host.canStart, "a held seat does not count towards the next match")
        XCTAssertTrue(t.host.playAgain(seed: 2))
        XCTAssertEqual(t.host.phase.kind, .playing)
        XCTAssertTrue(t.host.awayPlayers.isEmpty)
        XCTAssertNil(t.host.lobby.player(away))
        XCTAssertEqual(try hostState(t).counts.count, 2, "only the two connected players are dealt in")
    }

    func testHostLeavingWhileSomeoneIsAwayIsClean() async {
        let t = Table(clients: 2, reconnectGrace: 30)
        _ = startTally(t)
        t.network.disconnect(t.network[1])
        t.host.leave()
        XCTAssertTrue(t.host.awayPlayers.isEmpty)
        XCTAssertEqual(t.clients[1].connectionError, "The host ended the session")
    }

    // MARK: Real-time inputs

    func testOptedInRealtimeGameSendsActionsUnreliably() async throws {
        let t = Table(clients: 1, games: allTestGames + [AnyGame(LossyTally.self)])
        t.host.selectGame("lossy-tally")
        t.host.startGame()
        let client = try XCTUnwrap(t.contexts(LossyTally.self).last)
        t.network.options.dropProbability = 1   // every unreliable message is lost
        client.send(.bump)
        let state = try GameCoding.decode(TallyGame.State.self, from: XCTUnwrap(t.host.debugStateData()))
        XCTAssertEqual(state.counts, [0, 0], "the input went on the unreliable channel")
        t.network.options.dropProbability = 0
        client.send(.bump)
        let next = try GameCoding.decode(TallyGame.State.self, from: XCTUnwrap(t.host.debugStateData()))
        XCTAssertEqual(next.counts, [0, 1], "a later input still lands")
    }

    func testActionsStayReliableUnlessOptedIn() async throws {
        let t = Table(clients: 1)
        t.host.selectGame("fast-tally")
        t.host.startGame()
        let client = try XCTUnwrap(t.contexts(FastTally.self).last)
        t.network.options.dropProbability = 1
        client.send(.bump)
        let state = try GameCoding.decode(TallyGame.State.self, from: XCTUnwrap(t.host.debugStateData()))
        XCTAssertEqual(state.counts, [0, 1])
        XCTAssertEqual(TallyGame.info.actionSendMode, .reliable)
        XCTAssertEqual(FastTally.info.actionSendMode, .reliable)
        XCTAssertEqual(LossyTally.info.actionSendMode, .unreliable)
    }

    func testPeerInputInRealtimeGameIsCarriedByTheNextTick() async throws {
        let t = Table(clients: 1)
        t.host.selectGame("fast-tally")
        t.host.startGame()
        let ctxs = t.contexts(FastTally.self)
        let client = ctxs[1]
        client.send(.bump)
        XCTAssertEqual(client.privateView.myCount, 0, "no extra broadcast per input")
        let arrived = await waitUntil { client.privateView.myCount == 1 }
        XCTAssertTrue(arrived, "the next tick carries it")

        ctxs[0].send(.bump)
        XCTAssertEqual(ctxs[0].privateView.myCount, 1, "the host's own input still shows at once")
    }

    func testPeerInputInEventDrivenGameIsBroadcastAtOnce() async {
        let t = Table(clients: 1)
        let ctxs = startTally(t)
        ctxs[1].send(.bump)
        XCTAssertEqual(ctxs[1].privateView.myCount, 1)
        XCTAssertEqual(ctxs[0].publicView.counts, [0, 1])
    }
}
