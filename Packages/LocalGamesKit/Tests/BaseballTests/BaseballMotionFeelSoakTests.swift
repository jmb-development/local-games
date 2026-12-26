import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Plays walked through as a phone draws them (`MotionProbe`), with and without lag: nobody on the field teleports,
/// snaps from a standstill to full stride (or back) in a frame, or runs faster than a sprinter, and runners stand
/// still between bases only where the play holds them (then leaning, `DrawnRunner.holding`), bar the odd moment.
final class BaseballMotionFeelSoakTests: XCTestCase {
    /// Every scorer fades off the plate, on phones that draw at different steady rates.
    func testEveryScorerFadesAtAnyFrameRate() throws {
        try BaseballFollowerTests.checkScorersFade(rates: [120, 60, 53, 47, 41, 30], seeds: 1...40)
    }

    func testNobodyOnTheFieldJumpsDashesOrStalls() throws {
        for lag in [0.0, 0.12] {
            var all = MotionProbe.Report()
            for seed in UInt64(1)...120 {
                guard let play = try MotionProbe.play(seed: seed, bases: Int(seed % 8), lag: lag) else { continue }
                all.add(MotionProbe.measure(play))
            }
            print("Spoon Ball motion lag \(lag): \(all.line)")
            XCTAssertGreaterThan(all.plays, 100)
            XCTAssertEqual(all.teleports, 0, "lag \(lag)")
            XCTAssertEqual(all.snaps, 0, "lag \(lag)")
            XCTAssertEqual(all.fielderTeleports, 0, "lag \(lag)")
            XCTAssertEqual(all.fielderSnaps, 0, "lag \(lag)")
            XCTAssertEqual(all.overSeconds, 0, "lag \(lag): nobody faster than a sprinter")
            // Over 240 plays there were 19 to 20 short ones (0.17 to 0.23 s), all as a double play's throw ended.
            XCTAssertLessThan(all.stallSeconds, 0.02 * Double(all.plays), "lag \(lag)")
        }
    }

    /// Over 240 seeds, a runner the rules put on a base is drawn there: within `BaseballFollowerTests.arrivalGap`
    /// of the bag at that moment (before smooth running's arrival fix, 0.70 bases short on average, 2.1 at worst).
    func testDrawnRunnersReachTheirBasesWithTheRules() throws {
        var all = MotionProbe.Arrivals()
        for seed in UInt64(1)...240 {
            all.add(try MotionProbe.arrivals(seed: seed, bases: Int(seed % 8)))
        }
        print("Spoon Ball runners: \(all.line)")
        XCTAssertGreaterThan(all.count, 150)
        XCTAssertLessThanOrEqual(all.worst.gap, BaseballFollowerTests.arrivalGap, all.line)
    }
}
