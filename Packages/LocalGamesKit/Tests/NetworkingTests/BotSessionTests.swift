import XCTest
import GameCore
import TicTacToe
@testable import Networking

// Bots for the test games: FastTally bumps on every tick; AckGame's bots only run the ack protocol.
extension FastTally: BotPlayable {
    struct Bot: GameBot {
        typealias Game = FastTally
        mutating func act(_ context: BotContext<FastTally>) -> BotDecision<TallyGame.Action> {
            context.tickElapsed > 0 ? .play(.bump) : .wait
        }
    }
    static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> Bot { Bot() }
}

extension AckGame: BotPlayable {
    static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> IdleBot<AckGame> {
        IdleBot()
    }
}

@MainActor
final class BotSessionTests: XCTestCase {
    let ttt = AnyGame(TicTacToe.self)

    /// A host on its own private network (like `vsComputer`) whose bots think on a manual clock.
    func soloHost(games: [AnyGame], maxPlayers: Int = PlayerPalette.count) -> (HostSession, ManualBotClock) {
        let net = InMemoryNetwork(peerCount: 1)
        let host = HostSession(transport: net[0], me: testPlayers(1)[0], sessionName: "Bots", games: games,
                               maxPlayers: maxPlayers, reconnectGrace: 0)
        let clock = ManualBotClock()
        host.makeBotClock = { clock }
        return (host, clock)
    }

    /// Plays the human's tic-tac-toe moves (first free cell) and lets bots think, until the match ends.
    func playOut(_ host: HostSession, clock: ManualBotClock) {
        for _ in 0..<40 where host.phase.kind == .playing {
            guard let ctx = host.phase.runtime as? GameViewContext<TicTacToe> else { return XCTFail("no runtime") }
            if ctx.publicView.currentPlayer == host.me.id, let cell = ctx.publicView.board.firstIndex(where: { $0 == nil }) {
                ctx.send(.place(cell))
            } else {
                clock.advance(by: 2)
            }
        }
    }

    func testAddAndRemoveBotsInTheLobby() async throws {
        let t = Table(clients: 1)
        let a = try XCTUnwrap(t.host.addBot(skill: .hard))
        let b = try XCTUnwrap(t.host.addBot())
        XCTAssertTrue(a.isBot && b.isBot)
        XCTAssertEqual(t.host.bots.map(\.id), [a.id, b.id])
        XCTAssertEqual(t.host.humanCount, 2)
        XCTAssertEqual(t.host.botSkills[a.id], .hard)
        XCTAssertEqual(t.host.botSkills[b.id], .medium)
        XCTAssertEqual(Set(t.host.lobby.players.map(\.colorIndex)).count, 4, "bots get free colours")
        XCTAssertNotEqual(a.name, b.name)
        // Clients see them, flagged as bots.
        XCTAssertEqual(t.clients[0].lobby.players.filter(\.isBot).map(\.id), [a.id, b.id])

        t.host.setBotSkill(a.id, .easy)
        XCTAssertEqual(t.host.botSkills[a.id], .easy)
        t.host.setBotSkill(t.players[1].id, .easy)
        XCTAssertNil(t.host.botSkills[t.players[1].id], "humans have no skill")
        t.host.setAllBotSkills(.expert)
        XCTAssertEqual(Set(t.host.botSkills.values), [.expert])

        t.host.removeBot(a.id)
        t.host.removeBot(t.players[1].id)   // not a bot: ignored
        XCTAssertEqual(t.host.lobby.players.count, 3)
        t.host.kick(b.id)                   // kicking a bot just removes it
        XCTAssertEqual(t.host.bots, [])
        XCTAssertTrue(t.host.botSkills.isEmpty)
        XCTAssertEqual(t.clients[0].lobby.players.count, 2)
        XCTAssertEqual(t.clients[0].phase, .lobby, "the client was not disturbed")
    }

    func testBotsCountTowardMinAndMaxPlayers() async throws {
        let (host, _) = soloHost(games: [ttt], maxPlayers: 3)
        host.selectGame("tic-tac-toe")
        XCTAssertFalse(host.canStart)
        XCTAssertNotNil(host.addBot())
        XCTAssertTrue(host.canStart)
        XCTAssertNotNil(host.addBot())
        XCTAssertEqual(host.startBlockedReason, "Tic-Tac-Toe is for up to 2 players. Remove someone or pick another game.")
        XCTAssertFalse(host.canAddBot)
        XCTAssertNil(host.addBot(), "the session is full")
    }

