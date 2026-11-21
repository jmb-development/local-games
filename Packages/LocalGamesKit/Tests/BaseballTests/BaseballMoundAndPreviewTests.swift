import XCTest
import simd
import Foundation
import GameCore
import RealtimeKit
#if canImport(simd)
import simd
#endif
@testable import Baseball

/// The cookie mound's sizes (`SpoonBallMound`), the pitcher's points carried onto it (`SpoonBallFraming.onMound`),
/// the catcher put away in the low strike-zone camera (`SpoonBallFraming.hidesCatcher`, `drawsBall`), the spoon
/// ring's drawn size (`aimMarkRadius`) and the pitcher's dotted preview of the pitch (`SpoonBallPitchPreview`), at
/// both sizes of people.
final class BaseballMoundAndPreviewTests: XCTestCase {
    typealias F = SpoonBallFraming
    typealias B = Baseball
    typealias P = SpoonBallPitchPreview

    override func tearDown() {
        SpoonBallToday.tearDown()
        super.tearDown()
    }

    // MARK: The mound

    /// Today the mound is exactly the kitchen kit's cookie at unit 1.2 (`KitchenProps.cookie`: 3.5 x 0.9 cm,
    /// chips 0.7 x 0.35 x 0.6 at the kit's spots), so nothing changes at today's size.
    func testTodaysMoundIsTheKitsCookie() {
        SpoonBallToday.setUp()
        XCTAssertEqual(SpoonBallMound.radius, 3.5 * 1.2, accuracy: 1e-6)
        XCTAssertEqual(SpoonBallMound.thickness, 0.9 * 1.2, accuracy: 1e-6)
        XCTAssertEqual(F.moundTop, F.boardTop + 1.08, accuracy: 1e-6)
        let chips = SpoonBallMound.chips
        XCTAssertEqual(chips.count, 6)
        let kit: [SIMD2<Float>] = [[1.4, 0.6], [-1.2, 1.5], [-0.4, -1.8], [1.8, -1.4], [-2.2, -0.4], [0.3, 0.2]]
        for (chip, spot) in zip(chips, kit) {
            XCTAssertLessThan(simd_distance(chip.spot, spot * 1.2), 1e-6)
            XCTAssertLessThan(simd_distance(chip.size, SIMD3<Float>(0.7, 0.35, 0.6) * 1.2), 1e-6)
            // The kit sets a chip's middle 0.95 cm up on its 0.9 cm cookie.
            XCTAssertEqual(SpoonBallMound.chipCentre(chip), 0.95 * 1.2, accuracy: 1e-5)
            XCTAssertEqual(SpoonBallMound.chipCorner * chip.size.y, 0.15 * 1.2, accuracy: 0.005)
        }
    }

    /// At the toy scale the cookie is smaller and flatter (the playtest found it oversized, twice), with small
    /// chips spread over its top: between one and a half and two people across, under a sixth of a person thick,
    /// chips under a shoe across, every chip wholly on the cookie and standing proud of it, and the pitcher's
    /// stride room on its top. Drawing only: the pitcher's spot and every rules distance are the same at both sizes.
    func testTheToyMoundIsSmallerAndFlatter() {
        SpoonBallToday.setUp()
        let today = (radius: SpoonBallMound.radius, thickness: SpoonBallMound.thickness)
        let homes = B.fielderHomes
        SpoonBallToyScale.setUp()
        XCTAssertEqual(B.fielderHomes, homes, "the rules never see the cookie")
        let r = SpoonBallMound.radius, t = SpoonBallMound.thickness
        XCTAssertLessThan(r, 0.5 * today.radius)
        XCTAssertLessThan(t, 0.4 * today.thickness)
        let person = F.figureHeight, across = 2 * F.figureRadius
        XCTAssertGreaterThan(2 * r, 1.5 * person, "about one and two thirds people's height across")
        XCTAssertLessThan(2 * r, 2 * person, "under two: the playtest found two and a bit still a tad oversized")
        XCTAssertLessThan(t, person / 6, "the pitcher stands on it, not up on a step")
        XCTAssertGreaterThan(t, person / 10)
        // The pitcher stands on it: a stride's room (half a person) round their spot on its top
        // (`SpoonBallFeel.groundHeight` counts 85 % of the radius as the top).
        XCTAssertGreaterThan(0.85 * r, person / 2, "room on the top for the pitcher's stride")
        XCTAssertEqual(F.moundTop, F.boardTop + t, accuracy: 1e-6)
        let chips = SpoonBallMound.chips
        XCTAssertGreaterThanOrEqual(chips.count, 8, "still reads as a chocolate-chip cookie")
        for chip in chips {
            XCTAssertLessThan(chip.size.x, across, "a chip smaller than a person's width")
            XCTAssertLessThan(simd_length(chip.spot) + 0.5 * simd_length(SIMD2(chip.size.x, chip.size.z)), r,
                              "wholly on the cookie")
            let top = SpoonBallMound.chipCentre(chip) + chip.size.y / 2
            XCTAssertGreaterThan(top, t, "standing proud of the top")
            XCTAssertLessThan(SpoonBallMound.chipCentre(chip) - chip.size.y / 2, t, "sunk into it")
        }
    }

