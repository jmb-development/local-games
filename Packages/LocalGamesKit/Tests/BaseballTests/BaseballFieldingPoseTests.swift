import XCTest
import GameCore
import RealtimeKit
#if canImport(simd)
import simd
#endif
@testable import Baseball

/// How a fielder's body meets the table and the ball: a pick-up bends and scoops from just over the table, a dive is
/// a lunge that never lies flat or sinks into the table, and the catcher's mitt is in proportion to the people.
final class BaseballFieldingPoseTests: XCTestCase {
    typealias Fig = SpoonBallFigure
    typealias F = SpoonBallFraming

    /// How far under the table a part may seem to go and still count as on it (figure units): the standing figure's
    /// own shoes measure about 0.01 under, from the rounding of the sole.
    let onTable: Float = 0.05

    /// Stopped over a ball on the ground (straight ahead, to either side, a little short or long), at every reach,
    /// a fielder squats and scoops: nothing of it, shoes, knees, hands, mitt or cap, goes into the table, and at full
    /// reach the mitt is at the ball.
    func testAPickUpScoopsFromJustOverTheTable() {
        let k = SpoonBallProportions.figure
        let spot = SIMD3<Float>(10, F.boardTop, -20)
        for side in [Fig.Side.left, .right] {
            for yaw in [Float(0), 1.2, -2.4] {
                for offset in [SIMD2<Float>(0, 0), [0.4, 0], [-0.4, 0], [0, 0.3], [0, -0.3]] {
                    let place0 = Fig.Placement(feet: spot, yaw: yaw, scale: k)
                    let across = simd_normalize(simd_cross(place0.forward, [0, 1, 0]))
                    let ball = spot + place0.forward * (Fig.fieldAhead + offset.y * k) + across * (offset.x * k)
                        + [0, F.ballRadius, 0]
                    let feet = Fig.steppedBack(feet: spot, ball: ball, yaw: yaw)
                    let place = Fig.Placement(feet: feet, yaw: yaw, scale: k)
                    var last: Fig.Pose?
                    for step in 0...20 {
                        let weight = Float(step) / 20
                        let drive = Fig.fielding(ball: place.local(ball), weight: weight, side: side, throwing: nil,
                                                 run: 0, stride: 0, look: 0)
                        let pose = Fig.pose(drive)
                        let what = "\(side) \(yaw) \(offset) at \(weight)"
                        XCTAssertGreaterThan(Fig.lowestPoint(pose, place: place), feet.y - onTable * k, what)
                        XCTAssertGreaterThan(Fig.lowestMitt(pose, place: place), feet.y, "the mitt over the table: \(what)")
                        if let last {
                            // Bending down is smooth: no part jumps between neighbouring reaches.
                            XCTAssertLessThan(simd_distance(last.gloveHand, pose.gloveHand), 0.5, what)
                            XCTAssertLessThan(simd_distance(last.chest.position, pose.chest.position), 0.3, what)
                            XCTAssertLessThan(simd_distance(last.soleLeft, pose.soleLeft), 0.3, what)
                        }
                        last = pose
                        if step == 20 {
                            // The ball touches the mitt: its middle within the ball's radius and the mitt's length.
                            let gap = simd_distance(place.world(pose.mitt), ball)
                            XCTAssertLessThan(gap, F.ballRadius + Fig.mittHalf.y * k, "the ball at the mitt: \(what)")
                        }
                    }
                }
            }
        }
    }

    /// A dive for a ball just out of reach and a lay-out are lunges, never lying flat, and lifted by just what the
    /// scene lifts them (`groundLift`) nothing of them is in the table, the lift rising and falling smoothly with
    /// the dive.
    func testADiveIsALungeThatNeverGoesIntoTheTable() {
        XCTAssertLessThan(Fig.diveTilt, 1.0, "a lunge, not flat out")
        XCTAssertLessThan(Fig.layoutTilt, 1.0, "a lunge, not flat out")
        let k = SpoonBallProportions.figure
        let feet = SIMD3<Float>(5, F.boardTop, -30)
        for side in [Fig.Side.left, .right] {
            for yaw in [Float(0), 2] {
                for laid in [false, true] {
                    var lastLift: Float = 0
                    for step in 0...20 {
                        let down = Float(step) / 20
                        var place = Fig.Placement(feet: feet, yaw: yaw, tip: (laid ? Fig.layoutTilt : Fig.diveTilt) * down,
                                                  lift: laid ? Fig.layoutLift * down : 0, scale: k)
                        // The ball low and out ahead, as a dive reaches for it.
                        let ball = feet + place.forward * (3 * k) + [0, F.ballRadius, 0]
                        let drive = laid ? Fig.layingOut(ball: place.local(ball), down: down, side: side)
                            : Fig.fielding(ball: place.local(ball), weight: 1, side: side, throwing: nil, run: 0,
                                           stride: 0, look: 0)
                        let pose = Fig.pose(drive)
                        place.lift += Fig.groundLift(pose, place: place, ground: feet.y)
                        let what = "\(side) \(yaw) \(laid ? "lay-out" : "dive") at \(down)"
                        XCTAssertGreaterThanOrEqual(Fig.lowestPoint(pose, place: place), feet.y - 1e-3, what)
                        XCTAssertLessThan(abs(place.lift - lastLift), 0.3, "no jump in the lift: \(what)")
                        lastLift = place.lift
                    }
                }
            }
        }
    }

    /// The catcher's mitt is a catcher's mitt, a little bigger than a fielder's own and big enough to hold the
    /// tomato, not twice the size of anyone else's.
    func testTheCatchersMittIsInProportion() {
        let k = SpoonBallProportions.figure
        let fielders = SIMD2<Float>(Fig.mittHalf.z, Fig.mittHalf.y) * k
        XCTAssertLessThan(F.mittHalf.y, 1.4 * fielders.y, "about a fielder's mitt long")
        XCTAssertLessThan(F.mittHalf.x, 1.4 * fielders.x, "about a fielder's mitt wide")
        XCTAssertGreaterThanOrEqual(F.mittHalf.y, fielders.y)
        XCTAssertGreaterThan(F.mittHalf.x, F.ballRadius, "the tomato fits in it")
    }
}
