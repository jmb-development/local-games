import XCTest
import GameCore
import RealtimeKit
#if canImport(simd)
import simd
#endif
@testable import Baseball

/// Spoon Ball's one proportion knob (`SpoonBallProportions`): at 1.0 every size is exactly today's, and with the
/// people shrunk (0.4, about where the knob is headed: a base path about eleven figures long) everything sized to
/// them still fits together: both hands on the spoon, the spoon through the ring at contact and clear of the zone
/// while waiting, the mitt on the hand, the catcher's hand in the big mitt, the tomato in the pitcher's hand to the
/// release, the zone where it is on the batter today, and the footprint round the ring and the shadow. All of it
/// runs again with the zone fitted to the batter (`BaseballFittedZoneTests`).
class BaseballProportionsTests: XCTestCase {
    typealias B = Baseball
    typealias F = SpoonBallFraming
    typealias S = SpoonBallSwing
    typealias P = SpoonBallPieces
    typealias Fig = SpoonBallFigure

    /// The scale tried: about where the knob is going.
    let small: Float = 0.4

    /// Whatever the knobs stand at, these tests start from today's size with the zone as designed (the fitted
    /// subclass fits it), so "today" always means the same thing.
    override func setUp() {
        super.setUp()
        SpoonBallProportions.trying = 1
        SpoonBallProportions.tryingZoneFit = 0
    }

    override func tearDown() {
        SpoonBallProportions.trying = nil
        SpoonBallProportions.tryingZoneFit = nil
        super.tearDown()
    }

    /// Runs `body` with the people at `scale` (nil: today's size), then back to today's.
    func at(_ scale: Float?, _ body: () throws -> Void) rethrows {
        SpoonBallProportions.trying = scale ?? 1
        defer { SpoonBallProportions.trying = 1 }
        try body()
    }

