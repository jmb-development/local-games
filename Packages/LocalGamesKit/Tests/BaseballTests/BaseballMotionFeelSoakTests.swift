import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Plays walked through as a phone draws them (`MotionProbe`), with and without lag: nobody on the field teleports,
/// snaps from a standstill to full stride (or back) in a frame, or runs faster than a sprinter, and runners stand
/// still between bases only where the play holds them (then leaning, `DrawnRunner.holding`), bar the odd moment.
final class BaseballMotionFeelSoakTests: XCTestCase {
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
}
