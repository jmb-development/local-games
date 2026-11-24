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
class BaseballSwingTests: XCTestCase {
    typealias B = Baseball
    typealias F = SpoonBallFraming
    typealias S = SpoonBallSwing

    /// The sizes the game ships at (`SpoonBallProportions`), whatever an earlier test left.
    override func setUp() {
        super.setUp()
        SpoonBallShipped.setUp()
    }

    // MARK: The spoon drawn on the zone (`SpoonBallSpoonMark`)

    typealias M = SpoonBallSpoonMark

    /// The drawn bowl is exactly the rules' hit area, for every power and level: a ball whose middle crosses just
    /// inside the bowl's edge, in time, is hit; just outside, missed. So what is drawn is what counts, and the pip
    /// on the ball's middle is what has to be in it (the ball itself is big against the bowl: its drawn radius is
    /// over half the bowl's half-height at full power, which is why overlapping circles looked like contact).
    func testTheDrawnBowlIsTheRulesHitArea() {
        for difficulty in SpoonBallDifficulty.allCases {
            for power in [B.minimumSwingPower, 0.5, 1] {
                let radii = M.bowlRadii(power: power, difficulty: difficulty)
                let drawn = F.aimRadii(power: power, difficulty: difficulty) / F.zoneScale
                XCTAssertEqual(Float(radii.x), drawn.x, accuracy: 1e-5, "drawn as the rules' oval")
                XCTAssertEqual(Float(radii.y), drawn.y, accuracy: 1e-5)
                let aim = Vec2(0.2, -0.1)
                for k in 0..<16 {
                    let a = Double(k) * .pi / 8
                    func swing(_ reach: Double) -> B.Contact? {
                        let ball = aim + Vec2(radii.x * cos(a), radii.y * sin(a)) * reach
                        let pitch = B.PitchRecord(number: 1, kind: .sizzler, x: ball.x, y: ball.y, aimX: ball.x, aimY: ball.y)
                        let s = B.Swing(pitch: 1, time: pitch.plateTime, height: aim.y, power: power, x: aim.x)
                        return B.contact(pitch: pitch, swing: s, difficulty: difficulty)
                    }
                    XCTAssertNotNil(swing(0.96), "just inside the bowl is a hit (\(difficulty), \(power), \(k))")
                    // Just outside, half the ball still over the bowl: met on its edge (`ballOverlap`).
                    XCTAssertEqual(swing(1.04)?.spot ?? 0, 1, accuracy: 1e-9, "on the edge (\(difficulty), \(power), \(k))")
                    let past = 1.04 * (1 + B.ballOverlap / min(radii.x, radii.y))
                    XCTAssertNil(swing(past), "the ball clear of the bowl is a miss (\(difficulty), \(power), \(k))")
                }
            }
        }
        // The edge's allowance is no more than half the ball as drawn at the plate: what is on the bowl is what you
        // see on it.
        XCTAssertLessThanOrEqual(Float(B.ballOverlap), F.ballRadius * F.plateBallScale / F.zoneScale + 1e-4)
        // The ball's middle is marked small: a point, not a second ring.
        XCTAssertLessThan(M.ballPipRadius() / F.zoneScale, 0.08)
        XCTAssertGreaterThan(M.ballPipRadius(), 0)
    }

    /// Where the swing met the ball, named from the rules' own offsets: the sweet spot, the bowl, its tip or
    /// handle end (the batter is on the left, so the handle is left of the bowl), a miss on timing alone with the
    /// ball's middle in the bowl, or the ball's middle past the bowl: above, below, beyond the tip, short at the
    /// handle. Every result reads the same as the rules' hit or miss.
    func testTheSpoonNamesWhereItMetTheBall() {
        let d = SpoonBallDifficulty.easy
        let r = M.bowlRadii(power: 0.5, difficulty: d)
        func result(_ dx: Double, _ dy: Double, late: Double = 0) -> M.Result {
            // The ball at (dx, dy) bowl radii from the spoon's middle.
            let pitch = B.PitchRecord(number: 1, kind: .sizzler, x: dx * r.x, y: dy * r.y, aimX: 0, aimY: 0)
            let s = B.Swing(pitch: 1, time: pitch.plateTime + late, height: 0, power: 0.5, x: 0)
            let named = M.result(pitch: pitch, swing: s, difficulty: d)
            XCTAssertEqual(named.isHit, B.contact(pitch: pitch, swing: s, difficulty: d) != nil, "\(dx), \(dy), \(late)")
            return named
        }
        XCTAssertEqual(result(0, 0), .sweetSpot)
        XCTAssertEqual(result(0.1, 0.2), .sweetSpot)
        XCTAssertEqual(result(0, 0.6), .bowl)
        XCTAssertEqual(result(0.85, 0), .tip, "the ball right of the middle: toward the tip")
        XCTAssertEqual(result(-0.85, 0), .handle, "left of the middle: toward the batter's hands")
        XCTAssertEqual(result(0, 0, late: -0.4), .early)
        XCTAssertEqual(result(0, 0, late: 0.4), .late)
        XCTAssertEqual(result(0, 1.4), .spoonLow, "the ball over the bowl: the spoon was too low")
        XCTAssertEqual(result(0, -1.4), .spoonHigh, "under the bowl: the spoon was too high")
        XCTAssertEqual(result(1.4, 0), .pastTip)
        XCTAssertEqual(result(-1.4, 0), .pastHandle)
        XCTAssertTrue(M.Result.early.inBowl)
        XCTAssertFalse(M.Result.spoonHigh.inBowl)
        XCTAssertEqual(M.Result.tip.end, 1)
        XCTAssertEqual(M.Result.handle.end, -1)
        XCTAssertEqual(M.Result.bowl.end, 0)
        // A phone that only tapped aimed right at the ball.
        let pitch = B.PitchRecord(number: 1, kind: .sizzler, x: 1, y: 1, aimX: 1, aimY: 1)
        XCTAssertEqual(M.result(pitch: pitch, swing: B.Swing(pitch: 1, time: pitch.plateTime), difficulty: d), .sweetSpot)
    }