    private var aims: [Vec2] {
        let limit = B.batLimit
        var all: [Vec2] = []
        for i in 0...8 {
            for j in 0...8 { all.append(Vec2(-limit + 2 * limit * Double(i) / 8, -limit + 2 * limit * Double(j) / 8)) }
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

    // MARK: Today's look

    /// The knobs stand at the toy scale the camera is designed for (the people at 0.4, the zone fitted:
    /// `SpoonBallToyScale`), and at 1.0 with the zone as designed (today's look, which they can be set back to;
    /// this class's override) every size they drive is exactly the number it was written as.
    func testAtOneEverySizeIsTodays() throws {
        XCTAssertEqual(SpoonBallProportions.figureScale, 0.4)
        XCTAssertEqual(SpoonBallProportions.zoneFit, 1)
        XCTAssertEqual(SpoonBallProportions.figureScale, SpoonBallToyScale.figure)
        XCTAssertEqual(SpoonBallProportions.zoneFit, SpoonBallToyScale.fit)
        try XCTSkipIf(SpoonBallProportions.fit != 0, "today's sizes are for today's zone")
        at(nil) {
            XCTAssertEqual(F.tomatoUnit, 0.85)
            XCTAssertEqual(F.ballRadius, 1.3 * 0.85)
            XCTAssertEqual(F.zoneUnit, 1)
            XCTAssertEqual(SpoonBallProportions.figure, 1)
            XCTAssertEqual(P.pieceHeight, 6)
            XCTAssertEqual(P.baseRadius, 3)
            XCTAssertEqual(P.teamRingRadius, 3)
            XCTAssertEqual(P.footprint, max(3 + 0.75 / 2, 1.45 * Fig.standingRadius))
            XCTAssertEqual(F.zoneY, 4.6)
            XCTAssertEqual(F.zoneScale, 3)
            XCTAssertEqual(F.cutterBand, 0.33)
            XCTAssertEqual(F.plateRadius, 3.06)
            XCTAssertEqual(F.plateRimTop, 1.14)
            XCTAssertEqual(F.plateWellTop, 0.79)
            XCTAssertEqual(F.releaseZ, -17)
            XCTAssertEqual(F.batterSpot, SIMD3(-8, F.boardTop, 0.3))
            XCTAssertEqual(F.catcherSpot, F.world(B.fielderHomes[1], height: F.boardTop))
            XCTAssertEqual(F.mittRest, SIMD3(1.5, 2.0, 3.6))
            XCTAssertEqual(F.mittCatch(9), SIMD3(2.6, 1.7, 2.6))
            XCTAssertEqual(F.handSpot, SIMD3(3.9, 5.2, -19))
            XCTAssertEqual(F.contactRingRadius, 2.4)
            XCTAssertEqual(B.releaseWorld, SIMD3(3.3, 6.2, -17))
            XCTAssertEqual(SpoonBallPitchPath.cock, SIMD3(4.4, 6.6, -20))
            XCTAssertEqual(SpoonBallPitchPath.catcherReach, 6.2)
            XCTAssertEqual(S.bowlCentre, 7.8)
            XCTAssertEqual(S.spoonUnit, 1)
            XCTAssertEqual(S.knobRadius, 0.24)
            XCTAssertEqual(S.bowlHalf, SIMD3(1.3, 0.9, 0.3))
            XCTAssertEqual(S.handsLow, S.lineFloor)
            XCTAssertEqual(S.footClear, 1.05)
            XCTAssertEqual(S.scoopFrom, 2.8)
            XCTAssertEqual(Fig.reachFull, 3)
            XCTAssertEqual(S.handsHigh, 5)
            XCTAssertEqual(S.followCeiling, 12)
            XCTAssertEqual(Fig.pitcherStep, 1.7)
            XCTAssertEqual(Fig.catcherScale(away: 40), 1)
            let pitch = B.PitchRecord(number: 1, kind: .sizzler, x: 0.4, y: -0.3, aimX: 0.4, aimY: -0.3, grade: nil)
            XCTAssertEqual(B.PitchFlight(pitch).acceleration,
                           SIMD3(0, -B.PitchFlight.gravity, 0) + pitch.kind.spinAcceleration * pitch.breakScale)
        }
    }

    // MARK: Smaller people

    /// Everything sized to a person shrinks with them, and the field does not.
    func testSmallerPeopleShrinkWhatIsSizedToThem() {
        let today = (piece: P.pieceHeight, spoon: S.length, zone: F.zoneScale, base: P.baseRadius,
                     ring: P.teamRingRadius, footprint: P.footprint, mitt: F.mittHalf, wall: B.fielderLimit)
        at(small) {
            XCTAssertEqual(P.pieceHeight, today.piece * small, accuracy: 1e-5)
            XCTAssertEqual(S.length, today.spoon * small, accuracy: 1e-5)
            XCTAssertEqual(F.zoneScale, today.zone * small, accuracy: 1e-5)
            XCTAssertEqual(P.baseRadius, today.base * small, accuracy: 1e-5)
            XCTAssertEqual(P.teamRingRadius, today.ring * small, accuracy: 1e-5)
            XCTAssertEqual(P.footprint, today.footprint * small, accuracy: 1e-5)
            XCTAssertEqual(simd_distance(F.mittHalf, today.mitt * small), 0, accuracy: 1e-5)
            XCTAssertEqual(Fig.catcherScale(away: 40), small)
            // A base path is about eleven figures long.
            XCTAssertEqual(Float((B.basePosition(1) - B.basePosition(0)).length) / P.pieceHeight, 11, accuracy: 0.5)
            // The rules' field does not move.
            XCTAssertEqual(B.fielderLimit, today.wall)
            XCTAssertEqual(F.boardTop, 0.6)
        }
    }

    /// Both hands stay on the handle through every moment of every swing, where the spoon is in the world.
    func testTheHandsAreOnTheSpoon() {
        at(small) {
            for (kind, difficulty) in kindsAndLevels {
                for aim in aims {
                    for (load, progress) in moments {
                        let pose = S.pose(aim: aim, kind: kind, difficulty: difficulty, load: load, progress: progress)
                        let drive = Fig.batting(pose)
                        let what = "\(kind) at \(aim), load \(load), swing \(String(describing: progress))"
                        XCTAssertLessThan(Fig.gripGap(drive), Fig.gripTolerance, what)
                        let lead = Fig.batterBody(pose).act(drive.grip!.lead * small) + pose.feet
                        XCTAssertLessThan(simd_distance(lead, pose.point(along: Fig.leadGrip)), 1e-4, what)
                        XCTAssertGreaterThan(min(Fig.leadGrip, Fig.rearGrip), S.butt + S.knobRadius)
                        XCTAssertLessThan(max(Fig.leadGrip, Fig.rearGrip), S.handleEnd)
                        // Above the board, under the cap.
                        XCTAssertGreaterThan(pose.tipPoint.y, F.boardTop, what)
                        XCTAssertGreaterThan(pose.bowl.y - pose.bowlHalfHeight, F.plateRimTop, what)
                        XCTAssertLessThan(pose.hands.y - pose.feet.y, P.pieceHeight, what)
                    }
                }
            }
        }
    }

    /// Both hands are on the handle with room to spare, not by a hair: through the ready stance, every load and
    /// every moment of the swing, at today's size and with the people smaller.
    func testTheGripHasHeadroom() {
        for scale in [nil, small] as [Float?] {
            at(scale) {
                var worst: Float = 0
                for (kind, difficulty) in kindsAndLevels {
                    for aim in aims {
                        var all = moments
                        for l in 1...9 { all.append((Float(l) / 10, nil)) }
                        for (load, progress) in all {
                            worst = max(worst, Fig.gripGap(Fig.batting(S.pose(aim: aim, kind: kind, difficulty: difficulty, load: load,
                                                                               progress: progress))))
                        }
                    }
                }
                XCTAssertLessThan(worst, Fig.gripTolerance * 0.75, "at \(SpoonBallProportions.figure)")
            }
        }
    }

    /// At contact the spoon lies square across the plate, through the ring, on the bowl.
    func testAtContactTheSpoonLiesThroughTheRing() {
        at(small) {
            for (kind, difficulty) in kindsAndLevels {
                for aim in aims {
                    let pose = S.pose(aim: aim, kind: kind, difficulty: difficulty, load: 0, progress: Double(S.contact))
                    let what = "\(kind) at \(aim)"
                    XCTAssertEqual(pose.yaw, 0, accuracy: 1e-6, what)
                    let ring = F.aimWorld(aim)
                    let d = simd_normalize(SIMD2(pose.direction.x, pose.direction.y))
                    let target = SIMD2(ring.x, max(ring.y, S.lineFloor))
                    let hands = SIMD2(pose.hands.x, pose.hands.y)
                    for power in [0, 0.5, 1.0] {
                        let half = F.aimRadii(power: power, difficulty: difficulty)
                        let p = SIMD2((hands.x - target.x) / half.x, (hands.y - target.y) / half.y)
                        let v = simd_normalize(SIMD2(d.x / half.x, d.y / half.y))
                        let nearest = p - v * simd_dot(p, v)
                        XCTAssertLessThan(simd_length(nearest), 0.75, "\(what), power \(power): through the ring")
                        let along = simd_dot(SIMD2(nearest.x * half.x, nearest.y * half.y) + target - hands, d)
                        XCTAssertGreaterThan(along, 0, "\(what), power \(power): in front of the hands")
                        XCTAssertLessThan(along, S.reach, "\(what), power \(power): on the spoon")
                    }
                }
            }
        }
    }

    /// Waiting, the spoon is up and back over the rear shoulder, clear of the zone's face.
    func testTheReadyStanceKeepsItsShape() {
        at(small) {
            for (kind, difficulty) in kindsAndLevels {
                for aim in aims {
                    for load in [Float(0), 0.5, 1] {
                        let pose = S.pose(aim: aim, kind: kind, difficulty: difficulty, load: load, progress: nil)
                        let what = "\(kind) at \(aim), load \(load)"
                        let body = Fig.pose(Fig.batting(pose))
                        let rear = pose.feet + Fig.batterBody(pose).act(body.upperRight.position * small)
                        // The spoon's margins on its own scale (the people's, unless the zone is fitted).
                        XCTAssertGreaterThan(pose.bowl.y - S.bowlHalf.x, rear.y + S.spoonUnit, "over the shoulder: \(what)")
                        XCTAssertGreaterThan(pose.bowl.z, rear.z + S.spoonUnit, "back toward the catcher: \(what)")
                        for j in 0...8 {
                            let p = pose.point(along: S.butt + (S.tip - S.butt) * Float(j) / 8)
                            XCTAssertLessThan(p.x, -F.zoneOuter - 0.25 * F.zoneUnit, "clear of the zone: \(what)")
                        }
                    }
                }
            }
        }
    }

    /// The zone sits on the batter where it does today: its bottom, middle and top the same share of the batter's
    /// height above the feet, the same number of figure-widths from the batter, and the box round the plate.
    func testTheZoneSitsOnTheBatterAsToday() {
        func shares() -> [Float] {
            let feet = F.batterSpot
            let h = P.pieceHeight
            return [(F.zoneY - F.zoneScale - feet.y) / h, (F.zoneY - feet.y) / h, (F.zoneY + F.zoneScale - feet.y) / h,
                    (F.zoneOuter + feet.x) / h, feet.z / h, F.plateRadius / h, F.boxHalf.x / h,
                    (S.lineFloor - feet.y) / h, (S.handsHigh - feet.y) / h,
                    (F.mittRest.y - F.boardTop) / h, (F.catcherSpot.z - F.zoneScale) / h]
        }
        let today = shares()
        at(small) {
            for (now, then) in zip(shares(), today) { XCTAssertEqual(now, then, accuracy: 1e-5) }
            // The release point in zone units stays on the same side of the zone, beside the pitcher. Its height
            // in zone units does move (about 0.53 to 1.07 at 0.4): the mound's top is a rules surface and doesn't
            // scale, so the shrunk pitcher's hand is higher above the shrunk zone. Only the side is held.
            SpoonBallProportions.trying = 1
            let release = B.releasePoint
            SpoonBallProportions.trying = small
            XCTAssertEqual(B.releasePoint.x, release.x, accuracy: 1e-5)
        }
    }

    /// The fielder nearest a ball steps back to take it in the mitt, the mitt on its glove hand.
    func testAFielderHasTheBallInTheMitt() {
        at(small) {
            for side in [Fig.Side.left, .right] {
                var d = Fig.Drive()
                d.gloveSide = side
                XCTAssertLessThan(simd_distance(Fig.pose(d).mitt, Fig.pose(d).gloveHand), 0.45, "the mitt on the hand")
                for yaw in stride(from: Float(-3), through: 3, by: 1) {
                    for height in [Float(1), 2, 3.4] {
                        let spot = SIMD3<Float>(10, F.boardTop, -20)
                        let ball = spot + [0, height * small, 0]
                        let feet = Fig.steppedBack(feet: spot, ball: ball, yaw: yaw)
                        XCTAssertEqual(simd_distance(feet, spot), Fig.fieldAhead, accuracy: 1e-4)
                        let place = Fig.Placement(feet: feet, yaw: yaw, scale: small)
                        let local = place.local(ball)
                        let shoulder = place.world([0, Fig.hipY + Fig.shoulderUp, 0])
                        let weight = Fig.reachWeight(distance: simd_distance(ball, shoulder))
                        XCTAssertEqual(weight, 1, "near enough to reach in full")
                        let pose = Fig.pose(Fig.fielding(ball: local, weight: weight, side: side, throwing: nil, run: 0,
                                                         stride: 0, look: 0))
                        XCTAssertLessThan(simd_distance(pose.gloveHand, local), 0.1, "\(side) \(yaw) \(height): in the mitt")
                        XCTAssertLessThan(simd_distance(pose.mitt, pose.gloveHand), 0.45)
                    }
                }
            }
        }
    }

    /// The crouching catcher's hand is in the big mitt wherever the mitt goes, and the catcher no taller than its
    /// crouch.
    func testTheCatchersHandIsInTheMitt() {
        at(small) {
            let crouch = Fig.pose({ var d = Fig.Drive(); d.crouch = Fig.catcherSink; d.lean = Fig.catcherLean; return d }())
            XCTAssertEqual(crouch.capTop.y * Fig.catcherScale, F.catcherHeight, accuracy: 1e-3)
            var spots = [F.mittRest]
            let reach = SpoonBallPitchPath.catcherReach
            for x in stride(from: -reach, through: reach, by: 0.4 * small) {
                var m = F.mittCatch(0)
                m.x = x
                spots.append(m)
            }
            for mitt in spots {
                let (feet, drive) = Fig.catcher(mitt: mitt, spot: F.catcherSpot)
                let p = Fig.pose(drive)
                XCTAssertLessThan(simd_distance(p.handRight, drive.glove!), Fig.catcherTolerance, "in the mitt at \(mitt)")
                XCTAssertLessThanOrEqual(p.capTop.y * Fig.catcherScale, F.catcherHeight + 1e-3, "never taller")
                let world = Quat(angle: Fig.catcherYaw, axis: [0, 1, 0]).act(p.handRight * Fig.catcherScale) + feet
                XCTAssertLessThan(simd_distance(world, mitt + Fig.catcherCuff),
                                  Fig.catcherTolerance * Fig.catcherScale + 1e-4)
            }
            let rest = Fig.catcher(mitt: F.mittRest, spot: F.catcherSpot)
            XCTAssertLessThan(simd_distance(rest.feet, F.catcherSpot), 1e-4, "on the spot at rest")
            // Leaving the crouch (drawn nearer the plate than the rules' spot), it eases out, never jumping.
            let home = F.world(B.fielderHomes[1], height: F.boardTop)
            XCTAssertLessThan(simd_distance(Fig.catcherDrawn(home, away: Fig.catcherHome) * [1, 0, 1], F.catcherSpot * [1, 0, 1]), 1e-4)
            let away = Fig.catcherHome + Fig.catcherGrows
            XCTAssertEqual(Fig.catcherDrawn(home + [0, 0, -away], away: away), home + [0, 0, -away])
            var last = Fig.catcherDrawn(home, away: 0)
            for j in 0...60 {
                let a = Float(j) * 0.05
                let drawn = Fig.catcherDrawn(home + [0, 0, -a], away: a)
                XCTAssertLessThan(simd_distance(drawn, last), 0.2, "no jump at \(a)")
                last = drawn
            }
        }
        at(nil) {
            let home = F.world(B.fielderHomes[1], height: F.boardTop)
            XCTAssertEqual(Fig.catcherDrawn(home + [1, 0, 2], away: 0), home + [1, 0, 2], "today: the rules' spot")
        }
    }

    /// The pitcher's hand has the tomato from the set to the release, and lets go where the flight starts.
    func testThePitchersHandHasTheBallToTheRelease() {
        at(small) {
            let feet = F.moundCentre + [Fig.pitcherStep, 0, 0]
            var worst: Float = 0
            for kind in B.PitchKind.allCases {
                for (x, y) in [(0.0, 0.0), (1.1, 1.1), (-1.1, -1.1), (1.9, -1.9)] {
                    let pitch = B.PitchRecord(number: 1, kind: kind, x: x, y: y, aimX: x, aimY: y, grade: nil)
                    var t = 0.0
                    while t < B.windup {
                        let place = Fig.Placement(feet: feet, yaw: Fig.pitcherYaw, tip: Fig.pitcherRock(time: t), scale: small)
                        let ball = place.local(SpoonBallPitchPath.drawn(pitch, at: t))
                        let pose = Fig.pose(Fig.pitching(ball: ball, time: t))
                        worst = max(worst, simd_distance(pose.handLeft, ball))
                        t += 1.0 / 60
                    }
                    // The hand reaches the release as the flight begins there.
                    let r = B.releaseWorld
                    XCTAssertLessThan(simd_distance(SpoonBallPitchPath.drawn(pitch, at: B.windup),
                                                    SIMD3<Float>(Float(r.x), Float(r.y), Float(r.z))), 1e-3)
                    // And the flight crosses at the record's spot in the (smaller) zone.
                    let plate = B.PitchFlight(pitch).position(after: pitch.flight)
                    XCTAssertEqual(plate.x, x * Double(F.zoneScale), accuracy: 1e-6)
                    XCTAssertEqual(plate.y, Double(F.zoneY) + y * Double(F.zoneScale), accuracy: 1e-6)
                }
            }
            XCTAssertLessThan(worst, 0.12, "the tomato in the hand")
        }
    }

    /// The footprint still covers the team ring and the contact shadow; and at every setting of the knob it fits
    /// inside the rules' wall clearance with 0.4 to spare, which the knob never moves.
    func testTheFootprintCoversTheRingAndTheShadow() {
        at(small) {
            for kind in P.Kind.allCases {
                XCTAssertLessThanOrEqual(P.contactShadowScale * P.footRadius(kind), P.footprint + 1e-5)
            }
            XCTAssertLessThanOrEqual(P.teamRingRadius + max(P.teamRingEdge, P.teamRingWidth) / 2, P.footprint + 1e-5)
            let m = P.teamRingMesh()
            for p in m.positions { XCTAssertLessThanOrEqual(simd_length(SIMD2(p.x, p.z)), P.footprint + 1e-4) }
        }
        XCTAssertEqual(B.wallClearance, 3.8512395858764648, "the rules' value, fixed")
        for k in stride(from: Float(0.2), through: 1.0, by: 0.05) + [1] {
            at(k) {
                XCTAssertLessThanOrEqual(Double(P.footprint) + 0.4, B.wallClearance, "at \(k)")
                XCTAssertEqual(B.wallClearance, 3.8512395858764648, "at \(k)")
            }
        }
    }

    /// A fielder laying out at the wall (as far out as the rules let it stand, diving at the wall or across it)
    /// tips only so far that nothing of it, the stretched mitt's far edge, the cap, the brim or the head, reaches
    /// the chocolate, whichever way its glove arm aims; away from the wall it lays out in full. Today's size and
    /// the smaller people both.
    func testALayOutAtTheWallKeepsTheMittInside() {
        for scale in [nil, small] as [Float?] {
            at(scale) {
                let k = SpoonBallProportions.figure
                let home = F.world(Vec2(0, 0), height: F.boardTop)
                func out(_ w: SIMD3<Float>) -> Float { simd_length(SIMD2(w.x - home.x, w.z - home.z)) }
                var tipped = false
                for bearing in stride(from: -45.0, through: 45.0, by: 15.0) {
                    let p = B.polar(B.fielderLimit, bearing)
                    for turn in [-35.0, 0, 35] {
                        let toward = B.polar(1, bearing + turn)
                        for down in [Float(0.25), 0.5, 0.75, 1] {
                            for side in [Fig.Side.left, .right] {
                                let tip = Fig.layoutTip(down: down, toward: toward, at: p, side: side, scale: k)
                                XCTAssertLessThanOrEqual(tip, Fig.layoutTilt * down + 1e-6)
                                XCTAssertGreaterThanOrEqual(tip, 0)
                                if tip > 0.2 { tipped = true }
                                let feet = F.world(p, height: F.boardTop)
                                let yaw = Fig.yaw(facing: F.world(p + toward, height: F.boardTop) - feet)!
                                let place = Fig.Placement(feet: feet, yaw: yaw, tip: tip, lift: Fig.layoutLift * down,
                                                          scale: k)
                                let aims: [SIMD3<Float>?] = [nil, feet + place.forward * 7 + [0, 1, 0],
                                                             feet + place.forward * 3 + [0, 6, 0],
                                                             feet + place.forward * 2 + [0, 0.2, 2],
                                                             feet - place.forward * 2 + [0, 3, 0]]
                                for ball in aims {
                                    let pose = Fig.pose(Fig.layingOut(ball: ball.map(place.local), down: down, side: side))
                                    let what = "\(bearing) \(turn) \(down) \(side) at \(k)"
                                    let mittHalf = max(Fig.mittHalf.x, max(Fig.mittHalf.y, Fig.mittHalf.z))
                                    XCTAssertLessThan(out(place.world(pose.mitt)) + mittHalf * k,
                                                      Float(B.fenceDistance), "the mitt inside the wall: \(what)")
                                    XCTAssertLessThan(out(place.world(pose.capTop)) + Fig.crownHalf.x * k,
                                                      Float(B.fenceDistance), "the cap: \(what)")
                                    XCTAssertLessThan(out(place.world(pose.brimTip)), Float(B.fenceDistance), what)
                                    XCTAssertLessThan(out(place.world(pose.headCentre)) + Fig.headRadius * k,
                                                      Float(B.fenceDistance), what)
                                }
                            }
                        }
                    }
                }
                XCTAssertTrue(tipped, "diving along the wall still tips over")
                // Away from the wall, the whole lay-out.
                for down in [Float(0.5), 1] {
                    XCTAssertEqual(Fig.layoutTip(down: down, toward: Vec2(0, 1), at: Vec2(0, 30), side: .left, scale: k),
                                   Fig.layoutTilt * down)
                }
            }
        }
    }
}

// MARK: The tomato

extension BaseballProportionsTests {
    /// The tomato is drawn in the zone's terms: at any size of people (and with the zone fitted to the batter),
    /// against the zone and the cutter's band it is the size it is today; with only the people shrunk, against a
    /// person too. The rules' ball never changes.
    func testTheTomatoKeepsItsSizeAgainstTheZone() {
        let designed = (ball: Float(1.3 * 0.85), zone: Float(3.0), piece: Float(6))
        for scale in [nil, small] as [Float?] {
            at(scale) {
                XCTAssertEqual(F.ballRadius / F.zoneScale, designed.ball / designed.zone, accuracy: 1e-5)
                XCTAssertEqual(F.cutterBand / F.zoneScale, 0.33 / designed.zone, accuracy: 1e-5)
                XCTAssertEqual(F.contactRingRadius / F.zoneScale, 2.4 / designed.zone, accuracy: 1e-5)
                if SpoonBallProportions.fit == 0 {
                    XCTAssertEqual(F.ballRadius / P.pieceHeight, designed.ball / designed.piece, accuracy: 1e-5)
                }
                XCTAssertEqual(B.ballRadius, 0.12)
            }
        }
    }

    /// With no minimum the drawn ball is exactly as today; a camera's minimum (a share of the screen's height)
    /// keeps it at least that big however far away it is, and never shrinks a ball already bigger. The cameras
    /// keep it to `ballMinimumScreen` at their field of view: none today (so today's tomato is drawn exactly as it
    /// was), 0.013 of the screen's height (as a radius) at the toy scale.
    func testTheCameraCanKeepTheTomatoReadable() {
        XCTAssertEqual(F.ballMinimumScreen, 0, "today's tomato drawn exactly as it was")
        XCTAssertEqual(SpoonBallCamera(.field).ballMinimum, 0)
        at(small) {
            XCTAssertEqual(F.ballMinimumScreen, 0.013)
            XCTAssertEqual(SpoonBallCamera(.field).ballMinimum, F.ballMinimum(screen: 0.013, fieldOfView: F.field.fieldOfView))
        }
        for scale in [nil, small] as [Float?] {
            at(scale) {
                for distance in [Float(0), 20, 102, 180] {
                    for behind in [Float(0), 0.5, 1] {
                        let today = F.ballBoost(distance: distance) * (1 + (F.plateBallScale - 1) * behind)
                        XCTAssertEqual(F.ballScale(distance: distance, behindPlate: behind), today)
                        let minimum = F.ballMinimum(screen: 0.012, fieldOfView: 42)
                        let held = F.ballScale(distance: distance, behindPlate: behind, minimum: minimum)
                        XCTAssertGreaterThanOrEqual(held, today)
                        XCTAssertGreaterThanOrEqual(F.ballRadius * held, minimum * distance * (1 - 1e-5))
                        // On screen: the radius over the screen's height at that field of view.
                        if distance > 0 {
                            let share = F.ballRadius * held / distance / (2 * tan(42 * .pi / 360))
                            XCTAssertGreaterThanOrEqual(share, 0.012 * (1 - 1e-5))
                        }
                    }
                }
            }
        }
    }

    /// Fully loaded (as the count-in leaves it when the ball arrives), the hands are already at the swing's depth,
    /// so the swing starts from them at the tap with no jump toward the plate, at every size and fit.
    func testTheHandsDoNotJumpInDepthAtTheTap() {
        for scale in [nil, small] as [Float?] {
            at(scale) {
                for kind in P.Kind.allCases {
                    for aim in [Vec2(0, 0), Vec2(-1, -1), Vec2(1, 1), Vec2(-1, 1), Vec2(1, -1)] {
                        let ready = S.pose(aim: aim, kind: kind, difficulty: .easy, load: 1, progress: nil)
                        let swing = S.pose(aim: aim, kind: kind, difficulty: .easy, load: 0, progress: S.atTap)
                        XCTAssertEqual(ready.hands.z, swing.hands.z, accuracy: 1e-5, "\(kind) at \(aim)")
                    }
                }
            }
        }
    }

    /// A fielder's full reach takes in the fitted, smaller tomato evenly with the fit: today's at 0, the whole
    /// difference at 1, half of it halfway.
    func testTheFullReachGrowsEvenlyWithTheFit() {
        let fit = SpoonBallProportions.tryingZoneFit
        defer { SpoonBallProportions.tryingZoneFit = fit }
        for scale in [nil, small] as [Float?] {
            at(scale) {
                func reach(_ f: Float) -> Float {
                    SpoonBallProportions.tryingZoneFit = f
                    return Fig.reachFull
                }
                let none = reach(0), half = reach(0.5), full = reach(1)
                XCTAssertEqual(none, SpoonBallProportions.person(3))
                XCTAssertEqual(full, SpoonBallProportions.person(3 + 1.3 * 0.85) - F.ballRadius, accuracy: 1e-5)
                XCTAssertEqual(half, (none + full) / 2, accuracy: 1e-6)
            }
        }
    }
}

/// Everything in `BaseballProportionsTests` again with the drawn zone fitted to the batter, knees to chest
/// (`SpoonBallProportions.zoneFit` 1), at today's size and at 0.4, plus where that zone is.
final class BaseballFittedZoneTests: BaseballProportionsTests {
    override func setUp() {
        super.setUp()
        SpoonBallProportions.tryingZoneFit = 1
    }

    override func tearDown() {
        super.tearDown()
    }

    /// A take (the count-in loads the spoon as the pitch comes, the pitch goes by unswung and the next aim begins
    /// with no load) and my hold starting (the load at once at 0.45, then growing), stepped a 60th of a second at a
    /// time as the scene does, with the load eased (`SpoonBallSwing.easedLoad`): the hands and the spoon move a
    /// little each frame, by the same bounds as the swing's smoothness (`BaseballSwingTests
    /// .testTheSpoonMovesSmoothly`, the hands' at the people's size), never snapping back, and settle on the
    /// unloaded stance. As designed (fit 0) the load is never eased: exactly today's poses.
    func testATakeEasesTheSpoonBack() {
        let frame = 1.0 / 60
        let pitch = B.PitchRecord(number: 1, kind: .simmer, x: 0, y: 0, aimX: 0, aimY: 0, grade: .good)
        // The take: the count-in's load (as the scene works it out) until a little past the plate, then none.
        var take: [Float] = []
        var t = 0.0
        while t < pitch.plateTime + 0.1 {
            take.append(Float(min(max((B.ringClosure(pitch, at: t) - 0.2) / 0.5, 0), 1)))
            t += frame
        }
        take += Array(repeating: 0, count: Int(0.6 / frame))
        // My hold starting while I aim: at once to 0.45, then up over a second.
        let hold: [Float] = [0, 0, 0] + (0..<60).map { 0.45 + 0.55 * Float($0) / 60 }
        for scale in [nil, small] as [Float?] {
            at(scale) {
                let k = SpoonBallProportions.figure
                for kind in P.Kind.allCases {
                    for aim in [Vec2(0, 0), Vec2(-1, -1), Vec2(1, 1), Vec2(-1, 1), Vec2(1, -1)] {
                        for (name, targets) in [("a take", take), ("my hold", hold)] {
                            var load: Float?
                            var last: S.Pose?
                            for (i, target) in targets.enumerated() {
                                let eased = S.easedLoad(load, toward: target, delta: frame)
                                load = eased
                                let pose = S.pose(aim: aim, kind: kind, difficulty: .easy, load: eased, progress: nil)
                                let what = "\(name), \(kind) at \(aim), frame \(i), people at \(k)"
                                if let last {
                                    XCTAssertLessThan(simd_distance(pose.hands, last.hands), 0.15 * k, "the hands: \(what)")
                                    XCTAssertLessThan(simd_distance(pose.tipPoint, last.tipPoint), 0.4 * S.tip, "the tip: \(what)")
                                    XCTAssertLessThan(abs(pose.tilt - last.tilt), 0.25, "the tilt: \(what)")
                                }
                                last = pose
                            }
                            XCTAssertEqual(load, targets.last, "settled: \(name)")
                        }
                    }
                }
            }
        }
        // As designed, the load is the target at once, frame by frame.
        SpoonBallProportions.tryingZoneFit = 0
        defer { SpoonBallProportions.tryingZoneFit = 1 }
        XCTAssertEqual(S.easedLoad(1, toward: 0, delta: frame), 0)
        XCTAssertEqual(S.easedLoad(0, toward: 0.45, delta: frame), 0.45)
    }

    /// The zone runs from the batter's knee to its chest (above the feet the batter stands on), at any size, and
    /// is about the size of a real one against the batter: roughly a third of the batter's height tall.
    func testTheZoneRunsKneesToChest() {
        for scale in [nil, small] as [Float?] {
            at(scale) {
                let feet = F.batterSpot.y
                let knee = SpoonBallProportions.person(Fig.ankleY + Fig.shin)
                let chest = SpoonBallProportions.person(Fig.hipY + 0.75 * Fig.shoulderUp)
                XCTAssertEqual(F.zoneY - F.zoneScale - feet, knee, accuracy: 1e-5)
                XCTAssertEqual(F.zoneY + F.zoneScale - feet, chest, accuracy: 1e-5)
                XCTAssertGreaterThan(knee, SpoonBallProportions.person(Fig.ankleY))
                XCTAssertLessThan(chest, SpoonBallProportions.person(Fig.hipY + Fig.shoulderUp))
                let tall = 2 * F.zoneScale / P.pieceHeight
                XCTAssertGreaterThan(tall, 0.3)
                XCTAssertLessThan(tall, 0.4)
                // The batter stands in close, a short step from the cutter's edge, and the plate is as wide as the
                // zone with its well under the spoon's lowest line.
                for kind in P.Kind.allCases {
                    XCTAssertEqual(S.maxStep(kind), SpoonBallProportions.person(0.3), accuracy: 1e-5)
                }
                XCTAssertEqual(F.plateRadius / F.zoneScale, 3.06 / 3, accuracy: 1e-5)
                XCTAssertLessThan(F.pitchFloor(), S.lineFloor)
            }
        }
    }

    /// The fit is drawing only: the zone stays normalised, so the rules' ball, the aim limit, the reach oval
    /// and a pitch's spot in zone units are the same numbers; a pitch's drop and break are the pitcher's throw,
    /// the same whatever zone it is thrown to.
    func testTheFitMovesNoRule() {
        let pitch = B.PitchRecord(number: 1, kind: .sizzler, x: 0.4, y: -0.3, aimX: 0.4, aimY: -0.3, grade: nil)
        SpoonBallProportions.tryingZoneFit = 0
        let designed = B.PitchFlight(pitch).acceleration
        SpoonBallProportions.tryingZoneFit = 1
        let fitted = B.PitchFlight(pitch).acceleration
        XCTAssertEqual(fitted, designed)
        XCTAssertEqual(B.ballRadius, 0.12)
        let crossing = Baseball.pitchPoint(pitch, at: pitch.plateTime)
        XCTAssertEqual(crossing.x, 0.4, accuracy: 1e-9)
        XCTAssertEqual(crossing.y, -0.3, accuracy: 1e-9)
    }
}
