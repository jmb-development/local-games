import XCTest
import GameCore
import RealtimeKit
#if canImport(simd)
import simd
#endif
@testable import Baseball

/// The batter's wooden spoon is one rigid piece: it never stretches, it lines up with the aim ring by moving the
/// batter's hands and a short step, and through every frame of every swing it stays in the picture and off the
/// HUD (`SpoonBallSwing`).
final class BaseballSwingTests: XCTestCase {
    typealias B = Baseball
    typealias F = SpoonBallFraming
    typealias S = SpoonBallSwing

    /// Aims over the ring's whole range (zone units), a grid with the corners.
    private var aims: [Vec2] {
        let limit = B.batLimit
        var all: [Vec2] = []
        for i in 0...8 {
            for j in 0...8 {
                all.append(Vec2(-limit + 2 * limit * Double(i) / 8, -limit + 2 * limit * Double(j) / 8))
            }
        }
        return all
    }

    /// Aims inside the strike zone (a strike's middle can be up to a ball's radius outside the frame).
    private var zoneAims: [Vec2] {
        let edge = 1 + B.ballRadius
        var all: [Vec2] = []
        for i in 0...6 {
            for j in 0...6 { all.append(Vec2(-edge + 2 * edge * Double(i) / 6, -edge + 2 * edge * Double(j) / 6)) }
        }
        return all
    }

    /// Every moment of a swing: aiming, loading (part and full), the release and on through the follow-through.
    private var moments: [(load: Float, progress: Double?)] {
        var all: [(Float, Double?)] = [(0, nil), (0.3, nil), (0.6, nil), (1, nil)]
        for k in 0...24 { all.append((0, S.atTap + (1.1 - S.atTap) * Double(k) / 24)) }
        return all
    }

    private let kinds: [SpoonBallPieces.Kind] = [.saltShaker, .pepperMill]

    private let layouts = [SpoonBallLayout(size: CGSize(width: 667, height: 375)),
                           SpoonBallLayout(size: CGSize(width: 852, height: 393), leading: 59, trailing: 59, bottom: 21)]

    // MARK: Rigid

    /// The spoon's own sizes: a handle into a bowl, about one and a half pieces long.
    func testTheSpoonIsAWoodenSpoonOfOneSize() {
        XCTAssertLessThan(S.butt, 0, "the knob behind the hands")
        XCTAssertGreaterThan(S.handleEnd, S.bowlCentre - S.bowlHalf.x, "the handle runs into the bowl")
        XCTAssertLessThan(S.handleEnd, S.bowlCentre, "and stops short of its middle")
        XCTAssertGreaterThan(S.bowlHalf.y, 3 * S.handleRadius, "the bowl clearly wider than the handle")
        XCTAssertGreaterThan(S.bowlHalf.x, S.bowlHalf.y, "an oval, longer than wide")
        XCTAssertEqual(S.length, S.tip - S.butt + S.knobRadius, accuracy: 1e-6)
        XCTAssertGreaterThan(S.length, 1.2 * SpoonBallPieces.pieceHeight, "a spoon a piece can swing")
        XCTAssertLessThan(S.length, 1.6 * SpoonBallPieces.pieceHeight, "never a pole")
    }

    /// The owner's "the spoon extends weirdly": the knob, the bowl and the tip are always exactly as far from the
    /// hands, for every aim, both pieces and every moment of the swing. The pose has no length in it at all.
    func testTheSpoonNeverStretches() {
        for kind in kinds {
            for aim in aims {
                for (load, progress) in moments {
                    let pose = S.pose(aim: aim, kind: kind, load: load, progress: progress)
                    XCTAssertEqual(simd_length(pose.direction), 1, accuracy: 1e-5)
                    XCTAssertEqual(simd_distance(pose.tipPoint, pose.hands), S.tip, accuracy: 1e-4)
                    XCTAssertEqual(simd_distance(pose.bowl, pose.hands), S.bowlCentre, accuracy: 1e-4)
                    XCTAssertEqual(simd_distance(pose.buttPoint, pose.tipPoint), S.length, accuracy: 1e-4,
                                   "\(kind) at \(aim), load \(load), swing \(String(describing: progress))")
                }
            }
        }
    }

