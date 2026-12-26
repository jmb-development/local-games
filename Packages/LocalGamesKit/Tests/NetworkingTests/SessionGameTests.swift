import XCTest
import GameCore
import TicTacToe
@testable import Networking

@MainActor
final class SessionGameTests: XCTestCase {
    /// Plays cells in order, each by whoever's turn it is, through that player's own runtime.
    func play(_ cells: [Int], on contexts: [GameViewContext<TicTacToe>]) {
        for cell in cells {
            guard let current = contexts[0].publicView.currentPlayer,
                  let ctx = contexts.first(where: { $0.me == current }) else { return XCTFail("no current player") }
            ctx.send(.place(cell))
        }
    }

    func testFullTicTacToeMatchPlayAgainAndReturnToLobby() async throws {
        let t = Table(clients: 2)
        XCTAssertEqual(Set(t.host.lobby.players.map(\.colorIndex)).count, 3)
        t.host.selectGame("tic-tac-toe")
        XCTAssertFalse(t.host.canStart, "3 players is too many for tic-tac-toe")
        t.clients[1].leave()

        XCTAssertTrue(t.host.startGame(seed: 1))
        let duo: [any PlaySession] = [t.host, t.clients[0]]
        XCTAssertTrue(duo.allSatisfy { $0.phase.kind == .playing && $0.phase.game?.id == "tic-tac-toe" })
        XCTAssertTrue(t.host.lobby.isGameInProgress)
        let ctxs = t.contexts(TicTacToe.self)
        XCTAssertEqual(ctxs.count, 2)
        XCTAssertTrue(ctxs[0].isHost)
        XCTAssertFalse(ctxs[1].isHost)
        XCTAssertEqual(Set(ctxs.compactMap(\.privateView.mark)), [.x, .o])
        XCTAssertEqual(ctxs[0].publicView, ctxs[1].publicView)

        play([0, 3, 1, 4, 2], on: ctxs)   // X wins on the top row
        let results = duo.compactMap(\.phase.result)
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results[0], results[1])
        let x = ctxs[0].publicView.seats[0]
        XCTAssertEqual(results[0].winners, [x])
        XCTAssertEqual(ctxs[1].publicView.winningLine, [0, 1, 2], "final view reached the client")
        XCTAssertFalse(t.host.lobby.isGameInProgress)
        XCTAssertFalse(t.clients[0].lobby.isGameInProgress)
        // The winner's haptic reached exactly the winner.
        let winner = duo.first { $0.me.id == x }!, loser = duo.first { $0.me.id != x }!
        XCTAssertEqual(winner.lastHaptic?.kind, .success)
        XCTAssertNil(loser.lastHaptic)

        // Play again: a fresh board, new runtimes.
        XCTAssertTrue(t.host.playAgain(seed: 2))
        let again = t.contexts(TicTacToe.self)
        XCTAssertEqual(again.count, 2)
        XCTAssertFalse(again[0] === ctxs[0])
        XCTAssertTrue(again.allSatisfy { $0.publicView.board.allSatisfy { $0 == nil } })
        XCTAssertNil(again[0].publicView.winner)
        play([4], on: again)
        XCTAssertEqual(again[1].publicView.board[4], again[0].publicView.board[4])

