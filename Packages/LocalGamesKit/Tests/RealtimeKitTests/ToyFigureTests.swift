import XCTest
#if canImport(simd)
import simd
#endif
@testable import RealtimeKit

/// The kitchen games' shared toy person (`ToyFigure`): six tall to the top of its cap, the brim pointing where it
/// looks, the mitt on its hand, limbs that never stretch, a run that alternates its legs, and a placement that
/// turns points both ways. Spoon Ball's own poses (batting, throwing, the catcher, fielding) are checked in
/// `BaseballFigureTests`.
final class ToyFigureTests: XCTestCase {
    typealias Fig = ToyFigure

    /// A spread of drives: standing, running through a stride, crouching, leaning, twisting, looking round,
    /// reaching with each hand (some past the arm's length), and both mitt hands.
    private var drives: [Fig.Drive] {
        var all: [Fig.Drive] = [Fig.Drive()]
        for side in [Fig.Side.left, .right] {
            for k in 0..<12 {
                var d = Fig.Drive()
                d.gloveSide = side
                d.run = 1
                d.stride = Float(k) / 12 * 2 * .pi
                all.append(d)
                var r = Fig.Drive()
                r.gloveSide = side
                r.twist = Float(k - 6) * 0.15
                r.look = Float(6 - k) * 0.12
                r.lean = Float(k) * 0.05
                r.crouch = Float(k) * 0.08
                let a = Float(k) / 12 * 2 * .pi
                r.glove = SIMD3(1.5 * cos(a), 1 + Float(k) * 0.4, 1.5 * sin(a))
                r.hand = SIMD3(1.2 * sin(a) - 0.4, Fig.hipY + Float(k) * 0.3, side.other.sign * (0.5 + 0.1 * Float(k)))
                all.append(r)
            }
            // Two hands together on something held (a grip), near and past reach.
            var g = Fig.Drive()
            g.gloveSide = side
            g.grip = (lead: [1.2, 3.2, -0.2], rear: [1.3, 3.5, 0.2])
            all.append(g)
            g.grip = (lead: [3.5, 4, -1], rear: [3.6, 4.4, 1])
            all.append(g)
        }
        return all
    }

    // MARK: Size

    /// The figure stands 6 to the top of its cap with its soles on the table, its hands and shoes inside its
    /// standing reach; nothing it does lifts it past its height or sinks a shoe into the table; and it is a toy, a
    /// big head on a short body.
    func testTheFigureIsSixTall() {
        let standing = Fig.standing
        XCTAssertEqual(Fig.height, 6)
        XCTAssertEqual(standing.capTop.y, Fig.height, accuracy: 0.01)
        for sole in [standing.soleLeft, standing.soleRight] {
            XCTAssertEqual(sole.y, 0, accuracy: 0.02, "standing on the table")
        }
        for hand in [standing.handLeft, standing.handRight] {
            XCTAssertLessThan(simd_length(SIMD2(hand.x, hand.z)) + Fig.handRadius, Fig.standingRadius)
        }
        let mitt = standing.mitt
        XCTAssertLessThan(simd_length(SIMD2(mitt.x, mitt.z)) + Fig.mittHalf.z, Fig.standingRadius + 0.1)
        XCTAssertLessThan(Fig.shoe.x / 2 + Fig.shoeAhead, Fig.standingRadius)
        for drive in drives {
            let p = Fig.pose(drive)
            XCTAssertLessThanOrEqual(p.capTop.y, Fig.height + 0.01)
            XCTAssertGreaterThan(min(p.soleLeft.y, p.soleRight.y), -0.05)
        }
        XCTAssertGreaterThan(Fig.headTop + Fig.headRadius - Fig.headUp, Fig.height * 0.3)
        XCTAssertGreaterThan(Fig.bandCorner, 0)
        XCTAssertLessThanOrEqual(Fig.bandCorner, Fig.bandHeight / 2)
    }

    // MARK: Facing