    /// The line to a missed ball starts on the bowl's edge, toward the ball, so it never runs across the bowl; a
    /// ball inside the bowl gets no line (its own point comes back).
    func testTheMissLineStartsAtTheBowlsEdge() {
        let centre = Vec2(0.3, -0.2), radii = Vec2(0.5, 0.4)
        for k in 0..<12 {
            let a = Double(k) * .pi / 6
            let far = centre + Vec2(cos(a), sin(a)) * 1.5
            let e = M.edge(of: centre, radii: radii, toward: far)
            let u = (e.x - centre.x) / radii.x, v = (e.y - centre.y) / radii.y
            XCTAssertEqual(u * u + v * v, 1, accuracy: 1e-9, "on the edge (\(k))")
            // On the way from the middle to the ball.
            let toBall = far - centre, toEdge = e - centre
            XCTAssertEqual(toBall.x * toEdge.y - toBall.y * toEdge.x, 0, accuracy: 1e-9)
            XCTAssertGreaterThan(toBall.x * toEdge.x + toBall.y * toEdge.y, 0)
        }
        let inside = centre + Vec2(0.1, 0.1)
        XCTAssertEqual(M.edge(of: centre, radii: radii, toward: inside), inside)
        XCTAssertEqual(M.edge(of: centre, radii: radii, toward: centre), centre)
    }

    /// The after-swing words say both parts in a child's words: the timing, and where the spoon was against the
    /// ball (as the zone shows it: "aim lower" means the spoon was too high).
    func testTheAfterSwingWordsSayTimingAndPlace() {
        let d = SpoonBallDifficulty.easy
        let r = M.bowlRadii(power: 0.5, difficulty: d)
        func report(_ dx: Double, _ dy: Double, late: Double = 0) -> B.SwingReport {
            let pitch = B.PitchRecord(number: 1, kind: .sizzler, x: dx * r.x, y: dy * r.y, aimX: 0, aimY: 0)
            let window = B.timingWindow(flight: pitch.flight, power: 0.5, difficulty: d)
            return B.swingReport(pitch: pitch, swing: B.Swing(pitch: 1, time: pitch.plateTime + late * window, height: 0,
                                                              power: 0.5, x: 0), difficulty: d)
        }
        XCTAssertEqual(report(0, 0).spoonWords, "Spoon right on it")
        XCTAssertEqual(report(0, 0).timingWord, "On time")
        XCTAssertEqual(report(0, -1.5).spoonWords, "Spoon too high", "the ball went under the spoon")
        XCTAssertEqual(report(0, 1.5).spoonWords, "Spoon too low")
        XCTAssertEqual(report(0, -0.8).spoonWords, "Spoon a bit high", "on the ball, toward its edge")
        XCTAssertEqual(report(1.5, 0).spoonWords, "Spoon too far left", "the ball went by right of it")
        XCTAssertEqual(report(-1.5, 0).spoonWords, "Spoon too far right")
        XCTAssertEqual(report(0, 0, late: -1.3).timingWord, "Early")
        XCTAssertEqual(report(0, 0, late: -1.3).missTitle, "Early")
        XCTAssertEqual(report(0, -1.5).missTitle, "Good timing", "only the aim was off")
        XCTAssertEqual(report(0, 0, late: 2).timingWord, "Way late")
    }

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

    /// A finer grid over the ring's whole range, for the contact.
    private var fineAims: [Vec2] {
        let limit = B.batLimit
        var all: [Vec2] = []
        for i in 0...24 {
            for j in 0...24 { all.append(Vec2(-limit + 2 * limit * Double(i) / 24, -limit + 2 * limit * Double(j) / 24)) }
        }
        return all
    }

