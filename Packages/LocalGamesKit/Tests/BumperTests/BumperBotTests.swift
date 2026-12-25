import XCTest
import GameCore
import RealtimeKit
@testable import Bumper

/// Computer players, played headlessly in `BotArena` on a fake clock.
final class BumperBotTests: XCTestCase {
    /// Matches at every table size finish with a result, no rejected input, and sensible round counts.
    @MainActor
    func testBotMatchesFinishWithoutRejections() async throws {
        for count in 2...6 {
            for seed in 1...3 as ClosedRange<UInt64> {
                let skills = (0..<count).map { BotSkill(level: Double(($0 * 37 + Int(seed) * 11) % 100) / 100) }
                let arena = BotArena<Bumper>(skills: skills, seed: seed &+ UInt64(count) * 100)
                let result = try XCTUnwrap(arena.run(timeLimit: 900), "\(count) players, seed \(seed)")
                XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
                XCTAssertEqual(result.standings.count, count)
                let rounds = arena.state.round
                XCTAssertLessThanOrEqual(rounds, Bumper.maxRounds)
                let top = arena.state.pucks.map(\.wins).max() ?? 0
                XCTAssertTrue(top >= arena.state.winsNeeded || rounds == Bumper.maxRounds)
                print("Bumper \(count)p seed \(seed): \(rounds) rounds in \(Int(arena.now)) s — \(result.headline)")
            }
        }
    }

    /// Hard beats easy clearly one on one, from both seats.
    @MainActor
    func testHardBeatsEasy() async throws {
        var wins = 0, matches = 0
        for seed in 1...30 as ClosedRange<UInt64> {
            let first = seed % 2 == 0
            let arena = BotArena<Bumper>(skills: first ? [.hard, .easy] : [.easy, .hard], seed: seed)
            let result = try XCTUnwrap(arena.run(timeLimit: 900))
            XCTAssertTrue(arena.rejections.isEmpty)
            matches += 1
            if result.winners == [arena.ids[first ? 0 : 1]] { wins += 1 }
        }
        print("Bumper hard vs easy: \(wins)/\(matches)")
        XCTAssertGreaterThan(wins, 24)
    }

    /// In a free-for-all of one expert and three easy bots, the expert wins most matches.
    @MainActor
    func testExpertWinsFreeForAll() async throws {
        var wins = 0
        for seed in 1...12 as ClosedRange<UInt64> {
            let seat = Int(seed % 4)
            var skills = [BotSkill](repeating: .easy, count: 4)
            skills[seat] = .expert
            let arena = BotArena<Bumper>(skills: skills, seed: seed &+ 500)
            let result = try XCTUnwrap(arena.run(timeLimit: 900))
            XCTAssertTrue(arena.rejections.isEmpty)
            if result.winners == [arena.ids[seat]] { wins += 1 }
        }
        print("Bumper expert vs 3 easy: \(wins)/12")
        XCTAssertGreaterThanOrEqual(wins, 8)
    }

    /// Rounds really are short: bots end most rounds by knocking each other off well before the time limit.
    @MainActor
    func testRoundsEndByKnockoutsMostly() async throws {
        let arena = BotArena<Bumper>(skills: [.medium, .medium, .hard], seed: 77)
        _ = try XCTUnwrap(arena.run(timeLimit: 900))
        let timeouts = announcements(arena.effects).filter { $0.hasPrefix("Time is up") }.count
        let rounds = arena.state.round
        print("Bumper 3p medium/medium/hard: \(rounds) rounds, \(timeouts) timeouts, \(Int(arena.now)) s")
        XCTAssertLessThanOrEqual(timeouts * 2, rounds)
        XCTAssertLessThan(arena.now / Double(rounds), 40)
    }

    /// Rounds last: hardly any is over in five seconds, a usual one takes ten to thirty, and none drags on to the time
    /// limit as a rule. With the App Store's 1.0, two thirds of two easy computers' rounds were over within five.
    @MainActor
    func testRoundsLast() async throws {
        for (count, skill) in [(2, BotSkill.easy), (2, .hard), (4, .easy), (4, .medium), (6, .medium)] {
            var lengths: [Double] = []
            for seed in 1...5 as ClosedRange<UInt64> {
                let arena = BotArena<Bumper>(skills: [BotSkill](repeating: skill, count: count), seed: seed &* 31)
                var fight = 0
                while arena.state.phase != .finished, arena.now < 900 {
                    arena.advance(by: Bumper.dt)
                    if arena.state.phase == .fight {
                        fight = arena.state.fightSteps
                    } else if fight > 0 {
                        lengths.append(Double(fight) * Bumper.dt)
                        fight = 0
                    }
                }
            }
            lengths.sort()
            let median = lengths[lengths.count / 2]
            let short = Double(lengths.filter { $0 < 5 }.count) / Double(lengths.count)
            print("Bumper \(count)p level \(skill.level): median \(Int(median)) s, \(Int(short * 100))% under 5 s, "
                    + "longest \(Int(lengths.last ?? 0)) s, \(lengths.count) rounds")
            XCTAssertLessThanOrEqual(short, 0.05, "\(count) players")
            XCTAssertTrue((10.0...33.0).contains(median), "\(count) players: \(median) s")
        }
    }

    /// A human who leaves mid-match: the bots finish without them.
    @MainActor
    func testBotsFinishAfterSomeoneLeaves() async throws {
        let arena = BotArena<Bumper>(skills: [.medium, .medium, .medium], seed: 9)
        arena.advance(by: 10)
        arena.playerLeft(arena.ids[1])
        let result = try XCTUnwrap(arena.run(timeLimit: 900))
        XCTAssertTrue(arena.rejections.isEmpty)
        XCTAssertEqual(result.standings.last?.playerID, arena.ids[1])
        XCTAssertEqual(result.standings.last?.detail, "Left the game")
    }

    /// An idle seat (nobody touching the phone) loses to a bot.
    @MainActor
    func testBotBeatsIdlePlayer() async throws {
        let players = [PlayerInfo].sample(2)
        let arena = BotArena<Bumper>(players: players, seats: [players[0].id: .bot(.easy), players[1].id: .idle],
                                     seed: 3)
        let result = try XCTUnwrap(arena.run(timeLimit: 900))
        XCTAssertEqual(result.winners, [players[0].id])
    }
}