    /// The brim points exactly the way the face (and the eyes) look, however the chest twists and leans and the
    /// head turns; standing, that is the figure's own +X.
    func testTheBrimPointsWhereTheFigureFaces() {
        XCTAssertEqual(simd_distance(Fig.standing.facing, [1, 0, 0]), 0, accuracy: 1e-5)
        for drive in drives {
            let p = Fig.pose(drive)
            let brim = p.brimTip - p.headCentre
            let flatBrim = simd_normalize(SIMD2(brim.x, brim.z)), flatFace = simd_normalize(SIMD2(p.facing.x, p.facing.z))
            XCTAssertGreaterThan(simd_dot(flatBrim, flatFace), 0.999, "the brim along the face")
            XCTAssertGreaterThan(simd_length(SIMD2(brim.x, brim.z)), Fig.headRadius + 0.3, "sticking well out")
            let yaw = atan2(-flatFace.y, flatFace.x)
            XCTAssertEqual(yaw, Fig.wrapped(drive.twist + drive.look), accuracy: 0.02)
            for z in [-Fig.eye.z, Fig.eye.z] {
                let eye = p.head.point([Fig.eye.x, Fig.headUp + Fig.eye.y, z])
                XCTAssertGreaterThan(simd_dot(eye - p.headCentre, p.facing), 0.7)
                XCTAssertLessThan(eye.y, p.brimTip.y + 0.25)
            }
        }
    }

    // MARK: The mitt

    /// The oven mitt is on the mitt hand: just past the hand's middle along the forearm, on that side when the
    /// arms hang, its face turned the way the arm reaches; a reach raises it to the target.
    func testTheMittSitsOnItsHand() {
        for drive in drives {
            let p = Fig.pose(drive)
            XCTAssertLessThan(simd_distance(p.mitt, p.gloveHand), 0.45, "on the hand")
            let along = simd_normalize(p.gloveHand - p.gloveFore.position)
            XCTAssertGreaterThan(simd_dot(p.mitt - p.gloveFore.position, along), Fig.foreArm, "past the wrist")
        }
        for side in [Fig.Side.left, .right] {
            var d = Fig.Drive()
            d.gloveSide = side
            let p = Fig.pose(d)
            XCTAssertEqual(p.mitt.z.sign, side == .left ? .minus : .plus, "on the \(side) side")
            XCTAssertLessThan(p.mitt.y, Fig.hipY, "hanging at the side")
            let target = SIMD3<Float>(1.6, 4.6, side.sign * 0.4)
            d.glove = target
            let reaching = Fig.pose(d)
            XCTAssertLessThan(simd_distance(reaching.gloveHand, target), 0.05, "the hand at the target")
            XCTAssertGreaterThan(reaching.mitt.y, p.mitt.y + 2, "raised")
            XCTAssertGreaterThan(simd_dot(reaching.mittFacing, [1, 0, 0]), 0.3, "its face forward")
        }
    }

    // MARK: Rigid limbs

    /// Arms and legs are solved, never stretched: every bone keeps its length in every pose, every joint is a
    /// pure turn, and the shoulders stay on the body (at most `shoulderGive` from their sockets).
    func testTheLimbsNeverStretch() {
        for drive in drives {
            let p = Fig.pose(drive)
            XCTAssertEqual(simd_distance(p.upperLeft.position, p.foreLeft.position), Fig.upperArm, accuracy: 1e-3)
            XCTAssertEqual(simd_distance(p.upperRight.position, p.foreRight.position), Fig.upperArm, accuracy: 1e-3)
            XCTAssertEqual(simd_distance(p.foreLeft.position, p.handLeft), Fig.foreArm, accuracy: 1e-3)
            XCTAssertEqual(simd_distance(p.foreRight.position, p.handRight), Fig.foreArm, accuracy: 1e-3)
            XCTAssertEqual(simd_distance(p.thighLeft.position, p.shinLeft.position), Fig.thigh, accuracy: 1e-3)
            XCTAssertEqual(simd_distance(p.thighRight.position, p.shinRight.position), Fig.thigh, accuracy: 1e-3)
            XCTAssertLessThan(simd_distance(p.upperLeft.point([0, -Fig.upperArm, 0]), p.foreLeft.position), 1e-3)
            XCTAssertLessThan(simd_distance(p.foreRight.point([0, -Fig.foreArm, 0]), p.handRight), 1e-3)
            XCTAssertLessThan(simd_distance(p.thighLeft.point([0, -Fig.thigh, 0]), p.shinLeft.position), 1e-3)
            for q in [p.chest.rotation, p.head.rotation, p.upperLeft.rotation, p.shinRight.rotation] {
                XCTAssertEqual(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w, 1, accuracy: 1e-4, "a pure turn")
            }
            for (joint, sign) in [(p.upperLeft, Float(-1)), (p.upperRight, 1)] {
                let socket = p.chest.point([0, Fig.shoulderUp, sign * Fig.shoulderHalf])
                XCTAssertLessThan(simd_distance(joint.position, socket), Fig.shoulderGive + 1e-3)
            }
        }
    }

