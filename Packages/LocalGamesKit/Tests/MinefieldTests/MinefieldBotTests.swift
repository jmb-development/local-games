import XCTest
import GameCore
@testable import Minefield

final class MinefieldBotTests: XCTestCase {
    func testPlansAreAlwaysValid() {
        for n in 2...6 {
            let board = Minefield.Board.forPlayers(n)
            for level in stride(from: 0.0, through: 1.0, by: 0.1) {
                var rng = GameRNG(seed: UInt64(n * 100) + UInt64(level * 10))
                let plan = MinefieldBot.plan(board: board, skill: BotSkill(level: level), rng: &rng)
                XCTAssertEqual(Set(plan.mines).count, board.mines)
                XCTAssertTrue(plan.mines.allSatisfy(board.contains))
                XCTAssertTrue(board.contains(plan.treasure))
                XCTAssertFalse(plan.mines.contains(plan.treasure))
            }
        }
    }

    func testExpertPlantersGuardTheTreasure() {
        let board = Minefield.Board.forPlayers(2)
        var guarded = 0, randomGuarded = 0
        for seed in 1...200 as ClosedRange<UInt64> {
            var rng = GameRNG(seed: seed)
            let expert = MinefieldBot.plan(board: board, skill: .expert, rng: &rng)
            guarded += board.neighbours(of: expert.treasure).filter(expert.mines.contains).count
            let easy = MinefieldBot.plan(board: board, skill: BotSkill(level: 0), rng: &rng)
            randomGuarded += board.neighbours(of: easy.treasure).filter(easy.mines.contains).count
        }
        XCTAssertGreaterThan(guarded, randomGuarded * 2)
    }

    @MainActor
    func testAllBotMatchesFinishCleanlyAtEveryTableSize() async throws {
        for n in 2...6 {
            for seed in 1...4 as ClosedRange<UInt64> {
                let skills = (0..<n).map { BotSkill(level: Double(($0 + Int(seed)) % 4) / 3) }
                let arena = BotArena<Minefield>(skills: skills, seed: seed &* 31 &+ UInt64(n))
                let result = try XCTUnwrap(arena.run(timeLimit: 7200), "n \(n) seed \(seed)")
                XCTAssertEqual(result.standings.count, n)
                XCTAssertTrue(arena.rejections.isEmpty, "n \(n) seed \(seed): \(arena.rejections)")
                // Every round was played out by digging, not by the clock.
                XCTAssertFalse(arena.effects.contains { if case let .announce(t) = $0 { return t.contains("ran out of time") }; return false })
            }
        }
    }

    @MainActor
    func testBotsPointBeforeTheyDig() async throws {
        let arena = BotArena<Minefield>(skills: [.medium, .medium], seed: 5)
        var sawPointer = false
        while arena.step(until: 7200) {
            if arena.publicView().phase == .sweeping, !arena.publicView().pointers.isEmpty { sawPointer = true }
        }
        XCTAssertTrue(sawPointer)
        XCTAssertNotNil(arena.result)
    }

    @MainActor
    func testHigherSkillScoresMoreThanLower() async throws {
        func wins(_ a: BotSkill, vs b: BotSkill, games: Int) throws -> (wins: Int, losses: Int) {
            var w = 0, l = 0
            for seed in 1...UInt64(games) {
                let first = seed % 2 == 0
                let arena = BotArena<Minefield>(skills: first ? [a, b] : [b, a], seed: seed)
                let result = try XCTUnwrap(arena.run(timeLimit: 7200))
                let me = arena.ids[first ? 0 : 1]
                if result.winners == [me] { w += 1 } else if !result.winners.contains(me) { l += 1 }
                XCTAssertTrue(arena.rejections.isEmpty)
            }
            return (w, l)
        }
        let hardVsEasy = try wins(.expert, vs: .easy, games: 30)
        XCTAssertGreaterThan(hardVsEasy.wins, hardVsEasy.losses * 2, "\(hardVsEasy)")
        let mediumVsEasy = try wins(.medium, vs: .easy, games: 60)
        XCTAssertGreaterThan(mediumVsEasy.wins, mediumVsEasy.losses, "\(mediumVsEasy)")
    }

    @MainActor
    func testStrongSweeperDigsFewerMines() async throws {
        // Same fields, one sweeper each: count mines hit per round.
        func hits(_ sweeper: BotSkill) throws -> Int {
            var total = 0
            for seed in 1...30 as ClosedRange<UInt64> {
                let arena = BotArena<Minefield>(skills: [.medium, sweeper], seed: seed)
                arena.run(timeLimit: 7200)
                total += arena.state.history.filter { arena.state.planters[$0.round] == arena.ids[0] }.map(\.hits).reduce(0, +)
            }
            return total
        }
        XCTAssertLessThan(try hits(.expert), try hits(BotSkill(level: 0)))
    }

    @MainActor
    func testBotSurvivesOthersLeavingAndAnIdleHuman() async throws {
        let players = [PlayerInfo].sample(4)
        let arena = BotArena<Minefield>(players: players,
                                        seats: [players[1].id: .bot(.hard), players[2].id: .bot(.easy),
                                                players[3].id: .bot(.medium)],
                                        seed: 9)
        // The idle human never moves: timers carry the game.
        arena.advance(by: 400)
        XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
        arena.playerLeft(players[0].id)
        arena.playerLeft(players[2].id)
        let result = try XCTUnwrap(arena.run(timeLimit: 7200))
        XCTAssertEqual(result.standings.count, 4)
        XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
    }
}