    /// At the moment of contact the spoon lies across the plate (pointing at first base), at the ring's height
    /// and through the ring's middle, and long enough that a ring anywhere in the zone is on it (between the
    /// hands and the bowl's far end). Low rings: the bowl keeps clear of the plate, so the spoon passes just over
    /// the ring's middle, still inside the ring.
    func testAtContactTheSpoonLiesThroughTheRing() {
        for kind in kinds {
            for aim in zoneAims {
                let pose = S.pose(aim: aim, kind: kind, load: 0, progress: Double(S.contact))
                let ring = F.aimWorld(aim)
                XCTAssertEqual(pose.yaw, 0, accuracy: 1e-6, "square across the plate")
                XCTAssertLessThan(pose.hands.z, ring.z, "behind the ring and its dot")
                // How far the ring's middle is from the spoon's line, in the zone plane.
                let d = SIMD2(pose.direction.x, pose.direction.y)
                let r = SIMD2(ring.x - pose.hands.x, ring.y - pose.hands.y)
                let along = simd_dot(r, d) / simd_length(d)
                let off = abs(r.x * d.y - r.y * d.x) / simd_length(d)
                let ringHalfHeight = F.aimRadii(power: 1).y
                XCTAssertLessThan(off, ringHalfHeight, "\(kind) at \(aim): the spoon inside even the smallest ring")
                if ring.y >= S.handsLow, ring.y <= S.handsHigh {
                    XCTAssertLessThan(off, 0.1, "\(kind) at \(aim): through the ring's middle")
                }
                XCTAssertGreaterThan(along, 0, "the ring in front of the hands")
                XCTAssertLessThan(along, S.tip, "\(kind) at \(aim): the ring on the spoon, not past it")
            }
        }
    }

    /// The batter steps toward the plate only for a ring on the far side, a short step, and the piece stays on
    /// the board, off the plate and clear of the zone.
    func testTheBatterStepsInOnlyALittle() {
        for kind in kinds {
            XCTAssertEqual(S.step(aim: Vec2(-1, 0), kind: kind), 0, "no step for a ring on the near side")
            for aim in aims {
                let step = S.step(aim: aim, kind: kind)
                XCTAssertGreaterThanOrEqual(step, 0)
                XCTAssertLessThanOrEqual(step, S.maxStep(kind))
                XCTAssertLessThan(S.maxStep(kind), 1.8, "a short step")
                for (load, progress) in moments {
                    let pose = S.pose(aim: aim, kind: kind, load: load, progress: progress)
                    let foot = SpoonBallPieces.footRadius(kind)
                    XCTAssertLessThan(pose.feet.x + foot, -F.zoneOuter - 0.3, "clear of the cutter")
                    XCTAssertLessThan(pose.feet.x + foot, -F.plateRadius - 0.3, "off the plate")
                    XCTAssertTrue(F.isOnBoard(x: pose.feet.x, z: pose.feet.z, side: F.grooveSide))
                    XCTAssertLessThan(abs(pose.lean), 0.2, "a lean, never a fall")
                }
            }
        }
    }

    /// The bowl never dips into the plate or the board, the knob never into the board, and the hands stay on the
    /// piece's side (between its foot and its cap).
    func testTheSpoonStaysAboveTheTable() {
        for kind in kinds {
            for aim in aims {
                for (load, progress) in moments {
                    let pose = S.pose(aim: aim, kind: kind, load: load, progress: progress)
                    XCTAssertGreaterThan(pose.bowl.y - S.bowlHalf.x, F.boardTop, "\(kind) at \(aim)")
                    XCTAssertGreaterThan(pose.bowl.y - S.bowlHalf.y, F.plateRimTop + 0.05,
                                         "\(kind) at \(aim), \(load), \(String(describing: progress))")
                    XCTAssertGreaterThan(pose.buttPoint.y, F.boardTop + 0.3)
                    XCTAssertGreaterThan(pose.hands.y - pose.feet.y, 1.2, "above the foot")
                    XCTAssertLessThan(pose.hands.y - pose.feet.y, SpoonBallPieces.pieceHeight, "below the cap's top")
                }
            }
        }
    }