    private let kinds = SpoonBallPieces.Kind.allCases

    /// Both kinds of figure at both levels (the level shapes the spoon's line through the ring).
    private var kindsAndLevels: [(SpoonBallPieces.Kind, SpoonBallDifficulty)] {
        SpoonBallPieces.Kind.allCases.flatMap { kind in SpoonBallDifficulty.allCases.map { (kind, $0) } }
    }

    /// A rotation of `angle` about the unit `axis` (Rodrigues), as three columns, and two of them multiplied.
    struct Matrix {
        var c0, c1, c2: SIMD3<Float>
        static func * (a: Matrix, b: Matrix) -> Matrix {
            func apply(_ v: SIMD3<Float>) -> SIMD3<Float> { a.c0 * v.x + a.c1 * v.y + a.c2 * v.z }
            return Matrix(c0: apply(b.c0), c1: apply(b.c1), c2: apply(b.c2))
        }
    }

    static func rotate(axis k: SIMD3<Float>, _ angle: Float) -> Matrix {
        let c = cos(angle), s = sin(angle), t = 1 - c
        return Matrix(c0: SIMD3(t * k.x * k.x + c, t * k.x * k.y + s * k.z, t * k.x * k.z - s * k.y),
                      c1: SIMD3(t * k.x * k.y - s * k.z, t * k.y * k.y + c, t * k.y * k.z + s * k.x),
                      c2: SIMD3(t * k.x * k.z + s * k.y, t * k.y * k.z - s * k.x, t * k.z * k.z + c))
    }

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
        // With the zone fitted to the batter, the spoon is sized to that zone: a bat's length.
        XCTAssertGreaterThan(S.length, 0.5 * SpoonBallPieces.pieceHeight, "a bat's length")
        XCTAssertLessThan(S.length, 0.75 * SpoonBallPieces.pieceHeight, "a bat's length")
    }

    /// The owner's "the spoon extends weirdly": the spoon the scene draws is its built parts (`SpoonBallLook.spoon`,
    /// from these local points) turned by `Pose.rotation` and moved to the hands, nothing else. For every aim, both
    /// pieces and every moment of the swing, that rotation is the scene's yaw-tilt-roll quaternion product (built
    /// here independently, axis by axis), a pure rotation (no scale, no mirror), so every drawn part is exactly as
    /// far from every other as on the spoon as built.
    func testTheSpoonNeverStretches() {
        let parts: [SIMD3<Float>] = [
            [S.butt, 0, 0], [0, 0, 0], [S.handleEnd, 0, 0], [S.bowlCentre, 0, 0], [S.tip, 0, 0],
            [S.bowlCentre - S.bowlHalf.x, 0, 0], [S.bowlCentre, S.bowlHalf.y, 0], [S.bowlCentre, -S.bowlHalf.y, 0],
            [S.bowlCentre, 0, S.bowlHalf.z], [S.bowlCentre, 0, -S.bowlHalf.z],
        ]
        var longest: Float = 0
        for kind in kinds {
            for aim in aims + fineAims {
                for (load, progress) in moments {
                    let pose = S.pose(aim: aim, kind: kind, difficulty: .easy, load: load, progress: progress)
                    let what = "\(kind) at \(aim), load \(load), swing \(String(describing: progress))"
                    // The scene's quaternion product, as a matrix: turn about +y, then +z, then the spoon's own x.
                    let expected = Self.rotate(axis: [0, 1, 0], pose.yaw) * Self.rotate(axis: [0, 0, 1], pose.tilt)
                        * Self.rotate(axis: [1, 0, 0], pose.roll)
                    let r = pose.rotation
                    for (column, want) in [(r.x, expected.c0), (r.y, expected.c1), (r.z, expected.c2)] {
                        XCTAssertLessThan(simd_distance(column, want), 1e-5, what)
                        XCTAssertEqual(simd_length(column), 1, accuracy: 1e-5, what)
                    }
                    XCTAssertEqual(simd_dot(simd_cross(r.x, r.y), r.z), 1, accuracy: 1e-5, "no mirror: \(what)")
                    let drawn = parts.map(pose.drawn)
                    XCTAssertEqual(simd_distance(drawn[1], pose.hands), 0, accuracy: 1e-5, "held at the hands: \(what)")
                    for i in parts.indices {
                        for j in parts.indices where j > i {
                            XCTAssertEqual(simd_distance(drawn[i], drawn[j]), simd_distance(parts[i], parts[j]),
                                           accuracy: 1e-4, what)
                        }
                    }
                    longest = max(longest, simd_distance(drawn[0], drawn[4]))
                }
            }
        }
        XCTAssertEqual(longest, S.tip - S.butt, accuracy: 1e-4, "knob to tip, never more")
    }

    /// At the moment of contact the spoon lies across the plate (pointing at first base) and its line crosses the
    /// ring, between the hands and the bowl's far end, for every aim the rules allow (the whole of
    /// +-`batLimit`), both pieces and every swing power (the ring shrinks as the power grows). Where the ring's
    /// middle is above the plate's rim and the line can lie there at a modest slope, through its very middle; a
    /// higher ring beside the batter, through the inner part of even the smallest ring. A ring whose middle is
    /// lower than the plate's rim: just above the rim, through where the ball is drawn for any pitch there. On
    /// either level (Pro's ring is smaller).
    func testAtContactTheSpoonLiesThroughTheRing() {
        for difficulty in SpoonBallDifficulty.allCases {
            for kind in kinds {
                for aim in aims + fineAims {
                    let pose = S.pose(aim: aim, kind: kind, difficulty: difficulty, load: 0, progress: Double(S.contact))
                    let ring = F.aimWorld(aim)
                    XCTAssertEqual(pose.yaw, 0, accuracy: 1e-6, "square across the plate")
                    XCTAssertLessThan(pose.hands.z, ring.z, "behind the ring and its dot")
                    assertCrosses(pose, ring: ring, difficulty: difficulty, what: "\(difficulty) \(kind) at \(aim)")
                }
            }
        }
    }

    /// The spoon's line crosses the ring at `ring` (or, for a ring below the plate's rim, the drawn ball there) on
    /// the spoon, for every power, at `difficulty`'s ring size.
    private func assertCrosses(_ pose: S.Pose, ring: SIMD3<Float>, difficulty: SpoonBallDifficulty, what: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        let d = simd_normalize(SIMD2(pose.direction.x, pose.direction.y))
        let target = SIMD2(ring.x, max(ring.y, S.lineFloor))
        let hands = SIMD2(pose.hands.x, pose.hands.y)
        let r = target - hands
        let off = abs(r.x * d.y - r.y * d.x)
        if ring.y < S.lineFloor {
            // Under the rim: the line runs just over it, through any ball drawn at that point.
            XCTAssertLessThan(off, 0.15, "\(what): just over the rim", file: file, line: line)
            let ball = F.ballRadius * F.plateBallScale
            XCTAssertLessThan(abs(target.y - F.pitchFloor()), ball * 0.5, "\(what): through the drawn ball", file: file,
                              line: line)
        } else if r.x >= S.minRun, abs(atan2(r.y, r.x)) <= S.maxTilt - 0.01 {
            XCTAssertLessThan(off, 0.1, "\(what): through the ring's middle", file: file, line: line)
        }
        for power in [0, 0.5, 1.0] {
            // The nearest the line comes to the ring's middle, measured in the ring's own oval (1: its edge).
            let half = F.aimRadii(power: power, difficulty: difficulty)
            let p = SIMD2((hands.x - target.x) / half.x, (hands.y - target.y) / half.y)
            let v = simd_normalize(SIMD2(d.x / half.x, d.y / half.y))
            let nearestPoint = p - v * simd_dot(p, v)
            XCTAssertLessThan(simd_length(nearestPoint), 0.75, "\(what), power \(power): the line inside the ring",
                              file: file, line: line)
            // Where along the spoon that is.
            let world = SIMD2(nearestPoint.x * half.x, nearestPoint.y * half.y) + target - hands
            let at = simd_dot(world, d)
            XCTAssertGreaterThan(at, 0, "\(what), power \(power): in front of the hands", file: file, line: line)
            XCTAssertLessThan(at, S.reach, "\(what), power \(power): on the spoon, not past it", file: file, line: line)
        }
    }

    /// Someone else's swing: their aim arrives with the swing itself, a frame or so before contact. The ring the
    /// batter lines up with snaps to it then (`easedAim` with `swung`), so at the moment of contact the spoon lies
    /// through that ring, wherever this phone had the batter waiting; while I drag (no swing yet) it still eases.
    func testARemoteSwingMeetsItsRingAtContact() {
        let frame = 1.0 / 60
        for kind in kinds {
            for aim in aims {
                for waiting in [Vec2.zero, Vec2(-aim.x, -aim.y)] {
                    // Waiting at the middle of the zone (the aim not known yet), or across it, for a while.
                    var shown: Vec2?
                    for _ in 0..<30 { shown = S.easedAim(shown, toward: waiting, delta: frame, swung: false) }
                    // The swing arrives with its aim; frames run on from it.
                    var playTime = 0.0
                    var met = false
                    while playTime < S.seconds {
                        shown = S.easedAim(shown, toward: aim, delta: frame, swung: true)
                        let progress = S.atTap + playTime / S.seconds
                        let next = S.atTap + (playTime + frame) / S.seconds
                        if progress <= Double(S.contact), next > Double(S.contact), let shown {
                            // Contact falls in this frame: the pose then, for the ring this phone has.
                            let pose = S.pose(aim: shown, kind: kind, difficulty: .easy, load: 0, progress: Double(S.contact))
                            assertCrosses(pose, ring: F.aimWorld(aim), difficulty: .easy,
                                          what: "\(kind) remote swing at \(aim)")
                            met = true
                        }
                        playTime += frame
                    }
                    XCTAssertTrue(met)
                    XCTAssertEqual(shown, aim, "the swing's own ring, not on its way there")
                }
            }
        }
        // My own drag still glides: one frame moves the ring most of the way, not all of it.
        let glided = S.easedAim(.zero, toward: Vec2(1, 0), delta: frame, swung: false)
        XCTAssertGreaterThan(glided.x, 0.2)
        XCTAssertLessThan(glided.x, 0.6)
        XCTAssertEqual(S.easedAim(nil, toward: Vec2(1, 0), delta: frame, swung: false), Vec2(1, 0))
    }

    /// The batter steps toward the plate only for a ring on the far side, a short step, and the piece stays on
    /// the board, off the plate and clear of the zone.
    func testTheBatterStepsInOnlyALittle() {
        for kind in kinds {
            XCTAssertEqual(S.step(aim: Vec2(-1, 0), kind: kind, difficulty: .easy), 0, "no step for a ring on the near side")
            for aim in aims {
                let step = S.step(aim: aim, kind: kind, difficulty: .easy)
                XCTAssertGreaterThanOrEqual(step, 0)
                XCTAssertLessThanOrEqual(step, S.maxStep(kind))
                // A person's sizes (exactly today's at `figureScale` 1).
                XCTAssertLessThan(S.maxStep(kind), SpoonBallProportions.person(2), "a short step")
                for (load, progress) in moments {
                    let pose = S.pose(aim: aim, kind: kind, difficulty: .easy, load: load, progress: progress)
                    let foot = SpoonBallPieces.footRadius(kind)
                    let clear = SpoonBallProportions.person(0.3)
                    XCTAssertLessThan(pose.feet.x + foot, -F.zoneOuter - clear, "clear of the cutter")
                    XCTAssertLessThan(pose.feet.x + foot, -F.plateRadius - clear, "off the plate")
                    XCTAssertTrue(F.isOnBoard(x: pose.feet.x, z: pose.feet.z, side: F.grooveSide))
                    XCTAssertLessThan(abs(pose.lean), S.maxLean + 0.13, "a lean, never a fall")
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
                    let pose = S.pose(aim: aim, kind: kind, difficulty: .easy, load: load, progress: progress)
                    // Clearances over the board at the people's size, over the plate at the zone's (the plate and
                    // the bowl are both sized with the zone), and the foot in the figure's own units drawn at the
                    // people's size: each exactly today's number at today's knobs.
                    let k = SpoonBallProportions.figure
                    XCTAssertGreaterThan(pose.tipPoint.y, F.boardTop + k * 0.3, "\(kind) at \(aim)")
                    XCTAssertGreaterThan(pose.bowl.y - pose.bowlHalfHeight, F.plateRimTop + 0.03 * F.zoneUnit,
                                         "\(kind) at \(aim), \(load), \(String(describing: progress))")
                    XCTAssertGreaterThan(pose.buttPoint.y, F.boardTop + k * 0.15, "the knob over the board")
                    XCTAssertGreaterThan(pose.hands.y - pose.feet.y, (footTop(kind) + 0.05) * k, "above the foot (a crouch at the lowest)")
                    XCTAssertLessThan(pose.hands.y - pose.feet.y, SpoonBallPieces.pieceHeight, "below the cap's top")
                }
            }
        }
    }

    /// Before the swing the batter stands ready: the spoon up and back over the rear shoulder (its bowl above the
    /// shoulder and further back toward the catcher), every part of it left of the zone's frame, never lying
    /// across the zone, for every aim and however far it is loaded. Loading only draws it further back, a little
    /// at a time, from the ready stance to fully cocked.
    func testTheBatterWaitsInAReadyStance() {
        typealias Fig = SpoonBallFigure
        for (kind, difficulty) in kindsAndLevels {
            for aim in aims {
                var last: S.Pose?
                for k in 0...50 {
                    let load = Float(k) / 50
                    let pose = S.pose(aim: aim, kind: kind, difficulty: difficulty, load: load, progress: nil)
                    let what = "\(kind) at \(aim), load \(load)"
                    let body = Fig.pose(Fig.batting(pose))
                    // Measured on the spoon's own scale (its margins go with its size), the body on the people's.
                    let k = SpoonBallProportions.figure, unit = S.spoonUnit
                    let rear = pose.feet + Fig.batterBody(pose).act(body.upperRight.position * k)
                    // (0.85 of a unit: the chest faces the hands now, so both arms reach the spoon outside it,
                    // `BaseballBattingArmsTests`, which lifts the rear shoulder a few hundredths of a unit in the
                    // deepest low-corner load; it cleared by a whole unit before.)
                    XCTAssertGreaterThan(pose.bowl.y - S.bowlHalf.x, rear.y + 0.85 * unit,
                                         "the bowl up over the shoulder: \(what)")
                    XCTAssertGreaterThan(pose.bowl.z, rear.z + unit, "and back toward the catcher: \(what)")
                    XCTAssertGreaterThan(pose.hands.y - pose.feet.y, (Fig.hipY + Fig.shoulderUp * 0.5) * k, "hands up: \(what)")
                    var points = [pose.buttPoint, pose.hands, pose.tipPoint]
                    for j in 1...8 { points.append(pose.point(along: S.tip * Float(j) / 8)) }
                    for sign in [Float(-1), 1] {
                        points.append(pose.drawn([S.bowlCentre, sign * S.bowlHalf.y, 0]))
                        points.append(pose.drawn([S.bowlCentre, 0, sign * S.bowlHalf.z]))
                    }
                    for p in points {
                        XCTAssertLessThan(p.x, -F.zoneOuter - 0.25 * F.zoneUnit, "clear of the zone's face: \(what)")
                    }
                    if let last {
                        XCTAssertLessThan(simd_distance(pose.tipPoint, last.tipPoint), 0.3 * unit, "loading smoothly: \(what)")
                        XCTAssertLessThanOrEqual(pose.yaw, last.yaw + 1e-5, "only ever further back: \(what)")
                    }
                    last = pose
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
                var last = S.pose(aim: aim, kind: kind, difficulty: .easy, load: 0, progress: S.atTap)
                var t = frame
                while t <= S.seconds * 1.2 {
                    let pose = S.pose(aim: aim, kind: kind, difficulty: .easy, load: 0, progress: S.atTap + t / S.seconds)
                    // A fast swing, but no more than about a quarter-radian of the spoon's turn in a frame.
                    XCTAssertLessThan(simd_distance(pose.tipPoint, last.tipPoint), 0.4 * S.tip, "\(kind) at \(aim), \(t)")
                    XCTAssertLessThan(simd_distance(pose.hands, last.hands), 0.15)
                    last = pose
                    t += frame
                }
            }
            for load in [Float(0), 1] {
                for row in stride(from: -B.batLimit, through: B.batLimit, by: 0.4) {
                    var last = S.pose(aim: Vec2(-B.batLimit, row), kind: kind, difficulty: .easy, load: load, progress: nil)
                    for x in stride(from: -B.batLimit + 0.02, through: B.batLimit, by: 0.02) {
                        let pose = S.pose(aim: Vec2(x, row), kind: kind, difficulty: .easy, load: load, progress: nil)
                        XCTAssertLessThan(simd_distance(pose.tipPoint, last.tipPoint), 0.25, "\(kind) across at \(x), \(row)")
                        XCTAssertLessThan(simd_distance(pose.feet, last.feet), 0.07, "the step follows the ring, no faster")
                        last = pose
                    }
                }
                for column in stride(from: -B.batLimit, through: B.batLimit, by: 0.4) {
                    var last = S.pose(aim: Vec2(column, -B.batLimit), kind: kind, difficulty: .easy, load: load, progress: nil)
                    for y in stride(from: -B.batLimit + 0.02, through: B.batLimit, by: 0.02) {
                        let pose = S.pose(aim: Vec2(column, y), kind: kind, difficulty: .easy, load: load, progress: nil)
                        XCTAssertLessThan(simd_distance(pose.tipPoint, last.tipPoint), 0.25, "\(kind) up at \(column), \(y)")
                        last = pose
                    }
                }
            }
        }
    }

    // MARK: Team rings

    /// The team ring round a fielder's or runner's foot shows outside both pieces' feet, and the rings of two
    /// fielders at their spots never touch (nor does a corner infielder's touch its base's plate).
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
            // A base is a small plate `baseRadius` (3.0) round.
            for base in 1...3 {
                XCTAssertGreaterThan((a - B.basePosition(base)).length, Double(outer + P.baseRadius + 0.1), "fielder \(i), base \(base)")
            }
        }
    }

    /// The team rings stand clear over every flat line drawn on the board and the cloth (flour, tape and chalk),
    /// the chalk edge under the band, so no two faces share a height and nothing flickers through a ring.
    func testTeamRingsSitAboveEveryLine() {
        let P = SpoonBallPieces.self, L = SpoonBallLayers.self
        let tops = L.all.map(L.top)
        XCTAssertEqual(tops.max()!, L.top(L.stripe), "the chalk stripe on the foul tape is the highest line")
        XCTAssertLessThan(L.top(L.hem), L.top(L.stripe), "the stripe over its tape")
        XCTAssertGreaterThan(P.teamRingEdgeLift, tops.max()! + 0.02, "the ring's edge over every line")
        XCTAssertGreaterThan(P.teamRingBandLift, P.teamRingEdgeLift + 0.015, "the band over its edge")
        XCTAssertLessThan(P.teamRingBandLift, 0.2, "still on the table, not floating")
    }

    // MARK: In the picture

    /// The spoon (knob, hands, along the handle, the bowl's middle and edges, the tip) and the stepped batter are
    /// in the batting shot on both phones through every moment of every swing, clear of the HUD's top row and
    /// the controls; the batter's piece also stays clear of the zone and right of the aim pad.
    ///
    /// At the toy scale the batting shot is the low strike-zone camera just behind the plate, and the batter is
    /// the near piece framing its left side, cut by the edge and the top (`BaseballFramingTests`'
    /// `batterAtTheEdge`). The swing itself, from the tap through contact and the follow-through, is still wholly
    /// in the picture and clear of the HUD: what the batter needs to see, the spoon meeting the ball over the
    /// plate. While aiming and loading the spoon is cocked up over the batter's back shoulder and may go out of
    /// the top of the picture with the batter's cap, and under the top row's left end (the app chrome and the
    /// turn strip's end) there; that is the only exemption: the hands are checked as ever, and every point of the
    /// cocked spoon stays inside the sides and above the bottom, clear of the scoreboard and the controls, and
    /// left of the zone, so it never hides the pitch or the ring.
    ///
    /// The batter's piece stays clear of the zone, with a good part of it (40 pt or more) showing right of the
    /// resting aim stick. Every point of its outline (foot ring, shoulders, cap) stays clear of the scoreboard,
    /// the call slot and the Swing disc; the left-edge HUD the piece is cut by (the app chrome, the resting
    /// stick and its label) may sit over it, as the frame's edge does, and the turn strip's end may cover only
    /// the very top of the cap (the ring at its full height), which the top edge is already cutting.
    func testTheSpoonAndTheBatterStayInTheBattingShot() throws {
        for layout in layouts {
            let w = Float(layout.size.width), h = Float(layout.size.height)
            let floor = Float(layout.size.height - layout.bottom)
            var hud = layout.battingHUD
            hud = hud.map { ($0.rect.insetBy(dx: -2, dy: -2), $0.name) }
            let zone = try zoneBox(width: w, height: h)
            for kind in kinds {
                for aim in aims {
                    for (load, progress) in moments {
                        let pose = S.pose(aim: aim, kind: kind, difficulty: .easy, load: load, progress: progress)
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
                            // Cocked (aiming or loading): may leave by the top edge only, and pass under the top
                            // row's left end there; never over the zone.
                            let cocked = progress == nil && name != "hands"
                            if cocked {
                                XCTAssertLessThan(CGFloat(s.x), zone.minX, "\(what) clear of the zone at \(s)")
                            }
                            XCTAssertGreaterThan(s.x, Float(layout.leading) + 4, what)
                            XCTAssertLessThan(s.x, w - Float(layout.trailing) - 4, what)
                            if !cocked { XCTAssertGreaterThan(s.y, 4, what) }
                            XCTAssertLessThan(s.y, floor - 4, what)
                            let point = CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
                            for (rect, hudName) in hud {
                                if cocked && (hudName == "chrome" || hudName == "turn strip") { continue }
                                XCTAssertFalse(rect.contains(point), "\(what) under the \(hudName) at \(s)")
                            }
                        }
                    }
                    // The piece itself, stepped and shuffled for this aim.
                    let pose = S.pose(aim: aim, kind: kind, difficulty: .easy, load: 0, progress: nil)
                    let piece = try silhouette(feet: pose.feet, kind: kind, width: w, height: h)
                    XCTAssertLessThan(piece.maxX, zone.minX - 12, "the batter clear of the zone at \(aim) on \(w)")
                    do {
                        // Cut by the left edge: a good part showing right of the resting stick, and every point
                        // of the outline clear of the HUD but the left-edge pieces over that edge (and the turn
                        // strip's end over the cap's very top).
                        XCTAssertGreaterThan(piece.maxX, layout.aimPad.maxX + 40, "showing right of the aim pad at \(aim) on \(w)")
                        let foot = SpoonBallPieces.footRadius(kind), top = SpoonBallPieces.height(kind)
                        for k in 0..<24 {
                            let a = Float(k) / 24 * 2 * .pi
                            for (y, r) in [(Float(0), foot), (0.8 * top, 0.8 * foot), (top, 0.35 * foot)] {
                                let s = try XCTUnwrap(F.batting.project(pose.feet + [r * cos(a), y, r * sin(a)],
                                                                        width: w, height: h))
                                let point = CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
                                for (rect, hudName) in hud where rect.contains(point) {
                                    if ["chrome", "aim pad", "aim label"].contains(hudName) { continue }
                                    if hudName == "turn strip" && y == top { continue }
                                    XCTFail("the batter's outline under the \(hudName) at \(s), \(aim) on \(w)")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// The top of the figure's shoes (world units over its feet): the hands never go lower, even in a crouch.
    private func footTop(_ kind: SpoonBallPieces.Kind) -> Float {
        SpoonBallFigure.ankleY + SpoonBallFigure.shoe.y / 2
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

/// The batter's body moves smoothly through the swing as drawn (the Nov 23 playtest: the swing looked clunky, the
/// batter leaning in or back and snapping into a crouch at the tap): the count-in carries the body part of the way to
/// the contact, the body under the hands follows the pose rather than jumping, and after the swing the batter comes
/// back to the stance instead of popping there.
final class BaseballSwingFlowTests: XCTestCase {
    typealias S = SpoonBallSwing
    typealias Fig = SpoonBallFigure

    /// Frame by frame at 60 a second from the count-in through the tap and the follow-through, drawn as the scene
    /// draws it: the hips never drop, the chest never bends or turns, and the body never tilts more than a little in
    /// one frame, for the corners and the middle; and both hands stay on the spoon every frame.
    func testTheBodyFlowsThroughTheSwing() {
        let limit = Baseball.batLimit, frame = 1.0 / 60
        for aim in [Vec2(0, 0), Vec2(-limit, -limit), Vec2(limit, -limit), Vec2(-limit, limit), Vec2(limit, limit)] {
            var drive: Fig.Drive?, lean: Float?
            var worst = (crouch: Float(0), bend: Float(0), turn: Float(0), tilt: Float(0))
            var moments: [(Float, Double?)] = (0...30).map { (Float($0) / 30, nil) }
            var p = S.atTap
            while p < 1.1 { moments.append((1, p)); p += frame / S.seconds }
            for (load, progress) in moments {
                var pose = S.pose(aim: aim, kind: .tomatoes, difficulty: .easy, load: load, progress: progress)
                let bodyLean = S.easedBodyLean(lean, toward: pose.lean, delta: frame)
                if let lean { worst.tilt = max(worst.tilt, abs(bodyLean - lean)) }
                lean = bodyLean
                pose.lean = bodyLean
                let next = Fig.eased(drive, toward: Fig.batting(pose), delta: frame)
                if let drive {
                    worst.crouch = max(worst.crouch, abs(next.crouch - drive.crouch))
                    worst.bend = max(worst.bend, abs(next.lean - drive.lean))
                    worst.turn = max(worst.turn, abs(next.twist - drive.twist))
                }
                drive = next
                // Both hands stay on the handle while the body comes round.
                XCTAssertLessThan(Fig.gripGap(next), Fig.gripTolerance + 1e-4, "\(aim) load \(load) swing \(progress ?? -1)")
            }
            // (The low corners are the most: the tap is one frame from the load to contact, and the hands must stay
            // on the spoon, so the chest still bends about 0.4 in it. Before the count-in crouched and the body was
            // eased it bent 0.76, the hips dropped 0.93 and the body tilted 0.5 in that frame.)
            XCTAssertLessThan(worst.crouch, 0.35, "the hips drop a little a frame at \(aim)")
            XCTAssertLessThan(worst.bend, 0.45, "the chest bends a little a frame at \(aim)")
            XCTAssertLessThan(worst.turn, 0.3, "the chest turns a little a frame at \(aim)")
            XCTAssertLessThan(worst.tilt, 0.1, "the body tilts a little a frame at \(aim)")
        }
    }

    /// After the swing the batter unwinds into the stance: from the follow-through at the start, to the stance at
    /// the end, a small move each frame in between.
    func testTheBatterUnwindsAfterTheSwing() {
        let through = S.pose(aim: Vec2(0.4, -0.2), kind: .tomatoes, difficulty: .easy, load: 0, progress: 1.1)
        let stance = S.pose(aim: .zero, kind: .tomatoes, difficulty: .easy, load: 0, progress: nil)
        XCTAssertEqual(S.unwound(from: through, to: stance, t: 0), through)
        XCTAssertEqual(S.unwound(from: through, to: stance, t: S.unwindSeconds), stance)
        var last = through, t = 0.0
        while t < S.unwindSeconds {
            t += 1.0 / 60
            let now = S.unwound(from: through, to: stance, t: t)
            XCTAssertLessThan(simd_distance(now.tipPoint, last.tipPoint), 0.4 * S.tip)
            XCTAssertLessThan(simd_distance(now.hands, last.hands), 0.15)
            last = now
        }
    }
}
