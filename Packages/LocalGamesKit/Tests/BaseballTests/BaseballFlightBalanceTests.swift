import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Real flight keeps the game's balance: runs a game, home runs, what contact turns into and how often a chance
/// is taken stay close to the rules table's, with computers of every strength on both sides, and the youngest
/// players still get hits and home runs.
final class BaseballFlightBalanceTests: XCTestCase {
    /// Games per skill and setting (`SPOONBALL_BALANCE_GAMES` changes it). Runs a game swing a lot from game to
    /// game, so the default plays enough for the measured ratios to be the game's rather than the luck of the
    /// first few seeds: over 120 games the runs ratio at skill 0.15 read 0.80, over 300 it reads 0.87.
    private var games: Int { Int(ProcessInfo.processInfo.environment["SPOONBALL_BALANCE_GAMES"] ?? "") ?? 300 }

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
            // About as many grounders with a runner on first turn two as with the rules table (within 0.1 a
            // chance: 0.56, 0.58 and 0.97 against 0.54, 0.58 and 0.91 when this was written; 0.77, 0.79 and 0.99
            // before the relay), and the others are ground outs or force outs.
            XCTAssertGreaterThan(on.doublePlayChances, 100, label)
            XCTAssertEqual(on.doublePlayRate, off.doublePlayRate, accuracy: 0.1, "double plays a chance, \(label)")
            XCTAssertGreaterThan(on.groundOutsAdvancing + on.forceOuts, 0, label)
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
        // Not every grounder with a runner on first is two for the youngest: a ground out with the runner moving
        // up, and the lead runner forced, both happen.
        XCTAssertGreaterThan(kids.groundOutsAdvancing, 10)
        XCTAssertGreaterThan(kids.forceOuts, 10)
        XCTAssertLessThan(kids.doublePlayRate, 0.7)
    }
}