    /// The pitcher's points are written on today's cookie: `onMound` leaves them exactly as written today, and at
    /// the toy scale scales them with the people about the mound's middle and stands them on the drawn cookie, so
    /// the hand keeps its height over the pitcher's feet.
    func testThePitchersPointsStandOnTheDrawnCookie() {
        SpoonBallToday.setUp()
        let written: SIMD3<Float> = [3.9, 5.2, -19]
        XCTAssertEqual(F.onMound(written), written)
        let releaseToday = B.releaseWorld
        XCTAssertEqual(releaseToday, SIMD3<Double>(3.3, 6.2, Double(-17 as Float)))
        SpoonBallToyScale.setUp()
        let k = SpoonBallProportions.figure
        let carried = F.onMound(written)
        let todayTop: Float = F.boardTop + 1.08
        XCTAssertEqual(carried.y - F.moundTop, (written.y - todayTop) * k, accuracy: 1e-5,
                       "the same height over the feet, in the pitcher's size")
        XCTAssertEqual(carried.x - F.moundCentre.x, (written.x - F.moundCentre.x) * k, accuracy: 1e-5)
        XCTAssertEqual(carried.z - F.moundCentre.z, (written.z - F.moundCentre.z) * k, accuracy: 1e-5)
        let d = F.onMound(SIMD3<Double>(Double(written.x), Double(written.y), Double(written.z)))
        XCTAssertLessThan(simd_distance(SIMD3<Float>(Float(d.x), Float(d.y), Float(d.z)), carried), 1e-4,
                          "the doubles agree")
        XCTAssertGreaterThan(Float(B.releaseWorld.y), F.moundTop + 0.5 * F.figureHeight, "the hand up by the cap")
    }

    // MARK: The catcher put away

    /// Only the toy-scale low camera, which sits at the catcher's own eyes, puts the catcher (and the mitt) away;
    /// every other shot at both sizes draws them. The ball isn't drawn past the plate there (it would fly into
    /// the camera), and is drawn everywhere in every other shot.
    func testOnlyTheLowCameraPutsTheCatcherAway() {
        for toy in [false, true] {
            toy ? SpoonBallToyScale.setUp() : SpoonBallToday.setUp()
            XCTAssertEqual(F.hidesCatcher(eye: F.batting.eye), toy, "the batting shot")
            XCTAssertEqual(F.hidesCatcher(eye: F.plateSide.eye), toy, "the plate side is the batting shot at toy")
            for (name, shot) in [("field", F.field), ("pitching", F.pitching), ("mound side", F.moundSide),
                                 ("infield", F.infield)] {
                XCTAssertFalse(F.hidesCatcher(eye: shot.eye), "\(name) at toy \(toy)")
            }
            // Behind the catcher and up, as the follow camera always is: drawn.
            XCTAssertFalse(F.hidesCatcher(eye: F.catcherSpot + [0, 3 * F.figureHeight, 4 * F.figureHeight]))
            let past: SIMD3<Float> = [0, F.zoneY, F.plateRadius * 2]
            let atPlate: SIMD3<Float> = [0, F.zoneY, 0]
            XCTAssertTrue(F.drawsBall(at: atPlate, eye: F.batting.eye), "the crossing is always drawn")
            XCTAssertEqual(F.drawsBall(at: past, eye: F.batting.eye), !toy)
            XCTAssertTrue(F.drawsBall(at: past, eye: F.field.eye))
        }
    }