        t.host.returnToLobby()
        XCTAssertTrue(duo.allSatisfy { $0.phase == .lobby })
        XCTAssertFalse(t.clients[0].lobby.isGameInProgress)
        // A stale runtime can no longer act.
        again[0].send(.place(0))
        XCTAssertEqual(t.host.phase, .lobby)
    }

    func testThreePlayersPlayTallyToTheEnd() async throws {
        let t = Table(clients: 2)
        t.host.selectGame("tally")
        XCTAssertTrue(t.host.startGame())
        let ctxs = t.contexts(TallyGame.self)
        XCTAssertEqual(ctxs.count, 3, "host and both clients are playing")
        XCTAssertTrue(t.clients.allSatisfy { $0.phase.kind == .playing })
        ctxs[1].send(.bump)
        ctxs[2].send(.bump)
        ctxs[1].send(.bump)
        XCTAssertEqual(ctxs.map(\.publicView.counts), Array(repeating: [0, 2, 1], count: 3))
        XCTAssertEqual(ctxs.map(\.privateView.myCount), [0, 2, 1])
        ctxs[1].send(.bump)
        let results = t.sessions.compactMap(\.phase.result)
        XCTAssertEqual(results.count, 3)
        XCTAssertEqual(Set(results).count, 1)
        XCTAssertEqual(results[0].winners, [t.players[1].id])
        XCTAssertTrue(t.host.playAgain())
        XCTAssertEqual(t.contexts(TallyGame.self).map(\.publicView.counts), Array(repeating: [0, 0, 0], count: 3))
    }

    func testIllegalMoveIsRejectedToTheActingPlayerOnly() async throws {
        let t = Table(clients: 1)
        t.host.selectGame("tic-tac-toe")
        t.host.startGame(seed: 3)
        let ctxs = t.contexts(TicTacToe.self)
        let current = ctxs[0].publicView.currentPlayer
        let waiting = ctxs.first { $0.me != current }!
        let mover = ctxs.first { $0.me == current }!
        waiting.send(.place(0))
        XCTAssertEqual(waiting.lastError, "It's not your turn")
        XCTAssertNil(mover.lastError)
        XCTAssertTrue(waiting.publicView.board.allSatisfy { $0 == nil })
        let waitingSession = t.sessions.first { $0.me.id == waiting.me }!
        let moverSession = t.sessions.first { $0.me.id == mover.me }!
        XCTAssertEqual(waitingSession.toasts.last?.message, "It's not your turn")
        XCTAssertEqual(waitingSession.toasts.last?.style, .error)
        XCTAssertTrue(moverSession.toasts.isEmpty)

        mover.send(.place(0))
        XCTAssertNil(waiting.lastError, "a new view clears the error")
        waiting.send(.place(0))
        XCTAssertEqual(waiting.lastError, "That square is taken")
        XCTAssertNil(mover.lastError)
    }

    func testClientRejectionInThreePlayerGameReachesOnlyThatClient() async {
        let t = Table(clients: 2)
        t.host.selectGame("tally")
        t.host.startGame()
        let ctxs = t.contexts(TallyGame.self)
        ctxs[2].send(.fail)
        XCTAssertEqual(ctxs[2].lastError, "nope")
        XCTAssertNil(ctxs[0].lastError)
        XCTAssertNil(ctxs[1].lastError)
        XCTAssertTrue(t.clients[0].toasts.isEmpty)
        XCTAssertTrue(t.host.toasts.isEmpty)
        ctxs[0].send(.fail)   // the host's own loopback is rejected locally
        XCTAssertEqual(ctxs[0].lastError, "nope")
        XCTAssertEqual(t.host.toasts.last?.message, "nope")
        XCTAssertNil(ctxs[1].lastError)
    }

    func testClientDisconnectMidGameForfeitsToTheOtherSide() async {
        let t = Table(clients: 1)
        t.host.selectGame("tic-tac-toe")
        t.host.startGame(seed: 4)
        t.network.disconnect(t.network[1])
        XCTAssertEqual(t.clients[0].phase, .disconnected)
        XCTAssertEqual(t.clients[0].connectionError, "Lost connection to the host")
        guard case let .gameOver(_, result) = t.host.phase else { return XCTFail("host should see game over") }
        XCTAssertEqual(result.winners, [t.host.me.id])
        XCTAssertTrue(result.headline.contains("forfeit"))
        XCTAssertTrue(t.host.toasts.contains { $0.message.contains("left") })
        XCTAssertEqual(t.host.lobby.players.count, 1)
    }

    func testPlayerLeftKeepsGameGoingThenEndsWhenAlone() async {
        let t = Table(clients: 2)
        t.host.selectGame("tally")
        var players = t.host.lobby.players
        players.removeLast()
        t.host.startGame()
        let host = t.contexts(TallyGame.self)[0]
        t.clients[1].leave()
        XCTAssertEqual(t.host.phase.kind, .playing, "Tally (min 1) keeps going")
        XCTAssertEqual(host.publicView.left, [t.players[2].id])
        XCTAssertEqual(t.clients[0].lobby.players.map(\.id), players.map(\.id))
        t.clients[0].leave()
        XCTAssertEqual(host.publicView.left.count, 2)
        XCTAssertEqual(t.host.phase.kind, .playing, "a min-1 game may continue solo")

        // A game needing 2+ players ends once the host is alone.
        let duo = Table(clients: 1, games: [AnyGame(StubbornDuel.self)])
        XCTAssertTrue(duo.host.startGame())
        duo.clients[0].leave()
        guard case let .gameOver(_, result) = duo.host.phase else { return XCTFail("expected game over") }
        XCTAssertEqual(result.headline, "Everyone else left")
        XCTAssertEqual(result.winners, [duo.host.me.id])
    }

    func testPeerThatNeverSaidHelloCannotInjectActions() async throws {
        let t = Table(clients: 1)
        t.host.selectGame("tic-tac-toe")
        t.host.startGame(seed: 5)
        let before = t.contexts(TicTacToe.self)[0].publicView
        let intruder = t.network.addPeer(named: "intruder")
        intruder.recordsEvents = true
        intruder.start()
        XCTAssertTrue(t.network[0].connectedPeers.contains(intruder.localPeer))
        let current = try XCTUnwrap(before.currentPlayer)
        for seq in 1...3 {
            try sendRaw(.action(GameCoding.encode(TicTacToe.Action.place(seq)), seq: 1000 + seq),
                        from: intruder, to: t.network[0].localPeer)
        }
        XCTAssertEqual(t.contexts(TicTacToe.self)[0].publicView, before)
        XCTAssertTrue(messages(in: intruder).isEmpty, "the intruder learns nothing, not even a rejection")
        XCTAssertNotNil(current)
    }

    func testMalformedAndDuplicateActionsAreIgnored() async throws {
        let t = Table(clients: 1)
        t.host.selectGame("tally")
        t.host.startGame()
        let clientPeer = t.network[1]
        let hostPeer = t.network[0].localPeer
        try sendRaw(.action(Data("garbage".utf8), seq: 100), from: clientPeer, to: hostPeer)
        try sendRaw(.action(GameCoding.encode(TallyGame.Action.bump), seq: 101), from: clientPeer, to: hostPeer)
        try sendRaw(.action(GameCoding.encode(TallyGame.Action.bump), seq: 101), from: clientPeer, to: hostPeer)
        try sendRaw(.action(GameCoding.encode(TallyGame.Action.bump), seq: 50), from: clientPeer, to: hostPeer)
        let ctx = t.contexts(TallyGame.self)[1]
        XCTAssertEqual(ctx.publicView.counts, [0, 1])
        XCTAssertNil(ctx.lastError, "malformed actions are logged, not rejected")
        try t.network[1].send(Data("not json".utf8), to: [hostPeer], mode: .reliable)
        XCTAssertEqual(t.host.phase.kind, .playing)
    }

    func testEffectsAnnounceToEveryoneAndHapticsAreTargeted() async {
        let t = Table(clients: 2)
        var hostEffects: [GameEffect] = [], clientEffects: [GameEffect] = []
        t.host.onEffect = { hostEffects.append($0) }
        t.clients[0].onEffect = { clientEffects.append($0) }
        t.host.selectGame("tally")
        t.host.startGame()
        let ctxs = t.contexts(TallyGame.self)
        ctxs[1].send(.announce("Hello table"))
        XCTAssertTrue(t.sessions.allSatisfy { $0.toasts.last?.message == "Hello table" })
        XCTAssertEqual(hostEffects, [.announce("Hello table")])

        ctxs[0].send(.buzz([t.players[1].id]))
        XCTAssertEqual(t.clients[0].lastHaptic?.kind, .medium)
        XCTAssertNil(t.clients[1].lastHaptic)
        XCTAssertNil(t.host.lastHaptic)
        XCTAssertEqual(clientEffects.last, .haptic(.medium, players: [t.players[1].id]))

        let firstID = t.clients[0].lastHaptic?.id
        ctxs[0].send(.buzz([]))   // empty = everyone, host included
        XCTAssertTrue(t.sessions.allSatisfy { $0.lastHaptic?.kind == .medium })
        XCTAssertNotEqual(t.clients[0].lastHaptic?.id, firstID, "a repeated haptic gets a fresh id")
    }

    func testScheduledTickFiresOnceWithRealElapsedTime() async {
        let t = Table(clients: 1)
        t.host.selectGame("tally")
        t.host.startGame()
        let client = t.contexts(TallyGame.self)[1]
        client.send(.schedule(10))
        XCTAssertEqual(t.host.debugPendingTick, 10)
        client.send(.schedule(0.03))       // replaces the 10 s tick
        XCTAssertEqual(t.host.debugPendingTick, 0.03)
        let fired = await waitUntil { client.publicView.ticks == 1 }
        XCTAssertTrue(fired)
        XCTAssertGreaterThanOrEqual(client.publicView.lastElapsed, 0.025)
        XCTAssertNil(t.host.debugPendingTick)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(client.publicView.ticks, 1, "the replaced tick never fires")

        client.send(.schedule(60))
        t.host.debugFireScheduledTick()
        XCTAssertEqual(client.publicView.ticks, 2)
        XCTAssertEqual(client.publicView.lastElapsed, 60)
        t.host.debugTick(elapsed: 0.5)
        XCTAssertEqual(client.publicView.ticks, 3)
    }

    func testRealtimeGameTicksSendsUnreliablyAndFinishesReliably() async {
        let t = Table(clients: 1)
        t.host.selectGame("fast-tally")
        t.host.startGame()
        let client = t.contexts(FastTally.self)[1]
        let ticked = await waitUntil { client.publicView.ticks >= 5 }
        XCTAssertTrue(ticked)
        XCTAssertGreaterThan(t.network.stats.unreliableSent, 0)
        XCTAssertGreaterThan(client.publicView.lastElapsed, 0)   // next to nothing right after a late tick
        XCTAssertLessThan(client.publicView.lastElapsed, 0.5)
        for _ in 0..<3 { client.send(.bump) }
        XCTAssertEqual(t.clients[0].phase.kind, .gameOver)
        let host = t.host.phase.result
        XCTAssertEqual(host, t.clients[0].phase.result)
        let ticksAtEnd = client.publicView.ticks
        XCTAssertEqual(client.publicView.counts, [0, 3], "final view arrived reliably")
        try? await Task.sleep(for: .milliseconds(60))
        XCTAssertNotNil(t.host.debugStateData(), "the finished match stays inspectable")
        XCTAssertEqual(client.publicView.ticks, ticksAtEnd, "tick loop stopped")
    }

    func testRealtimeGameSurvivesLossyNetwork() async {
        let t = Table(clients: 1, options: .init(dropProbability: 0.5, seed: 11))
        t.host.selectGame("fast-tally")
        t.host.startGame()
        let client = t.contexts(FastTally.self)[1]
        let ticked = await waitUntil { client.publicView.ticks >= 5 }
        XCTAssertTrue(ticked)
        XCTAssertGreaterThan(t.network.stats.dropped, 0)
        for _ in 0..<3 { client.send(.bump) }   // actions are reliable
        XCTAssertEqual(client.publicView.counts, [0, 3])
        XCTAssertEqual(t.clients[0].phase.kind, .gameOver)
    }

    func testFullMatchOverLatentNetwork() async {
        let t = Table(clients: 1, options: .init(latency: 0.002))
        await t.network.settle()
        t.host.selectGame("tic-tac-toe")
        await t.network.settle()
        XCTAssertTrue(t.host.startGame(seed: 9))
        await t.network.settle()
        let ctxs = t.contexts(TicTacToe.self)
        XCTAssertEqual(ctxs.count, 2)
        for cell in [0, 3, 1, 4, 2] {
            play([cell], on: ctxs)
            await t.network.settle()
        }
        XCTAssertEqual(t.host.phase.result, t.clients[0].phase.result)
        XCTAssertNotNil(t.host.phase.result)
    }

    func testLateJoinerWaitsInLobbyAndJoinsNextRound() async {
        let net = InMemoryNetwork(peerCount: 3)
        let people = testPlayers(3)
        let host = HostSession(transport: net[0], me: people[0], sessionName: "T", games: allTestGames)
        let early = ClientSession(transport: net[1], me: people[1], games: allTestGames)
        host.selectGame("tally")
        host.startGame()
        let late = ClientSession(transport: net[2], me: people[2], games: allTestGames)
        XCTAssertTrue(late.hasJoined)
        XCTAssertEqual(late.phase, .lobby)
        XCTAssertTrue(late.lobby.isGameInProgress)
        XCTAssertEqual(host.phase.runtime?.players.count, 2)
        let ctx = early.phase.runtime as! GameViewContext<TallyGame>
        for _ in 0..<3 { ctx.send(.bump) }
        XCTAssertEqual(early.phase.kind, .gameOver)
        XCTAssertEqual(late.phase, .lobby, "not part of that match")
        XCTAssertFalse(late.lobby.isGameInProgress)
        XCTAssertTrue(host.playAgain())
        XCTAssertEqual(late.phase.kind, .playing)
        XCTAssertEqual(late.phase.runtime?.players.count, 3)
    }

    func testClientWithoutTheGameStaysInLobby() async {
        let net = InMemoryNetwork(peerCount: 2)
        let people = testPlayers(2)
        let host = HostSession(transport: net[0], me: people[0], sessionName: "T", games: allTestGames)
        let client = ClientSession(transport: net[1], me: people[1], games: [AnyGame(TicTacToe.self)])
        host.selectGame("tally")
        // The host knows from the client's hello that its phone lacks the game, so it doesn't start it at all.
        XCTAssertFalse(host.canStart)
        XCTAssertEqual(host.startBlockedReason?.contains("needs to update KTG to play"), true)
        XCTAssertFalse(host.startGame())
        XCTAssertEqual(client.phase, .lobby)
        XCTAssertEqual(host.phase, .lobby)
    }

    func testAutoActionsRunOnHostAndClientsUntilTheProtocolCompletes() async {
        let t = Table(clients: 2, games: [AnyGame(AckGame.self)])
        XCTAssertTrue(t.host.startGame())
        // Nobody touched anything: every runtime acknowledged each round automatically.
        let results = t.sessions.compactMap(\.phase.result)
        XCTAssertEqual(results.count, 3)
        XCTAssertEqual(results.first?.headline, "All rounds acknowledged")

        let slow = Table(clients: 2, games: [AnyGame(AckGame.self)], options: .init(latency: 0.002))
        await slow.network.settle()
        XCTAssertTrue(slow.host.startGame())
        await slow.network.settle()
        XCTAssertEqual(slow.sessions.compactMap(\.phase.result).count, 3)
    }

    func testSoloSession() async {
        let me = testPlayers(1)[0]
        let solo = HostSession.solo(me: me, games: allTestGames)
        XCTAssertEqual(solo.games.map(\.id), ["tally", "fast-tally"], "only solo-capable games")
        XCTAssertNil(solo.lobby.selectedGameID)
        solo.selectGame("tally")
        XCTAssertTrue(solo.startGame())
        let ctx = solo.phase.runtime as! GameViewContext<TallyGame>
        XCTAssertTrue(ctx.isSolo)
        for _ in 0..<3 { ctx.send(.bump) }
        XCTAssertEqual(solo.phase.result?.winners, [me.id])
        XCTAssertTrue(solo.playAgain())
        XCTAssertEqual((solo.phase.runtime as? GameViewContext<TallyGame>)?.publicView.counts, [0])
        let single = HostSession.solo(me: me, games: [AnyGame(TallyGame.self)])
        XCTAssertEqual(single.lobby.selectedGameID, "tally")
        solo.leave()
        XCTAssertEqual(solo.phase, .disconnected)
    }
}
