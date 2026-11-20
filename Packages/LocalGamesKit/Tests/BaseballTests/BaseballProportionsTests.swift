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
/// release, the zone where it is on the batter today, and the footprint round the ring and the shadow.
final class BaseballProportionsTests: XCTestCase {
    typealias B = Baseball
    typealias F = SpoonBallFraming
    typealias S = SpoonBallSwing
    typealias P = SpoonBallPieces
    typealias Fig = SpoonBallFigure

    /// The scale tried: about where the knob is going.
    private let small: Float = 0.4

    override func tearDown() {
        SpoonBallProportions.trying = nil
        super.tearDown()
    }

    /// Runs `body` with the people at `scale`.
    private func at(_ scale: Float?, _ body: () throws -> Void) rethrows {
        SpoonBallProportions.trying = scale
        defer { SpoonBallProportions.trying = nil }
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

    // MARK: Today's look

    /// The knob stands at 1.0, and there every size it drives is exactly the number it was written as.
    func testAtOneEverySizeIsTodays() {
        XCTAssertEqual(SpoonBallProportions.figureScale, 1)
        at(nil) {
            XCTAssertEqual(SpoonBallProportions.figure, 1)
            XCTAssertEqual(P.pieceHeight, 6)
            XCTAssertEqual(P.baseRadius, 3)
            XCTAssertEqual(P.teamRingRadius, 3)
            XCTAssertEqual(P.footprint, max(3 + 0.75 / 2, 1.45 * Fig.standingRadius))
            XCTAssertEqual(B.wallClearance, Double(P.footprint) + 0.4)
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
            // The fielders may stand nearer the wall, by just what their footprint shrank.
            XCTAssertGreaterThan(B.fielderLimit, today.wall)
            XCTAssertEqual(F.boardTop, 0.6)
        }
    }

    /// Both hands stay on the handle through every moment of every swing, where the spoon is in the world.
    func testTheHandsAreOnTheSpoon() {
        at(small) {
            for kind in P.Kind.allCases {
                for aim in aims {
                    for (load, progress) in moments {
                        let pose = S.pose(aim: aim, kind: kind, load: load, progress: progress)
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

    /// At contact the spoon lies square across the plate, through the ring, on the bowl.
    func testAtContactTheSpoonLiesThroughTheRing() {
        at(small) {
            for kind in P.Kind.allCases {
                for aim in aims {
                    let pose = S.pose(aim: aim, kind: kind, load: 0, progress: Double(S.contact))
                    let what = "\(kind) at \(aim)"
                    XCTAssertEqual(pose.yaw, 0, accuracy: 1e-6, what)
                    let ring = F.aimWorld(aim)
                    let d = simd_normalize(SIMD2(pose.direction.x, pose.direction.y))
                    let target = SIMD2(ring.x, max(ring.y, S.lineFloor))
                    let hands = SIMD2(pose.hands.x, pose.hands.y)
                    for power in [0, 0.5, 1.0] {
                        let half = F.aimRadii(power: power)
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
            for kind in P.Kind.allCases {
                for aim in aims {
                    for load in [Float(0), 0.5, 1] {
                        let pose = S.pose(aim: aim, kind: kind, load: load, progress: nil)
                        let what = "\(kind) at \(aim), load \(load)"
                        let body = Fig.pose(Fig.batting(pose))
                        let rear = pose.feet + Fig.batterBody(pose).act(body.upperRight.position * small)
                        XCTAssertGreaterThan(pose.bowl.y - S.bowlHalf.x, rear.y + small, "over the shoulder: \(what)")
                        XCTAssertGreaterThan(pose.bowl.z, rear.z + small, "back toward the catcher: \(what)")
                        for j in 0...8 {
                            let p = pose.point(along: S.butt + (S.tip - S.butt) * Float(j) / 8)
                            XCTAssertLessThan(p.x, -F.zoneOuter - 0.25 * small, "clear of the zone: \(what)")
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
            // The release point in zone units is where it is today, beside the pitcher: same side, same height.
            SpoonBallProportions.trying = nil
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

    /// The footprint the wall clearance is built from still covers the team ring and the contact shadow, and the
    /// clearance the footprint.
    func testTheFootprintCoversTheRingAndTheShadow() {
        at(small) {
            for kind in P.Kind.allCases {
                XCTAssertLessThanOrEqual(P.contactShadowScale * P.footRadius(kind), P.footprint + 1e-5)
            }
            XCTAssertLessThanOrEqual(P.teamRingRadius + max(P.teamRingEdge, P.teamRingWidth) / 2, P.footprint + 1e-5)
            let m = P.teamRingMesh()
            for p in m.positions { XCTAssertLessThanOrEqual(simd_length(SIMD2(p.x, p.z)), P.footprint + 1e-4) }
            XCTAssertGreaterThan(B.wallClearance, Double(P.footprint))
        }
    }
}
