import XCTest
import GameCore
@testable import Baseball

/// A child cutting off grounders on the stick (`Baseball.cutRun`; the bot plays a person's seat the way a child
/// would, `BaseballBot.cutMark`: a late first push and a misjudged meeting point), and a child who never touches the
/// stick (the fielder's automatic first move alone, `Baseball.cutAutoPace`), both keep the game's balance: the stick
/// fields more than doing nothing, doing nothing still gets the routine ones, and a steering child's side is never
/// much easier to hit off than a computer's in the same games. Ground balls include the ones an outfielder
/// cuts off (`Baseball.groundHitChance`).
///
/// Measured over 60 games a level (Nov 24, the follow-up), the person's side fielding, grounders fielded doing
/// nothing -> steering (Easy; Pro): computer 0.15, child 0.3: 0.86 -> 0.98 (0.75 -> 0.91); computer 0.45, child
/// 0.6: 0.88 -> 0.99 (0.77 -> 0.95).
final class BaseballGrounderBotTests: XCTestCase {
    private var games: Int { Int(ProcessInfo.processInfo.environment["SPOONBALL_BALANCE_GAMES"] ?? "") ?? 80 }

    func testAChildCuttingOffGroundersKeepsTheBalance() throws {
        for level in [SpoonBallDifficulty.easy, .pro] {
            for (computer, child) in [(0.15, 0.3), (0.45, 0.6)] {
                let mine = try BalanceRun.measure(skill: computer, flight: true, games: games, person: true,
                                                  personSkill: child, fielding: 0, difficulty: level)
                let idle = try BalanceRun.measure(skill: computer, flight: true, games: games, person: true,
                                                  personSkill: child, fielding: 0, difficulty: level, personIdle: true)
                let theirs = try BalanceRun.measure(skill: computer, flight: true, games: games, person: true,
                                                    personSkill: child, fielding: 1, difficulty: level)
                print("Spoon Ball grounders \(level), child \(child) steers: \(mine)")
                print("Spoon Ball grounders \(level), child \(child) never steers: \(idle)")
                print("Spoon Ball grounders \(level), computer \(computer) fields: \(theirs)")
                let label = "\(level), computer \(computer), child \(child)"
                XCTAssertGreaterThan(mine.groundChances, games, "enough grounders to judge, \(label)")
                XCTAssertGreaterThan(mine.outfieldChances, 0, "the outfield cuts off too, \(label)")
                func share(_ s: BalanceStats) -> Double { Double(s.groundFielded) / Double(max(s.groundChances, 1)) }
                XCTAssertGreaterThan(share(mine), 0.85, "most grounders fielded on the stick, \(label)")
                XCTAssertGreaterThan(share(mine), share(idle) + 0.05, "the stick fields more than doing nothing, \(label)")
                XCTAssertGreaterThan(share(idle), 0.6, "doing nothing still gets the routine ones, \(label)")
                // (The two sides' batters differ, so only one way: a child fielding is never much easier to hit
                // off than a computer, and doing nothing gives up at least as many hits as steering.)
                XCTAssertLessThanOrEqual(mine.hitShare, theirs.hitShare + 0.06, "hits a ball in play, \(label)")
                XCTAssertGreaterThanOrEqual(idle.hitShare, mine.hitShare, "doing nothing costs hits, \(label)")
            }
        }
    }
}