    /// Smooth: the swing from the release on moves the tip a little each 60th of a second, and dragging the ring
    /// moves the batter and the spoon a little at a time (no jump, nothing shooting out).
    func testTheSpoonMovesSmoothly() {
        let frame = 1.0 / 60
        for kind in kinds {
            for aim in zoneAims {
                var last = S.pose(aim: aim, kind: kind, load: 0, progress: S.atTap)
                var t = frame
                while t <= S.seconds * 1.2 {
                    let pose = S.pose(aim: aim, kind: kind, load: 0, progress: S.atTap + t / S.seconds)
                    // A fast swing, but no more than about a quarter-radian of the spoon's turn in a frame.
                    XCTAssertLessThan(simd_distance(pose.tipPoint, last.tipPoint), 0.4 * S.tip, "\(kind) at \(aim), \(t)")
                    XCTAssertLessThan(simd_distance(pose.hands, last.hands), 0.15)
                    last = pose
                    t += frame
                }
            }
            for load in [Float(0), 1] {
                for row in stride(from: -B.batLimit, through: B.batLimit, by: 0.4) {
                    var last = S.pose(aim: Vec2(-B.batLimit, row), kind: kind, load: load, progress: nil)
                    for x in stride(from: -B.batLimit + 0.02, through: B.batLimit, by: 0.02) {
                        let pose = S.pose(aim: Vec2(x, row), kind: kind, load: load, progress: nil)
                        XCTAssertLessThan(simd_distance(pose.tipPoint, last.tipPoint), 0.25, "\(kind) across at \(x), \(row)")
                        XCTAssertLessThan(simd_distance(pose.feet, last.feet), 0.07, "the step follows the ring, no faster")
                        last = pose
                    }
                }
                for column in stride(from: -B.batLimit, through: B.batLimit, by: 0.4) {
                    var last = S.pose(aim: Vec2(column, -B.batLimit), kind: kind, load: load, progress: nil)
                    for y in stride(from: -B.batLimit + 0.02, through: B.batLimit, by: 0.02) {
                        let pose = S.pose(aim: Vec2(column, y), kind: kind, load: load, progress: nil)
                        XCTAssertLessThan(simd_distance(pose.tipPoint, last.tipPoint), 0.25, "\(kind) up at \(column), \(y)")
                        last = pose
                    }
                }
            }
        }
    }

    // MARK: Team rings

    /// The team ring round a fielder's or runner's foot shows outside both pieces' feet, and the rings of two
    /// fielders at their spots never touch (nor does a corner infielder's touch its base's toast).
    func testTeamRingsSitOutsideTheFootAndApart() {
        let P = SpoonBallPieces.self
        for kind in kinds {
            XCTAssertGreaterThan(P.teamRingRadius - P.teamRingEdge / 2, P.footRadius(kind) + 0.2, "\(kind)")
        }
        XCTAssertLessThan(P.teamRingRadius + P.teamRingEdge / 2, F.figureHeight * 0.6, "a ring, not a mat")
        let outer = P.teamRingRadius + P.teamRingEdge / 2
        let ringed = Array(B.fielderHomes.enumerated().filter { $0.offset >= 2 })
        for (i, a) in ringed {
            for (j, b) in ringed where j > i {
                XCTAssertGreaterThan((a - b).length, Double(2 * outer + 1), "fielders \(i) and \(j)")
            }
            // A toast base is 4.4 across: its corner reaches 3.1 from its middle.
            for base in 1...3 {
                XCTAssertGreaterThan((a - B.basePosition(base)).length, Double(outer + 3.2), "fielder \(i), base \(base)")
            }
        }
    }

    // MARK: In the picture