    // MARK: Running

    /// A running figure runs: its legs alternate (one ahead while the other is behind), each arm swings against
    /// its leg, the hips bob, and it leans into the run; standing still, nothing swings.
    func testARunAlternatesTheLegs() {
        XCTAssertEqual(Fig.running(speed: 0), 0)
        XCTAssertEqual(Fig.running(speed: 5), 1, "a jog or faster is a full run")
        var ahead = (left: false, right: false)
        for k in 0..<16 {
            var d = Fig.Drive()
            d.run = 1
            d.stride = Float(k) / 16 * 2 * .pi
            let p = Fig.pose(d)
            let left = p.shinLeft.point([0, -Fig.shin, 0]), right = p.shinRight.point([0, -Fig.shin, 0])
            XCTAssertLessThan(left.x * right.x, 0.01, "one foot ahead, one behind")
            if left.x > 0.3 { ahead.left = true }
            if right.x > 0.3 { ahead.right = true }
            if abs(left.x) > 0.3 { XCTAssertLessThan(left.x * p.handLeft.x, 0, "arms against legs") }
            XCTAssertLessThan(p.chest.position.y, Fig.hipY + 1e-4)
            XCTAssertGreaterThan(simd_dot(p.chest.rotation.act([0, 1, 0]), [1, 0, 0]), 0.15, "leaning into it")
        }
        XCTAssertTrue(ahead.left && ahead.right, "both legs take a turn")
        let s = Fig.advance(stride: 0, speed: Fig.strideLength, delta: 0.25)
        XCTAssertEqual(s, .pi / 2, accuracy: 1e-4, "a quarter cycle for a quarter stride")
        XCTAssertLessThan(Fig.advance(stride: 6, speed: 7, delta: 1), 2 * .pi)
        var still = Fig.Drive()
        still.stride = 1.3
        XCTAssertEqual(Fig.pose(still), Fig.standing)
    }

