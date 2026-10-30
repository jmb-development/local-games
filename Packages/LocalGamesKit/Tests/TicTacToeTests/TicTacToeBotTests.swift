import XCTest
import GameCore
@testable import TicTacToe

final class TicTacToeBotTests: XCTestCase {
    /// A seat that plays a uniformly random legal move after a short pause.
    static func randomPlayer(seed: UInt64) -> ScriptedBot<TicTacToe> {
        let box = RNGBox(seed: seed)
        return ScriptedBot { ctx in
            guard ctx.publicView.currentPlayer == ctx.me else { return .wait }
            let empty = ctx.publicView.board.indices.filter { ctx.publicView.board[$0] == nil }
            guard let cell = box.pick(empty) else { return .wait }
            return .play(.place(cell), after: 0.3)
        }
    }

    func testBestMovesFindsTheWinAndTheBlock() {
        // X to move can win at 2.
        let win: [TicTacToe.Mark?] = [.x, .x, nil, .o, .o, nil, nil, nil, nil]
        XCTAssertEqual(TicTacToeBot.bestMoves(win, for: .x), [2])
        // O to move must block X at 2 (O has no win).
        let block: [TicTacToe.Mark?] = [.x, .x, nil, nil, .o, nil, nil, nil, nil]
        XCTAssertEqual(TicTacToeBot.bestMoves(block, for: .o), [2])
    }

    func testSlipChanceFallsWithSkill() {
        let p = PlayerID("p")
        XCTAssertEqual(TicTacToeBot(me: p, skill: .expert, seed: 1).slipChance, 0)
        XCTAssertGreaterThan(TicTacToeBot(me: p, skill: .easy, seed: 1).slipChance,
                             TicTacToeBot(me: p, skill: .hard, seed: 1).slipChance)
    }

    @MainActor
    func testExpertNeverLosesToRandom() async throws {
        for seed in 1...60 as ClosedRange<UInt64> {
            let players = [PlayerInfo].sample(2)
            let arena = BotArena<TicTacToe>(players: players,
                                            seats: [players[0].id: .bot(.expert),
                                                    players[1].id: .custom(Self.randomPlayer(seed: seed))],
                                            seed: seed)
            let result = try XCTUnwrap(arena.run(), "seed \(seed)")
            XCTAssertTrue(result.winners.contains(players[0].id), "expert lost on seed \(seed)")
            XCTAssertTrue(arena.rejections.isEmpty, "seed \(seed): \(arena.rejections)")
        }
    }

    @MainActor
    func testExpertVsExpertAlwaysDraws() async throws {
        for seed in 1...20 as ClosedRange<UInt64> {
            let arena = BotArena<TicTacToe>(skills: [.expert, .expert], seed: seed)
            let result = try XCTUnwrap(arena.run())
            XCTAssertEqual(result.winners.count, 2, "seed \(seed): \(result.headline)")
        }
    }

    @MainActor
    func testEasyLosesToExpertMostOfTheTime() async throws {
        var easyLosses = 0, easyWins = 0
        let games = 80
        for seed in 1...UInt64(games) {
            // Alternate seats so both bots play X and O.
            let skills: [BotSkill] = seed % 2 == 0 ? [.easy, .expert] : [.expert, .easy]
            let arena = BotArena<TicTacToe>(skills: skills, seed: seed)
            let result = try XCTUnwrap(arena.run())
            let easy = arena.ids[seed % 2 == 0 ? 0 : 1]
            if result.winners == [easy] { easyWins += 1 }
            if !result.winners.contains(easy) { easyLosses += 1 }
        }
        XCTAssertEqual(easyWins, 0)
        XCTAssertGreaterThan(easyLosses, games / 2)
    }

    @MainActor
    func testHigherSkillScoresBetterThanLower() async throws {
        func points(_ a: BotSkill, vs b: BotSkill) throws -> Double {
            var total = 0.0
            for seed in 1...UInt64(80) {
                let first = seed % 2 == 0
                let arena = BotArena<TicTacToe>(skills: first ? [a, b] : [b, a], seed: seed)
                let result = try XCTUnwrap(arena.run())
                let me = arena.ids[first ? 0 : 1]
                if result.winners == [me] { total += 1 } else if result.winners.contains(me) { total += 0.5 }
            }
            return total
        }
        XCTAssertGreaterThan(try points(.hard, vs: .easy), 40)
        XCTAssertGreaterThan(try points(.medium, vs: .easy), 40)
    }

    @MainActor
    func testThinkDelaysLookHuman() async throws {
        let arena = BotArena<TicTacToe>(skills: [.medium, .medium], seed: 7)
        XCTAssertNotNil(arena.run())
        let moves = arena.acceptedActions.values.reduce(0, +)
        XCTAssertGreaterThanOrEqual(moves, 5)
        // Every move waited at least the shortest think time, and the whole game took a believable while.
        XCTAssertGreaterThanOrEqual(arena.now, Double(moves) * BotThinkTime.obvious.lowerBound)
        XCTAssertLessThanOrEqual(arena.now, Double(moves) * BotThinkTime.turn.upperBound + 1)
    }

    @MainActor
    func testBotWaitsWhenItIsNotItsTurnAndSurvivesOpponentLeaving() async throws {
        let players = [PlayerInfo].sample(2)
        let arena = BotArena<TicTacToe>(players: players, seats: [players[0].id: .bot(.expert)], seed: 3)
        arena.advance(by: 30)
        // The idle opponent never moves: at most one bot move happens, and it never moves out of turn.
        XCTAssertLessThanOrEqual(arena.acceptedActions[players[0].id] ?? 0, 1)
        XCTAssertTrue(arena.rejections.isEmpty)
        arena.playerLeft(players[1].id)
        XCTAssertEqual(arena.result?.winners, [players[0].id])
    }
}

/// Shared mutable RNG for `ScriptedBot` closures in tests.
final class RNGBox: @unchecked Sendable {
    private var rng: GameRNG
    private let lock = NSLock()
    init(seed: UInt64) { rng = GameRNG(seed: seed) }
    func pick<T>(_ items: [T]) -> T? {
        lock.lock(); defer { lock.unlock() }
        return rng.element(of: items)
    }
}