    func testGamesWithoutBotsCannotStartWithBots() async throws {
        let (host, _) = soloHost(games: [AnyGame(TallyGame.self)])
        host.selectGame("tally")
        XCTAssertTrue(host.canStart)
        host.addBot()
        XCTAssertEqual(host.startBlockedReason, "Tally needs real people. Remove the computer players to start.")
        XCTAssertFalse(host.startGame())
    }

    func testVsComputerPlaysAWholeMatchOfflineThenRematches() async throws {
        let me = testPlayers(1)[0]
        XCTAssertNil(HostSession.vsComputer(me: me, game: ttt, opponents: 2, skill: .easy), "tic-tac-toe has one opponent")
        XCTAssertNil(HostSession.vsComputer(me: me, game: AnyGame(TallyGame.self), opponents: 1, skill: .easy))
        let host = try XCTUnwrap(HostSession.vsComputer(me: me, game: ttt, opponents: 1, skill: .expert))
        let clock = ManualBotClock()
        host.makeBotClock = { clock }
        XCTAssertTrue(host.isVsComputer)
        XCTAssertTrue(host.transport.connectedPeers.isEmpty, "no other phone, no radio")
        XCTAssertEqual(host.lobby.maxPlayers, 2)
        XCTAssertEqual(host.bots.count, 1)
        XCTAssertEqual(host.selectedGame?.id, "tic-tac-toe")
        var finished: [GameResult] = []
        host.onMatchFinished = { _, result in finished.append(result) }

        XCTAssertTrue(host.startGame(seed: 4))
        playOut(host, clock: clock)
        let result = try XCTUnwrap(host.phase.result)
        XCTAssertEqual(finished, [result])
        let bot = host.bots[0].id
        XCTAssertTrue(result.winners.contains(bot), "a first-free-cell human never beats the expert")

        // Rematch: same opponent, fresh board, and it plays to a result again.
        XCTAssertTrue(host.playAgain(seed: 9))
        XCTAssertEqual(host.bots.map(\.id), [bot])
        playOut(host, clock: clock)
        XCTAssertNotNil(host.phase.result)
        XCTAssertEqual(finished.count, 2)

        host.returnToLobby()
        XCTAssertEqual(host.bots.map(\.id), [bot], "returning to the lobby keeps the bots")
        XCTAssertEqual(host.lobby.players.count, 2)
        XCTAssertTrue(host.awayPlayers.isEmpty)
    }

    func testBotThinksBeforeMoving() async throws {
        let me = testPlayers(1)[0]
        let host = try XCTUnwrap(HostSession.vsComputer(me: me, game: ttt, opponents: 1, skill: .medium))
        let clock = ManualBotClock()
        host.makeBotClock = { clock }
        // Find a seed where the bot moves first.
        for seed in 1...20 as ClosedRange<UInt64> {
            host.returnToLobby()
            XCTAssertTrue(host.startGame(seed: seed))
            let ctx = try XCTUnwrap(host.phase.runtime as? GameViewContext<TicTacToe>)
            guard ctx.publicView.currentPlayer != me.id else { continue }
            XCTAssertEqual(TicTacToe.marksPlaced(ctx.publicView), 0)
            clock.advance(by: BotThinkTime.turn.lowerBound / 2)
            XCTAssertEqual(TicTacToe.marksPlaced(ctx.publicView), 0, "still thinking")
            clock.advance(by: BotThinkTime.turn.upperBound)
            XCTAssertEqual(TicTacToe.marksPlaced(ctx.publicView), 1)
            XCTAssertEqual(ctx.publicView.currentPlayer, me.id)
            return
        }
        XCTFail("the bot never moved first")
    }

    func testRemovingABotMidMatchFeedsPlayerLeftAndStopsIt() async throws {
        let (host, clock) = soloHost(games: [ttt])
        host.selectGame("tic-tac-toe")
        let bot = try XCTUnwrap(host.addBot(skill: .expert))
        XCTAssertTrue(host.startGame(seed: 1))
        host.removeBot(bot.id)
        XCTAssertEqual(host.phase.result?.winners, [host.me.id])
        clock.advance(by: 10)                    // nothing pending fires into the finished match
        XCTAssertEqual(host.lobby.players.count, 1)
    }

