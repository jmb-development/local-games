import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Real flight keeps the game's balance: runs a game, home runs, what contact turns into and how often a chance
/// is taken stay close to the rules table's, with computers of every strength on both sides, and the youngest
/// players still get hits and home runs.
final class BaseballFlightBalanceTests: XCTestCase {
    /// Games per skill and setting (`SPOONBALL_BALANCE_GAMES` raises it for a fuller table; the bounds below hold
    /// with room to spare at the default and tighten as it grows).
    private var games: Int { Int(ProcessInfo.processInfo.environment["SPOONBALL_BALANCE_GAMES"] ?? "") ?? 120 }

    func testRealFlightKeepsTheBalance() throws {
        for skill in [0.0, 0.15, 1.0] {
            let off = try BalanceRun.measure(skill: skill, flight: false, games: games)
            let on = try BalanceRun.measure(skill: skill, flight: true, games: games)
            print("Spoon Ball balance skill \(skill) flight off: \(off)")
            print("Spoon Ball balance skill \(skill) flight on:  \(on)")
            let label = "skill \(skill)"
            XCTAssertEqual(on.runsPerGame / off.runsPerGame, 1, accuracy: 0.2, "runs a game, \(label)")
            XCTAssertEqual(on.homeRunShare, off.homeRunShare, accuracy: 0.02, "home runs a ball in play, \(label)")
            XCTAssertEqual(on.hitShare, off.hitShare, accuracy: 0.05, "hits a ball in play, \(label)")
            XCTAssertEqual(on.foulShare, off.foulShare, accuracy: 0.03, "fouls a contact, \(label)")
            XCTAssertEqual(on.catchRate, off.catchRate, accuracy: 0.05, "chances taken, \(label)")
            XCTAssertEqual(on.chancesPerBall, off.chancesPerBall, accuracy: 0.15, "chances a ball in play, \(label)")
            // Every kind of hit still happens.
            XCTAssertGreaterThan(on.singles, 0, label)
            XCTAssertGreaterThan(on.doubles, 0, label)
            XCTAssertGreaterThan(on.triples, 0, label)
            XCTAssertGreaterThan(on.homeRuns, 0, label)
        }
        // The youngest players (computers at the bottom of the range) still get plenty of hits and home runs.
        let kids = try BalanceRun.measure(skill: 0, flight: true, games: games, firstSeed: 1000)
        XCTAssertGreaterThan(kids.hitShare, 0.35)
        XCTAssertGreaterThan(kids.homeRunsPerGame, 0.5)
        XCTAssertGreaterThan(kids.runsPerGame, 4)
    }
}