    /// The spoon ring is drawn exactly as built today (`aimMarkDrawn`) at every distance; at the toy scale it is
    /// sized to the fitted zone, and never too small to see from the pitcher's long lens.
    func testTheSpoonRingsDrawnSize() {
        SpoonBallToday.setUp()
        for distance: Float in [5, 20, 60] {
            XCTAssertEqual(F.aimMarkRadius(distance: distance, fieldOfView: 42), F.aimMarkDrawn)
        }
        SpoonBallToyScale.setUp()
        XCTAssertEqual(F.aimMarkRadius(distance: 3.6, fieldOfView: 42), 0.55 * F.zoneScale, accuracy: 1e-6)
        let view = 2 * tan(2 * Float.pi / 180)   // the screen's height per unit of distance through a 4 degree lens
        let far = F.aimMarkRadius(distance: 400, fieldOfView: 4)
        XCTAssertEqual(far / (view * 400), F.aimMarkMinimumScreen, accuracy: 1e-5, "a fixed share of the screen from far off")
        let mound = simd_distance(F.moundSide.eye, [0, F.zoneY, 0])
        XCTAssertGreaterThanOrEqual(F.aimMarkRadius(distance: mound, fieldOfView: F.moundSide.fieldOfView) / (view * mound),
                                    F.aimMarkMinimumScreen - 1e-6, "never under it in the pitcher's view")
    }

    // MARK: The pitcher's preview

    /// The preview is the pitch thrown well: it ends on the target (where that pitch crosses), starts out of the
    /// hand, only ever comes nearer the plate, and is clamped to where a pitch may be aimed.
    func testThePreviewRunsFromTheHandToTheTarget() {
        for toy in [false, true] {
            toy ? SpoonBallToyScale.setUp() : SpoonBallToday.setUp()
            for kind in B.PitchKind.allCases {
                for aim in [Vec2(0, 0), Vec2(1, 1), Vec2(-1.2, -0.8), Vec2(0.4, 1.5)] {
                    let dots = P.points(kind: kind, aim: aim)
                    XCTAssertEqual(dots.count, P.dots)
                    let record = P.pitch(kind: kind, aim: aim)
                    let cross = SpoonBallPitchPath.drawn(record, at: record.plateTime)
                    XCTAssertLessThan(simd_distance(dots.last!, cross), 0.02 * F.zoneScale, "\(kind) ends on the target")
                    let release = B.releaseWorld
                    XCTAssertLessThan(dots.first!.z, 0.6 * Float(release.z), "\(kind) starts out near the hand")
                    XCTAssertGreaterThan(simd_distance(dots.first!, SIMD3<Float>(Float(release.x), Float(release.y), Float(release.z))),
                                         2 * F.ballRadius, "clear of the ball in the hand")
                    for (a, b) in zip(dots, dots.dropFirst()) {
                        XCTAssertGreaterThan(b.z, a.z, "\(kind) always nearer the plate")
                    }
                }
                let wide = P.pitch(kind: kind, aim: Vec2(5, -5))
                XCTAssertEqual(wide.x, B.aimLimit)
                XCTAssertEqual(wide.y, -B.aimLimit)
                XCTAssertNil(wide.grade, "a Good release's flight, no scatter")
            }
        }
    }

