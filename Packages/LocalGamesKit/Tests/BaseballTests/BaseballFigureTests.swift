import XCTest
import GameCore
import RealtimeKit
#if canImport(simd)
import simd
#endif
@testable import Baseball

/// Spoon Ball's toy people (`SpoonBallFigure`): six tall like the pieces they replace, the cap's brim pointing
/// where they look, the mitt on the glove hand, both hands on the spoon through every swing, limbs that never
/// stretch, a run that alternates its legs, and a catcher whose hand is in the big oven mitt wherever it goes.
final class BaseballFigureTests: XCTestCase {
    typealias B = Baseball
    typealias F = SpoonBallFraming
    typealias S = SpoonBallSwing
    typealias Fig = SpoonBallFigure

    /// A spread of drives: standing, running through a stride, crouching, leaning, twisting, looking round,
    /// reaching with the mitt and throwing, both glove hands.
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
                r.hand = Fig.throwHand(Float(k) / 11, side: side.other)
                all.append(r)
            }
        }
        return all
    }

    /// Aims over the ring's whole range, and every moment of a swing.
    private var aims: [Vec2] {
        let limit = B.batLimit
        var all: [Vec2] = []
        for i in 0...10 {
            for j in 0...10 { all.append(Vec2(-limit + 2 * limit * Double(i) / 10, -limit + 2 * limit * Double(j) / 10)) }
        }
        return all
    }

    private var moments: [(load: Float, progress: Double?)] {
        var all: [(Float, Double?)] = [(0, nil), (0.3, nil), (0.6, nil), (1, nil)]
        for k in 0...24 { all.append((0, S.atTap + (1.1 - S.atTap) * Double(k) / 24)) }
        return all
    }

    /// Both kinds of figure at both levels (the level shapes the spoon's line through the ring).
    private var kindsAndLevels: [(SpoonBallPieces.Kind, SpoonBallDifficulty)] {
        SpoonBallPieces.Kind.allCases.flatMap { kind in SpoonBallDifficulty.allCases.map { (kind, $0) } }
    }

    // MARK: Size

    /// The figure stands exactly the pieces' height (6) to the top of its cap, its soles on the table, and its
    /// arms, shoes and mitt inside the reach the framing is worked out with.
    func testTheFigureIsSixTall() {
        // Poses are in the figure's own units; the piece's world sizes are brought into them (divided by the
        // people's scale, exactly 1 today).
        let k = SpoonBallProportions.figure
        let pieceHeight = SpoonBallPieces.pieceHeight / k, footRadius = SpoonBallPieces.footRadius(.tomatoes) / k
        let standing = Fig.standing
        XCTAssertEqual(standing.capTop.y, pieceHeight, accuracy: 0.01)
        XCTAssertEqual(Fig.height, 6)
        for sole in [standing.soleLeft, standing.soleRight] {
            XCTAssertEqual(sole.y, 0, accuracy: 0.02, "standing on the table")
        }
        for hand in [standing.handLeft, standing.handRight] {
            XCTAssertLessThan(simd_length(SIMD2(hand.x, hand.z)) + Fig.handRadius, footRadius)
        }
        let mitt = standing.mitt
        XCTAssertLessThan(simd_length(SIMD2(mitt.x, mitt.z)) + Fig.mittHalf.z, footRadius + 0.1)
        XCTAssertLessThan(Fig.shoe.x / 2 + Fig.shoeAhead, footRadius)
        // Nothing a figure does lifts it past its height or sinks a shoe into the table.
        for drive in drives {
            let p = Fig.pose(drive)
            XCTAssertLessThanOrEqual(p.capTop.y, pieceHeight + 0.01)
            XCTAssertGreaterThan(min(p.soleLeft.y, p.soleRight.y), -0.05)
        }
        // A toy: a big head (about a third of its height with the cap) on a short body.
        XCTAssertGreaterThan(Fig.headTop + Fig.headRadius - Fig.headUp, Fig.height * 0.3)
        // The Basils' band is a rounded box whose corners fit inside it.
        XCTAssertGreaterThan(Fig.bandCorner, 0)
        XCTAssertLessThanOrEqual(Fig.bandCorner, Fig.bandHeight / 2)
    }

    // MARK: Facing

    /// Which way a figure faces reads from its cap: the brim points exactly the way the face (and the eyes) look,
    /// however the chest twists and leans and the head turns; standing, that is the figure's own +X, the way the
    /// scene turns it to face.
    func testTheBrimPointsWhereTheFigureFaces() {
        let standing = Fig.standing
        XCTAssertEqual(simd_distance(standing.facing, [1, 0, 0]), 0, accuracy: 1e-5)
        for drive in drives {
            let p = Fig.pose(drive)
            let brim = p.brimTip - p.headCentre
            let flatBrim = simd_normalize(SIMD2(brim.x, brim.z)), flatFace = simd_normalize(SIMD2(p.facing.x, p.facing.z))
            XCTAssertGreaterThan(simd_dot(flatBrim, flatFace), 0.999, "the brim along the face")
            XCTAssertGreaterThan(simd_length(SIMD2(brim.x, brim.z)), Fig.headRadius + 0.3, "sticking well out")
            // The facing turns with the chest's twist plus the head's turn.
            let yaw = atan2(-flatFace.y, flatFace.x)
            var expected = drive.twist + drive.look
            while expected > .pi { expected -= 2 * .pi }
            while expected < -.pi { expected += 2 * .pi }
            XCTAssertEqual(yaw, expected, accuracy: 0.02)
            // The eyes are on the face side, under the brim.
            for z in [-Fig.eye.z, Fig.eye.z] {
                let eye = p.head.point([Fig.eye.x, Fig.headUp + Fig.eye.y, z])
                XCTAssertGreaterThan(simd_dot(eye - p.headCentre, p.facing), 0.7)
                XCTAssertLessThan(eye.y, p.brimTip.y + 0.25)
            }
        }
    }

    /// The smallest a figure is drawn, a deep fielder in the follow camera on an iPhone SE, is about 34 pt tall:
    /// there the brim still sticks out past the face by a clear few points, the eyes are dots of a couple of points,
    /// the head and the mitt are the biggest readable parts after the torso, and nothing that has to read is under
    /// the art direction's 6 % of the figure's height.
    func testTheCapFaceAndMittReadAtADeepFieldersSize() {
        let points: Float = 34 / Fig.height
        let p = Fig.standing
        let brim = p.brimTip - p.headCentre
        XCTAssertGreaterThan((simd_length(SIMD2(brim.x, brim.z)) - Fig.headRadius) * points, 4, "the brim's peak")
        XCTAssertGreaterThan(2 * Fig.eyeRadius * points, 2.2, "the eyes")
        XCTAssertGreaterThan(2 * Fig.eyeRadius, 0.06 * Fig.height)
        XCTAssertGreaterThan(2 * Fig.headRadius * points, 10, "the head")
        XCTAssertGreaterThan(2 * Fig.mittHalf.y * points, 8, "the mitt's length")
        XCTAssertGreaterThan(2 * Fig.mittHalf.z * points, 6, "the mitt's width")
        XCTAssertGreaterThan(2 * Fig.thumbHalf.y, 0.06 * Fig.height, "the mitt's thumb")
        XCTAssertGreaterThan(Fig.brimSize.z, 0.06 * Fig.height, "the brim seen from above")
    }

    /// The eyes show under the brim from the game's cameras: looking down at 26 and 35 degrees on a figure facing
    /// the camera, or turned 30 degrees from it, most of each eye's camera-facing surface (the part standing out of
    /// the face) has a clear line to the camera, past the brim and the cap's crown. Ray cast in the head's frame.
    func testTheEyesShowUnderTheBrimFromTheGameCameras() {
        let brimTurn = Quat(angle: -Fig.brimDip, axis: [0, 0, 1])
        let brimMiddle = SIMD3<Float>(Fig.brimCentre.x, Fig.brimCentre.y, 0)
        let brimHalf = Fig.brimSize / 2
        func blocked(_ p: SIMD3<Float>, _ d: SIMD3<Float>) -> Bool {
            // The brim, a box turned down at the front: slabs in its own frame.
            let o = brimTurn.conjugate.act(p - brimMiddle), v = brimTurn.conjugate.act(d)
            var near: Float = 1e-4, far = Float.greatestFiniteMagnitude, inBox = true
            for k in 0..<3 {
                if abs(v[k]) < 1e-7 {
                    if abs(o[k]) > brimHalf[k] { inBox = false }
                } else {
                    var a = (-brimHalf[k] - o[k]) / v[k], b = (brimHalf[k] - o[k]) / v[k]
                    if a > b { swap(&a, &b) }
                    near = max(near, a)
                    far = min(far, b)
                }
            }
            if inBox, near <= far { return true }
            // The crown, a squashed ball.
            let c = SIMD3<Float>(0, Fig.crownLift, 0)
            let oc = (p - c) / Fig.crownHalf, vc = d / Fig.crownHalf
            let qa = simd_dot(vc, vc), qb = 2 * simd_dot(oc, vc), qc = simd_dot(oc, oc) - 1
            let disc = qb * qb - 4 * qa * qc
            return disc >= 0 && (-qb + disc.squareRoot()) / (2 * qa) > 1e-4
        }
        for elevation in [Float(26), 35] {
            for turn in [Float(0), 30, -30] {
                let e = elevation * .pi / 180, t = turn * .pi / 180
                let toCamera = SIMD3<Float>(cos(e) * cos(t), sin(e), cos(e) * sin(t))
                for side in [Float(-1), 1] {
                    let middle = SIMD3<Float>(Fig.eye.x, Fig.eye.y, side * Fig.eye.z)
                    var seen: Float = 0, all: Float = 0
                    for i in 0..<24 {
                        for j in 0..<48 {
                            let a = Float.pi * (Float(i) + 0.5) / 24, b = 2 * Float.pi * Float(j) / 48
                            let n = SIMD3<Float>(sin(a) * cos(b), cos(a), sin(a) * sin(b))
                            let facing = simd_dot(n, toCamera)
                            let p = middle + n * Fig.eyeRadius
                            // Only the camera-facing part standing out of the face.
                            guard facing > 0, simd_length(p) > Fig.headRadius else { continue }
                            all += facing
                            if !blocked(p, toCamera) { seen += facing }
                        }
                    }
                    XCTAssertGreaterThan(all, 0)
                    XCTAssertGreaterThan(seen / all, 0.6, "eye \(side) at \(elevation) degrees, turned \(turn)")
                }
            }
        }
    }

    // MARK: The mitt

    /// The oven mitt is on the glove hand: its middle just past the hand's middle along the forearm, on the glove
    /// side when the arms hang, with its face turned the way the arm reaches; and a catch raises it to the ball.
    func testTheMittSitsOnTheGloveHand() {
        for drive in drives {
            let p = Fig.pose(drive)
            XCTAssertLessThan(simd_distance(p.mitt, p.gloveHand), 0.45, "on the hand")
            let along = simd_normalize(p.gloveHand - p.gloveFore.position)
            XCTAssertGreaterThan(simd_dot(p.mitt - p.gloveFore.position, along), Fig.foreArm, "past the wrist, over the hand")
        }
        for side in [Fig.Side.left, .right] {
            var d = Fig.Drive()
            d.gloveSide = side
            let p = Fig.pose(d)
            XCTAssertEqual(p.mitt.z.sign, side == .left ? .minus : .plus, "on the \(side) side")
            XCTAssertLessThan(p.mitt.y, Fig.hipY, "hanging at the side")
            // A ball arriving: the mitt goes up to meet it.
            let ball = SIMD3<Float>(1.6, 4.6, side.sign * 0.4)
            d.glove = Fig.gloveTarget(ball: ball, weight: 1, side: side)
            let reaching = Fig.pose(d)
            XCTAssertLessThan(simd_distance(reaching.gloveHand, ball), 0.05, "the hand at the ball")
            XCTAssertGreaterThan(reaching.mitt.y, p.mitt.y + 2, "raised")
            XCTAssertGreaterThan(simd_dot(reaching.mittFacing, [1, 0, 0]), 0.3, "its face forward")
        }
        // World distances at the people's size (`reachWeight` takes the world's; exactly today's at scale 1).
        let person: (Float) -> Float = { SpoonBallProportions.person($0) }
        XCTAssertEqual(Fig.reachWeight(distance: person(20)), 0)
        XCTAssertEqual(Fig.reachWeight(distance: person(1)), 1)
        XCTAssertLessThan(Fig.reachWeight(distance: person(6)), Fig.reachWeight(distance: person(4)))
    }

    // MARK: Rigid limbs

    /// Arms and legs are solved, never stretched: every bone keeps its length in every pose, the batter's
    /// included.
    func testTheLimbsNeverStretch() {
        var all = drives
        for aim in [Vec2(-1.6, -1.6), Vec2(0, 0), Vec2(1.6, 1.6), Vec2(1.6, -1.6)] {
            for (load, progress) in moments {
                all.append(Fig.batting(S.pose(aim: aim, kind: .tomatoes, difficulty: .easy, load: load, progress: progress)))
            }
        }
        all.append(Fig.catcher(mitt: F.mittRest, spot: F.catcherSpot).drive)
        for side in [Fig.Side.left, .right] {
            for down in [Float(0), 0.5, 1] {
                for ball in [nil, SIMD3<Float>(0.5, 6, 1), SIMD3<Float>(3, -1, -2)] {
                    all.append(Fig.layingOut(ball: ball, down: down, side: side))
                }
            }
        }
        for drive in all {
            let p = Fig.pose(drive)
            XCTAssertEqual(simd_distance(p.upperLeft.position, p.foreLeft.position), Fig.upperArm, accuracy: 1e-3)
            XCTAssertEqual(simd_distance(p.upperRight.position, p.foreRight.position), Fig.upperArm, accuracy: 1e-3)
            XCTAssertEqual(simd_distance(p.foreLeft.position, p.handLeft), Fig.foreArm, accuracy: 1e-3)
            XCTAssertEqual(simd_distance(p.foreRight.position, p.handRight), Fig.foreArm, accuracy: 1e-3)
            XCTAssertEqual(simd_distance(p.thighLeft.position, p.shinLeft.position), Fig.thigh, accuracy: 1e-3)
            XCTAssertEqual(simd_distance(p.thighRight.position, p.shinRight.position), Fig.thigh, accuracy: 1e-3)
            // Each bone's joint turns its -Y down the bone (the scene hangs the part there).
            XCTAssertLessThan(simd_distance(p.upperLeft.point([0, -Fig.upperArm, 0]), p.foreLeft.position), 1e-3)
            XCTAssertLessThan(simd_distance(p.foreRight.point([0, -Fig.foreArm, 0]), p.handRight), 1e-3)
            XCTAssertLessThan(simd_distance(p.thighLeft.point([0, -Fig.thigh, 0]), p.shinLeft.position), 1e-3)
            for q in [p.chest.rotation, p.head.rotation, p.upperLeft.rotation, p.shinRight.rotation] {
                XCTAssertEqual(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w, 1, accuracy: 1e-4, "a pure turn")
            }
            // Shoulders stay on the body: at most `shoulderGive` from where the chest puts them.
            for (joint, sign) in [(p.upperLeft, Float(-1)), (p.upperRight, 1)] {
                let socket = p.chest.point([0, Fig.shoulderUp, sign * Fig.shoulderHalf])
                XCTAssertLessThan(simd_distance(joint.position, socket), Fig.shoulderGive + 1e-3)
            }
        }
    }

    // MARK: The batter

    /// The batter holds the spoon in both hands, on the handle at its grip, for every aim the rules allow and every
    /// moment of the swing: aiming, loading, the release, contact and the follow-through.
    func testTheBatterHoldsTheSpoonInBothHands() {
        for (kind, difficulty) in kindsAndLevels {
            for aim in aims {
                for (load, progress) in moments {
                    let pose = S.pose(aim: aim, kind: kind, difficulty: difficulty, load: load, progress: progress)
                    let drive = Fig.batting(pose)
                    let what = "\(aim), load \(load), swing \(String(describing: progress))"
                    XCTAssertLessThan(Fig.gripGap(drive), Fig.gripTolerance, what)
                    // The grips are on the handle, between the knob and the bowl, the left (lead) hand the
                    // bottom one, nearer the knob, as a right-handed batter holds it (not cross-handed).
                    XCTAssertGreaterThan(min(Fig.leadGrip, Fig.rearGrip), S.butt + S.knobRadius)
                    XCTAssertLessThan(max(Fig.leadGrip, Fig.rearGrip), S.handleEnd)
                    XCTAssertLessThan(Fig.leadGrip, Fig.rearGrip)
                    // And the batter's body frame puts them back where the spoon is.
                    // (The grip is in the figure's units, drawn at the people's size.)
                    let lead = Fig.batterBody(pose).act(drive.grip!.lead * SpoonBallProportions.figure) + pose.feet
                    XCTAssertLessThan(simd_distance(lead, pose.point(along: Fig.leadGrip)), 1e-4, what)
                    // The head looks out toward the pitcher's side of the plate (front toward -Z).
                    let p = Fig.pose(drive)
                    XCTAssertGreaterThan(-p.facing.z, 0.4, "looking out at the pitcher: \(what)")
                }
            }
        }
    }

    /// The swing visibly brings the spoon round through the zone: cocked back over the batter's shoulder (the bowl
    /// behind the hands, toward the catcher), level across the plate through the ring at contact (the bowl far
    /// side of the hands, over the plate), and on round in the follow-through; and the batter's chest turns with
    /// it, back while loaded and round through the swing.
    func testTheSpoonComesRoundThroughTheZone() {
        let edge = 1 + B.ballRadius
        for x in [-edge, 0, edge] {
            for y in [-edge, 0, edge] {
                let aim = Vec2(x, y)
                let cocked = S.pose(aim: aim, kind: .tomatoes, difficulty: .easy, load: 1, progress: nil)
                let contact = S.pose(aim: aim, kind: .tomatoes, difficulty: .easy, load: 0, progress: Double(S.contact))
                let through = S.pose(aim: aim, kind: .tomatoes, difficulty: .easy, load: 0, progress: 1)
                // On the spoon's own scale (`SpoonBallSwing.spoonUnit`: today's, unless the zone is fitted).
                XCTAssertGreaterThan(cocked.bowl.z, cocked.hands.z + 2 * S.spoonUnit, "cocked back toward the catcher at \(aim)")
                XCTAssertGreaterThan(contact.bowl.x, contact.hands.x + 5 * S.spoonUnit, "across the plate at \(aim)")
                XCTAssertGreaterThan(contact.bowl.x, -F.zoneScale, "over the plate")
                XCTAssertLessThan(through.bowl.z, contact.bowl.z - 2 * S.spoonUnit, "on round toward the pitcher at \(aim)")
                // Mid-swing the bowl crosses the zone's plane, in the zone's width.
                var crossed = false
                var last = S.pose(aim: aim, kind: .tomatoes, difficulty: .easy, load: 0, progress: S.atTap)
                var t = S.atTap
                while t < 1 {
                    t += 0.01
                    let pose = S.pose(aim: aim, kind: .tomatoes, difficulty: .easy, load: 0, progress: t)
                    if (last.bowl.z - F.spoonHandsZ) * (pose.bowl.z - F.spoonHandsZ) <= 0,
                       abs(pose.bowl.x) < F.zoneOuter + S.bowlHalf.x + 1 {
                        crossed = true
                    }
                    last = pose
                }
                XCTAssertTrue(crossed, "through the zone at \(aim)")
                // The chest: turned back while cocked, round toward the pitcher after contact.
                let tc = Fig.batting(cocked).twist, tk = Fig.batting(contact).twist, tt = Fig.batting(through).twist
                // (Less down in the deep crouch for a low ring, where both arms must still reach across.)
                XCTAssertLessThan(tc, tk - (y < 0 ? 0.15 : 0.3), "turned back, loaded, at \(aim)")
                XCTAssertLessThan(tk, tt, "round through the swing at \(aim)")
            }
        }
    }

    // MARK: Running

    /// A running figure runs: its legs alternate (one ahead while the other is behind, the forward one lifted),
    /// each arm swings against its leg, the hips bob, and it leans into the run; standing still, nothing swings.
    func testARunAlternatesTheLegs() {
        XCTAssertEqual(Fig.running(speed: 0), 0)
        XCTAssertEqual(Fig.running(speed: Float(B.fielderSpeed)), 1, "a fielder's sprint is a full run")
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
            // The arm on a side swings against the leg on that side.
            if abs(left.x) > 0.3 { XCTAssertLessThan(left.x * p.handLeft.x, 0, "arms against legs") }
            XCTAssertLessThan(p.chest.position.y, Fig.hipY + 1e-4)
            XCTAssertGreaterThan(simd_dot(p.chest.rotation.act([0, 1, 0]), [1, 0, 0]), 0.15, "leaning into it")
        }
        XCTAssertTrue(ahead.left && ahead.right, "both legs take a turn")
        // The stride moves with the ground covered and wraps.
        let s = Fig.advance(stride: 0, speed: Fig.strideLength, delta: 0.25)
        XCTAssertEqual(s, .pi / 2, accuracy: 1e-4, "a quarter cycle for a quarter stride")
        XCTAssertLessThan(Fig.advance(stride: 6, speed: 7, delta: 1), 2 * .pi)
        // Standing, nothing moves however the stride is left.
        var still = Fig.Drive()
        still.stride = 1.3
        XCTAssertEqual(Fig.pose(still), Fig.standing)
    }

    // MARK: Throwing

    /// A throw: the arm draws back behind the shoulder, comes through ahead and high, and follows through down
    /// across the body; the chest turns with it. The watch starts one only when a held ball leaves the hand.
    func testTheThrowingArmComesThrough() {
        for side in [Fig.Side.left, .right] {
            let back = Fig.throwHand(0.2, side: side), through = Fig.throwHand(0.45, side: side)
            let follow = Fig.throwHand(0.7, side: side)
            XCTAssertLessThan(back.x, -0.5, "drawn back")
            XCTAssertGreaterThan(back.y, Fig.hipY + Fig.shoulderUp, "up over the shoulder")
            XCTAssertGreaterThan(through.x, 1.2, "through ahead")
            XCTAssertLessThan(follow.y, through.y - 1, "and down")
            XCTAssertEqual(follow.z.sign, side == .left ? .plus : .minus, "across the body")
            XCTAssertLessThan(simd_distance(Fig.throwHand(1, side: side), Fig.throwHand(0, side: side)), 1e-5, "back at rest")
            XCTAssertLessThan(Fig.throwTwist(0.2, side: side) * Fig.throwTwist(0.5, side: side), 0, "turned away, then round")
            XCTAssertEqual(Fig.throwTwist(1, side: side), 0, accuracy: 1e-5)
        }
        let frame: Float = 1 / 60
        // Held, then thrown.
        var watch = Fig.BallWatch()
        for _ in 0..<20 { XCTAssertNil(watch.update(distance: 0.5, delta: frame)) }
        let started = watch.update(distance: 3, delta: frame)
        XCTAssertNotNil(started)
        var last = started ?? 0
        var frames = 0
        while let p = watch.update(distance: 10, delta: frame) {
            XCTAssertGreaterThan(p, last)
            last = p
            frames += 1
        }
        XCTAssertEqual(Float(frames) * frame, Fig.throwSeconds, accuracy: 2 * frame)
        // A ball rolling past is not a throw.
        var passing = Fig.BallWatch()
        for d in stride(from: Float(6), through: 1.5, by: -1.5) { XCTAssertNil(passing.update(distance: d, delta: frame)) }
        XCTAssertNil(passing.update(distance: 3, delta: frame), "not held long enough")
        var empty = Fig.BallWatch()
        XCTAssertNil(empty.update(distance: nil, delta: frame))
    }

    /// The chest turns with the throw, not against it: the throwing shoulder goes back as the arm draws back and
    /// comes forward through the follow-through, for a right-handed and a left-handed thrower.
    func testTheThrowingShoulderGoesBackThenThrough() {
        for glove in [Fig.Side.left, .right] {
            let thrower = glove.other
            func shoulder(_ progress: Float) -> SIMD3<Float> {
                let p = Fig.pose(Fig.fielding(ball: nil, weight: 0, side: glove, throwing: progress, run: 0, stride: 0,
                                              look: 0))
                return thrower == .left ? p.upperLeft.position : p.upperRight.position
            }
            XCTAssertLessThan(shoulder(0.2).x, 0, "\(thrower) thrower: the shoulder back as the arm draws back")
            XCTAssertGreaterThan(shoulder(0.6).x, 0, "\(thrower) thrower: the shoulder through after the release")
            XCTAssertGreaterThan(shoulder(0.6).x - shoulder(0.2).x, 0.5)
        }
    }

    // MARK: The catcher

    /// The catcher crouches exactly `catcherHeight` tall (under the zone in the batting shot), smaller than the
    /// others because no full-size figure crouches that low; and wherever the big oven mitt goes (at rest, under
    /// any pitch, out to the catcher's furthest reach) the catcher's right hand is in its cuff, by shuffling across
    /// and leaning in, lunging forward only as much as that needs. At rest, it crouches on its spot.
    func testTheCatchersHandIsInTheMitt() {
        let crouch = Fig.pose({ var d = Fig.Drive(); d.crouch = Fig.catcherSink; d.lean = Fig.catcherLean; return d }())
        XCTAssertEqual(crouch.capTop.y * Fig.catcherScale, F.catcherHeight, accuracy: 1e-3)
        // Against the other people's size (`SpoonBallProportions.figure`, 1 today), which it grows to.
        let full = SpoonBallProportions.figure
        XCTAssertGreaterThan(Fig.catcherScale, 0.7 * full, "still a figure, not a doll")
        XCTAssertLessThan(Fig.catcherScale, full)
        // Out fielding, the catcher grows smoothly to full size as it leaves the plate.
        XCTAssertEqual(Fig.catcherScale(away: 0), Fig.catcherScale)
        XCTAssertEqual(Fig.catcherScale(away: Fig.catcherHome), Fig.catcherScale)
        XCTAssertEqual(Fig.catcherScale(away: Fig.catcherHome + Fig.catcherGrows), full)
        XCTAssertEqual(Fig.catcherScale(away: 40), full)
        var last = Fig.catcherScale
        for k in 0...60 {
            let scale = Fig.catcherScale(away: Float(k) * 0.05)
            XCTAssertGreaterThanOrEqual(scale, last)
            XCTAssertLessThan(scale - last, 0.02, "no jump")
            last = scale
        }
        var spots = [F.mittRest]
        for x in stride(from: -SpoonBallPitchPath.catcherReach, through: SpoonBallPitchPath.catcherReach, by: 0.4) {
            var m = F.mittCatch(0)
            m.x = x
            spots.append(m)
        }
        for mitt in spots {
            let (feet, drive) = Fig.catcher(mitt: mitt, spot: F.catcherSpot)
            let p = Fig.pose(drive)
            XCTAssertLessThan(simd_distance(p.handRight, drive.glove!), Fig.catcherTolerance, "in the mitt at \(mitt)")
            XCTAssertEqual(feet.y, F.catcherSpot.y)
            XCTAssertLessThanOrEqual(F.catcherSpot.z - feet.z, Fig.catcherLunge + 1e-4)
            XCTAssertLessThanOrEqual(p.capTop.y * Fig.catcherScale, F.catcherHeight + 1e-3, "never taller")
            XCTAssertGreaterThan(p.facing.x, 0.5, "facing the pitcher")
            // The hand, back in the world, is at the cuff.
            let world = Quat(angle: Fig.catcherYaw, axis: [0, 1, 0]).act(p.handRight * Fig.catcherScale) + feet
            XCTAssertLessThan(simd_distance(world, mitt + Fig.catcherCuff), Fig.catcherTolerance * Fig.catcherScale + 1e-4)
        }
        let rest = Fig.catcher(mitt: F.mittRest, spot: F.catcherSpot)
        XCTAssertLessThan(simd_distance(rest.feet, F.catcherSpot), 1e-4, "on the spot at rest")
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

    /// The ball at the glove is drawn at the fielder's own spot (a grounder on the table, a catch at glove height,
    /// a high one): the fielder steps back from it to `fieldAhead`, faces it, and the glove hand is on the ball, so
    /// it is in the mitt, whichever way the fielder faces and whichever hand wears the mitt.
    func testAFielderHasTheBallInTheMitt() {
        for side in [Fig.Side.left, .right] {
            for yaw in stride(from: Float(-3), through: 3, by: 1) {
                // (A high one at the people's size; the figure placed at it, as the scene places it.)
                for height in [F.ballRadius, F.ballRadius + Float(B.gloveHeight) * F.flightHeightScale,
                               SpoonBallProportions.person(3.4)] {
                    let spot = SIMD3<Float>(10, F.boardTop, -20)
                    let ball = spot + [0, height, 0]
                    let feet = Fig.steppedBack(feet: spot, ball: ball, yaw: yaw)
                    XCTAssertEqual(simd_distance(feet, spot), Fig.fieldAhead, accuracy: 1e-4)
                    let place = Fig.Placement(feet: feet, yaw: yaw, scale: SpoonBallProportions.figure)
                    XCTAssertEqual(simd_distance(simd_normalize((ball - feet) * [1, 0, 1]), place.forward), 0, accuracy: 0.05)
                    let local = place.local(ball)
                    let weight = Fig.reachWeight(distance: simd_distance(ball, place.world([0, Fig.hipY + Fig.shoulderUp, 0])))
                    XCTAssertEqual(weight, 1, "near enough to reach in full")
                    let drive = Fig.fielding(ball: local, weight: weight, side: side, throwing: nil, run: 0, stride: 0, look: 0)
                    let pose = Fig.pose(drive)
                    XCTAssertLessThan(simd_distance(pose.gloveHand, local), 0.1, "\(side) \(yaw) \(height): in the mitt")
                    XCTAssertGreaterThan(pose.mittFacing.x, 0, "the mitt's face toward the front")
                }
            }
        }
        // Far off, it stands its ground; within reach it eases back, never jumping.
        let spot = SIMD3<Float>(0, 0, 0)
        XCTAssertEqual(Fig.steppedBack(feet: spot, ball: [0, 2, -6], yaw: .pi / 2), spot)
        var last = spot
        for k in 0...50 {
            let ball = SIMD3<Float>(4 - Float(k) * 0.08, 2, 0)
            let feet = Fig.steppedBack(feet: spot, ball: ball, yaw: 0)
            XCTAssertLessThan(simd_distance(feet, last), 0.1, "no jump at \(ball.x)")
            last = feet
        }
    }

    /// A fielder laid out for a ball dives, not topples: it stops running, the whole figure tipped over about its
    /// feet and lifted a little, the glove arm stretched out past the head along the dive (to the ball when there
    /// is one), the mitt and the cap clear of the table.
    func testALaidOutFielderStretchesOutTheMitt() {
        for side in [Fig.Side.left, .right] {
            for yaw in [Float(0), 1, -2.5] {
                let feet = SIMD3<Float>(5, F.boardTop, -30)
                let place = Fig.Placement(feet: feet, yaw: yaw, tip: 1.2, lift: Fig.layoutLift)
                for ball in [nil, feet + place.forward * 7 + [0, 1, 0]] {
                    let drive = Fig.layingOut(ball: ball.map(place.local), down: 1, side: side)
                    XCTAssertEqual(drive.run, 0)
                    XCTAssertEqual(drive.gloveSide, side)
                    let pose = Fig.pose(drive)
                    let along = { (p: SIMD3<Float>) in simd_dot(place.world(p) - feet, place.forward) }
                    // The mitt leads: past the head and the cap, about a whole figure out along the dive.
                    XCTAssertGreaterThan(along(pose.mitt), along(pose.headCentre) + 1, "\(side) \(yaw)")
                    XCTAssertGreaterThan(along(pose.mitt), along(pose.capTop))
                    XCTAssertGreaterThan(along(pose.mitt), Fig.height * 0.9)
                    // Off the table, every part of it above the board.
                    XCTAssertGreaterThan(place.world(pose.mitt).y - Fig.mittHalf.x, feet.y - 0.05)
                    XCTAssertGreaterThan(place.world(pose.headCentre).y - Fig.headRadius, feet.y)
                    XCTAssertGreaterThan(place.world([0, 0, 0]).y, feet.y, "lifted")
                    // The arm is stretched, not bent.
                    let shoulder = side == .left ? pose.upperLeft.position : pose.upperRight.position
                    XCTAssertGreaterThan(simd_distance(shoulder, pose.gloveHand), Fig.armReach * 0.97)
                }
            }
        }
        // Not yet going down, the glove is still at the ready spot.
        let ready = Fig.gloveTarget(ball: .zero, weight: 0, side: .left)
        XCTAssertEqual(Fig.layingOut(ball: nil, down: 0, side: .left).glove, ready)
    }

    /// The pitcher, a step to the side of the cookie's middle, has the tomato in its throwing hand from the set
    /// through the whole wind-up to the release, for every pitch, rocking back and forward as it goes; then the arm
    /// comes on through ahead of the chest and down across the body.
    func testThePitchersHandHasTheBallThroughTheWindup() {
        let moundTop = F.boardTop + 0.9 * 1.2   // `SpoonBallScene.moundTop`
        let feet = F.world(B.fielderHomes[0], height: moundTop) + [Fig.pitcherStep, 0, 0]
        var worst: Float = 0
        for kind in B.PitchKind.allCases {
            for (x, y) in [(0.0, 0.0), (1.1, 1.1), (-1.1, -1.1), (1.9, -1.9)] {
                let pitch = B.PitchRecord(number: 1, kind: kind, x: x, y: y, aimX: x, aimY: y, grade: nil)
                var t = 0.0
                while t < B.windup {
                    let place = Fig.Placement(feet: feet, yaw: Fig.pitcherYaw, tip: Fig.pitcherRock(time: t))
                    let ball = place.local(SpoonBallPitchPath.drawn(pitch, at: t))
                    let pose = Fig.pose(Fig.pitching(ball: ball, time: t))
                    worst = max(worst, simd_distance(pose.handLeft, ball))
                    t += 1.0 / 60
                }
            }
        }
        XCTAssertLessThan(worst, 0.12, "the tomato in the hand")
        let set = Fig.pose(Fig.pitching(ball: Fig.Placement(feet: feet, yaw: Fig.pitcherYaw).local(F.handSpot), time: 0))
        XCTAssertGreaterThan(set.facing.x, 0.9, "looking in at home")
        // Through: ahead of the chest and high just after the release; down across the body after.
        let through = Fig.pose(Fig.pitching(ball: nil, time: B.windup + 0.06))
        XCTAssertGreaterThan(through.handLeft.x, 1)
        let follow = Fig.pose(Fig.pitching(ball: nil, time: B.windup + 0.2))
        XCTAssertLessThan(follow.handLeft.y, through.handLeft.y)
        XCTAssertGreaterThan(follow.handLeft.z, -0.3, "across the body")
    }
}