    /// A figure's shoes never go into the table, at any moment of the stride, at any amount of run, at the
    /// shared run's reach and a sprint's (Spoon Ball's runners, `strideReach` 1.45), leaning in or crouching or
    /// not: the shoe used to be square to the shin, so the foot behind dug its toe in (0.26 under at a sprint) and
    /// a bent knee over a planted foot did too. Now it turns at the ankle (`footOnTable`). The foot down still
    /// touches the table (the run doesn't float), and nothing snaps from one moment to the next.
    func testAFiguresShoesStayOutOfTheTable() {
        // The shoe's mesh: a box round its middle on the foot, its edges rounded by `shoeCorner`, so its lowest
        // point is the lowest of the rounding's centres, less the rounding.
        let r = Fig.shoeCorner, y = -Fig.shoeDrop - Fig.shoe.y / 2 + r, x = Fig.shoe.x / 2 - r
        func shoeBottom(_ foot: Fig.Joint) -> Float {
            min(foot.point([Fig.shoeAhead + x, y, 0]).y, foot.point([Fig.shoeAhead - x, y, 0]).y) - r
        }
        for reach in [Float(1), 1.2, 1.45] {
            for run in [Float(0), 0.3, 0.6, 1] {
                for (lean, crouch) in [(Float(0), Float(0)), (0.16, 0), (0.2, 0.4)] {
                    var lowest: Float = .infinity
                    var previous: Fig.Pose?
                    for k in 0..<96 {
                        var d = Fig.Drive()
                        d.run = run
                        d.lean = lean
                        d.crouch = crouch
                        d.strideReach = reach
                        d.stride = Float(k) / 96 * 2 * .pi
                        let p = Fig.pose(d)
                        let low = min(shoeBottom(p.footLeft), shoeBottom(p.footRight))
                        let what = "reach \(reach) run \(run) crouch \(crouch) phase \(k)"
                        XCTAssertGreaterThan(low, -0.005, what)
                        lowest = min(lowest, low)
                        // Each foot at its shin's end.
                        XCTAssertLessThan(simd_distance(p.footLeft.position, p.shinLeft.point([0, -Fig.shin, 0])), 1e-4)
                        // Nothing snaps (96 steps a stride is under a frame at a sprint). (Not with a deep crouch
                        // at a sprint, a pose no game runs in: there the shared leg's knee swings through in a step,
                        // with or without the foot's turn.)
                        if let previous, crouch == 0 {
                            XCTAssertLessThan(simd_distance(previous.soleLeft, p.soleLeft), 0.3, what)
                            let turn = abs(simd_dot(previous.footLeft.rotation.act([1, 0, 0]), p.footLeft.rotation.act([1, 0, 0])))
                            XCTAssertGreaterThan(turn, 0.95, what)
                        }
                        previous = p
                    }
                    XCTAssertLessThan(lowest, 0.03, "a foot is down on the table (reach \(reach) run \(run))")
                }
            }
        }
        // Standing, the shoe is (all but) square to the shin, as it always was.
        let square = Fig.footFollowing(shin: Fig.standing.shinLeft)
        XCTAssertGreaterThan(simd_dot(Fig.standing.footLeft.rotation.act([1, 0, 0]), square.rotation.act([1, 0, 0])), 0.995,
                             "within a few degrees: the standing shin leans a touch, its toe was 0.02 under")
    }

    // MARK: In the scene

    /// A point taken into a figure's body frame and back comes out where it went in, for any turn, tip, lift and
    /// scale; and a figure's forward is the way `yaw(facing:)` turned it.
    func testAPlacementTurnsPointsBothWays() {
        for yaw in stride(from: Float(-3), through: 3, by: 0.75) {
            for tip in [Float(0), 0.6, -0.35] {
                let place = Fig.Placement(feet: [3, 0.6, -7], yaw: yaw, tip: tip, lift: 0.3, scale: 0.8)
                for p in [SIMD3<Float>(1, 2, 3), [-2, 0.5, 0.1], [0, 6, 0]] {
                    XCTAssertLessThan(simd_distance(place.local(place.world(p)), p), 1e-4)
                }
                let back = Fig.yaw(facing: place.forward)!
                XCTAssertEqual(Fig.wrapped(back - yaw), 0, accuracy: 1e-4)
            }
        }
        XCTAssertNil(Fig.yaw(facing: [0.01, 5, 0.02]), "straight up says nothing about which way")
    }

    /// Turning goes the short way round and never overshoots.
    func testAFigureTurnsTheShortWayRound() {
        let next = Fig.turn(3.0, toward: -3.0, delta: 1 / 60)
        XCTAssertGreaterThan(Fig.wrapped(next - 3.0), 0, "across pi, not back round through 0")
        XCTAssertEqual(Fig.turn(1, toward: 2, delta: 5), 2, accuracy: 1e-5)
        XCTAssertEqual(Fig.look(from: 0, toward: 3), Fig.maxLook)
    }

    // MARK: Quat

    /// A turn built from its columns is that turn, and turning there and back is no turn.
    func testAQuatRoundTrips() {
        for angle in stride(from: Float(-3), through: 3, by: 0.5) {
            for axis in [SIMD3<Float>(0, 1, 0), [1, 0, 0], [0.3, -0.5, 0.8]] {
                let q = Quat(angle: angle, axis: axis)
                let rebuilt = Quat(columns: q.act([1, 0, 0]), q.act([0, 1, 0]), q.act([0, 0, 1]))
                let v = SIMD3<Float>(0.4, -1.2, 2)
                XCTAssertLessThan(simd_distance(rebuilt.act(v), q.act(v)), 1e-4)
                XCTAssertLessThan(simd_distance((q.conjugate * q).act(v), v), 1e-4)
            }
        }
    }
}
