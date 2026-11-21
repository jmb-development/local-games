import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Computer players, played headlessly in `BotArena` on a fake clock through the real view/action path.
final class BaseballBotTests: XCTestCase {
    /// Whole games at every table size end with a result, no rejected swing or pitch, in a sensible time.
    @MainActor
    func testBotGamesFinishWithoutRejections() async throws {
        var hits = 0, atBats = 0, homers = 0, runs = 0, seconds = 0.0, games = 0
        for count in 2...4 {
            for seed in 1...3 as ClosedRange<UInt64> {
                let skills = (0..<count).map { BotSkill(level: Double(($0 * 37 + Int(seed) * 23) % 100) / 100) }
                let arena = BotArena<Baseball>(skills: skills, seed: seed &+ UInt64(count) * 100)
                let result = try XCTUnwrap(arena.run(timeLimit: 3600), "\(count) players, seed \(seed)")
                XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
                XCTAssertEqual(result.standings.count, count)
                // Every inning is played, unless the mercy rule ends it sooner.
                if arena.state.ending != .mercy {
                    XCTAssertGreaterThanOrEqual(arena.state.inning, Baseball.innings)
                }
                for s in arena.state.stats.values {
                    hits += s.hits
                    atBats += s.atBats
                    homers += s.homeRuns
                }
                runs += arena.state.runs.reduce(0, +)
                seconds += arena.now
                games += 1
                print("Spoon Ball \(count)p seed \(seed): \(arena.state.runs) line \(arena.state.line) in \(Int(arena.now)) s — \(result.headline)")
            }
        }
        print("Spoon Ball bots: \(hits)/\(atBats) hits, \(homers) HR, \(Double(runs) / Double(games)) runs/game, \(Int(seconds / Double(games))) s/game")
        XCTAssertLessThan(seconds / Double(games), 15 * 60, "games stay short")
        XCTAssertGreaterThan(hits, 0)
    }

    /// The same seeds give the same game, move for move.
    @MainActor
    func testDeterministic() async throws {
        func play() throws -> (Baseball.State, GameResult) {
            let arena = BotArena<Baseball>(skills: [.medium, .hard, .easy], seed: 77)
            let result = try XCTUnwrap(arena.run(timeLimit: 3600))
            return (arena.state, result)
        }
        let (a, ra) = try play()
        let (b, rb) = try play()
        XCTAssertEqual(a, b)
        XCTAssertEqual(ra, rb)
    }

    /// An expert team beats an easy one clearly, from both sides.
    @MainActor
    func testExpertBeatsEasy() async throws {
        var wins = 0, games = 0
        for seed in 1...12 as ClosedRange<UInt64> {
            let expertFirst = seed % 2 == 0
            let arena = BotArena<Baseball>(skills: expertFirst ? [.expert, .easy] : [.easy, .expert], seed: seed)
            let result = try XCTUnwrap(arena.run(timeLimit: 3600))
            games += 1
            if result.winners == [arena.ids[expertFirst ? 0 : 1]] { wins += 1 }
        }
        XCTAssertGreaterThanOrEqual(wins, 9, "\(wins) of \(games)")
    }

    /// Someone leaving mid-game: the teammate takes over and the game still finishes.
    @MainActor
    func testBotsFinishAfterSomeoneLeaves() async throws {
        let arena = BotArena<Baseball>(skills: [.medium, .medium, .medium, .medium], seed: 5)
        arena.run(timeLimit: 40)
        XCTAssertNil(arena.result)
        arena.playerLeft(arena.ids[0])
        arena.playerLeft(arena.ids[3])
        let result = try XCTUnwrap(arena.run(timeLimit: 3600))
        XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
        XCTAssertEqual(result.standings.filter { $0.detail == "Left the game" }.count, 2)
    }

    /// A batter who never acts: the host calls every pitch and the game still ends.
    @MainActor
    func testIdleBatterStillFinishes() async throws {
        var players = [PlayerInfo].sample(2)
        players[1].isBot = true
        let arena = BotArena<Baseball>(players: players, seats: [players[1].id: .bot(.medium)], seed: 3)
        let result = try XCTUnwrap(arena.run(timeLimit: 7200))
        XCTAssertEqual(result.winners, [players[1].id])
    }
}