    func testHumanTakesABotSeatInAFullLobby() async throws {
        let net = InMemoryNetwork(peerCount: 2)
        let people = testPlayers(2)
        let host = HostSession(transport: net[0], me: people[0], sessionName: "Full", games: allTestGames,
                               maxPlayers: 2, reconnectGrace: 0)
        let bot = try XCTUnwrap(host.addBot())
        XCTAssertTrue(host.lobby.isFull)
        let client = ClientSession(transport: net[1], me: people[1], games: allTestGames, reconnectGrace: 0)
        XCTAssertTrue(client.hasJoined)
        XCTAssertNil(host.lobby.player(bot.id))
        XCTAssertNotNil(host.lobby.player(people[1].id))
        XCTAssertTrue(host.bots.isEmpty)
    }

    func testJoinersCannotPoseAsBots() async throws {
        let net = InMemoryNetwork(peerCount: 3)
        let people = testPlayers(2)
        let host = HostSession(transport: net[0], me: people[0], sessionName: "T", games: allTestGames, reconnectGrace: 0)
        let bot = try XCTUnwrap(host.addBot())
        var sneaky = people[1]
        sneaky.isBot = true
        _ = ClientSession(transport: net[1], me: sneaky, games: allTestGames, reconnectGrace: 0)
        XCTAssertEqual(host.lobby.player(people[1].id)?.isBot, false)
        // Claiming a bot's ID is refused.
        let impostor = PlayerInfo(id: bot.id, name: "Imp", avatar: "cat.fill")
        let imp = ClientSession(transport: net[2], me: impostor, games: allTestGames, reconnectGrace: 0)
        XCTAssertFalse(imp.hasJoined)
        XCTAssertEqual(host.lobby.players.filter { $0.id == bot.id }.count, 1)
        XCTAssertEqual(host.lobby.player(bot.id)?.isBot, true)
    }

    func testRealTimeBotsActOnEveryTick() async throws {
        let (host, _) = soloHost(games: [AnyGame(FastTally.self)])
        host.selectGame("fast-tally")
        let bot = try XCTUnwrap(host.addBot())
        XCTAssertTrue(host.startGame(seed: 1))
        for _ in 0..<3 { host.debugTick(elapsed: 0.02) }
        let result = try XCTUnwrap(host.phase.result)
        XCTAssertEqual(result.winners, [bot.id], "the bot bumped once per tick and reached 3 first")
    }

    func testBotsRunProtocolStepsLikeClients() async throws {
        let (host, _) = soloHost(games: [AnyGame(AckGame.self)])
        host.selectGame("ack")
        host.addBot()
        host.addBot()
        XCTAssertTrue(host.startGame(seed: 1))
        XCTAssertEqual(host.phase.result?.headline, "All rounds acknowledged",
                       "every round needed the bots' auto acks")
    }

    func testLeavingStopsBots() async throws {
        let (host, clock) = soloHost(games: [ttt])
        host.selectGame("tic-tac-toe")
        host.addBot()
        XCTAssertTrue(host.startGame(seed: 2))
        host.leave()
        clock.advance(by: 10)
        XCTAssertEqual(host.phase, .disconnected)
        XCTAssertNil(host.addBot())
    }

    func testBotsInALANMatchPlayAlongsideClients() async throws {
        let t = Table(clients: 1, games: [AnyGame(FastTally.self)])
        let clock = ManualBotClock()
        t.host.makeBotClock = { clock }
        t.host.selectGame("fast-tally")
        t.host.addBot()
        XCTAssertTrue(t.host.startGame(seed: 1))
        XCTAssertEqual(t.clients[0].phase.kind, .playing)
        let players = try XCTUnwrap(t.clients[0].phase.runtime?.players)
        XCTAssertEqual(players.filter(\.isBot).count, 1)
        for _ in 0..<3 { t.host.debugTick(elapsed: 0.02) }
        XCTAssertNotNil(t.host.phase.result)
        let ok = await waitUntil { t.clients[0].phase.kind == .gameOver }
        XCTAssertTrue(ok)
    }
}