    /// The spoon (knob, hands, along the handle, the bowl's middle and edges, the tip) and the stepped batter are
    /// in the batting shot on both phones through every moment of every swing, clear of the HUD's top row and
    /// the controls; the batter's piece also stays clear of the zone and right of the aim pad.
    func testTheSpoonAndTheBatterStayInTheBattingShot() throws {
        for layout in layouts {
            let w = Float(layout.size.width), h = Float(layout.size.height)
            let floor = Float(layout.size.height - layout.bottom)
            var hud = layout.battingHUD
            hud = hud.map { ($0.rect.insetBy(dx: -2, dy: -2), $0.name) }
            for kind in kinds {
                for aim in aims {
                    for (load, progress) in moments {
                        let pose = S.pose(aim: aim, kind: kind, load: load, progress: progress)
                        var points: [(String, SIMD3<Float>)] = [("knob", pose.buttPoint), ("hands", pose.hands),
                                                                ("tip", pose.tipPoint)]
                        for k in 1...4 { points.append(("handle \(k)", pose.point(along: S.handleEnd * Float(k) / 4))) }
                        let side = simd_normalize(simd_cross(pose.direction, SIMD3<Float>(0, 0, 1)))
                        points.append(("bowl", pose.bowl))
                        if simd_length(simd_cross(pose.direction, SIMD3<Float>(0, 0, 1))) > 0.1 {
                            points.append(("bowl edge", pose.bowl + side * S.bowlHalf.y))
                            points.append(("bowl edge", pose.bowl - side * S.bowlHalf.y))
                        }
                        for (name, p) in points {
                            let what = "\(name) of the \(kind)'s spoon at \(aim), \(load), \(String(describing: progress)) on \(w)"
                            let s = try XCTUnwrap(F.batting.project(p, width: w, height: h), what)
                            XCTAssertGreaterThan(s.x, Float(layout.leading) + 4, what)
                            XCTAssertLessThan(s.x, w - Float(layout.trailing) - 4, what)
                            XCTAssertGreaterThan(s.y, 4, what)
                            XCTAssertLessThan(s.y, floor - 4, what)
                            let point = CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
                            for (rect, hudName) in hud {
                                XCTAssertFalse(rect.contains(point), "\(what) under the \(hudName) at \(s)")
                            }
                        }
                    }
                    // The piece itself, stepped and shuffled for this aim.
                    let pose = S.pose(aim: aim, kind: kind, load: 0, progress: nil)
                    let piece = try silhouette(feet: pose.feet, kind: kind, width: w, height: h)
                    let zone = try zoneBox(width: w, height: h)
                    XCTAssertLessThan(piece.maxX, zone.minX - 12, "the batter clear of the zone at \(aim) on \(w)")
                    XCTAssertGreaterThan(piece.minX, layout.aimPad.maxX + 8, "right of the aim pad at \(aim) on \(w)")
                    for (rect, hudName) in hud {
                        XCTAssertFalse(piece.intersects(rect), "the batter under the \(hudName) at \(aim) on \(w)")
                    }
                }
            }
        }
    }

    /// The batter's piece on screen in the batting shot (its foot ring, shoulder and cap).
    private func silhouette(feet: SIMD3<Float>, kind: SpoonBallPieces.Kind, width: Float, height: Float) throws -> CGRect {
        var xs: [Float] = [], ys: [Float] = []
        let foot = SpoonBallPieces.footRadius(kind), top = SpoonBallPieces.height(kind)
        for k in 0..<24 {
            let a = Float(k) / 24 * 2 * .pi
            for (y, r) in [(Float(0), foot), (0.8 * top, 0.8 * foot), (top, 0.35 * foot)] {
                let p = try XCTUnwrap(F.batting.project(feet + [r * cos(a), y, r * sin(a)], width: width, height: height))
                xs.append(p.x)
                ys.append(p.y)
            }
        }
        return CGRect(x: CGFloat(xs.min()!), y: CGFloat(ys.min()!), width: CGFloat(xs.max()! - xs.min()!),
                      height: CGFloat(ys.max()! - ys.min()!))
    }

    /// The cookie cutter's outer edge on screen in the batting shot.
    private func zoneBox(width: Float, height: Float) throws -> CGRect {
        var xs: [Float] = [], ys: [Float] = []
        let e = F.zoneOuter
        for (x, y) in [(-e, e), (e, e), (-e, -e), (e, -e)] {
            let s = try XCTUnwrap(F.batting.project([x, F.zoneY + y, 0], width: width, height: height))
            xs.append(s.x)
            ys.append(s.y)
        }
        return CGRect(x: CGFloat(xs.min()!), y: CGFloat(ys.min()!), width: CGFloat(xs.max()! - xs.min()!),
                      height: CGFloat(ys.max()! - ys.min()!))
    }
}