    /// Each pitch reads by its shape: the Swirl bends sideways far more than the Sizzler, which runs nearly
    /// straight; the Simmer drops late (most of its fall in its last third); the Sizzler's dots are spread wider
    /// apart (it is quick) than the Simmer's.
    func testEachPitchReadsByItsShape() {
        for toy in [false, true] {
            toy ? SpoonBallToyScale.setUp() : SpoonBallToday.setUp()
            let aim = Vec2(0, 0)
            func sideways(_ dots: [SIMD3<Float>]) -> Float {
                // The furthest any dot strays sideways from the straight line between the ends.
                let a = dots.first!, b = dots.last!
                return dots.map { p in
                    let u = (p.z - a.z) / (b.z - a.z)
                    return abs(p.x - (a.x + (b.x - a.x) * u))
                }.max()!
            }
            func drop(_ dots: [SIMD3<Float>]) -> (late: Float, whole: Float) {
                let n = dots.count, third = dots[n - 1 - (n - 1) / 3]
                let top = dots.map(\.y).max()!
                return (third.y - dots.last!.y, top - dots.last!.y)
            }
            let sizzler = P.points(kind: .sizzler, aim: aim)
            let swirl = P.points(kind: .swirl, aim: aim)
            let simmer = P.points(kind: .simmer, aim: aim)
            XCTAssertGreaterThan(sideways(swirl), 3 * sideways(sizzler), "the Swirl curls, the Sizzler doesn't")
            let fall = drop(simmer)
            XCTAssertGreaterThan(fall.whole, 0, "the Simmer floats up and drops")
            XCTAssertGreaterThan(fall.late, 0.5 * fall.whole, "most of the Simmer's drop comes late")
            func spacing(_ dots: [SIMD3<Float>]) -> Float { simd_distance(dots.first!, dots.last!) / Float(dots.count - 1) }
            XCTAssertEqual(spacing(sizzler), spacing(simmer), accuracy: 0.5 * spacing(simmer),
                           "evenly spaced in time over the same distance")
            for k in 0..<P.dots {
                XCTAssertGreaterThan(P.dotOpacity(k), 0.5)
                XCTAssertLessThanOrEqual(P.dotOpacity(k), 1)
                if k > 0 { XCTAssertGreaterThan(P.dotOpacity(k), P.dotOpacity(k - 1), "solid at the target end") }
            }
        }
    }

    /// Only the pitcher's own phone draws the preview, only while aiming with a target placed; the batter's and
    /// everyone else's phones never do (the target reaches no other phone until the pitch is thrown, and the
    /// public view carries no target while aiming).
    func testOnlyThePitcherSeesThePreview() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 4)
        let view = sim.publicView()
        XCTAssertEqual(view.phase, .aim)
        XCTAssertNil(view.pitch, "no pitch, so no target, in what the other phones get")
        let pitcher = try XCTUnwrap(view.pitcher)
        let batter = try XCTUnwrap(view.batter)
        let target = Vec2(0.5, -0.4)
        XCTAssertEqual(P.shown(view: view, me: pitcher, kind: .swirl, target: target),
                       P.points(kind: .swirl, aim: target))
        XCTAssertEqual(P.shown(view: view, me: batter, kind: .swirl, target: target), [], "never the batter's")
        XCTAssertEqual(P.shown(view: view, me: pitcher, kind: .swirl, target: nil), [], "no target yet")
        try sim.send(.pitch(B.Aim(kind: .swirl, x: target.x, y: target.y, accuracy: 1)), as: pitcher)
        let thrown = sim.publicView()
        XCTAssertNotEqual(thrown.phase, .aim)
        XCTAssertEqual(P.shown(view: thrown, me: pitcher, kind: .swirl, target: target), [], "gone once thrown")
    }

    /// In the pitcher's own view every dot of every pitch's preview, to the edge of the aim range, is on screen
    /// on both phones and at least a few points across.
    func testThePreviewIsOnScreenInThePitchersView() throws {
        for toy in [false, true] {
            toy ? SpoonBallToyScale.setUp() : SpoonBallToday.setUp()
            let shot = F.moundSide
            for (w, h) in [(Float(667), Float(375)), (852, 393), (844, 390)] {
                for kind in B.PitchKind.allCases {
                    for aim in [Vec2(0, 0), Vec2(B.aimLimit, B.aimLimit), Vec2(-B.aimLimit, -B.aimLimit),
                                Vec2(B.aimLimit, -B.aimLimit), Vec2(-B.aimLimit, B.aimLimit)] {
                        for p in P.points(kind: kind, aim: aim) {
                            let s = try XCTUnwrap(shot.project(p, width: w, height: h))
                            XCTAssertTrue(s.x > 0 && s.x < w && s.y > 0 && s.y < h, "\(kind) at \(aim) on \(w): \(s)")
                            let r = P.dotRadius(distance: simd_distance(p, shot.eye), fieldOfView: shot.fieldOfView)
                            let across = r / (2 * tan(shot.fieldOfView * .pi / 360) * simd_distance(p, shot.eye)) * h * 2
                            XCTAssertGreaterThanOrEqual(across, 4, "a dot at least 4 pt across on \(w)")
                        }
                    }
                }
            }
        }
    }
}
