import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// How runners are drawn moving round the bases (Nov 24, pass 4b): out of the batter's box onto the line, turning
/// across a bag in step with the feet, a pivot when turning round, and round a fielder rather than through him.
/// Drawing only: none of it moves the rules' runner.
final class BaseballRunnerMotionTests: XCTestCase {
    typealias B = Baseball

    /// The batter-runner sets off from where the batter stood (no jump onto the plate) and is on the line within
    /// `boxLeave`, bending onto it without a kink.
    func testTheBatterRunsOutOfTheBoxOntoTheLine() {
        let box = Vec2(-3.2, 0.1)
        XCTAssertLessThan((B.boxOffset(s: 0, box: box) - box).length, 1e-9, "starts where the batter stood")
        XCTAssertLessThan(B.boxOffset(s: B.boxLeave, box: box).length, 1e-9, "on the line by boxLeave")
        XCTAssertLessThan(B.boxOffset(s: 1.5, box: box).length, 1e-9)
        var last = B.basePath(0) + box
        let step = 0.005
        for i in 1...Int(B.boxLeave / step) + 10 {
            let s = Double(i) * step
            let p = B.basePath(s) + B.boxOffset(s: s, box: box)
            // Never more than a little over the step along the line in one step: no jumps.
            XCTAssertLessThan((p - last).length, step * B.baseDistance * 2, "smooth at \(s)")
            last = p
        }
    }

    /// Running through a bag the facing swings across it a little at a time, never 90 degrees at once; standing on
    /// the bag the runner still faces the next one, and mid-leg facing is unchanged (`runnerFacing`).
    func testARunnerTurnsAcrossABagNotOnIt() {
        for bag in 1...3 {
            var last = B.runnerFacing(s: Double(bag) - 0.15, pace: 0.6)
            var s = Double(bag) - 0.15
            while s < Double(bag) + 0.15 {
                s += 0.002
                let facing = B.runnerFacing(s: s, pace: 0.6)
                XCTAssertGreaterThan(facing.dot(last), cos(0.12), "a small turn at \(s)")
                last = facing
            }
            let next = (B.basePath(Double(bag) + 0.5) - B.basePath(Double(bag))).normalized
            XCTAssertGreaterThan(B.runnerFacing(s: Double(bag), pace: 0).dot(next), 0.99, "standing on \(bag)")
        }
    }

    /// Turning round to go back is a pivot over a few frames, never more than the cap a frame, and it gets there.
    func testTurningRoundIsAPivot() {
        let most: Float = 10
        let dt: Float = 1 / 60
        var yaw: Float = 0
        var frames = 0
        while abs(ToyFigure.wrapped(Float.pi - yaw)) > 0.05, frames < 120 {
            let next = ToyFigure.turn(yaw, toward: .pi, delta: dt, most: most)
            XCTAssertLessThanOrEqual(abs(ToyFigure.wrapped(next - yaw)), most * dt + 1e-5)
            yaw = next
            frames += 1
        }
        XCTAssertLessThan(frames, 60, "round within a second")
        XCTAssertGreaterThan(frames, 10, "not in a frame or two")
        // A small turn is the plain eased one.
        XCTAssertEqual(ToyFigure.turn(0, toward: 0.05, delta: dt, most: most), ToyFigure.turn(0, toward: 0.05, delta: dt),
                       accuracy: 1e-6)
    }

    /// A runner passing a fielder standing on the line goes round him, keeping `runnerClear`, and the step aside
    /// grows and shrinks smoothly; with nobody near, no step at all.
    func testARunnerGoesRoundAFielderNotThroughHim() {
        let clear = B.runnerClear
        let fielder = B.basePath(1.5)
        var lastOffset = 0.0
        var side = 1.0
        var s = 1.3
        while s < 1.7 {
            let spot = B.basePath(s)
            let along = B.runnerFacing(s: s, pace: 1)
            let step = B.runnerSidestep(spot: spot, along: along, fielders: [fielder], clear: clear, prefer: side)
            side = step.side
            let drawn = spot + Vec2(-along.y, along.x) * step.offset
            XCTAssertGreaterThan((drawn - fielder).length, clear - 1e-6, "clear of him at \(s)")
            XCTAssertLessThan(abs(step.offset - lastOffset), clear * 0.06, "no swerve aside at \(s)")
            lastOffset = step.offset
            s += 0.002
        }
        let far = B.runnerSidestep(spot: B.basePath(1.05), along: B.runnerFacing(s: 1.1, pace: 1), fielders: [fielder],
                                   clear: clear, prefer: 1)
        XCTAssertEqual(far.offset, 0)
    }

    /// A runner on a bag the cover stands on stands beside him, still on the bag.
    func testARunnerBesideTheCoverIsStillOnTheBag() {
        for base in 1...3 {
            let spot = B.basePosition(base)
            let along = B.runnerFacing(s: Double(base), pace: 1)
            let step = B.runnerSidestep(spot: spot, along: along, fielders: [B.coverSpot(base)], clear: B.runnerClear,
                                        prefer: 1)
            let drawn = spot + Vec2(-along.y, along.x) * step.offset
            XCTAssertGreaterThan((drawn - B.coverSpot(base)).length, B.runnerClear - 1e-6, "beside the cover at \(base)")
            XCTAssertLessThan((drawn - spot).length, Double(SpoonBallPieces.baseRadius), "on bag \(base)")
        }
    }
}
