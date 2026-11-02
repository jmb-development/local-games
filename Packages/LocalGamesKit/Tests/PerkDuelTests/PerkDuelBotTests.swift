import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// Computer players, fought headlessly in `BotArena` on a fake clock.
final class PerkDuelBotTests: XCTestCase {
    @MainActor
    func testTwoBotsFinishAMatchWithoutRejections() async throws {
        for seed in 1...4 as ClosedRange<UInt64> {
            let arena = BotArena<PerkDuel>(skills: [.medium, .medium], seed: seed)
            let result = try XCTUnwrap(arena.run(timeLimit: 900), "seed \(seed) never finished")
            XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
            XCTAssertEqual(result.winners.count, 1)
            let winner = try XCTUnwrap(arena.state.fighters.first { $0.id == result.winners[0] })
            XCTAssertEqual(winner.wins, arena.state.winsToTake)
            // Losers picked perks along the way.
            XCTAssertGreaterThan(arena.state.fighters.map(\.perks.count).reduce(0, +), 0)
        }
    }

    @MainActor
    func testFourBotsFinishAMatch() async throws {
        for seed in 1...2 as ClosedRange<UInt64> {
            let arena = BotArena<PerkDuel>(skills: [.easy, .medium, .hard, .expert], seed: seed)
            let result = try XCTUnwrap(arena.run(timeLimit: 1500), "seed \(seed) never finished")
            XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
            XCTAssertEqual(result.standings.count, 4)
            XCTAssertEqual(arena.state.winsToTake, 4)
        }
    }

    @MainActor
    func testHardBeatsEasy() async throws {
        var wins = 0
        let matches = 16
        for seed in 1...UInt64(matches) {
            let first = seed % 2 == 0
            let arena = BotArena<PerkDuel>(skills: first ? [.hard, .easy] : [.easy, .hard], seed: seed)
            let result = try XCTUnwrap(arena.run(timeLimit: 900))
            XCTAssertTrue(arena.rejections.isEmpty)
            if result.winners == [arena.ids[first ? 0 : 1]] { wins += 1 }
        }
        print("hard beat easy in \(wins) of \(matches)")
        XCTAssertGreaterThanOrEqual(wins, matches * 3 / 4)
    }

    @MainActor
    func testSameSeedSameMatch() async throws {
        let a = BotArena<PerkDuel>(skills: [.medium, .hard], seed: 9)
        let b = BotArena<PerkDuel>(skills: [.medium, .hard], seed: 9)
        let ra = try XCTUnwrap(a.run(timeLimit: 900))
        let rb = try XCTUnwrap(b.run(timeLimit: 900))
        XCTAssertEqual(ra, rb)
        XCTAssertEqual(a.state, b.state)
    }

    @MainActor
    func testSurvivesABotLeavingMidMatch() async throws {
        let arena = BotArena<PerkDuel>(skills: [.medium, .medium, .medium], seed: 3)
        arena.advance(by: 20)
        arena.playerLeft(arena.ids[1])
        let result = try XCTUnwrap(arena.run(timeLimit: 1200))
        XCTAssertTrue(arena.rejections.isEmpty)
        XCTAssertEqual(result.standings.last?.playerID, arena.ids[1])
        XCTAssertEqual(result.standings.last?.detail, "Left the table")
    }

    @MainActor
    func testBotsPickPerksBeforeTheTimerRunsOut() async throws {
        let arena = BotArena<PerkDuel>(skills: [.hard, .easy], seed: 5)
        var sawPicking = false
        while !arena.isOver && arena.now < 900 {
            _ = arena.step()
            if arena.state.phase == .picking {
                sawPicking = true
                // Bots think for at most a few seconds.
                XCTAssertGreaterThan(arena.state.phaseSteps, PerkDuel.Tuning.pickSteps - 5 * 30)
            }
        }
        XCTAssertTrue(sawPicking)
    }

    func testBotPicksTheStrongestPerkAtExpert() {
        var bot = PerkDuelBot(me: PlayerID("p1"), skill: .expert, seed: 1)
        let offer: [Perk] = [.spatula, .snackBack, .skewer]
        XCTAssertEqual(bot.choosePerk(offer, owned: []), .snackBack)
    }

    func testClosestApproach() {
        let (d, t) = PerkDuelBot.closestApproach(shot: Vec2(0, 0), vel: Vec2(100, 0), to: Vec2(30, 5))
        XCTAssertEqual(d, 5, accuracy: 1e-9)
        XCTAssertEqual(t, 0.3, accuracy: 1e-9)
    }
}
