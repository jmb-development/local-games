import XCTest
import GameCore
import RealtimeKit
#if canImport(simd)
import simd
#else
import RealtimeKit
#endif
@testable import Baseball

/// The cameras must show what each moment needs on every phone shape, keep it clear of the HUD, and make the pitch
/// long and big enough to time.
class BaseballFramingTests: XCTestCase {
    typealias B = Baseball
    typealias F = SpoonBallFraming

    /// Today's look (`SpoonBallToday`); the toy scale's subclass sets its own.
    override func setUp() {
        super.setUp()
        SpoonBallToday.setUp()
    }

    override func tearDown() {
        SpoonBallToday.tearDown()
        super.tearDown()
    }

    /// The smallest landscape screen (iPhone SE) and a wide one (Pro Max).
    let screens: [SIMD2<Float>] = [[667, 375], [932, 430]]

    private func fieldPoint(_ p: Vec2, _ height: Float) -> SIMD3<Float> { F.world(p, height: height) }

    /// Everything a player tracks: every fielder at home (feet and head), the bases, the plate, the zone frame,
    /// the pitcher's hand and the batter.
    private var tracked: [(String, SIMD3<Float>)] {
        var all: [(String, SIMD3<Float>)] = [
            ("plate", [0, 0, 0]),
            ("zone top", [0, F.zoneY + F.zoneOuter, 0]),
            ("zone left", [-F.zoneOuter, F.zoneY, 0]),
            ("zone right", [F.zoneOuter, F.zoneY, 0]),
            ("release", F.pitchWorld(B.pitchPoint(B.PitchRecord(number: 1, kind: .swirl, x: 0, y: 0, aimX: 0, aimY: 0), at: 0))),
            ("batter feet", F.batterSpot),
            ("batter head", F.batterSpot + [0, F.figureHeight, 0]),
        ]
        for (i, home) in B.fielderHomes.enumerated() {
            all.append(("fielder \(i) feet", fieldPoint(home, 0)))
            all.append(("fielder \(i) head", fieldPoint(home, F.figureHeight)))
        }
        for base in 1...3 { all.append(("base \(base)", fieldPoint(B.basePosition(base), 0))) }
        return all
    }

    // MARK: The field shot (ball in play)

    func testCameraFollowsTheTabletopGrammar() {
        XCTAssertGreaterThanOrEqual(F.fieldOfView, 38)
        XCTAssertLessThanOrEqual(F.fieldOfView, 45)
        XCTAssertGreaterThanOrEqual(F.elevation, 35)
        XCTAssertLessThanOrEqual(F.elevation, 55)
        XCTAssertEqual(F.elevation, 35.1, accuracy: 0.2)
        XCTAssertEqual(F.eye.x, 0)
        XCTAssertGreaterThan(F.eye.z, 0, "behind home plate")
    }

    func testTheWholePlayIsOnEveryScreen() throws {
        for size in screens {
            for (name, p) in tracked {
                let s = try XCTUnwrap(F.project(p, width: size.x, height: size.y), name)
                XCTAssertGreaterThan(s.x, 12, "\(name) on \(size)")
                XCTAssertLessThan(s.x, size.x - 12, "\(name) on \(size)")
                XCTAssertGreaterThan(s.y, 12, "\(name) on \(size)")
                XCTAssertLessThan(s.y, size.y - 28, "\(name) on \(size): above the bottom edge and the home bar")
            }
            // The chocolate wall (its feet) too, corner to corner.
            for degrees in stride(from: -45.0, through: 45.0, by: 15) {
                let s = try XCTUnwrap(F.project(fieldPoint(B.polar(Double(F.wallRadius), degrees), 0), width: size.x, height: size.y))
                XCTAssertTrue(s.x > 0 && s.x < size.x && s.y > 0 && s.y < size.y, "wall at \(degrees) on \(size)")
            }
        }
    }

    /// Nobody to track sits under the scoreboard (top-right), the app's chrome (top-left), the catch button
    /// (bottom-right) or the bottom-left column in the field shot, on either phone.
    func testTheHUDCornersStayClear() throws {
        for phone in phones {
            let size = phone.size
            for (name, p) in tracked {
                let s = try XCTUnwrap(F.project(p, width: size.x, height: size.y))
                let point = CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
                for (rect, what) in [(phone.scoreboard, "scoreboard"), (phone.chrome, "chrome"),
                                     (phone.catchDisc, "button"), (phone.callSlot, "bottom-left column")] {
                    XCTAssertFalse(rect.contains(point), "\(name) under the \(what) at \(s) on \(size)")
                }
            }
            // A runner coming home down the third-base line (half a piece's width either side of it) stays clear
            // of the call slot.
            for k in 0...10 {
                let u = Float(k) / 10
                let third = fieldPoint(B.basePosition(3), F.boardTop)
                let p = third * (1 - u) + SIMD3<Float>(0, F.boardTop, 0) * u
                let s = try XCTUnwrap(F.project(p - [F.figureRadius, 0, 0], width: size.x, height: size.y))
                XCTAssertFalse(phone.callSlot.contains(CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))), "runner home at \(u) on \(size)")
            }
        }
    }

    /// The pieces are toys against the board: both kits the same height, a reach well under a third of the way
    /// between bases (under a fifth), and still readable in the deep outfield of the field shot on the smallest
    /// phone (over 21 pt tall). Both teams are the same figure: they read apart by colour and the Basils' cream
    /// band, never by size. (The shakers this replaced read apart by silhouette, salt against mill.) At the toy
    /// scale the field shot shows the people as small as the real distances make them (over 8 pt in the deep
    /// outfield): the moving camera is what brings a fielder up to size on a play
    /// (`BaseballFollowCameraTests.testTheFielderReadsAtTheCatch`).
    func testThePiecesAreToySizedAndStillRead() throws {
        let size: SIMD2<Float> = [667, 375]
        let height = SpoonBallPieces.height(.tomatoes), foot = SpoonBallPieces.footRadius(.tomatoes)
        for i in 6...8 {
            let feet = fieldPoint(B.fielderHomes[i], F.placematTop)
            let top = try XCTUnwrap(F.project(feet + [0, height, 0], width: size.x, height: size.y))
            let front = try XCTUnwrap(F.project(feet + [0, 0, foot], width: size.x, height: size.y))
            XCTAssertGreaterThan(front.y - top.y, SpoonBallToyScale.isOn ? 8 : 21, "outfielder \(i)")
        }
        XCTAssertEqual(SpoonBallPieces.kind(team: 0), .tomatoes)
        XCTAssertEqual(SpoonBallPieces.kind(team: 1), .basils)
        XCTAssertFalse(SpoonBallPieces.Kind.tomatoes.hasBand, "Tomatoes solid")
        XCTAssertTrue(SpoonBallPieces.Kind.basils.hasBand, "Basils banded (the non-colour cue)")
        XCTAssertEqual(SpoonBallPieces.height(.basils), SpoonBallPieces.height(.tomatoes), accuracy: 1e-4, "same height")
        XCTAssertEqual(F.figureHeight, SpoonBallPieces.pieceHeight, accuracy: 1e-4)
        XCTAssertLessThan(2 * F.figureRadius, Float(B.baseDistance) / 5, "a reach under a fifth of the base path")
        XCTAssertLessThan(F.figureHeight, Float(B.baseDistance) / 4)
    }

    // MARK: The close shots (a pitch being aimed and thrown)

    /// A phone shape and where its HUD sits (points, landscape, from the safe-area insets and the HUD layout).
    private struct Screen {
        var size: SIMD2<Float>
        /// The Dynamic Island's inset on each side.
        var inset: Float
        /// The app's Leave and menu circles in the top-left (`GameChrome.landscapeCorner`, 90 x 46, plus margin).
        var chrome: CGRect
        /// `SpoonBallHUD.scoreboardSize` (176 x 42) under a 4 pt margin, 12 pt in from the safe area's right edge.
        var scoreboard: CGRect
        /// The batting shot's HUD and controls (`SpoonBallLayout`, which the views lay out from).
        var layout: SpoonBallLayout
        /// The catch disc (fielding), 16 pt from the corner.
        var catchDisc: CGRect
        var chips: CGRect
        var pad: CGRect
        /// The bottom-left column in the field and pitching shots (`SpoonBallHUD`: 12 pt margin + 200 pt wide, its
        /// top 182 pt above the bottom of the safe area, which is 21 pt up on the 852 x 393 phone).
        var callSlot: CGRect
        /// Below this the home indicator and the bottom edge.
        var notesTop: Float

        /// The bottom of the safe area.
        var safeBottom: Float { Float(layout.size.height - layout.bottom) }

        /// Every HUD rectangle of the batting shot, each with 2 pt of margin.
        var battingHUD: [(CGRect, String)] {
            layout.battingHUD.map { ($0.rect.insetBy(dx: -2, dy: -2), $0.name) }
        }
        /// The batting shot's top row.
        var battingTop: [(CGRect, String)] {
            [(layout.chrome, "chrome"), (layout.turnStrip, "turn strip"), (layout.scoreboard, "scoreboard")]
                .map { ($0.0.insetBy(dx: -2, dy: -2), $0.1) }
        }
    }

    /// iPhone SE (no insets in landscape) and an 852 x 393 phone (59 pt Dynamic Island insets left and right, 21 at
    /// the bottom). Each rectangle is the element with 2 pt of margin.
    private let phones: [Screen] = [
        Screen(size: [667, 375], inset: 0,
               chrome: CGRect(x: 0, y: 0, width: 94, height: 50),
               scoreboard: CGRect(x: 477, y: 0, width: 190, height: 48),
               layout: SpoonBallLayout(size: CGSize(width: 667, height: 375)),
               catchDisc: CGRect(x: 541, y: 249, width: 126, height: 126),
               chips: CGRect(x: 0, y: 175, width: 190, height: 200),
               pad: CGRect(x: 470, y: 195, width: 197, height: 180),
               callSlot: CGRect(x: 0, y: 191, width: 215, height: 184),
               notesTop: 367),
        Screen(size: [852, 393], inset: 59,
               chrome: CGRect(x: 0, y: 0, width: 153, height: 50),
               scoreboard: CGRect(x: 603, y: 0, width: 249, height: 48),
               layout: SpoonBallLayout(size: CGSize(width: 852, height: 393), leading: 59, trailing: 59, bottom: 21),
               catchDisc: CGRect(x: 667, y: 246, width: 185, height: 147),
               chips: CGRect(x: 0, y: 170, width: 245, height: 223),
               pad: CGRect(x: 595, y: 195, width: 257, height: 198),
               callSlot: CGRect(x: 0, y: 188, width: 274, height: 205),
               notesTop: 364),
    ]

    private let pitchKinds: [B.PitchRecord] = [
        B.PitchRecord(number: 1, kind: .swirl, x: 1.3, y: -1.3, aimX: 0, aimY: 0),
        B.PitchRecord(number: 2, kind: .swirl, x: -1.3, y: 1.3, aimX: 0, aimY: 0),
        B.PitchRecord(number: 3, kind: .simmer, x: 1.3, y: 1.3, aimX: 0, aimY: 0),
        B.PitchRecord(number: 4, kind: .sizzler, x: -1.3, y: -1.3, aimX: 0, aimY: 0),
    ]

    /// The cookie mound's top (`SpoonBallFraming.moundTop`, `SpoonBallMound`): read each time, as it follows the
    /// look under test.
    private var moundTop: Float { SpoonBallFraming.moundTop }

    /// The zone frame's outer edge, from the middle (the cookie cutter's band).
    private var zoneEdge: Float { SpoonBallFraming.zoneOuter }

    /// Whether this run is at the toy scale (`BaseballFramingToyScaleTests`), where some sizes on screen are
    /// restated (each says why).
    private var toy: Bool { SpoonBallToyScale.isOn }

    /// The batting shot's zone at the toy scale: about 121 pt wide inside on the SE (the low strike-zone camera,
    /// `SpoonBallFraming.batting`; it was 46 from the old raised toy shot), against 120 today: as big as the
    /// spoon ring's whole reach allows under the top row; and the smallest size any other close shot shows it
    /// inside at.
    private var zoneInside: (top: Float, bottom: Float, tall: CGFloat) { toy ? (110, 108, 118) : (120, 108, 110) }

    /// How far below the top row the pitcher's cap stays in the views from behind the plate: 40 pt today, 24 at
    /// the toy scale, where the camera is low enough to keep the pitcher's feet above the zone and the crouching
    /// catcher (as tall as the fitted zone's top) wholly under it, and the pitcher is 46 pt tall.
    private var pitcherBelowTopRow: CGFloat { toy ? 24 : 40 }

    /// Whether the views from behind the plate show the centre fielder above the pitcher's head. Today's do. At the
    /// toy scale the batting shot looks level out from the catcher's eye height (`SpoonBallFraming.batting`), so
    /// the whole outfield lies along the horizon behind the pitcher: the centre fielder, 31 figure-heights out, is
    /// a speck just under the horizon and may stand behind the pitcher.
    private var centreFielderShows: Bool { !toy }

    /// How near the spoon ring (drawn 0.12 in front of the zone plane, `SpoonBallFraming.aimWorld`) lands on screen
    /// to where a pitch aimed there crosses the plane: 2.5 pt today. At the toy scale that 0.12 is a third of
    /// the fitted zone's half-width, and the low strike-zone camera is only 3.6 behind the zone, so 5:
    /// still under 4 percent of the zone frame's 127 pt on the SE, where the old
    /// raised toy shot's 3.3 was 7 percent of its 46. The ring's depth goes with the rings' retune for the
    /// fitted zone, not the camera.
    private var ringCrossing: Float { toy ? 5 : 2.5 }

    /// The rings drawn in the zone (the spoon ring and its Perfect oval, the closing ring) are the rules' reach and
    /// the ball in the zone's own units, so on screen they are as big as the zone is: their sizes here are today's
    /// at a zone 120 pt wide inside, and at the toy scale they go with the zone (`zoneInside`). A
    /// ring drawn bigger or bolder than that (a floor on its line in points, say) is the rings' retune for the
    /// fitted zone, not the camera.
    private var zoneShare: Float { zoneInside.top / 120 }

    /// The batter's place in the views from behind the plate: today a supporting piece beside the zone (its box
    /// smaller than the zone frame's). At the toy scale the zone is the batter's own knees to chest and the
    /// camera stands just behind the plate, so the batter is the near piece framing the picture's left side, as
    /// a broadcast's strike-zone camera has them: taller than twice the zone (cut by the top edge), and no
    /// wider across than twice the zone.
    private func batterSupports(_ batter: CGRect, _ zone: CGRect) -> Bool {
        toy ? batter.height > 2 * zone.height && batter.width < 2 * zone.width
            : batter.width * batter.height < 0.9 * zone.width * zone.height
    }

    /// The crouching catcher's shoulders (1.9 either side and 2.6 up at today's size).
    private var catcherShoulders: [SIMD3<Float>] {
        [Float(-1.9), 1.9].map {
            SIMD3(SpoonBallProportions.person($0), SpoonBallProportions.above(F.boardTop, 2.6), F.catcherSpot.z)
        }
    }

    /// The oven mitt at rest and slid under a pitch at nine places across its reach (2.6 either side at today's
    /// size).
    private var mittSpots: [SIMD3<Float>] {
        let reach = SpoonBallProportions.person(2.6)
        return [F.mittRest] + (0...8).map { F.mittCatch(-reach + reach / 4 * Float($0)) }
    }

    /// What must be seen while a pitch is up: the pitcher (feet, head and both sides), the ball in the hand and
    /// all along its drawn flight for pitches to every corner, the plate and the zone frame, and the batter (and
    /// the far side of their foot).
    private var pitchMustSee: [(String, SIMD3<Float>)] {
        let h = F.boardTop
        let pitcher = F.world(B.fielderHomes[0], height: moundTop)
        var all: [(String, SIMD3<Float>)] = [
            ("pitcher feet", pitcher),
            ("pitcher head", pitcher + [0, F.figureHeight, 0]),
            ("pitcher left", pitcher + [-F.figureRadius, F.figureHeight / 2, 0]),
            ("pitcher right", pitcher + [F.figureRadius, F.figureHeight / 2, 0]),
            ("ball in hand", F.handSpot),
            ("plate", [0, h, 0]),
            ("batter feet", F.batterSpot),
            ("batter head", F.batterSpot + [0, F.figureHeight, 0]),
            ("batter far side", F.batterSpot - [F.figureRadius, 0, 0]),
        ]
        for (x, y) in [(-zoneEdge, zoneEdge), (zoneEdge, zoneEdge), (-zoneEdge, -zoneEdge), (zoneEdge, -zoneEdge)] {
            all.append(("zone corner \(x), \(y)", [x, F.zoneY + y, 0]))
        }
        // The ball as every phone draws it (`SpoonBallPitchPath`): back in the hand through the wind-up, out along
        // the flight, and on into the mitt, for each pitch thrown well, as recorded, and hanging.
        for pitch in drawnPitches {
            let end = pitch.plateTime + SpoonBallPitchPath.catchSeconds(pitch)
            for k in 0...30 {
                let t = end * Double(k) / 30
                all.append(("\(pitch.kind) \(pitch.x),\(pitch.y) \(pitch.grade?.title ?? "-") at \(k)",
                            SpoonBallPitchPath.drawn(pitch, at: t)))
            }
        }
        return all
    }

    /// `pitchKinds` as thrown with a Perfect wind-up, as recorded (no grade) and hanging.
    private var drawnPitches: [B.PitchRecord] {
        pitchKinds.flatMap { p in
            [B.PitchGrade.perfect, nil, .hanging].map { grade in
                var graded = p
                graded.grade = grade
                return graded
            }
        }
    }

    private func check(_ shot: F.Shot, _ points: [(String, SIMD3<Float>)], on phone: Screen, avoiding rects: [(CGRect, String)],
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let size = phone.size
        for (name, p) in points {
            let s = try XCTUnwrap(shot.project(p, width: size.x, height: size.y), name, file: file, line: line)
            XCTAssertGreaterThan(s.x, phone.inset + 16, "\(name) on \(size)", file: file, line: line)
            XCTAssertLessThan(s.x, size.x - phone.inset - 16, "\(name) on \(size)", file: file, line: line)
            XCTAssertGreaterThan(s.y, 16, "\(name) on \(size)", file: file, line: line)
            XCTAssertLessThan(s.y, phone.notesTop, "\(name) on \(size): above the bottom edge", file: file, line: line)
            let point = CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
            for (rect, what) in rects {
                XCTAssertFalse(rect.contains(point), "\(name) under the \(what) at \(s) on \(size)", file: file, line: line)
            }
        }
    }

    /// A piece's silhouette on screen as a box: its foot ring, its shoulder and its cap (a salt's dome narrows to
    /// a point, a mill's knob is slimmer still), so the box is the piece's own outline, a little generous.
    private func silhouette(_ shot: F.Shot, feet: SIMD3<Float>, height: Float = SpoonBallFraming.figureHeight,
                            on size: SIMD2<Float>) throws -> CGRect {
        var xs: [Float] = [], ys: [Float] = []
        let rings: [(height: Float, radius: Float)] = [(0, F.figureRadius), (0.8 * height, 0.8 * F.figureRadius),
                                                       (height, 0.35 * F.figureRadius)]
        for k in 0..<24 {
            let a = Float(k) / 24 * 2 * .pi
            for (h, r) in rings {
                let p = try XCTUnwrap(shot.project(feet + [r * cos(a), h, r * sin(a)],
                                                   width: size.x, height: size.y))
                xs.append(p.x)
                ys.append(p.y)
            }
        }
        return CGRect(x: CGFloat(xs.min()!), y: CGFloat(ys.min()!), width: CGFloat(xs.max()! - xs.min()!),
                      height: CGFloat(ys.max()! - ys.min()!))
    }

    /// The zone frame on screen (its outer edge) in `shot`.
    private func zoneBox(_ shot: F.Shot, on size: SIMD2<Float>) throws -> CGRect {
        var xs: [Float] = [], ys: [Float] = []
        for (x, y) in [(-zoneEdge, zoneEdge), (zoneEdge, zoneEdge), (-zoneEdge, -zoneEdge), (zoneEdge, -zoneEdge)] {
            let s = try XCTUnwrap(shot.project([x, F.zoneY + y, 0], width: size.x, height: size.y))
            xs.append(s.x)
            ys.append(s.y)
        }
        return CGRect(x: CGFloat(xs.min()!), y: CGFloat(ys.min()!), width: CGFloat(xs.max()! - xs.min()!),
                      height: CGFloat(ys.max()! - ys.min()!))
    }

    // MARK: The batting shot (the strike-zone view)

    /// The batting shot is the view the owner asked for: behind the plate, centred and square on, looking straight
    /// out at the pitcher. It is the one shot exempt from the 35 degree minimum elevation; its field of view stays
    /// inside the tabletop grammar.
    ///
    /// At the toy scale it is the broadcast's strike-zone camera the owner asked for after the playtest: low at
    /// the catcher's own eye height just behind the plate, looking level out at the pitcher (under a degree
    /// down) through today's lens, so the catcher is put away (`SpoonBallFraming.hidesCatcher`) rather than
    /// looked over.
    func testTheBattingShotIsBehindThePlate() throws {
        let shot = F.batting
        if toy {
            XCTAssertLessThan(simd_distance(shot.eye, [0, 1.7, 3.6]), 1e-4)
            XCTAssertLessThan(simd_distance(shot.look, [0, 1.5, -20]), 1e-4)
            XCTAssertGreaterThan(shot.elevation, 0, "looking out, never up")
            XCTAssertLessThan(shot.elevation, 1, "level with the pitch")
        } else {
            XCTAssertEqual(shot.eye, [0, 16.2, 22])
            XCTAssertEqual(shot.look, [0, 7.3, 0])
            XCTAssertGreaterThan(shot.elevation, 21)
            XCTAssertLessThan(shot.elevation, 23, "about 22 degrees down (exempt from the 35 minimum)")
        }
        XCTAssertEqual(shot.fieldOfView, 42, accuracy: 1e-4)
        XCTAssertEqual(shot.azimuth, 0, accuracy: 0.01, "straight behind home")
        XCTAssertGreaterThan(shot.eye.z, F.catcherSpot.z + F.figureRadius, "behind the catcher")
        if toy {
            XCTAssertLessThan(shot.eye.y, F.catcherSpot.y + F.catcherHeight, "down at the catcher's eye height")
            XCTAssertTrue(F.hidesCatcher(eye: shot.eye), "so the catcher is put away")
        } else {
            XCTAssertGreaterThan(shot.eye.y, F.catcherSpot.y + F.catcherHeight, "above the catcher")
            XCTAssertFalse(F.hidesCatcher(eye: shot.eye), "looking down over the catcher")
        }
        for size in screens {
            let plate = try XCTUnwrap(shot.project([0, F.boardTop, 0], width: size.x, height: size.y))
            let mound = try XCTUnwrap(shot.project(F.world(B.fielderHomes[0], height: 0), width: size.x, height: size.y))
            XCTAssertEqual(plate.x, size.x / 2, accuracy: 1)
            XCTAssertEqual(mound.x, size.x / 2, accuracy: 1)
            XCTAssertLessThan(mound.y, plate.y)
        }
    }

    /// The strike zone (a cookie cutter standing on the plate) is upright, square to the camera, centred, at
    /// least 120 pt wide inside at the top on the smallest phone, and clear of every HUD element and control by a
    /// wide margin.
    func testTheZoneFrameIsBigCentredAndClearOfTheHUD() throws {
        if toy {
            // The fitted zone (knees to chest) at 0.4: where `SpoonBallProportions` puts it, not the camera.
            XCTAssertEqual(F.zoneScale, 0.4225, accuracy: 1e-4)
            XCTAssertEqual(F.zoneY, 1.4825, accuracy: 1e-4)
            XCTAssertGreaterThan(F.zoneY - F.zoneOuter, F.plateRimTop, "the cutter above the plate's rim")
        } else {
            XCTAssertEqual(F.zoneScale, 3.0)
            XCTAssertEqual(F.zoneY, 4.6)
            XCTAssertGreaterThan(F.zoneY - F.zoneOuter, F.plateRimTop, "the cutter stands on the plate's rim")
            XCTAssertLessThan(F.zoneY - F.zoneOuter - F.plateRimTop, 0.25)
        }
        XCTAssertEqual(2 * F.plateRadius, 2 * F.zoneScale, accuracy: 0.2, "the plate is as wide as the zone")
        for phone in phones {
            let size = phone.size
            let half = F.zoneScale
            let tl = try XCTUnwrap(F.batting.project([-half, F.zoneY + half, 0], width: size.x, height: size.y))
            let tr = try XCTUnwrap(F.batting.project([half, F.zoneY + half, 0], width: size.x, height: size.y))
            let bl = try XCTUnwrap(F.batting.project([-half, F.zoneY - half, 0], width: size.x, height: size.y))
            let br = try XCTUnwrap(F.batting.project([half, F.zoneY - half, 0], width: size.x, height: size.y))
            XCTAssertGreaterThanOrEqual(tr.x - tl.x, zoneInside.top, "wide on \(size)")
            XCTAssertGreaterThanOrEqual(br.x - bl.x, zoneInside.bottom, "wide on \(size)")
            XCTAssertEqual((tl.x + tr.x) / 2, size.x / 2, accuracy: 1, "centred on \(size)")
            XCTAssertEqual(tl.y, tr.y, accuracy: 0.01, "level")
            XCTAssertEqual(tl.x, bl.x, accuracy: 8, "upright: its sides lean in by only a few points")
            XCTAssertEqual(tl.x - bl.x, br.x - tr.x, accuracy: 0.01, "and evenly: it faces the camera")
            let zone = try zoneBox(F.batting, on: size)
            XCTAssertGreaterThanOrEqual(zone.height, zoneInside.tall, "tall on \(size)")
            XCTAssertEqual(Float(zone.midX), size.x / 2, accuracy: 1)
            XCTAssertGreaterThan(Float(zone.minY), 50, "below the top strip on \(size)")
            XCTAssertLessThan(Float(zone.maxY), phone.safeBottom)
            for (rect, what) in phone.battingHUD {
                XCTAssertFalse(zone.insetBy(dx: -40, dy: 0).intersects(rect), "the zone within 40 pt of the \(what) on \(size): \(zone)")
            }
        }
        // The numbers in the framing comment.
        let se = try zoneBox(F.batting, on: [667, 375])
        let pinned: [Float] = toy ? [270, 397, 149, 276] : [268, 399, 175, 292]
        XCTAssertEqual(Float(se.minX), pinned[0], accuracy: 4)
        XCTAssertEqual(Float(se.maxX), pinned[1], accuracy: 4)
        XCTAssertEqual(Float(se.minY), pinned[2], accuracy: 3)
        XCTAssertEqual(Float(se.maxY), pinned[3], accuracy: 3)
    }

    /// The pitcher is wholly on screen above the zone with board showing between their feet and the cutter's top
    /// bar, clear of the HUD, and smaller than the batter by distance alone. The second baseman and shortstop
    /// stand either side, not behind.
    ///
    /// At the toy scale the low strike-zone camera sees the pitcher through the cookie cutter instead, as a
    /// broadcast's does (`pitcherThroughTheZone`): the ball leaves the hand inside the frame the batter watches.
    func testThePitcherStandsClearAboveTheZone() throws {
        for phone in phones {
            let size = phone.size
            let zone = try zoneBox(F.batting, on: size)
            let mound = F.world(B.fielderHomes[0], height: moundTop)
            let pitcher = try silhouette(F.batting, feet: mound, on: size)
            let batter = try silhouette(F.batting, feet: F.batterSpot, on: size)
            if toy {
                XCTAssertEqual(try pitcherThroughTheZone(F.batting, on: phone), [])
            }
            for dx in [-F.figureRadius, 0, F.figureRadius] where !toy {
                let foot = try XCTUnwrap(F.batting.project(mound + [dx, 0, 0], width: size.x, height: size.y))
                XCTAssertLessThan(CGFloat(foot.y), zone.minY - 6, "the pitcher's feet above the cutter's top on \(size)")
            }
            XCTAssertGreaterThan(pitcher.minY, phone.layout.scoreboard.maxY + pitcherBelowTopRow,
                                 "the pitcher's top well below the top row on \(size)")
            XCTAssertEqual(Float(pitcher.midX), size.x / 2, accuracy: 1)
            XCTAssertLessThan(pitcher.height, batter.height * 0.62, "clearly smaller with distance on \(size)")
            XCTAssertGreaterThan(pitcher.height, toy ? 40 : 60, "and still a readable piece")
            for (rect, what) in phone.battingHUD {
                XCTAssertFalse(pitcher.intersects(rect), "the pitcher under the \(what) on \(size)")
            }
            for i in [3, 4] {
                let other = try silhouette(F.batting, feet: F.world(B.fielderHomes[i], height: F.boardTop), on: size)
                let gap = max(other.minX - pitcher.maxX, pitcher.minX - other.maxX)
                XCTAssertGreaterThanOrEqual(gap, 15, "fielder \(i) beside the pitcher, not behind, on \(size)")
            }
            // The centre fielder stands above the pitcher's head with cloth between (today's size: see
            // `centreFielderShows`).
            guard centreFielderShows else { continue }
            let centre = try XCTUnwrap(F.batting.project(F.world(B.fielderHomes[7], height: F.placematTop), width: size.x, height: size.y))
            XCTAssertLessThan(CGFloat(centre.y), pitcher.minY - 15, "on \(size)")
        }
    }

    /// The pitched ball comes straight at the camera: it stays on screen clear of the HUD all the way, only ever
    /// grows (11 pt or more at the release, 18 to 26 at the plate), and crosses the zone plane exactly where the
    /// pitch is aimed (the same spot the spoon ring is drawn at for that aim).
    func testThePitchComesAtTheCameraAndGrows() throws {
        XCTAssertEqual(F.plateBallScale, toy ? 0.64 : 0.5)
        for phone in phones {
            let size = phone.size
            let focal = size.y / 2 / tan(F.batting.fieldOfView / 2 * .pi / 180)
            var points: [(String, SIMD3<Float>)] = [("ball in hand", F.handSpot)]
            for pitch in drawnPitches {
                let name = "\(pitch.kind) \(pitch.x),\(pitch.y) \(pitch.grade?.title ?? "-")"
                // Back in the hand through the wind-up, then on into the mitt: on screen and clear of the HUD.
                for k in 0...8 {
                    points.append(("\(name) wind-up \(k)", SpoonBallPitchPath.drawn(pitch, at: B.windup * Double(k) / 8)))
                    let after = pitch.plateTime + SpoonBallPitchPath.catchSeconds(pitch) * Double(k) / 8
                    points.append(("\(name) into the mitt \(k)", SpoonBallPitchPath.drawn(pitch, at: after)))
                }
                // In flight it only ever comes nearer.
                var lastDepth = Float.infinity
                for k in 0...20 {
                    let t = B.windup + pitch.flight * Double(k) / 20
                    let p = SpoonBallPitchPath.drawn(pitch, at: t)
                    points.append(("\(name) at \(k)", p))
                    let (depth, _) = try XCTUnwrap(F.batting.depthAndPoint(p, width: size.x, height: size.y))
                    XCTAssertLessThan(depth, lastDepth, "always nearer: it only grows")
                    lastDepth = depth
                }
                // Where it crosses: the zone plane, at the pitch's own spot (or resting on the plate, for one in
                // the dirt), which is where a ring aimed there sits.
                let cross = SpoonBallPitchPath.drawn(pitch, at: pitch.plateTime)
                let trueY = F.zoneY + Float(pitch.y) * F.zoneScale
                XCTAssertEqual(cross, [Float(pitch.x) * F.zoneScale, SpoonBallPitchPath.floored(trueY), 0])
                XCTAssertGreaterThanOrEqual(cross.y, F.pitchFloor())
                if trueY >= F.pitchFloor() {
                    let onScreen = try XCTUnwrap(F.batting.project(cross, width: size.x, height: size.y))
                    let ring = try XCTUnwrap(F.batting.project(F.aimWorld(Vec2(pitch.x, pitch.y)), width: size.x, height: size.y))
                    XCTAssertEqual(simd_distance(onScreen, ring), 0, accuracy: ringCrossing,
                                   "the ring marks the crossing on \(size)")
                }
            }
            try check(F.batting, points, on: phone, avoiding: phone.battingHUD)
            let (plateDepth, _) = try XCTUnwrap(F.batting.depthAndPoint([0, F.zoneY, 0], width: size.x, height: size.y))
            let release = SpoonBallPitchPath.drawn(pitchKinds[0], at: B.windup)
            let (handDepth, _) = try XCTUnwrap(F.batting.depthAndPoint(release, width: size.x, height: size.y))
            XCTAssertGreaterThan(handDepth / plateDepth, 1.5, "it grows well over half as big again on the way in")
            let scale = F.ballScale(distance: plateDepth, behindPlate: 1)
            XCTAssertEqual(scale, F.plateBallScale)
            // As the scene draws it: never under the cameras' readable minimum.
            let minimum = F.ballMinimum(fieldOfView: F.batting.fieldOfView)
            func across(_ depth: Float) -> Float {
                2 * F.ballRadius * F.ballScale(distance: depth, behindPlate: 1, minimum: minimum) * focal / depth
            }
            let atPlate = across(plateDepth), inHand = across(handDepth)
            if toy {
                // A seventh of today's tomato, drawn at 0.64 of that (the most that keeps one resting on the plate
                // under the spoon's lowest line): bigger than the readable minimum it is held to at the release,
                // under a third of the fitted zone's inside.
                let readable = 2 * F.ballMinimumScreen * size.y
                XCTAssertGreaterThanOrEqual(inHand, readable * 0.999, "on \(size)")
                XCTAssertGreaterThan(atPlate, 1.1 * readable, "grows on the way in on \(size)")
                XCTAssertGreaterThan(atPlate, 10.5, "on \(size)")
                XCTAssertLessThan(atPlate, Float(try zoneBox(F.batting, on: size).width) / 3, "its crossing point reads on \(size)")
            } else {
                XCTAssertGreaterThan(atPlate, 18, "on \(size)")
                XCTAssertLessThan(atPlate, 26, "small enough that its crossing point reads on \(size)")
                XCTAssertGreaterThanOrEqual(inHand, 11, "on \(size)")
            }
        }
        XCTAssertEqual(F.ballScale(distance: 40, behindPlate: 0), 1, "true size in the other close shot")
        XCTAssertEqual(F.ballScale(distance: 153, behindPlate: 0), 1.5, accuracy: 1e-5, "the far boost still applies")
    }

    /// A pitch in the dirt is drawn resting on the plate, never sunk into it; no pitch a batter could call a
    /// strike by more than a sliver is moved.
    func testALowPitchRestsOnThePlate() {
        let floor = F.pitchFloor()
        XCTAssertEqual(floor, F.plateWellTop + F.ballRadius * F.plateBallScale, accuracy: 1e-6)
        for y in stride(from: -1.6, through: 1.6, by: 0.05) {
            for depth in [0.3, 0.7, 1.0, 1.2] {
                let p = F.drawnPitch(B.PitchPoint(x: 0.4, y: y, depth: depth, released: true))
                XCTAssertGreaterThanOrEqual(p.y, floor - 1e-5)
                if y >= -1.05 {
                    XCTAssertEqual(p.y, F.pitchWorld(B.PitchPoint(x: 0.4, y: y, depth: depth, released: true)).y, accuracy: 1e-5,
                                   "untouched at \(y)")
                }
            }
        }
        // At the bigger ball of the other shots the floor is higher, by the ball's radius.
        XCTAssertEqual(F.pitchFloor(ballScale: 1), F.plateWellTop + F.ballRadius, accuracy: 1e-6)
    }

    /// The batter is a supporting piece beside the plate on the third-base side: wholly in frame, right of the aim
    /// pad, well left of the zone, smaller in area than the zone's frame, and clear of the HUD; the catcher
    /// crouches straight behind the plate, its top under the zone and its shoulders on screen.
    ///
    /// At the toy scale the low strike-zone camera frames them as a broadcast's does: the batter the near piece
    /// at the left edge (`batterAtTheEdge`), and the catcher, whose place the camera takes, put away with the
    /// mitt (`catcherPutAway`), so neither covers the zone.
    func testTheBatterAndTheCatcherStandClearOfTheZone() throws {
        XCTAssertEqual(F.batterSpot.x, toy ? -1.589 : -8.0, accuracy: toy ? 1e-3 : 1e-5, "the third-base side")
        XCTAssertEqual(F.catcherSpot.x, 0, "straight behind the plate")
        XCTAssertEqual(F.catcherSpot.z, SpoonBallProportions.person(5.5), accuracy: 1e-5)
        XCTAssertEqual(F.catcherHeight, SpoonBallProportions.person(3.3), accuracy: 1e-4)
        if toy {
            for phone in phones {
                XCTAssertEqual(try batterAtTheEdge(F.batting, on: phone), [])
            }
            XCTAssertEqual(catcherPutAway(F.batting), [])
            return
        }
        for phone in phones {
            let size = phone.size
            let zone = try zoneBox(F.batting, on: size)
            for shuffle in [Float(-0.2), 0, 0.2].map({ SpoonBallProportions.person($0) }) {
                let batter = try silhouette(F.batting, feet: F.batterSpot + [shuffle, 0, 0], on: size)
                XCTAssertLessThan(batter.maxX, zone.minX - (toy ? 12 : 30), "the batter well left of the zone on \(size)")
                XCTAssertGreaterThan(batter.minX, phone.layout.aimPad.maxX + 8, "right of the aim pad on \(size)")
                XCTAssertGreaterThan(batter.minY, 50)
                XCTAssertLessThan(Float(batter.maxY), phone.safeBottom - 2, "feet above the bottom edge and the home bar on \(size)")
                XCTAssertTrue(batterSupports(batter, zone), "a supporting piece on \(size)")
                for (rect, what) in phone.battingHUD {
                    XCTAssertFalse(batter.intersects(rect), "the batter under the \(what) on \(size): \(batter)")
                }
            }
            let batter = try silhouette(F.batting, feet: F.batterSpot, on: size)
            let catcher = try silhouette(F.batting, feet: F.catcherSpot, height: F.catcherHeight, on: size)
            XCTAssertGreaterThan(catcher.minY, zone.maxY + 6, "all of the catcher under the zone on \(size)")
            let cap = try XCTUnwrap(F.batting.project(F.catcherSpot + [0, F.catcherHeight, 0], width: size.x, height: size.y))
            XCTAssertGreaterThan(CGFloat(cap.y), zone.maxY + 15, "the middle of the catcher's cap well under the zone on \(size)")
            XCTAssertLessThan(cap.y, phone.safeBottom - 30, "and well on screen on \(size)")
            XCTAssertEqual(Float(catcher.midX), size.x / 2, accuracy: 1, "bottom centre")
            // At the toy scale the fitted batter stands in close (`batterSpot`): the boxes round the batter's foot
            // ring and the catcher's shoulders may meet at their corners, by no more than 6 pt across.
            XCTAssertTrue(!catcher.intersects(batter) || toy && catcher.intersection(batter).width <= 6, "on \(size)")
            for (rect, what) in phone.battingHUD {
                XCTAssertFalse(catcher.intersects(rect), "the catcher under the \(what) on \(size): \(catcher)")
            }
            // Cap and shoulders show: the shoulders are above the bottom of the safe area.
            for point in catcherShoulders {
                let shoulder = try XCTUnwrap(F.batting.project(point, width: size.x, height: size.y))
                XCTAssertLessThan(shoulder.y, phone.safeBottom, "the catcher's shoulders on \(size)")
            }
            // A strike's last stretch (the final fifth of its flight, to the bottom of the zone) stays above
            // the catcher's top.
            let edge = 1 + B.ballRadius
            for (x, y) in [(-edge, -edge), (0, -edge), (edge, -edge)] {
                let pitch = B.PitchRecord(number: 1, kind: .sizzler, x: x, y: y, aimX: x, aimY: y)
                XCTAssertTrue(pitch.isStrike)
                for k in 8...10 {
                    let p = SpoonBallPitchPath.drawn(pitch, at: B.windup + pitch.flight * Double(k) / 10)
                    let s = try XCTUnwrap(F.batting.project(p, width: size.x, height: size.y))
                    XCTAssertLessThan(CGFloat(s.y), catcher.minY, "a low strike at \(k) behind the catcher on \(size)")
                }
            }
        }
    }

    /// The catcher's oven mitt rests beside the plate and slides under the pitch: wherever it is, it projects
    /// wholly below the zone's inner bottom edge (it never covers a strike), and at rest it is clear of the call
    /// slot and the Swing disc.
    ///
    /// At the toy scale the batting shot puts the catcher and the mitt away (`catcherPutAway`), so the mitt can't
    /// cover a strike there; the pitching shot's part still holds.
    func testTheMittNeverCoversAStrike() throws {
        let reach = SpoonBallProportions.person(2.6)
        XCTAssertEqual(F.mittCatch(9), F.mittCatch(reach), "clamped beside the plate")
        XCTAssertEqual(F.mittCatch(-9).x, -reach)
        if toy { XCTAssertEqual(catcherPutAway(F.batting), []) }
        for phone in phones where !toy {
            let size = phone.size
            let bottom = try XCTUnwrap(F.batting.project([0, F.zoneY - F.zoneScale, 0], width: size.x, height: size.y)).y
            for spot in mittSpots {
                for (dx, dy) in [(-F.mittHalf.x, F.mittHalf.y), (F.mittHalf.x, F.mittHalf.y), (0, F.mittHalf.y)] {
                    let top = try XCTUnwrap(F.batting.project(spot + [dx, dy, 0], width: size.x, height: size.y))
                    XCTAssertGreaterThan(top.y, bottom, "the mitt at \(spot) over the zone on \(size)")
                }
            }
            for (dx, dy) in [(-F.mittHalf.x, F.mittHalf.y), (F.mittHalf.x, F.mittHalf.y), (F.mittHalf.x, -F.mittHalf.y)] {
                let p = try XCTUnwrap(F.batting.project(F.mittRest + [dx, dy, 0], width: size.x, height: size.y))
                let point = CGPoint(x: CGFloat(p.x), y: CGFloat(p.y))
                XCTAssertFalse(phone.layout.callSlot.contains(point), "on \(size)")
                XCTAssertFalse(phone.layout.swingDisc.contains(point), "on \(size)")
            }
        }
        for phone in phones {
            let size = phone.size
            // In the pitching shot it rests between the frame and the catcher's top, left of the pad.
            let zone = try zoneBox(F.pitching, on: size)
            let catcher = try silhouette(F.pitching, feet: F.catcherSpot, height: F.catcherHeight, on: size)
            let rest = try XCTUnwrap(F.pitching.project(F.mittRest, width: size.x, height: size.y))
            XCTAssertGreaterThan(CGFloat(rest.y), zone.maxY, "on \(size)")
            XCTAssertLessThan(CGFloat(rest.y), catcher.maxY, "on \(size)")
            XCTAssertLessThan(CGFloat(rest.x), phone.pad.minX, "on \(size)")
        }
    }

    /// The batter shuffles a little with the aim, inside the flour box, which sits inside the board's juice groove.
    /// (The spoon itself is rigid and posed by `SpoonBallSwing`: `BaseballSwingTests`.)
    func testTheBatterShufflesInsideTheBox() {
        let limit = B.batLimit
        for (x, y) in [(0.0, 0.0), (-limit, -limit), (limit, -limit), (-limit, limit), (limit, limit), (0.3, -0.7)] {
            XCTAssertLessThanOrEqual(abs(F.batterShuffle(aim: Vec2(x, y))), 0.2)
        }
        XCTAssertEqual(F.batterShuffle(aim: .zero), 0)
        // The hands (the spoon's pivot) are behind the ring and its dot.
        XCTAssertLessThan(F.spoonHandsZ, F.aimWorld(.zero).z)
        // The batter's box holds the shuffle and sits inside the board's juice groove.
        for (dx, dz) in [(-F.boxHalf.x, -F.boxHalf.y), (F.boxHalf.x, -F.boxHalf.y), (-F.boxHalf.x, F.boxHalf.y), (F.boxHalf.x, F.boxHalf.y)] {
            XCTAssertTrue(F.isOnBoard(x: F.batterSpot.x + dx, z: F.batterSpot.z + dz, side: F.grooveSide), "box corner \(dx), \(dz)")
        }
        XCTAssertLessThan(0.2 + F.figureRadius, F.boxHalf.x)
    }

    /// The spoon ring faces the camera on the zone plane, with a line of at least 2 pt and a centre mark, wholly
    /// on screen wherever it can be aimed, and over its whole range (at its biggest, a tap's ring) clear of the
    /// aim pad, the Swing disc, the call slot and the top row.
    func testTheSpoonRingReadsAndStaysClearOfTheControls() throws {
        let limit = B.batLimit
        XCTAssertEqual(B.reachWidth, 0.5)
        XCTAssertEqual(B.reachHeight, 0.45)
        for phone in phones {
            let size = phone.size
            let focal = size.y / 2 / tan(F.batting.fieldOfView / 2 * .pi / 180)
            let (depth, _) = try XCTUnwrap(F.batting.depthAndPoint(F.aimWorld(.zero), width: size.x, height: size.y))
            // `SpoonBallScene` draws the ring's butter line 0.14 of its radii wide and its centre dot 0.44 across, on
            // either level (Pro's ring is smaller).
            XCTAssertGreaterThanOrEqual(0.44 * focal / depth, 8, "the centre mark on \(size)")
            for difficulty in SpoonBallDifficulty.allCases {
                let smallest = F.aimRadii(power: 1, difficulty: difficulty)
                XCTAssertGreaterThanOrEqual(0.14 * smallest.y * focal / depth, 2 * zoneShare, "the line on \(size), \(difficulty)")
                XCTAssertGreaterThan(2 * smallest.x * focal / depth, 44 * zoneShare, "the ring itself, fully loaded, on \(size), \(difficulty)")
                // The Perfect oval inside it (drawn at its true size, `perfectOvalRadius`) is still a clear target.
                let oval = 2 * F.perfectOvalRadius(difficulty) * smallest.x * focal / depth
                XCTAssertGreaterThan(oval, 18 * zoneShare, "on \(size), \(difficulty)")
            }
            let biggest = F.aimRadii(power: B.minimumSwingPower, difficulty: .easy)
            var anywhere: [(String, SIMD3<Float>)] = []
            for (ax, ay) in [(-limit, limit), (limit, limit), (-limit, -limit), (limit, -limit), (0, limit), (0, -limit),
                             (-limit, 0), (limit, 0), (0, 0)] {
                let c = F.aimWorld(Vec2(ax, ay))
                anywhere.append(("spoon ring's middle at \(ax), \(ay)", c))
                for k in 0..<24 {
                    let a = Float(k) / 24 * 2 * .pi
                    anywhere.append(("spoon ring at \(ax), \(ay)", c + [biggest.x * cos(a), biggest.y * sin(a), 0]))
                }
            }
            let slot = phone.layout.callSlot.insetBy(dx: phone.inset == 0 ? -4 : 0, dy: 0)
            for (name, p) in anywhere {
                let s = try XCTUnwrap(F.batting.project(p, width: size.x, height: size.y), name)
                XCTAssertTrue(s.x > phone.inset + 4 && s.x < size.x - phone.inset - 4 && s.y > 4 && s.y < phone.safeBottom - 4,
                              "\(name) off the screen at \(s) on \(size)")
                let point = CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
                for (rect, what) in phone.battingTop + [(phone.layout.aimPad, "aim pad"), (phone.layout.aimLabel, "aim label"),
                                                        (phone.layout.swingDisc, "Swing disc"), (slot, "call slot")] {
                    XCTAssertFalse(rect.contains(point), "\(name) under the \(what) at \(s) on \(size)")
                }
            }
        }
    }

    /// The batter's read: a ring on the zone plane round the ball whose inner edge is exactly on the ball's drawn
    /// edge as the ball crosses, at least three times it when it appears a third of the way in, and only ever
    /// closes.
    func testTheClosingRingMeetsTheBall() throws {
        let ball = F.ballRadius * F.plateBallScale
        XCTAssertEqual(F.closingRingRadius(depth: 1) * F.closingRingInner, ball, accuracy: 1e-6)
        XCTAssertEqual(F.closingRingRadius(depth: 1.2) * F.closingRingInner, ball, accuracy: 1e-6,
                       "it stays closed after")
        XCTAssertGreaterThanOrEqual(F.closingRingRadius(depth: F.closingRingFrom), 3 * ball)
        var last = Float.infinity
        for k in 0...20 {
            let r = F.closingRingRadius(depth: F.closingRingFrom + (1 - F.closingRingFrom) * Double(k) / 20)
            XCTAssertLessThanOrEqual(r, last)
            last = r
        }
        XCTAssertEqual(F.closingRingOpacity(depth: F.closingRingFrom), 0.75, accuracy: 1e-6)
        XCTAssertEqual(F.closingRingOpacity(depth: 1), 1, accuracy: 1e-6)
        XCTAssertEqual(F.ringRadius(closure: 0, base: 2.6), 2.6 * (1 + F.ringSpread), accuracy: 1e-5, "the glove ring")
        let pitch = B.PitchRecord(number: 1, kind: .sizzler, x: 0, y: 0, aimX: 0, aimY: 0)
        XCTAssertEqual(B.ringClosure(pitch, at: pitch.plateTime), 1, accuracy: 1e-9)
        XCTAssertEqual(B.ringClosure(pitch, at: B.windup), 0, accuracy: 1e-9)
        // Open, it is a clear ring on the smallest phone, and its line (0.22 of its radius) is over 2 pt closed.
        let size: SIMD2<Float> = [667, 375]
        let focal = size.y / 2 / tan(F.batting.fieldOfView / 2 * .pi / 180)
        let (depth, _) = try XCTUnwrap(F.batting.depthAndPoint([0, F.zoneY, 0], width: size.x, height: size.y))
        XCTAssertGreaterThan(2 * F.closingRingRadius(depth: F.closingRingFrom) * focal / depth, 60 * zoneShare)
        XCTAssertGreaterThan(0.22 * ball * focal / depth, 2 * zoneShare)
    }

    /// "Ring closed" is the Perfect moment, as the batting camera sees it: the ring's inner edge stays off the
    /// drawn ball's edge (the ball looms over the last quarter-second) until the ball crosses the plate, then sits
    /// on it, and the gap closes at a steady rate. (The ring that closed to the ball's size met its edge 28 to 48
    /// ms early on the SE.)
    func testTheClosingRingShutsAsTheBallCrosses() throws {
        let size: SIMD2<Float> = [667, 375]
        let shot = F.batting
        let focal = size.y / 2 / tan(shot.fieldOfView / 2 * .pi / 180)
        let minimum = F.ballMinimum(fieldOfView: shot.fieldOfView)
        for kind in B.PitchKind.allCases {
            for grade in [B.PitchGrade.perfect, nil, .hanging] {
                var pitch = B.PitchRecord(number: 1, kind: kind, x: 0.3, y: -0.2, aimX: 0, aimY: 0)
                pitch.grade = grade
                var gaps: [Float] = []
                for k in 0...40 {
                    let c = F.closingRingFrom + (1 - F.closingRingFrom) * Double(k) / 40
                    let ball = SpoonBallPitchPath.drawn(pitch, at: B.windup + c * pitch.flight)
                    let (depth, _) = try XCTUnwrap(shot.depthAndPoint(ball, width: size.x, height: size.y))
                    let scale = F.ballScale(distance: simd_distance(ball, shot.eye), behindPlate: 1, minimum: minimum)
                    let ballOnScreen = F.ballRadius * scale * focal / depth
                    // The ring stands on the zone plane where the line from the eye through the ball meets it.
                    let along = (0.14 - shot.eye.z) / (ball - shot.eye).z
                    let ring = F.closingRingRadius(depth: c, ball: F.ballRadius * scale * along) * focal / (depth * along)
                    gaps.append(ring * F.closingRingInner - ballOnScreen)
                }
                let name = "\(kind) \(grade.map { "\($0)" } ?? "-")"
                for k in 0..<40 { XCTAssertGreaterThan(gaps[k], 0, "\(name): shut early at \(k)/40") }
                XCTAssertEqual(gaps[40], 0, accuracy: 0.05, "\(name): on the ball's edge as it crosses")
                // Steady: each step closes it by the same amount (to a tenth of a point).
                let step = gaps[0] / 40
                for k in 1...40 { XCTAssertEqual(gaps[k - 1] - gaps[k], step, accuracy: 0.1, name) }
            }
        }
    }

    /// The zone lights up at the moment: full inside the Perfect band, warming just before, gone soon after.
    func testTheZoneGlowsAtTheMoment() {
        for flight in [0.72, 1.0, 1.4] {
            let perfect = B.timingWindow(flight: flight, difficulty: .easy) * B.perfectFraction
            XCTAssertEqual(F.zoneGlow(closure: 1, flight: flight, difficulty: .easy), 1)
            XCTAssertEqual(F.zoneGlow(closure: 1 + 0.9 * perfect / flight, flight: flight, difficulty: .easy), 1)
            XCTAssertEqual(F.zoneGlow(closure: 1 - 0.9 * perfect / flight, flight: flight, difficulty: .easy), 1)
            XCTAssertEqual(F.zoneGlow(closure: 0.5, flight: flight, difficulty: .easy), 0, "nothing early in the flight")
            XCTAssertEqual(F.zoneGlow(closure: 1 + 0.5 / flight, flight: flight, difficulty: .easy), 0, "gone after")
            let before = 1 - (perfect + 0.12) / flight
            XCTAssertGreaterThan(F.zoneGlow(closure: before, flight: flight, difficulty: .easy), 0, "warming up")
            XCTAssertLessThan(F.zoneGlow(closure: before, flight: flight, difficulty: .easy), 0.6, "but clearly not yet")
        }
    }

    /// The whole field is in the picture under the top row: every fielder, every base and a runner leading off
    /// each one is clear of every HUD rectangle and control.
    ///
    /// At the toy scale the low strike-zone camera looks level along the pitch, so only the middle of the field
    /// is in the picture, as in a broadcast's (`middleOfTheFieldProblems`); the scoreboard's little diamond shows
    /// who is on base.
    func testTheWholeFieldSitsClearOfTheBattingHUD() throws {
        if toy {
            for phone in phones { XCTAssertEqual(try middleOfTheFieldProblems(F.batting, on: phone), []) }
            return
        }
        for phone in phones {
            let size = phone.size
            for (i, home) in B.fielderHomes.enumerated() where i > 1 {
                let box = try silhouette(F.batting, feet: F.world(home, height: i >= 6 ? F.placematTop : F.boardTop), on: size)
                XCTAssertGreaterThan(box.minY, phone.layout.turnStrip.maxY + 2, "fielder \(i) below the turn strip on \(size)")
                XCTAssertGreaterThan(Float(box.minX), phone.inset + 4, "fielder \(i) on \(size)")
                XCTAssertLessThan(Float(box.maxX), size.x - phone.inset - 4, "fielder \(i) on \(size)")
                for (rect, what) in phone.battingHUD {
                    XCTAssertFalse(box.intersects(rect), "fielder \(i) under the \(what) on \(size): \(box)")
                }
            }
            for base in 1...3 {
                let spot = F.world(B.basePath(Double(base) + B.leadOff(base: base)), height: F.boardTop)
                let box = try silhouette(F.batting, feet: spot, on: size)
                XCTAssertGreaterThan(box.minY, 36, "runner on \(base) on \(size)")
                for (rect, what) in phone.battingHUD {
                    XCTAssertFalse(box.intersects(rect), "runner on \(base) under the \(what) on \(size): \(box)")
                }
                // The base's plate itself, round its rim.
                let centre = fieldPoint(B.basePosition(base), F.boardTop + SpoonBallPieces.baseRimTop)
                let r = SpoonBallPieces.baseRadius
                for (dx, dz) in [(r, Float(0)), (-r, 0), (0, r), (0, -r)] {
                    let s = try XCTUnwrap(F.batting.project(centre + [dx, 0, dz], width: size.x, height: size.y))
                    let point = CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
                    for (rect, what) in phone.layout.battingHUD {
                        XCTAssertFalse(rect.contains(point), "base \(base) under the \(what) at \(s) on \(size)")
                    }
                }
            }
            try check(F.batting, [("plate", [0, F.boardTop, 0])], on: phone, avoiding: phone.battingHUD)
        }
    }

    /// The middle of the field in the low strike-zone shot (the toy scale), each failure as a problem found: the
    /// pitcher, the second baseman, the shortstop and the plate on screen, under the turn strip and clear of the
    /// controls (the call slot, which only holds the call once the pitch is in, may touch the corner of a middle
    /// infielder's foot ring by 4 pt); the corner infielders, the outfielders and the runners leading off are at
    /// the picture's edges or out of it, never under the top row; and the bases' plates never under the top row
    /// or the aim pad.
    private func middleOfTheFieldProblems(_ shot: F.Shot, on phone: Screen) throws -> [String] {
        let size = phone.size
        var problems: [String] = []
        func need(_ ok: Bool, _ what: @autoclosure () -> String) { if !ok { problems.append("\(what()) on \(size)") } }
        let screen = CGRect(x: CGFloat(phone.inset), y: 0, width: CGFloat(size.x - 2 * phone.inset), height: CGFloat(size.y))
        let top = phone.battingTop
        let controls = phone.battingHUD.filter { !["chrome", "turn strip", "scoreboard"].contains($0.1) }
        for i in [0, 3, 4] {
            let height = i == 0 ? moundTop : F.boardTop
            let box = try silhouette(shot, feet: F.world(B.fielderHomes[i], height: height), on: size)
            need(screen.contains(box), "fielder \(i) \(box) on screen")
            need(box.minY > phone.layout.turnStrip.maxY + 2, "fielder \(i) below the turn strip")
            for (rect, what) in top + controls where box.intersects(rect) {
                let overlap = box.intersection(rect)
                need(what == "call slot" && overlap.width <= 4 && overlap.height <= 4, "fielder \(i) \(box) under the \(what)")
            }
        }
        var others: [(String, CGRect)] = []
        for i in [2, 5, 6, 7, 8] {
            let feet = F.world(B.fielderHomes[i], height: i >= 6 ? F.placematTop : F.boardTop)
            others.append(("fielder \(i)", try silhouette(shot, feet: feet, on: size)))
        }
        for base in 1...3 {
            let spot = F.world(B.basePath(Double(base) + B.leadOff(base: base)), height: F.boardTop)
            others.append(("runner on \(base)", try silhouette(shot, feet: spot, on: size)))
        }
        for (what, box) in others {
            for (rect, name) in top where box.intersects(rect) { problems.append("\(what) \(box) under the \(name) on \(size)") }
        }
        for base in 1...3 {
            let centre = fieldPoint(B.basePosition(base), F.boardTop + SpoonBallPieces.baseRimTop)
            let r = SpoonBallPieces.baseRadius
            for (dx, dz) in [(r, Float(0)), (-r, 0), (0, r), (0, -r)] {
                let s = try XCTUnwrap(shot.project(centre + [dx, 0, dz], width: size.x, height: size.y))
                let point = CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
                for (rect, what) in top + [(phone.layout.aimPad, "aim pad")] where rect.contains(point) {
                    problems.append("base \(base) under the \(what) at \(s) on \(size)")
                }
            }
        }
        return problems
    }

    /// The outfield wall (a bar of chocolate) from the batting shot: its top edge is below the top row wherever it
    /// is on screen and above every outfielder's feet; the tiled back wall's foot is just above it, so the band
    /// behind the HUD is tile and nothing above the first courses is ever seen.
    func testTheWallEndsJustUnderTheTopRow() throws {
        XCTAssertEqual(Double(F.wallRadius) - Double(F.wallDepth) / 2, B.fenceDistance, accuracy: 1e-6, "its inner face is the rules' fence")
        // Lower than a piece at today's size; the wall is the field's, so at the toy scale it is nearly two
        // figures tall.
        XCTAssertLessThan(F.wallHeight, toy ? 2 * F.figureHeight : F.figureHeight, "lower than a piece")
        let top = F.placematTop + F.wallHeight
        for phone in phones {
            let size = phone.size
            var feet = Float.infinity
            for i in 6...8 {
                let s = try XCTUnwrap(F.batting.project(F.world(B.fielderHomes[i], height: F.placematTop), width: size.x, height: size.y))
                feet = min(feet, s.y)
            }
            for degrees in [-30.0, -15, 0, 15, 30] {
                let s = try XCTUnwrap(F.batting.project(F.world(B.polar(Double(F.wallRadius), degrees), height: top), width: size.x, height: size.y))
                let point = CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
                for (rect, what) in phone.battingTop {
                    XCTAssertFalse(rect.contains(point), "the wall's top at \(degrees) under the \(what) at \(s) on \(size)")
                }
                XCTAssertGreaterThan(s.y, Float(phone.layout.turnStrip.maxY), "below the turn strip on \(size)")
                XCTAssertLessThan(s.y, feet, "above the outfielders' feet on \(size)")
            }
            // At the toy scale the camera looks level from the catcher's eye height, so the back wall's foot is
            // about the picture's middle (the horizon) and the top edge meets it far higher up: still plain tile
            // (the kit's wall is 165 tall, `KitchenRoomPlan.Size.wallHeight`, with nothing on it), so it is the
            // wall's own top that stays over the top edge.
            let foot = try XCTUnwrap(F.batting.project([0, 0, F.backWallZ], width: size.x, height: size.y))
            XCTAssertGreaterThan(foot.y, toy ? size.y * 0.4 : 30, "on \(size)")
            XCTAssertLessThan(foot.y, toy ? size.y * 0.6 : 45, "on \(size)")
            let courses: Float = toy ? 165 : 13
            let up = try XCTUnwrap(F.batting.project([0, courses, F.backWallZ], width: size.x, height: size.y))
            XCTAssertLessThanOrEqual(up.y, 0, "\(courses) up the wall is over the top edge on \(size): nothing but tile shows")
            // The foul-pole crocks: off screen on the smallest phone; in the margins beside the HUD on the wide one.
            for side in [-1.0, 1.0] {
                let base = F.world(B.polar(F.poleDistance, 45 * side), height: F.placematTop)
                for (dx, dy) in [(Float(-3.2), Float(0)), (3.2, 0), (-3.2, F.poleHeight), (3.2, F.poleHeight)] {
                    let s = try XCTUnwrap(F.batting.project(base + [dx, dy, 0], width: size.x, height: size.y))
                    if phone.inset == 0 {
                        XCTAssertTrue(s.x < 0 || s.x > size.x, "a crock on screen at \(s) on \(size)")
                    } else {
                        let point = CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
                        XCTAssertFalse(phone.layout.scoreboard.contains(point), "a crock under the scoreboard on \(size)")
                        XCTAssertFalse(phone.layout.chrome.contains(point), "a crock under the chrome on \(size)")
                    }
                }
            }
            // The bowl of lemons and the kettle are out of this picture.
            for prop in [SIMD3<Float>(-98, 6, -50), SIMD3<Float>(100, 10, -72)] {
                for dx in [Float(-14), 14] {
                    let s = try XCTUnwrap(F.batting.project(prop + [dx, 0, 0], width: size.x, height: size.y))
                    XCTAssertTrue(s.x < 0 || s.x > size.x, "a prop on screen at \(s) on \(size)")
                }
            }
        }
    }

    /// The pad and the Swing disc lie inside the safe area, close to their corners and big enough for a thumb;
    /// the layout's rectangles are the ones in its comment; and nothing in it overlaps anything else.
    func testTheBattingControlsSitInTheirCorners() {
        for phone in phones {
            let l = phone.layout
            let safe = CGRect(x: l.leading, y: 0, width: l.size.width - l.leading - l.trailing, height: l.size.height - l.bottom)
            XCTAssertTrue(safe.contains(l.aimPad) && safe.contains(l.swingDisc) && safe.contains(l.callSlot) && safe.contains(l.aimLabel))
            XCTAssertLessThanOrEqual(l.aimPad.minX - safe.minX, 12)
            XCTAssertLessThanOrEqual(safe.maxY - l.aimPad.maxY, 12)
            XCTAssertLessThanOrEqual(safe.maxX - l.swingDisc.maxX, 12)
            XCTAssertLessThanOrEqual(safe.maxY - l.swingDisc.maxY, 12)
            XCTAssertGreaterThanOrEqual(l.aimPad.width, 44)
            XCTAssertGreaterThanOrEqual(l.swingDisc.width, 44)
            let all = l.battingHUD
            for i in all.indices {
                for j in all.indices where j > i {
                    XCTAssertFalse(all[i].rect.intersects(all[j].rect), "\(all[i].name) over \(all[j].name) on \(phone.size)")
                }
            }
        }
        let se = phones[0].layout, wide = phones[1].layout
        XCTAssertEqual(se.chrome, CGRect(x: 0, y: 0, width: 92, height: 48))
        XCTAssertEqual(se.turnStrip, CGRect(x: 141, y: 4, width: 330, height: 30))
        XCTAssertEqual(se.scoreboard, CGRect(x: 479, y: 4, width: 176, height: 42))
        XCTAssertEqual(se.aimPad, CGRect(x: 12, y: 261, width: 104, height: 104))
        // The kit's "Aim" hint pill (40 tall), where the pitching stick's sits (`SpoonBallPitchingLayout.aimHint`).
        XCTAssertEqual(se.aimLabel, CGRect(x: 12, y: 211, width: 92, height: 40), "10 pt clear of the stick")
        XCTAssertEqual(se.aimLabel, SpoonBallPitchingLayout(size: CGSize(width: 667, height: 375)).aimHint)
        XCTAssertEqual(se.callSlot, CGRect(x: 475, y: 197, width: 180, height: 60))
        XCTAssertEqual(se.swingDisc, CGRect(x: 551, y: 259, width: 108, height: 108))
        XCTAssertEqual(wide.chrome.minX, 59)
        XCTAssertEqual(wide.turnStrip.minX, 267)
        XCTAssertEqual(wide.scoreboard.minX, 605)
        XCTAssertEqual(wide.aimPad, CGRect(x: 71, y: 258, width: 104, height: 104))
        XCTAssertEqual(wide.callSlot, CGRect(x: 601, y: 194, width: 180, height: 60))
        XCTAssertEqual(wide.swingDisc, CGRect(x: 677, y: 256, width: 108, height: 108))
    }

    // MARK: The set

    /// Everything stands on the surface the scene says: the infielders, the bases and the batter's box on the
    /// bread board, the outfielders on the cloth; the cloth's near edges run 14.1 outside the foul lines, and the
    /// wall and the foul poles stand on it.
    func testTheFieldIsABoardOnACloth() {
        for (i, home) in B.fielderHomes.enumerated() {
            let w = F.world(home, height: 0)
            XCTAssertEqual(F.isOnBoard(x: w.x, z: w.z), i < 6, "fielder \(i)")
            XCTAssertTrue(i < 6 || F.isOnCloth(x: w.x, z: w.z), "fielder \(i) on the cloth")
        }
        for base in 0...3 {
            let w = F.world(B.basePosition(base), height: 0)
            XCTAssertTrue(F.isOnBoard(x: w.x, z: w.z, side: F.grooveSide - 4.4), "base \(base) inside the groove")
        }
        XCTAssertEqual(F.boardSide, 52)
        XCTAssertLessThan(F.grooveSide, F.boardSide)
        // The cloth's near edges: |x| + |z - centre| = half-diagonal. Along a foul line (x = t, z = -t) that is
        // never reached on the near side; the edge parallel to it is 14.1 away.
        let halfDiagonal = F.clothSide / 2 * Float(2).squareRoot()
        XCTAssertEqual((halfDiagonal + F.clothCentreZ) / Float(2).squareRoot(), 14.1, accuracy: 0.1)
        for degrees in stride(from: -45.0, through: 45.0, by: 5) {
            let outer = F.world(B.polar(Double(F.wallRadius + F.wallDepth / 2), degrees), height: 0)
            XCTAssertTrue(F.isOnCloth(x: outer.x, z: outer.z), "the wall at \(degrees) on the cloth")
        }
        for degrees in [-45.0, 45.0] {
            let pole = F.world(B.polar(F.poleDistance, degrees), height: 0)
            XCTAssertTrue(F.isOnCloth(x: pole.x, z: pole.z))
        }
        XCTAssertFalse(F.isOnCloth(x: -98, z: -50), "the bowl of lemons is beside the cloth")
        XCTAssertFalse(F.isOnCloth(x: 100, z: -72), "the kettle is beside the cloth")
        XCTAssertTrue(F.isOnCloth(x: -16, z: -124) && F.isOnCloth(x: 18, z: -128), "the loaf and the towel are on it")
        XCTAssertGreaterThan(simd_length(SIMD2<Float>(-16, -124)), F.wallRadius + 10, "beyond the wall")
        // The wall's sixteen panels cover the fair arc, and a ball's bearing picks the panel it flies over.
        XCTAssertEqual(F.wallPanels, 16)
        XCTAssertEqual(F.wallBearing(panel: 0), -45 + 90.0 / 32, accuracy: 1e-9)
        XCTAssertEqual(F.wallBearing(panel: 15), 45 - 90.0 / 32, accuracy: 1e-9)
        for index in 0..<F.wallPanels { XCTAssertEqual(F.wallPanel(forBearing: F.wallBearing(panel: index)), index) }
        XCTAssertEqual(F.wallPanel(forBearing: -60), 0)
        XCTAssertEqual(F.wallPanel(forBearing: 60), 15)
        XCTAssertGreaterThanOrEqual(F.wallPanelWidth, 2 * Float(B.fenceDistance) * tan(.pi / 4 / Float(F.wallPanels)), "no gaps between panels")
    }

    // MARK: The pitching shot (the pitcher's own phone)

    /// The pitching shot is today's way out of the pitcher's view at contact. At the toy scale no phone uses it:
    /// every phone, the pitcher's included, cuts at contact straight onto the play (`SpoonBallFraming.cutsAtContact`,
    /// `testEveryPhoneCutsStraightOntoThePlayAtTheToyScale`), so its own checks are today's alone.
    func skipThePitchingShotAtTheToyScale() throws {
        try XCTSkipIf(toy, "the pitching shot is not used at the toy scale (every phone cuts straight onto the play)")
    }

    /// The pitching shot is centred and square on from raised behind the plate, inside the tabletop grammar.
    func testThePitchingShotIsRaisedBehindThePlate() throws {
        try skipThePitchingShotAtTheToyScale()
        let shot = F.pitching
        XCTAssertGreaterThanOrEqual(shot.fieldOfView, 38)
        XCTAssertLessThanOrEqual(shot.fieldOfView, 45)
        XCTAssertGreaterThanOrEqual(shot.elevation, 35)
        XCTAssertLessThanOrEqual(shot.elevation, 55)
        XCTAssertEqual(shot.elevation, 42.6, accuracy: 0.3)
        XCTAssertEqual(shot.azimuth, 0, accuracy: 0.01, "straight behind home")
        XCTAssertEqual(shot.eye.x, 0)
        XCTAssertEqual(shot.look.x, 0)
        XCTAssertGreaterThan(shot.eye.z, 0, "behind the plate")
        for size in screens {
            let plate = try XCTUnwrap(shot.project([0, F.boardTop, 0], width: size.x, height: size.y))
            let mound = try XCTUnwrap(shot.project(F.world(B.fielderHomes[0], height: 0), width: size.x, height: size.y))
            XCTAssertEqual(plate.x, size.x / 2, accuracy: 1)
            XCTAssertEqual(mound.x, size.x / 2, accuracy: 1)
            XCTAssertLessThan(mound.y, plate.y)
        }
    }

    /// The catcher crouches behind the plate in the pitcher's view and in the field shot too: below the zone
    /// frame (never over it), wholly above the bottom edge and the home bar, and clear of the controls.
    func testTheCatcherStaysBehindThePlateInEveryShot() throws {
        for phone in phones {
            let size = phone.size
            for (name, shot) in [("pitching", F.pitching), ("field", F.field)] {
                let zone = try zoneBox(shot, on: size)
                let catcher = try silhouette(shot, feet: F.catcherSpot, height: F.catcherHeight, on: size)
                XCTAssertGreaterThan(catcher.minY, zone.maxY + 4, "the catcher over the zone in the \(name) shot on \(size)")
                XCTAssertLessThan(Float(catcher.maxY), phone.notesTop, "cut off by the bottom edge in the \(name) shot on \(size)")
                XCTAssertEqual(Float(catcher.midX), size.x / 2, accuracy: 1)
                for (rect, what) in [(phone.chips, "chips"), (phone.pad, "pad"), (phone.callSlot, "bottom-left column"),
                                     (phone.catchDisc, "catch disc")] {
                    XCTAssertFalse(catcher.intersects(rect), "the catcher under the \(what) in the \(name) shot on \(size)")
                }
            }
        }
    }

    /// The tomato waits beside the pitcher, not over the head, and leaves the hand onto its true line.
    func testTheBallWaitsBesideThePitcher() throws {
        let pitcher = F.world(B.fielderHomes[0], height: 0)
        XCTAssertGreaterThan(F.handSpot.x - pitcher.x, F.figureRadius + F.ballRadius, "out to the side")
        // The hand is placed about the pitcher's spot on the mound (`handSpot`), so its limit is too: today's
        // piece height scaled about the mound's top the same way (exactly that height at today's size).
        XCTAssertLessThan(F.handSpot.y, SpoonBallProportions.above(F.moundCentre.y, F.figureHeight / SpoonBallProportions.figure),
                          "below the top of the piece")
        for phone in phones {
            let size = phone.size
            // (The pitching shot only today: at the toy scale no phone uses it, `skipThePitchingShotAtTheToyScale`.)
            for shot in toy ? [F.batting] : [F.batting, F.pitching] {
                let hand = try XCTUnwrap(shot.project(F.handSpot, width: size.x, height: size.y))
                let side = try XCTUnwrap(shot.project(pitcher + [F.figureRadius, F.figureHeight / 2, 0], width: size.x, height: size.y))
                XCTAssertGreaterThan(hand.x, side.x + 8, "clear of the pitcher's body on \(size)")
            }
        }
        let held = B.PitchPoint(x: B.releasePoint.x, y: B.releasePoint.y, depth: 0, released: false)
        XCTAssertEqual(F.drawnPitch(held), F.handSpot)
        let start = B.PitchPoint(x: B.releasePoint.x, y: B.releasePoint.y, depth: 0, released: true)
        XCTAssertEqual(simd_distance(F.drawnPitch(start), F.handSpot), 0, accuracy: 1e-4, "no jump at the release")
        let later = B.PitchPoint(x: 0.5, y: -0.2, depth: F.handBlend + 0.01, released: true)
        XCTAssertEqual(F.drawnPitch(later), F.pitchWorld(later), "on the true line after the blend")
        let atPlate = B.PitchPoint(x: 0.5, y: -0.2, depth: 1, released: true)
        XCTAssertEqual(F.drawnPitch(atPlate), F.pitchWorld(atPlate))
    }

    /// The pitching shot: the pitcher, the whole flight to every corner, the plate, the zone and the batter, clear
    /// of the pitch chips (bottom-left) and the pad (bottom-right).
    func testThePitchingShotShowsTheZoneClearOfThePad() throws {
        try skipThePitchingShotAtTheToyScale()
        for phone in phones {
            try check(F.pitching, pitchMustSee, on: phone,
                      avoiding: [(phone.chrome, "chrome"), (phone.scoreboard, "scoreboard"), (phone.chips, "chips"),
                                 (phone.pad, "pad")])
            // The zone is still a good size for the pitcher to see where the pitch went: 68 pt or more inside.
            let size = phone.size
            let left = try XCTUnwrap(F.pitching.project([-F.zoneScale, F.zoneY + F.zoneScale, 0], width: size.x, height: size.y))
            let right = try XCTUnwrap(F.pitching.project([F.zoneScale, F.zoneY + F.zoneScale, 0], width: size.x, height: size.y))
            XCTAssertGreaterThanOrEqual(right.x - left.x, 68, "on \(size)")
            let zone = try zoneBox(F.pitching, on: size)
            XCTAssertFalse(zone.intersects(phone.pad), "on \(size)")
            // The batter stands right of the pitch chips and left of the zone.
            let batter = try silhouette(F.pitching, feet: F.batterSpot, on: size)
            XCTAssertGreaterThan(batter.minX, phone.chips.maxX - 8, "on \(size)")
            XCTAssertLessThan(batter.maxX, zone.minX, "on \(size)")
        }
    }

    /// The batter stands clear of the zone frame, and the pitcher's hand is in front of the mound.
    func testTheBatterStandsBesideThePlate() {
        XCTAssertLessThan(F.batterSpot.x + F.figureRadius, -zoneEdge)
        let mound = F.world(B.fielderHomes[0], height: 0)
        XCTAssertGreaterThan(F.releaseZ, mound.z)
        XCTAssertLessThan(F.releaseZ - mound.z, F.figureRadius + 1)
    }

    func testBallBoostGrowsWithDistanceAndIsCapped() {
        XCTAssertEqual(F.ballBoost(distance: 40), 1)
        XCTAssertEqual(F.ballBoost(distance: 153), 1.5, accuracy: 1e-5)
        XCTAssertEqual(F.ballBoost(distance: 500), 1.6)
    }

    // MARK: Pieces against the HUD and each other

    /// In the pitching shot every fielder is either wholly on screen, clear of the top strip (the chrome and the
    /// scoreboard) and the controls, or wholly above the top edge (the outfielders): no head runs under the HUD
    /// and nobody is cut in half by the edge.
    func testFarFieldersAreClearOfTheTopStripInThePitchingShot() throws {
        for phone in phones {
            let size = phone.size
            for (i, home) in B.fielderHomes.enumerated() where i != 1 {
                let ground: Float = i == 0 ? moundTop : i >= 6 ? F.placematTop : F.boardTop
                let box = try silhouette(F.pitching, feet: F.world(home, height: ground), on: size)
                if box.maxY < 0 { continue }   // wholly above the picture
                XCTAssertGreaterThan(box.minY, 4, "fielder \(i) cut by the top edge on \(size)")
                for (rect, what) in [(phone.chrome, "chrome"), (phone.scoreboard, "scoreboard"),
                                     (phone.callSlot, "bottom-left column"), (phone.chips, "chips"), (phone.pad, "pad")] {
                    XCTAssertFalse(box.intersects(rect), "fielder \(i) under the \(what) on \(size): \(box)")
                }
            }
            for i in 6...8 {
                let box = try silhouette(F.pitching, feet: F.world(B.fielderHomes[i], height: F.placematTop), on: size)
                XCTAssertLessThan(box.maxY, 0, "outfielder \(i) out of the pitching shot altogether on \(size)")
            }
            // The batter clears the bottom-left column and the controls too.
            let box = try silhouette(F.pitching, feet: F.batterSpot, on: size)
            for (rect, what) in [(phone.callSlot, "bottom-left column"), (phone.chips, "chips"), (phone.pad, "pad")] {
                XCTAssertFalse(box.intersects(rect), "the batter under the \(what) on \(size): \(box)")
            }
            XCTAssertLessThan(Float(box.maxY), phone.notesTop, "the batter above the bottom edge on \(size)")
        }
    }

    /// A runner waiting on a base stands beside the fielder there, not in front of them, in the two raised shots.
    /// (From the low batting shot a nearer piece can stand in front of a farther one; that is the view.)
    func testRunnersStandBesideTheFieldersOnTheBases() throws {
        for shot in [F.pitching, F.field] {
            for phone in phones {
                let size = phone.size
                for (base, fielders) in [(1, [2]), (2, [3, 4]), (3, [5])] {
                    let spot = F.world(B.basePath(Double(base) + B.leadOff(base: base)), height: F.boardTop)
                    let runner = try silhouette(shot, feet: spot, on: size)
                    for f in fielders {
                        let fielder = try silhouette(shot, feet: F.world(B.fielderHomes[f], height: F.boardTop), on: size)
                        XCTAssertFalse(runner.intersects(fielder), "runner on \(base) over fielder \(f) on \(size)")
                    }
                }
            }
        }
    }

    /// The field shot: the chocolate wall is a dark arc well under the scoreboard and the chrome, with the crocks
    /// at its ends, cloth beyond it for home runs to land on (the loaf and the towel lie there), and the tiled
    /// back wall's foot along the top edge.
    func testTheFieldShotKeepsTheWallInTheClear() throws {
        let top = F.placematTop + F.wallHeight
        for phone in phones {
            let size = phone.size
            var tops: [SIMD3<Float>] = []
            for degrees in stride(from: -45.0, through: 45.0, by: 15) {
                tops.append(F.world(B.polar(Double(F.wallRadius), degrees), height: top))
            }
            for side in [-1.0, 1.0] {
                tops.append(F.world(B.polar(F.poleDistance, 45 * side), height: F.placematTop + F.poleHeight))
            }
            for p in tops {
                let s = try XCTUnwrap(F.field.project(p, width: size.x, height: size.y))
                XCTAssertTrue(s.x > 0 && s.x < size.x && s.y > 0 && s.y < size.y, "the wall's top at \(s) on \(size)")
                let point = CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
                XCTAssertFalse(phone.scoreboard.insetBy(dx: -15, dy: -15).contains(point), "the wall at \(s) near the scoreboard on \(size)")
                XCTAssertFalse(phone.chrome.insetBy(dx: -15, dy: -15).contains(point), "the wall at \(s) near the chrome on \(size)")
            }
            // The cloth's far and side corners, and the back wall's foot, are in the picture.
            let halfDiagonal = F.clothSide / 2 * Float(2).squareRoot()
            let far = try XCTUnwrap(F.field.project([0, F.placematTop, F.clothCentreZ - halfDiagonal], width: size.x, height: size.y))
            XCTAssertTrue(far.y > 0 && far.y < size.y, "on \(size)")
            for side in [Float(-1), 1] {
                let corner = try XCTUnwrap(F.field.project([side * halfDiagonal, F.placematTop, F.clothCentreZ], width: size.x, height: size.y))
                XCTAssertTrue(corner.x > 0 && corner.x < size.x, "the cloth's side corner at \(corner) on \(size)")
            }
            let foot = try XCTUnwrap(F.field.project([0, 0, F.backWallZ], width: size.x, height: size.y))
            XCTAssertGreaterThan(foot.y, 8, "on \(size)")
            XCTAssertLessThan(foot.y, far.y, "the counter shows beyond the cloth on \(size)")
            // The loaf and the towel: beyond the wall, short of the cloth's far corner.
            let wallTop = try XCTUnwrap(F.field.project(F.world(B.polar(Double(F.wallRadius), 0), height: top), width: size.x, height: size.y))
            for prop in [SIMD3<Float>(-16, F.placematTop, -124), SIMD3<Float>(18, F.placematTop, -128)] {
                let s = try XCTUnwrap(F.field.project(prop, width: size.x, height: size.y))
                XCTAssertLessThan(s.y, wallTop.y, "on \(size)")
                XCTAssertGreaterThan(s.y, far.y, "on \(size)")
            }
        }
    }

    /// Every pitch note ("Sizzler, Hanging") is short enough for one line in the 200 pt column on the smallest
    /// phone (16 characters, about 180 pt with its symbol at the subheadline size).
    func testEveryPitchNoteFitsItsPill() {
        for kind in B.PitchKind.allCases {
            for grade in [B.PitchGrade.perfect, .good, .hanging, .wild] {
                XCTAssertLessThanOrEqual("\(kind.title), \(grade.title)".count, 16)
            }
        }
    }

    /// Which HUD layout a phone uses follows the shot it wants: the batting layout for everyone but the pitcher
    /// while a pitch is aimed, thrown and called, the bottom-left column otherwise.
    func testTheBattingHUDGoesWithTheBattingShot() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 12)
        XCTAssertTrue(F.showsBattingHUD(sim.publicView(), me: sim[0]))
        XCTAssertFalse(F.showsBattingHUD(sim.publicView(), me: sim[1]), "the pitcher keeps the column")
        try sim.send(.pitch(B.Aim(kind: .sizzler, x: 1.5, y: 1.5, accuracy: 1)), as: sim[1])
        XCTAssertTrue(F.showsBattingHUD(sim.publicView(), me: sim[0]))
        let pitch = try XCTUnwrap(sim.state.pitch)
        for _ in 0..<Int((pitch.plateTime + 0.4) * B.stepRate) { try sim.tick(B.dt) }
        try sim.send(.take(pitch.number), as: sim[0])
        XCTAssertEqual(sim.state.call, .ball)
        XCTAssertTrue(F.showsBattingHUD(sim.publicView(), me: sim[0]), "a ball call keeps the batting layout: nothing moves between pitches")
    }

    // MARK: Which shot, and the move between shots

    // MARK: The pitch shots (the pitcher's view, and the plate side for everyone else)

    /// The pitch is watched along its own line: everyone but the pitcher from behind the plate, straight down the
    /// middle like the batting shot with a longer lens; the pitcher from behind and above the mound, a little out
    /// past the throwing (first-base) shoulder, looking in at the plate, inside the grammar's lens (38 to 45). Both
    /// are views along the pitch, under the grammar's 35 degree minimum like the batting shot, and both look at
    /// the zone; only the pitcher's is mirrored.
    ///
    /// At the toy scale the batting shot is the low strike-zone camera, already looking along the pitch from just
    /// behind the plate, so the plate-side shot is the batting shot itself (the same lens, level: under a degree
    /// down); and the pitcher, 19 units from a zone under a unit across, is looked past with a long lens (under 10
    /// degrees) from far back and up, nearly level (5 to 15 degrees down). It is pulled out a little to the glove
    /// (third-base) side rather than the throwing side, under 2 degrees round as seen from the plate, so in the
    /// mirrored picture the pitcher stands below and left of the zone with the throwing hand out in the open on
    /// the far side of the body (`pitcherViewProblems`), and the plate, the catcher and the batter are in the
    /// middle.
    func testThePitchShotsLookAlongThePitch() throws {
        let plate = F.plateSide, mound = F.moundSide
        XCTAssertEqual(plate.eye.x, 0)
        XCTAssertEqual(plate.look.x, 0)
        XCTAssertGreaterThan(plate.eye.z, 0, "behind the plate")
        if toy {
            XCTAssertEqual(plate.fieldOfView, F.batting.fieldOfView, "the batting shot's own lens")
        } else {
            XCTAssertLessThan(plate.fieldOfView, F.batting.fieldOfView, "a longer lens than the batting shot")
        }
        XCTAssertLessThan(mound.eye.z, F.world(B.fielderHomes[0], height: 0).z, "behind the pitcher")
        if toy {
            XCTAssertLessThan(mound.eye.x, 0, "out on the glove side")
            XCTAssertLessThan(abs(mound.eye.x / mound.eye.z), tan(2 * .pi / 180), "but only a little round")
        } else {
            XCTAssertGreaterThan(mound.eye.x, 0, "out on the throwing side")
            XCTAssertLessThan(mound.eye.x, Float(B.releaseWorld.x), "but not out past the hand")
        }
        XCTAssertGreaterThan(mound.look.z, mound.eye.z, "looking in at the plate")
        XCTAssertTrue(toy ? mound.fieldOfView < 10 : (38...45).contains(mound.fieldOfView))
        XCTAssertGreaterThan(plate.elevation, toy ? 0 : 15)
        XCTAssertLessThan(plate.elevation, toy ? 1 : 35)
        XCTAssertGreaterThan(mound.elevation, toy ? 5 : 15)
        XCTAssertLessThan(mound.elevation, toy ? 15 : 35)
        XCTAssertEqual(F.ShotKind.plateSide.behindPlate, 1, "the batting side's extras, as in the batting shot")
        XCTAssertEqual(F.ShotKind.moundSide.behindPlate, 0)
        XCTAssertTrue(F.ShotKind.moundSide.mirrored)
        for kind in [F.ShotKind.field, .batting, .pitching, .plateSide, .infield, .chase(x: 0, y: 70)] {
            XCTAssertFalse(kind.mirrored, "\(kind)")
        }
    }

    /// Every pitch the host can throw (`everyPitch`), from the wind-up in the hand into the mitt, stays on screen
    /// and clear of the batting HUD (which every phone but the pitcher's keeps through the pitch: the turn strip,
    /// the aim pad, the call slot, the Swing disc) in the plate-side shot, on the SE and on a wide phone, with the
    /// zone frame wholly on screen and the spoon ring anywhere the batter can aim it. (The pitcher's view:
    /// `testThePitchersViewKeepsItsRequirements`.) The pitch as the scene draws it: at the toy scale the low
    /// strike-zone camera stops drawing the ball at the back of the plate (`SpoonBallFraming.drawsBall`), so the
    /// last stretch into the put-away catcher's mitt is not in the picture to check.
    func testThePlateSideShotKeepsTheWholePitchClearOfTheBattingHUD() throws {
        var points = everyPitch.filter { F.drawsBall(at: $0.1, eye: F.plateSide.eye) }
        XCTAssertGreaterThan(points.count, everyPitch.count * 3 / 4, "all but the last stretch")
        for (x, y) in [(-zoneEdge, zoneEdge), (zoneEdge, zoneEdge), (-zoneEdge, -zoneEdge), (zoneEdge, -zoneEdge)] {
            points.append(("zone corner \(x), \(y)", [x, F.zoneY + y, 0]))
        }
        for phone in phones {
            try check(F.plateSide, points + spoonRings(), on: phone, avoiding: phone.battingHUD)
        }
    }

    /// The spoon ring at its biggest (the lightest swing on Easy) wherever the batter can aim it.
    private func spoonRings() -> [(String, SIMD3<Float>)] {
        let limit = B.batLimit, biggest = F.aimRadii(power: B.minimumSwingPower, difficulty: .easy)
        var rings: [(String, SIMD3<Float>)] = []
        for (ax, ay) in [(-limit, limit), (limit, limit), (-limit, -limit), (limit, -limit), (0, 0)] {
            let c = F.aimWorld(Vec2(ax, ay))
            for k in 0..<24 {
                let a = Float(k) / 24 * 2 * .pi
                rings.append(("spoon ring at \(ax), \(ay)", c + [biggest.x * cos(a), biggest.y * sin(a), 0]))
            }
        }
        return rings
    }

    // MARK: The low strike-zone shot (the toy scale)

    /// At the toy scale the pitcher stands inside the cookie cutter's opening in the shots from behind the plate,
    /// as a broadcast's strike-zone camera shows them, rather than above it: the feet inside the opening, in its
    /// top two thirds (under the top bar, well above the bottom one), the cap no more than a fifth of the
    /// pitcher's height over the frame's top bar, and within the frame's sides, so the ball leaves the hand inside
    /// the frame the batter watches. Each failure as a problem found.
    private func pitcherThroughTheZone(_ shot: F.Shot, on phone: Screen) throws -> [String] {
        let size = phone.size
        var problems: [String] = []
        func need(_ ok: Bool, _ what: @autoclosure () -> String) { if !ok { problems.append("\(what()) on \(size)") } }
        let zone = try zoneBox(shot, on: size)
        let top = try XCTUnwrap(shot.project([0, F.zoneY + F.zoneScale, 0], width: size.x, height: size.y)).y
        let bottom = try XCTUnwrap(shot.project([0, F.zoneY - F.zoneScale, 0], width: size.x, height: size.y)).y
        let low = top + (bottom - top) * 2 / 3
        let mound = F.world(B.fielderHomes[0], height: moundTop)
        let pitcher = try silhouette(shot, feet: mound, on: size)
        for dx in [-F.figureRadius, 0, F.figureRadius] {
            let foot = try XCTUnwrap(shot.project(mound + [dx, 0, 0], width: size.x, height: size.y))
            need(foot.y > top && foot.y < low, "the pitcher's feet (\(foot.y)) in the opening's top two thirds (\(top) to \(low))")
        }
        need(pitcher.minY > zone.minY - pitcher.height / 5,
             "the pitcher's cap (\(pitcher.minY)) at most a fifth over the top bar (\(zone.minY))")
        need(pitcher.minX > zone.minX && pitcher.maxX < zone.maxX, "the pitcher \(pitcher) within the frame's sides \(zone)")
        return problems
    }

    /// At the toy scale the batter is the near piece framing the left side of the shots from behind the plate,
    /// cut by the left edge, the top and the bottom as a broadcast's strike-zone camera has them: wholly left of
    /// the zone with a clear gap (at every shuffle), at the safe area's left edge (within 30 pt of it: on the
    /// widest phone the low camera leaves a sliver of tile beside the batter), a good part of them (40 pt or
    /// more) showing right of the aim pad, the middle of their feet above the bottom edge and the home bar (the
    /// near rim of the foot ring may be cut), the near piece (`batterSupports`), and every point of
    /// their outline (foot ring, shoulders, cap) clear of the top row's turn strip and scoreboard and of the
    /// right-hand controls (the call slot, the Swing disc). The chrome and the aim pad (and its label) sit over
    /// the left edge the batter is cut by, as the frame's edge does; so may the turn strip's end over the very
    /// top of the cap (the ring at the figure's full height), which the top edge is already cutting: the
    /// shoulders and the feet stay clear of it. Each failure as a problem found.
    private func batterAtTheEdge(_ shot: F.Shot, on phone: Screen) throws -> [String] {
        let size = phone.size
        var problems: [String] = []
        func need(_ ok: Bool, _ what: @autoclosure () -> String) { if !ok { problems.append("\(what()) on \(size)") } }
        let zone = try zoneBox(shot, on: size)
        let layout = phone.layout
        let clearOf: [(CGRect, String)] = [(layout.turnStrip, "turn strip"), (layout.scoreboard, "scoreboard"),
                                           (layout.callSlot, "call slot"), (layout.swingDisc, "Swing disc")]
            .map { ($0.0.insetBy(dx: -2, dy: -2), $0.1) }
        for shuffle in [Float(-0.2), 0, 0.2].map({ SpoonBallProportions.person($0) }) {
            let feet = F.batterSpot + [shuffle, 0, 0]
            let b = try silhouette(shot, feet: feet, on: size)
            need(b.maxX < zone.minX - 12, "the batter (\(b.maxX)) well left of the zone (\(zone.minX))")
            need(Float(b.minX) < phone.inset + 30, "the batter at the left edge (\(b.minX))")
            need(b.maxX > layout.aimPad.maxX + 40, "the batter (\(b.maxX)) showing right of the aim pad")
            let middle = try XCTUnwrap(shot.project(feet, width: size.x, height: size.y))
            need(middle.y < phone.safeBottom - 2, "the middle of the batter's feet (\(middle.y)) above the bottom edge")
            need(batterSupports(b, zone), "the batter the near piece")
            for k in 0..<24 {
                let a = Float(k) / 24 * 2 * .pi
                for (h, r) in [(Float(0), F.figureRadius), (0.8 * F.figureHeight, 0.8 * F.figureRadius),
                               (F.figureHeight, 0.35 * F.figureRadius)] {
                    guard let p = shot.project(feet + [r * cos(a), h, r * sin(a)], width: size.x, height: size.y) else {
                        continue
                    }
                    let point = CGPoint(x: CGFloat(p.x), y: CGFloat(p.y))
                    for (rect, what) in clearOf where rect.contains(point) {
                        if h == F.figureHeight && what == "turn strip" { continue }   // the cap's top, cut anyway
                        problems.append("the batter's outline under the \(what) at \(p) on \(size)")
                    }
                }
            }
        }
        return problems
    }

    /// At the toy scale the low strike-zone camera stands where the catcher would crouch, so the catcher and the
    /// oven mitt are put away (`SpoonBallFraming.hidesCatcher`) and nothing of them can cover a strike; a pitch is
    /// drawn all the way to the zone plane and on over the plate, and not past the plate's back edge
    /// (`SpoonBallFraming.drawsBall`), so it never stops in the unseen mitt. Each failure as a problem found.
    private func catcherPutAway(_ shot: F.Shot) -> [String] {
        var problems: [String] = []
        if !F.hidesCatcher(eye: shot.eye) { problems.append("the catcher not put away") }
        let edge = 1 + B.ballRadius
        for (x, y) in [(-edge, -edge), (0, -edge), (edge, -edge), (0, 0), (edge, edge)] {
            let pitch = B.PitchRecord(number: 1, kind: .sizzler, x: x, y: y, aimX: x, aimY: y)
            let cross = SpoonBallPitchPath.drawn(pitch, at: pitch.plateTime)
            if !F.drawsBall(at: cross, eye: shot.eye) { problems.append("a strike at \(x), \(y) not drawn crossing") }
            if !F.drawsBall(at: cross + [0, 0, F.plateRadius / 2], eye: shot.eye) {
                problems.append("a strike at \(x), \(y) not drawn over the plate")
            }
        }
        for spot in mittSpots where F.drawsBall(at: spot, eye: shot.eye) {
            problems.append("a ball in the mitt at \(spot) drawn")
        }
        return problems
    }

    /// The batting shot's requirements on the pieces round the zone, for any shot the batting side watches a
    /// pitch in (`batting`, `plateSide`), each as a problem found (none when the shot meets them all):
    /// - the pitcher's feet above the cutter's top bar, their top well below the top row, clear of the HUD, with
    ///   the second baseman and shortstop either side and the centre fielder above their head;
    /// - the batter beside the plate, right of the aim pad, well left of the zone, wholly in frame, a supporting
    ///   piece, clear of the HUD and of the catcher;
    /// - the catcher wholly under the zone (the cap's middle well under it), cap and shoulders on screen, clear of
    ///   the HUD;
    /// - a low strike's last stretch (the final fifth of its flight) above the catcher's top;
    /// - the oven mitt never over the zone's inner bottom edge, and at rest clear of the call slot and Swing disc.
    ///
    /// At the toy scale the low strike-zone camera's own requirements stand for these, restated for a camera at
    /// the catcher's eye height: `pitcherThroughTheZone`, `batterAtTheEdge` and `catcherPutAway`, with the
    /// pitcher's top well below the top row, clear of the HUD and with the second baseman and shortstop either
    /// side as before.
    private func battingSideProblems(_ shot: F.Shot, on phone: Screen) throws -> [String] {
        if toy {
            let size = phone.size
            var problems = try pitcherThroughTheZone(shot, on: phone) + batterAtTheEdge(shot, on: phone)
                + catcherPutAway(shot)
            let pitcher = try silhouette(shot, feet: F.world(B.fielderHomes[0], height: moundTop), on: size)
            if !(pitcher.minY > phone.layout.scoreboard.maxY + pitcherBelowTopRow) {
                problems.append("the pitcher's top well below the top row on \(size)")
            }
            for (rect, what) in phone.battingHUD where pitcher.intersects(rect) {
                problems.append("the pitcher clear of the \(what) on \(size)")
            }
            for i in [3, 4] {
                let other = try silhouette(shot, feet: F.world(B.fielderHomes[i], height: F.boardTop), on: size)
                if max(other.minX - pitcher.maxX, pitcher.minX - other.maxX) < 15 {
                    problems.append("fielder \(i) beside the pitcher on \(size)")
                }
            }
            return problems
        }
        let size = phone.size
        var problems: [String] = []
        func need(_ ok: Bool, _ what: @autoclosure () -> String) { if !ok { problems.append("\(what()) on \(size)") } }
        let zone = try zoneBox(shot, on: size)
        let mound = F.world(B.fielderHomes[0], height: moundTop)
        let pitcher = try silhouette(shot, feet: mound, on: size)
        for dx in [-F.figureRadius, 0, F.figureRadius] {
            let foot = try XCTUnwrap(shot.project(mound + [dx, 0, 0], width: size.x, height: size.y))
            need(CGFloat(foot.y) < zone.minY - 6, "the pitcher's feet (\(foot.y)) above the cutter's top (\(zone.minY))")
        }
        need(pitcher.minY > phone.layout.scoreboard.maxY + pitcherBelowTopRow, "the pitcher's top well below the top row")
        for (rect, what) in phone.battingHUD { need(!pitcher.intersects(rect), "the pitcher clear of the \(what)") }
        for i in [3, 4] {
            let other = try silhouette(shot, feet: F.world(B.fielderHomes[i], height: F.boardTop), on: size)
            need(max(other.minX - pitcher.maxX, pitcher.minX - other.maxX) >= 15, "fielder \(i) beside the pitcher")
        }
        if centreFielderShows {
            let centre = try XCTUnwrap(shot.project(F.world(B.fielderHomes[7], height: F.placematTop), width: size.x, height: size.y))
            need(CGFloat(centre.y) < pitcher.minY - 15, "the centre fielder above the pitcher's head")
        }
        let batter = try silhouette(shot, feet: F.batterSpot, on: size)
        for shuffle in [Float(-0.2), 0, 0.2].map({ SpoonBallProportions.person($0) }) {
            let b = try silhouette(shot, feet: F.batterSpot + [shuffle, 0, 0], on: size)
            need(b.maxX < zone.minX - (toy ? 12 : 30), "the batter well left of the zone")
            need(b.minX > phone.layout.aimPad.maxX + 8, "the batter right of the aim pad")
            need(b.minY > 50 && Float(b.maxY) < phone.safeBottom - 2, "the batter wholly in frame")
            need(batterSupports(b, zone), "the batter a supporting piece")
            for (rect, what) in phone.battingHUD { need(!b.intersects(rect), "the batter clear of the \(what)") }
        }
        let catcher = try silhouette(shot, feet: F.catcherSpot, height: F.catcherHeight, on: size)
        need(catcher.minY > zone.maxY + 6, "all of the catcher (top \(catcher.minY)) under the zone (\(zone.maxY))")
        let cap = try XCTUnwrap(shot.project(F.catcherSpot + [0, F.catcherHeight, 0], width: size.x, height: size.y))
        need(CGFloat(cap.y) > zone.maxY + 15, "the catcher's cap well under the zone")
        need(cap.y < phone.safeBottom - 30, "the catcher's cap well on screen")
        // At the toy scale with the zone fitted the batter stands in close beside the plate (`batterSpot`), and
        // the boxes round the batter's foot ring and the catcher's shoulder meet at their corners: by no more than
        // 6 pt across (4 measured on the SE).
        need(!catcher.intersects(batter) || toy && catcher.intersection(batter).width <= 6, "the catcher clear of the batter")
        for (rect, what) in phone.battingHUD { need(!catcher.intersects(rect), "the catcher clear of the \(what)") }
        for point in catcherShoulders {
            let shoulder = try XCTUnwrap(shot.project(point, width: size.x, height: size.y))
            need(shoulder.y < phone.safeBottom, "the catcher's shoulders on screen")
        }
        let edge = 1 + B.ballRadius
        for (x, y) in [(-edge, -edge), (0, -edge), (edge, -edge)] {
            let pitch = B.PitchRecord(number: 1, kind: .sizzler, x: x, y: y, aimX: x, aimY: y)
            for k in 8...10 {
                let p = SpoonBallPitchPath.drawn(pitch, at: B.windup + pitch.flight * Double(k) / 10)
                let s = try XCTUnwrap(shot.project(p, width: size.x, height: size.y))
                need(CGFloat(s.y) < catcher.minY, "a low strike at \(x) (\(k)) above the catcher's top")
            }
        }
        let bottom = try XCTUnwrap(shot.project([0, F.zoneY - F.zoneScale, 0], width: size.x, height: size.y)).y
        for spot in mittSpots {
            for dx in [-F.mittHalf.x, 0, F.mittHalf.x] {
                let top = try XCTUnwrap(shot.project(spot + [dx, F.mittHalf.y, 0], width: size.x, height: size.y))
                need(top.y > bottom, "the mitt at \(spot) under the zone")
            }
        }
        for (dx, dy) in [(-F.mittHalf.x, F.mittHalf.y), (F.mittHalf.x, F.mittHalf.y), (F.mittHalf.x, -F.mittHalf.y)] {
            let p = try XCTUnwrap(shot.project(F.mittRest + [dx, dy, 0], width: size.x, height: size.y))
            let point = CGPoint(x: CGFloat(p.x), y: CGFloat(p.y))
            need(!phone.layout.callSlot.contains(point) && !phone.layout.swingDisc.contains(point), "the mitt at rest clear of the controls")
        }
        return problems
    }

    /// The plate-side shot keeps every requirement the batting shot has on the pieces round the zone
    /// (`battingSideProblems`, which the batting shot itself still meets), and the batting shot's own requirements
    /// on the zone and the ball (as `testThePitchComesAtTheCameraAndGrows` has them): 120 pt or more wide inside at
    /// the top and 110 tall; the pitched ball 18 to 26 pt at the plate (big enough to time, small enough that its
    /// crossing point reads) and at least 11 pt in the hand, the release at least half as far again as the plate so
    /// it grows at least 1.5 times on the way in, and only ever coming nearer.
    func testThePlateSideShotKeepsTheBattingShotsRequirements() throws {
        for phone in phones {
            let size = phone.size
            XCTAssertEqual(try battingSideProblems(F.batting, on: phone), [])
            XCTAssertEqual(try battingSideProblems(F.plateSide, on: phone), [])
            let l = try XCTUnwrap(F.plateSide.project([-F.zoneScale, F.zoneY + F.zoneScale, 0], width: size.x, height: size.y))
            let r = try XCTUnwrap(F.plateSide.project([F.zoneScale, F.zoneY + F.zoneScale, 0], width: size.x, height: size.y))
            XCTAssertGreaterThanOrEqual(r.x - l.x, zoneInside.top, "wide on \(size)")
            XCTAssertGreaterThanOrEqual(try zoneBox(F.plateSide, on: size).height, zoneInside.tall, "tall on \(size)")
            let (depth, _) = try XCTUnwrap(F.plateSide.depthAndPoint([0, F.zoneY, 0], width: size.x, height: size.y))
            let focal = size.y / 2 / tan(F.plateSide.fieldOfView / 2 * .pi / 180)
            let minimum = F.ballMinimum(fieldOfView: F.plateSide.fieldOfView)
            func across(_ d: Float) -> Float {
                2 * F.ballRadius * F.ballScale(distance: d, behindPlate: 1, minimum: minimum) * focal / d
            }
            let ball = across(depth)
            // At the toy scale as the batting shot has it (`testThePitchComesAtTheCameraAndGrows`): bigger than the
            // readable minimum and 10.5 pt or more, under a third of the zone's inside.
            let readable = 2 * F.ballMinimumScreen * size.y
            XCTAssertGreaterThan(ball, toy ? max(10.5, 1.1 * readable) : 18, "on \(size)")
            XCTAssertLessThan(ball, toy ? Float(try zoneBox(F.plateSide, on: size).width) / 3 : 26, "on \(size)")
            // At the plate's scale all the way in (never under the readable minimum), as the batting shot's
            // requirement has it.
            for pitch in drawnPitches {
                let name = "\(pitch.kind) \(pitch.x),\(pitch.y) \(pitch.grade?.title ?? "-") on \(size)"
                let release = SpoonBallPitchPath.drawn(pitch, at: B.windup)
                let (hand, _) = try XCTUnwrap(F.plateSide.depthAndPoint(release, width: size.x, height: size.y))
                XCTAssertGreaterThanOrEqual(across(hand), toy ? readable * 0.999 : 11, "in the hand: \(name)")
                XCTAssertGreaterThan(hand / depth, 1.5, "grows half as big again on the way in: \(name)")
                var last = Float.infinity
                for k in 0...20 {
                    let p = SpoonBallPitchPath.drawn(pitch, at: B.windup + pitch.flight * Double(k) / 20)
                    let (d, _) = try XCTUnwrap(F.plateSide.depthAndPoint(p, width: size.x, height: size.y))
                    XCTAssertLessThan(d, last, "only ever nearer: \(name)")
                    last = d
                }
            }
        }
    }

    /// Every pitch the host can throw (each kind, thrown Perfect, Good and Hanging, to the zone's corners, the
    /// middle and out to the scatter's limit), drawn from the wind-up in the hand along its flight into the mitt.
    private var everyPitch: [(String, SIMD3<Float>)] {
        let edge = B.pitchLimit, corner = 1.3
        var points: [(String, SIMD3<Float>)] = []
        for kind in B.PitchKind.allCases {
            for grade in [B.PitchGrade.perfect, .good, .hanging] {
                for (x, y) in [(corner, corner), (-corner, corner), (corner, -corner), (-corner, -corner), (0, 0),
                               (edge, edge), (-edge, edge), (edge, -edge), (-edge, -edge)] {
                    let pitch = B.PitchRecord(number: 1, kind: kind, x: x, y: y, aimX: x, aimY: y, grade: grade)
                    let end = pitch.plateTime + SpoonBallPitchPath.catchSeconds(pitch)
                    for k in 0...40 {
                        points.append(("\(kind) \(grade.title) \(x),\(y) at \(k)",
                                       SpoonBallPitchPath.drawn(pitch, at: end * Double(k) / 40)))
                    }
                }
            }
        }
        return points
    }

    /// The pitcher's own view through aiming and the pitch (`moundSide`), each requirement as a problem found:
    /// - while aiming (the pitch chips bottom-left and the pad and gauge bottom-right, the now-batting card in the
    ///   top-left corner at first, the column stepped aside): the ball in the hand, the zone frame, the pitcher
    ///   and the batter on screen and clear of all of them;
    /// - once thrown (the chips and pad gone, the bottom-left column back): every pitch, from the hand into the
    ///   mitt, on screen and clear of the chrome, the scoreboard and the column;
    /// - the zone at least 68 pt wide inside (as in the pitching shot it replaces), the pitcher (nearest the camera)
    ///   beside it rather than over any of it, the ball leaving the hand in the open beside the pitcher;
    /// - nothing past the table: the top edge of the picture, corner to corner, meets the counter short of its
    ///   near edge behind home (`counterNearZ`), so there is no sky or table edge behind the plate.
    private func pitcherViewProblems(_ shot: F.Shot, on phone: Screen, pitches: [(String, SIMD3<Float>)]) throws -> [String] {
        let size = phone.size
        var problems: [String] = []
        func need(_ ok: Bool, _ what: @autoclosure () -> String) { if !ok { problems.append("\(what()) on \(size)") } }
        func onScreen(_ s: SIMD2<Float>) -> Bool {
            s.x > phone.inset + 16 && s.x < size.x - phone.inset - 16 && s.y > 16 && s.y < phone.notesTop
        }
        func inside(_ s: SIMD2<Float>, _ rects: [(CGRect, String)]) -> String? {
            rects.first { $0.0.contains(CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))) }?.1
        }
        let card = SpoonBallMomentLayout.nowBatting(in: phone.layout, place: .pitcherCorner)
        // The hold mode's timing meter is up top-right under the scoreboard while the Throw half is held
        // (`SpoonBallPitchingLayout.timingMeter`, the batting shot's power meter spot).
        let meter = SpoonBallPitchingLayout(size: phone.layout.size, leading: phone.layout.leading,
                                            trailing: phone.layout.trailing, bottom: phone.layout.bottom).timingMeter
        let aiming: [(CGRect, String)] = [(phone.chrome, "chrome"), (phone.scoreboard, "scoreboard"), (phone.chips, "chips"),
                                          (phone.pad, "pad"), (card.insetBy(dx: -4, dy: -4), "now-batting card"),
                                          (meter.insetBy(dx: -2, dy: -2), "timing meter")]
        let thrown: [(CGRect, String)] = [(phone.chrome, "chrome"), (phone.scoreboard, "scoreboard"),
                                          (phone.callSlot, "bottom-left column")]
        for (name, p) in pitches {
            guard let s = shot.project(p, width: size.x, height: size.y) else { problems.append("\(name) behind the camera"); continue }
            need(onScreen(s), "\(name) on screen at \(s)")
            if let what = inside(s, thrown) { problems.append("\(name) under the \(what) at \(s) on \(size)") }
        }
        let hand = try XCTUnwrap(shot.project(F.handSpot, width: size.x, height: size.y))
        need(onScreen(hand) && inside(hand, aiming) == nil, "the ball in the hand clear while aiming at \(hand)")
        let zone = try zoneBox(shot, on: size)
        for corner in [CGPoint(x: zone.minX, y: zone.minY), CGPoint(x: zone.maxX, y: zone.minY),
                       CGPoint(x: zone.minX, y: zone.maxY), CGPoint(x: zone.maxX, y: zone.maxY)] {
            let c = SIMD2<Float>(Float(corner.x), Float(corner.y))
            need(onScreen(c) && inside(c, aiming + thrown) == nil, "the zone's corner \(c) clear")
        }
        let l = try XCTUnwrap(shot.project([-F.zoneScale, F.zoneY + F.zoneScale, 0], width: size.x, height: size.y))
        let r = try XCTUnwrap(shot.project([F.zoneScale, F.zoneY + F.zoneScale, 0], width: size.x, height: size.y))
        // At the toy scale 38: the view is pulled back and up so the plate, the catcher and the batter sit in the
        // middle with the pitcher smaller at the lower left, as the playtest asked; a sweep of eyes 2 to 6 out on
        // the glove side, 12 to 22 up and 90 to 120 back, fields of view 4 to 6, found none with the zone wider
        // than 40 that also keeps it in the middle with the pitcher below and left of it, the pitcher whole and
        // clear, the ball in the hand clear and the runners out of the picture. (The old view, from out past the
        // throwing shoulder, gave 51 with the pitcher filling the lower middle.) The target the pitcher aims with
        // keeps its own size on screen whatever the zone's (`SpoonBallFraming.aimMarkRadius`).
        let wide: Float = toy ? 38 : 68
        need(simd_distance(l, r) >= wide, "the zone \(wide) pt wide inside (\(simd_distance(l, r)))")
        let pitcher = try silhouette(shot, feet: F.world(B.fielderHomes[0], height: moundTop), on: size)
        need(!pitcher.intersects(zone), "the pitcher \(pitcher) clear of the zone \(zone)")
        need(!pitcher.insetBy(dx: -8, dy: -8).contains(CGPoint(x: CGFloat(hand.x), y: CGFloat(hand.y))),
             "the ball in the open beside the pitcher")
        let batter = try silhouette(shot, feet: F.batterSpot, on: size)
        for (box, what) in [(pitcher, "pitcher"), (batter, "batter")] {
            need(box.minX > CGFloat(phone.inset) && box.maxX < CGFloat(size.x - phone.inset) && box.minY > 4
                 && Float(box.maxY) < phone.notesTop, "the \(what) wholly on screen \(box)")
            for (rect, name) in aiming + thrown { need(!box.intersects(rect), "the \(what) \(box) clear of the \(name)") }
        }
        // The picture's top edge, corner to corner, meets the counter (y = 0) short of its near edge.
        let forward = simd_normalize(shot.look - shot.eye)
        let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
        let up = simd_cross(right, forward)
        let tanV = tan(shot.fieldOfView / 2 * .pi / 180), tanH = tanV * size.x / size.y
        for sx in [Float(-1), 0, 1] {
            let ray = forward + right * (sx * tanH) + up * tanV
            let t = ray.y < 0 ? -shot.eye.y / ray.y : .infinity
            let hit = shot.eye + ray * t
            need(t.isFinite && hit.z < F.counterNearZ && abs(hit.x) < F.counterHalfWidth,
                 "the top edge (\(sx)) meets the counter short of its edge (at \(hit))")
        }
        return problems
    }

    /// The pitcher's own view meets its requirements (`pitcherViewProblems`) on the SE and on a wide phone.
    func testThePitchersViewKeepsItsRequirements() throws {
        let pitches = everyPitch
        for phone in phones {
            XCTAssertEqual(try pitcherViewProblems(F.moundSide, on: phone, pitches: pitches), [])
        }
    }

    /// The pitching shot's rules on the other pieces (`testTheCatcherStaysBehindThePlateInEveryShot`,
    /// `testFarFieldersAreClearOfTheTopStripInThePitchingShot`) don't hold from behind the mound, and are accepted
    /// as they are, pinned here so a change to the shot shows up. A sweep of the mound shot (eye x -1 to 5, height
    /// 16 to 24, back 36 to 48, the look point and the field of view 38 to 42) found no shot meeting the pitcher's
    /// own requirements that clears them:
    /// - the runner leading off first is low in the corner under the pitch chips and the bottom-left column, cut
    ///   by the bottom edge (and on the SE reaching to 0.4 pt from the left edge);
    /// - the runner leading off third is part under the pad, their top showing above it;
    /// - the runner leading off second is below the bottom of the picture, under the camera;
    /// - the catcher is seen through the cookie cutter, wholly inside the zone box (they crouch behind the plate);
    /// - the other infielders are wholly out of the picture, and the outfielders behind the camera.
    /// The pitcher and the batter keep their own requirements (`pitcherViewProblems`).
    ///
    /// At the toy scale the long lens leaves only the plate and the mound in the picture: the runners and the
    /// other fielders are all out of it, and the catcher, as tall as the fitted zone's top, is seen round the zone
    /// through the cutter, bigger than it.
    func testThePitchersViewShowsTheOtherPiecesAsAccepted() throws {
        let shot = F.moundSide
        for phone in phones {
            let size = phone.size
            let screen = CGRect(x: 0, y: 0, width: CGFloat(size.x), height: CGFloat(size.y))
            func runner(_ base: Int) throws -> CGRect {
                try silhouette(shot, feet: F.world(B.basePath(Double(base) + B.leadOff(base: base)), height: F.boardTop), on: size)
            }
            let first = try runner(1), second = try runner(2), third = try runner(3)
            if toy {
                for (box, base) in [(first, 1), (second, 2), (third, 3)] {
                    XCTAssertFalse(box.intersects(screen), "the runner off \(base) \(box) out of the picture on \(size)")
                }
                let zone = try zoneBox(shot, on: size)
                let catcher = try silhouette(shot, feet: F.catcherSpot, height: F.catcherHeight, on: size)
                XCTAssertTrue(catcher.contains(CGPoint(x: zone.midX, y: zone.midY)) && catcher.height > zone.height,
                              "the catcher \(catcher) round the zone \(zone) on \(size)")
                for i in 2...8 {
                    let feet = F.world(B.fielderHomes[i], height: i < 6 ? F.boardTop : F.placematTop)
                    if let s = shot.project(feet, width: size.x, height: size.y) {
                        let box = try silhouette(shot, feet: feet, on: size)
                        XCTAssertFalse(box.intersects(screen), "fielder \(i) at \(s) out of the picture on \(size)")
                    }
                }
                continue
            }
            XCTAssertTrue(first.intersects(phone.chips) && first.intersects(phone.callSlot), "first: \(first) on \(size)")
            XCTAssertGreaterThan(first.minY, phone.chips.minY, "first wholly down beside the chips on \(size)")
            XCTAssertGreaterThan(first.maxY, screen.maxY, "first cut by the bottom edge on \(size)")
            if phone.inset == 0 {
                XCTAssertEqual(Float(first.minX), 0.40, accuracy: 0.05,
                               "on the SE, first's runner reaches to 0.4 pt in from the left edge (measured)")
            }
            XCTAssertTrue(third.intersects(phone.pad), "third: \(third) on \(size)")
            XCTAssertLessThan(third.minY, phone.pad.minY, "third's top above the pad on \(size)")
            XCTAssertLessThan(third.maxX, screen.maxX, "third wholly in from the right edge on \(size)")
            XCTAssertGreaterThan(second.minY, screen.maxY, "second below the picture on \(size)")
            let zone = try zoneBox(shot, on: size)
            let catcher = try silhouette(shot, feet: F.catcherSpot, height: F.catcherHeight, on: size)
            XCTAssertTrue(zone.contains(catcher), "the catcher \(catcher) inside the zone box \(zone) on \(size)")
            for i in 2...5 {
                let box = try silhouette(shot, feet: F.world(B.fielderHomes[i], height: F.boardTop), on: size)
                XCTAssertFalse(box.intersects(screen), "fielder \(i) \(box) out of the picture on \(size)")
            }
            for i in 6...8 {
                let feet = F.world(B.fielderHomes[i], height: F.placematTop)
                XCTAssertNil(shot.project(feet, width: size.x, height: size.y), "outfielder \(i) behind the camera")
            }
        }
    }

    /// The wind-up is the batting side's camera's way in: it glides from the batting shot into the plate-side
    /// shot and is all but there when the ball leaves the hand (within 12 pt on the SE for the hand and the
    /// plate, within 3 pt a fifth of a second later), with every pitch on screen in the moving camera from the
    /// wind-up into the mitt. The pitcher's camera is already in its view from aiming. That view looks the other
    /// way across the table from every other shot, so the camera cuts out of it (at contact, round to the pitching
    /// shot; to the field shot at the half-inning switch and at the end of the game) and into it (whenever a
    /// pitcher's next pitch comes up to aim from another shot) rather than swinging over the plate; between every
    /// other pair of shots it glides, as before.
    func testTheCameraIsInThePitchShotByTheRelease() throws {
        let size: SIMD2<Float> = [667, 375]
        let pitches = B.PitchKind.allCases.flatMap { kind in
            [(1.3, 1.3), (-1.3, 1.3), (1.3, -1.3), (-1.3, -1.3)].map { x, y in
                B.PitchRecord(number: 1, kind: kind, x: x, y: y, aimX: x, aimY: y, grade: .perfect)
            }
        }
        var camera = SpoonBallCamera(.batting)
        let release = Int(B.windup * 60)
        for frame in 1...(release + 72) {
            camera.follow(.plateSide, dt: 1.0 / 60)
            let t = Double(frame) / 60
            for pitch in pitches where t <= pitch.plateTime + SpoonBallPitchPath.catchSeconds(pitch) {
                let s = try XCTUnwrap(camera.shot.project(SpoonBallPitchPath.drawn(pitch, at: t), width: size.x, height: size.y))
                XCTAssertTrue(s.x > 0 && s.x < size.x && s.y > 0 && s.y < size.y,
                              "\(pitch.kind) \(pitch.x),\(pitch.y) at \(s), frame \(frame)")
            }
            guard frame == release || frame == release + 12 else { continue }
            for point in [F.handSpot, SIMD3<Float>(0, F.zoneY, 0)] {
                let seen = try XCTUnwrap(camera.shot.project(point, width: size.x, height: size.y))
                let settled = try XCTUnwrap(F.plateSide.project(point, width: size.x, height: size.y))
                XCTAssertLessThan(simd_distance(seen, settled), frame == release ? 12 : 3,
                                  "\(point) at \(seen), not \(settled), frame \(frame)")
            }
        }
        var pitcher = SpoonBallCamera(.moundSide)
        pitcher.follow(.pitching, dt: 1.0 / 60)
        XCTAssertEqual(pitcher.shot, F.pitching, "cut out at contact")
        pitcher.follow(.moundSide, dt: 1.0 / 60)
        XCTAssertEqual(pitcher.shot, F.moundSide, "and cut back in")
        pitcher.follow(.field, dt: 1.0 / 60)
        XCTAssertEqual(pitcher.shot, F.field, "cut out at the switch or the end of the game")
        let others: [F.Shot] = [F.field, F.batting, F.pitching, F.plateSide, F.infield,
                                F.chase(at: B.fielderHomes[6]), F.chase(at: B.fielderHomes[8])]
        for a in others {
            XCTAssertTrue(SpoonBallCamera.turnsRound(from: a, to: F.moundSide), "into the mound shot from \(a)")
            XCTAssertTrue(SpoonBallCamera.turnsRound(from: F.moundSide, to: a), "out of the mound shot to \(a)")
            for b in others { XCTAssertFalse(SpoonBallCamera.turnsRound(from: a, to: b), "\(a) to \(b) glides") }
        }
    }

    /// The batter's phone and the pitcher's each get their own close shot while a pitch is aimed and thrown, hold
    /// it through a ball / strike call, pull out to the field when the ball is put in play, and come back in.
    func testEachPhonePicksItsShot() throws {
        var found: GameSimulator<B>?
        var hitSwing: B.Swing?
        search: for seed in 1...200 as ClosedRange<UInt64> {
            var sim = GameSimulator<B>(playerCount: 2, seed: seed)
            try sim.send(.pitch(B.Aim(kind: .swirl, x: 0, y: 0, accuracy: 1)), as: sim[1])
            let pitch = try XCTUnwrap(sim.state.pitch)
            for _ in 0..<Int((pitch.plateTime + 0.05) * B.stepRate) { try sim.tick(B.dt) }
            let swing = B.Swing(pitch: pitch.number, time: pitch.plateTime)
            try sim.send(.swing(swing), as: sim[0])
            if sim.publicView().hit != nil || sim.publicView().chance != nil {
                found = GameSimulator<B>(playerCount: 2, seed: seed)
                hitSwing = swing
                break search
            }
        }
        var sim = try XCTUnwrap(found, "no ball in play")
        let batter = BaseballClient(me: sim[0])
        let pitcher = BaseballClient(me: sim[1])
        batter.receive(sim.publicView(), at: 0)
        pitcher.receive(sim.publicView(), at: 0)
        XCTAssertEqual(F.shotKind(for: batter, at: 0), .batting)
        XCTAssertEqual(F.shotKind(for: pitcher, at: 0), .moundSide, "the pitcher aims from behind the mound")
        XCTAssertTrue(F.isMirrored(for: pitcher, at: 0))
        XCTAssertFalse(F.isMirrored(for: batter, at: 0))

        try sim.send(.pitch(B.Aim(kind: .swirl, x: 0, y: 0, accuracy: 1)), as: sim[1])
        batter.receive(sim.publicView(), at: 1)
        pitcher.receive(sim.publicView(), at: 1)
        let pitch = try XCTUnwrap(sim.state.pitch)
        XCTAssertEqual(F.shotKind(for: batter, at: 1.5), .plateSide, "the batting side watches the pitch come from low behind the plate")
        XCTAssertEqual(F.shotKind(for: pitcher, at: 1.5), .moundSide, "the pitcher watches it go from behind the mound")
        XCTAssertTrue(F.isMirrored(for: pitcher, at: 1.5))
        XCTAssertFalse(F.isMirrored(for: batter, at: 1.5))

        // My own contact: the batting shot holds a moment for the burst, then follows the ball out.
        let at = try 1 + XCTUnwrap(hitSwing).time
        _ = try XCTUnwrap(batter.swing(at: at))
        XCTAssertNotNil(batter.myContact)
        XCTAssertEqual(F.shotKind(for: batter, at: at + 0.05), .plateSide)
        XCTAssertEqual(F.shotKind(for: batter, at: at + F.contactHold + 0.01), .field)

        // Everyone else pulls out once the play arrives.
        for _ in 0..<Int((pitch.plateTime + 0.05) * B.stepRate) { try sim.tick(B.dt) }
        try sim.send(.swing(B.Swing(pitch: pitch.number, time: pitch.plateTime)), as: sim[0])
        let play = sim.publicView()
        XCTAssertTrue(play.hit != nil || play.chance != nil)
        pitcher.receive(play, at: 5)
        XCTAssertEqual(F.shotKind(for: pitcher, at: 5.05), .moundSide)
        XCTAssertEqual(F.shotKind(for: pitcher, at: 5 + F.contactHold + 0.01), .field)
        batter.receive(play, at: 5)
        XCTAssertEqual(F.shotKind(for: batter, at: 5.5), .field)
    }

    /// At the toy scale every phone, the pitcher's included, cuts at contact straight onto the moving camera's
    /// framing of the play (`SpoonBallFraming.cutsAtContact`), never through the raised pitching shot; today the
    /// pitcher's camera cuts round to the pitching shot and the others ease out of the plate-side shot.
    func testEveryPhoneCutsStraightOntoThePlayAtTheToyScale() throws {
        var found: (sim: GameSimulator<B>, thrown: B.PublicView)?
        for seed in 1...200 as ClosedRange<UInt64> {
            var sim = GameSimulator<B>(playerCount: 4, seed: seed)
            let pitcherID = try XCTUnwrap(sim.publicView().pitcher)
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: 0, accuracy: 1)), as: pitcherID)
            let thrown = sim.publicView()
            let pitch = try XCTUnwrap(sim.state.pitch)
            for _ in 0..<Int((pitch.plateTime + 0.05) * B.stepRate) { try sim.tick(B.dt) }
            try sim.send(.swing(B.Swing(pitch: pitch.number, time: pitch.plateTime)), as: try XCTUnwrap(sim.state.batter))
            if sim.publicView().hit != nil || sim.publicView().chance != nil {
                found = (sim, thrown)
                break
            }
        }
        let (sim, thrown) = try XCTUnwrap(found, "no ball in play")
        let play = sim.publicView()
        let pitcherID = try XCTUnwrap(thrown.pitcher)
        let fielderID = try XCTUnwrap(sim.ids.first { thrown.isFielding($0) && $0 != pitcherID })
        for me in [pitcherID, fielderID] {
            let client = BaseballClient(me: me)
            client.receive(thrown, at: 0)
            var rig = SpoonBallCamera(F.aim(for: client, at: 0.9))
            client.receive(play, at: 1)
            var now = 1.0, moved = false
            while now < 2, !moved {
                let aim = F.aim(for: client, at: now)
                rig.follow(aim, dt: 1.0 / 60)
                if aim.follows {
                    moved = true
                    if toy {
                        XCTAssertEqual(rig.shot, aim.shot, "\(me == pitcherID ? "pitcher" : "fielder"): cut onto the play")
                        XCTAssertNotEqual(rig.shot, F.pitching)
                    } else if me == pitcherID {
                        XCTAssertLessThan(simd_distance(rig.shot.eye, F.pitching.eye), 1, "round to the pitching shot")
                    } else {
                        XCTAssertLessThan(simd_distance(rig.shot.eye, F.plateSide.eye), 1, "easing out of the plate side")
                    }
                }
                now += 1.0 / 60
            }
            XCTAssertTrue(moved, "the camera followed the play")
        }
    }

    /// Every move out of the shots from behind the plate other than onto the play at contact eases, at both
    /// scales: to the field shot when a strikeout ends the half-inning (the switch) or the game. Only the
    /// pitcher's camera cuts there, round out of the mound shot (`testTheCameraIsInThePitchShotByTheRelease`).
    /// The first frame covers a small part of the way, under 1.3 percent of it (under a unit from today's
    /// batting shot, 75 from the field shot; the toy scale's low strike-zone camera is 98 from it).
    func testLeavingThePlateForTheFieldShotEases() {
        for from in [F.ShotKind.plateSide, .batting] {
            var rig = SpoonBallCamera(from)
            rig.follow(F.CameraAim(.field), dt: 1.0 / 60)
            let way = simd_distance(from.shot.eye, F.field.eye)
            XCTAssertLessThan(simd_distance(rig.shot.eye, from.shot.eye), 0.013 * way, "eases out of \(from), no cut")
            XCTAssertGreaterThan(rig.behindPlate, 0.9, "\(from)")
            for _ in 0..<90 { rig.follow(F.CameraAim(.field), dt: 1.0 / 60) }
            XCTAssertLessThan(simd_distance(rig.shot.eye, F.field.eye), 2, "settled on the field shot from \(from)")
        }
    }

    /// A fielder who isn't pitching watches from behind the plate like the batter: the batting shot (and the
    /// batting HUD) while the pitch is aimed, the plate-side shot once it is thrown, never mirrored; only the
    /// pitcher's own phone looks in from behind the mound.
    func testOnlyThePitcherLooksInFromTheMound() throws {
        var sim = GameSimulator<B>(playerCount: 4, seed: 3)
        let view = sim.publicView()
        let pitcherID = try XCTUnwrap(view.pitcher)
        let fielderID = try XCTUnwrap(sim.ids.first { view.isFielding($0) && $0 != pitcherID })
        let fielder = BaseballClient(me: fielderID), pitcher = BaseballClient(me: pitcherID)
        fielder.receive(view, at: 0)
        pitcher.receive(view, at: 0)
        XCTAssertEqual(F.shotKind(for: fielder, at: 0.1), .batting)
        XCTAssertTrue(F.showsBattingHUD(view, me: fielderID))
        XCTAssertEqual(F.shotKind(for: pitcher, at: 0.1), .moundSide)
        try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: 0, accuracy: 1)), as: pitcherID)
        let thrown = sim.publicView()
        fielder.receive(thrown, at: 1)
        pitcher.receive(thrown, at: 1)
        XCTAssertEqual(F.shotKind(for: fielder, at: 1.5), .plateSide)
        XCTAssertTrue(F.showsBattingHUD(thrown, me: fielderID), "so the plate-side shot keeps clear of the batting HUD")
        XCTAssertFalse(F.isMirrored(for: fielder, at: 1.5))
        XCTAssertEqual(F.shotKind(for: pitcher, at: 1.5), .moundSide)
        XCTAssertTrue(F.isMirrored(for: pitcher, at: 1.5))
    }

    /// The pitching aim stick moves the target the way it is pushed on screen in the pitcher's own (mirrored)
    /// shot, through the very call `PitchingControls` makes (`BaseballClient.pitchStickMoved(_:mirrored:at:)`,
    /// which flips x for the mirrored camera): right, left, up, down and diagonally, and held, it reaches the
    /// corner of the aim range and stops there.
    func testThePitchingStickPushesTheTargetTheWayItIsPushed() throws {
        let sim = GameSimulator<B>(playerCount: 2, seed: 4)
        let pitcher = BaseballClient(me: try XCTUnwrap(sim.publicView().pitcher))
        pitcher.receive(sim.publicView(), at: 0)
        let mirrored = F.isMirrored(for: pitcher, at: 0)
        XCTAssertTrue(mirrored, "the pitcher aims from behind the mound")
        let shot = F.shotKind(for: pitcher, at: 0).shot
        var now = 0.0
        func push(_ push: Vec2, mirrored: Bool, steps: Int) -> Vec2? {
            pitcher.placeTarget(.zero, at: now)
            pitcher.pitchStickMoved(push, mirrored: mirrored, at: now)
            for k in 1...steps { pitcher.stepPitchAim(at: now + Double(k) * 0.02) }
            pitcher.pitchStickReleased(at: now + Double(steps) * 0.02)
            // Let it stop, and start the next push later.
            for k in 1...20 { pitcher.stepPitchAim(at: now + Double(steps + k) * 0.02) }
            now += Double(steps + 30) * 0.02
            return pitcher.aimTarget
        }
        func seen(after p: Vec2, on size: SIMD2<Float>, mirrored: Bool = mirrored,
                  steps: Int = 10) throws -> SIMD2<Float> {
            let aim = try XCTUnwrap(push(p, mirrored: mirrored, steps: steps))
            let world = SIMD3<Float>(Float(aim.x) * F.zoneScale, F.zoneY + Float(aim.y) * F.zoneScale, 0.13)
            return try XCTUnwrap(shot.project(world, width: size.x, height: size.y))
        }
        for size in screens {
            let middle = try XCTUnwrap(shot.project([0, F.zoneY, 0.13], width: size.x, height: size.y))
            XCTAssertGreaterThan(try seen(after: Vec2(1, 0), on: size).x, middle.x + 1, "pushed right on \(size)")
            XCTAssertLessThan(try seen(after: Vec2(-1, 0), on: size).x, middle.x - 1, "pushed left on \(size)")
            XCTAssertLessThan(try seen(after: Vec2(0, 1), on: size).y, middle.y - 1, "pushed up on \(size)")
            XCTAssertGreaterThan(try seen(after: Vec2(0, -1), on: size).y, middle.y + 1, "pushed down on \(size)")
            let upRight = try seen(after: Vec2(0.7, 0.7), on: size)
            XCTAssertGreaterThan(upRight.x, middle.x + 1, "up and right goes right on \(size)")
            XCTAssertLessThan(upRight.y, middle.y - 1, "up and right goes up on \(size)")
            let downLeft = try seen(after: Vec2(-0.7, -0.7), on: size)
            XCTAssertLessThan(downLeft.x, middle.x - 1, "down and left goes left on \(size)")
            XCTAssertGreaterThan(downLeft.y, middle.y + 1, "down and left goes down on \(size)")
            XCTAssertLessThan(try seen(after: Vec2(1, 0), on: size, mirrored: false).x, middle.x - 1,
                              "unflipped, a push right would go across on \(size)")
        }
        // Held into a corner for three seconds: it reaches the corner of the aim range, as the pad's corners did,
        // and no further. Mirrored, the screen's top right is the zone's -x, +y.
        let corner = try XCTUnwrap(push(Vec2(1, 1), mirrored: true, steps: 150))
        XCTAssertEqual(corner.x, -B.aimLimit, accuracy: 1e-9)
        XCTAssertEqual(corner.y, B.aimLimit, accuracy: 1e-9)
        let other = try XCTUnwrap(push(Vec2(1, -1), mirrored: false, steps: 150))
        XCTAssertEqual(other.x, B.aimLimit, accuracy: 1e-9)
        XCTAssertEqual(other.y, -B.aimLimit, accuracy: 1e-9)
    }

    /// The pitching controls (`SpoonBallPitchingLayout`, both modes) sit inside the safe area and inside the
    /// pitching shot's keep-clear rectangles: the stick and the chips in the chips' bottom-left, the hint, the
    /// meter, the Throw disc and the picture plate in the pad's bottom-right, on the SE and the 852 x 393 phone
    /// (the rectangles above) and on the 844 x 390 phone (the 852's, held to its own safe area: as far in from the
    /// safe edges and no higher). The touch targets are thumb sized, and nothing overlaps but the Throw disc in
    /// its meter.
    func testThePitchingControlsSitInTheKeepClearCorners() {
        typealias L = SpoonBallPitchingLayout
        var phonesToCheck: [(layout: L, chips: CGRect, pad: CGRect, safe: CGRect)] = phones.map { phone in
            let size = CGSize(width: CGFloat(phone.size.x), height: CGFloat(phone.size.y))
            let inset = CGFloat(phone.inset)
            let bottom = CGFloat(phone.size.y) - CGFloat(phone.safeBottom)
            return (L(size: size, leading: inset, trailing: inset, bottom: bottom), phone.chips, phone.pad,
                    CGRect(x: inset, y: 0, width: size.width - 2 * inset, height: size.height - bottom))
        }
        // The 844 x 390 phone: 47 pt insets, 21 at the bottom.
        let wide = phones[1]
        let size844 = CGSize(width: 844, height: 390)
        let safe844 = CGRect(x: 47, y: 0, width: 750, height: 369)
        let wideSafeRight = CGFloat(wide.size.x - wide.inset)
        let chips844 = CGRect(x: 0, y: wide.chips.minY, width: 47 + (wide.chips.maxX - CGFloat(wide.inset)),
                              height: 390 - wide.chips.minY)
        let padLeft = safe844.maxX - (wideSafeRight - wide.pad.minX)
        let pad844 = CGRect(x: padLeft, y: wide.pad.minY, width: 844 - padLeft, height: 390 - wide.pad.minY)
        phonesToCheck.append((L(size: size844, leading: 47, trailing: 47, bottom: 21), chips844, pad844, safe844))

        for (layout, chips, pad, safe) in phonesToCheck {
            let at = "\(layout.size)"
            for (rect, name) in layout.pieces {
                XCTAssertTrue(safe.contains(rect), "\(name) in the safe area on \(at): \(rect)")
            }
            XCTAssertFalse(layout.aimHint.intersects(layout.chips), "on \(at)")
            for rect in [layout.stick, layout.aimHint, layout.chips] {
                XCTAssertTrue(chips.contains(rect), "\(rect) in the chips' corner \(chips) on \(at)")
            }
            for (rect, name) in [(layout.hint, "hint"), (layout.meter, "meter"), (layout.throwButton, "Throw"),
                                 (layout.plate, "plate")] {
                XCTAssertTrue(pad.contains(rect), "\(name) \(rect) in the pad's corner \(pad) on \(at)")
            }
            // The timing meter: top-right, right under the scoreboard and as wide as it, big (it was 96 x 60), well
            // clear of every thumb piece.
            let batting = SpoonBallLayout(size: layout.size, leading: layout.leading, trailing: layout.trailing,
                                          bottom: layout.bottom)
            XCTAssertEqual(layout.timingMeter.minY, SpoonBallLayout.meterCardTop)
            // Wider than the scoreboard now (John found 176 x 128 cramped), into the free column right of the batter.
            XCTAssertGreaterThanOrEqual(layout.timingMeter.width, batting.scoreboard.width + 10, "wider than the scoreboard")
            XCTAssertGreaterThanOrEqual(layout.timingMeter.height, 136, "big")
            XCTAssertGreaterThan(layout.timingMeter.minY, batting.scoreboard.maxY, "under the scoreboard on \(at)")
            XCTAssertEqual(layout.timingMeter.maxX, batting.scoreboard.maxX, "its right edge on the scoreboard's")
            for (rect, name) in layout.pieces where name != "timing meter" {
                XCTAssertFalse(layout.timingMeter.intersects(rect), "the timing meter clear of the \(name) on \(at)")
            }
            XCTAssertGreaterThan(layout.hint.minY, layout.timingMeter.maxY, "above the hint on \(at)")
            XCTAssertGreaterThanOrEqual(layout.throwButton.minY - layout.timingMeter.maxY, 60, "far above the thumb on \(at)")
            XCTAssertGreaterThanOrEqual(L.chipSide, 44, "a chip is a whole touch target")
            // Each chip carries its name under its symbol ("Sizzler" in 12 pt heavy type is about 46 pt).
            XCTAssertGreaterThanOrEqual(L.chipWidth, 60, "room for the pitch's name")
            // The "Aim" label stands clear of the stick's top (it sat on it at 4 pt in the playtest video).
            XCTAssertGreaterThanOrEqual(layout.stick.minY - layout.aimHint.maxY, 8, "Aim clear of the stick on \(at)")
            XCTAssertGreaterThanOrEqual(layout.plate.width, 110, "the picture reads on \(at)")
            XCTAssertFalse(layout.hint.intersects(layout.meter.insetBy(dx: 0, dy: L.meterPad)), "on \(at)")
            XCTAssertFalse(layout.hint.intersects(layout.plate), "on \(at)")
            XCTAssertFalse(layout.stick.intersects(layout.chips), "on \(at)")
            XCTAssertTrue(layout.meter.contains(layout.throwButton.insetBy(dx: 0, dy: 6)), "on \(at)")
            // The views stack the pieces from these sizes (`PitchingControls`): the same places.
            XCTAssertEqual(layout.meter.width, L.meterWidth)
            XCTAssertEqual(layout.meter.height, L.meterHeight)
            XCTAssertEqual(layout.throwButton.minY - layout.meter.minY, L.throwTop, accuracy: 1e-9)
            XCTAssertEqual(layout.throwButton.maxY - layout.meter.minY, L.clusterHeight, accuracy: 1e-9)
            XCTAssertEqual(layout.plate.height, L.clusterHeight - L.meterPad, accuracy: 1e-9)
            XCTAssertEqual(layout.meter.minY - layout.hint.maxY, L.hintGap - L.meterPad, accuracy: 1e-9)
        }
    }

    func testABallCallKeepsTheCloseShot() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 12)
        let batter = BaseballClient(me: sim[0])
        try sim.send(.pitch(B.Aim(kind: .sizzler, x: 1.5, y: 1.5, accuracy: 1)), as: sim[1])
        let pitch = try XCTUnwrap(sim.state.pitch)
        for _ in 0..<Int((pitch.plateTime + 0.4) * B.stepRate) { try sim.tick(B.dt) }
        try sim.send(.take(pitch.number), as: sim[0])
        XCTAssertEqual(sim.state.call, .ball)
        batter.receive(sim.publicView(), at: 10)
        XCTAssertEqual(F.shotKind(for: batter, at: 11), .plateSide, "no bounce out and back between pitches")
    }

    /// The move: starts gently, never overshoots, and has settled within about half a second; a cut is instant.
    func testTheCameraGlidesAndSettles() {
        var rig = SpoonBallCamera(.field)
        XCTAssertEqual(rig.eye, F.field.eye)
        XCTAssertEqual(rig.behindPlate, 0)
        let start = simd_distance(rig.eye, F.batting.eye)
        var last = start
        var firstStep: Float = 0
        let dt = 1.0 / 60
        for frame in 1...36 {   // 0.6 s
            rig.follow(.batting, dt: dt)
            let d = simd_distance(rig.eye, F.batting.eye)
            XCTAssertLessThanOrEqual(d, last + 1e-4, "never moves away again (no overshoot)")
            if frame == 1 { firstStep = start - d }
            last = d
        }
        XCTAssertLessThan(firstStep, start * 0.02, "a gentle start, not a jump")
        XCTAssertLessThan(last, start * 0.04, "settled by 0.6 s")
        XCTAssertGreaterThan(rig.behindPlate, 0.95)
        for _ in 0..<60 { rig.follow(.batting, dt: dt) }
        XCTAssertTrue(rig.isSettled(on: .batting))
        // The same at 120 Hz and with a dropped frame.
        var fast = SpoonBallCamera(.field), slow = SpoonBallCamera(.field)
        for _ in 0..<60 { fast.follow(.pitching, dt: 1.0 / 120) }
        for _ in 0..<10 { slow.follow(.pitching, dt: 0.05) }
        XCTAssertEqual(simd_distance(fast.eye, slow.eye), 0, accuracy: 0.05, "frame-rate independent")
        // Reduce Motion: a cut.
        rig.follow(.field, dt: dt, cut: true)
        XCTAssertTrue(rig.isSettled(on: .field))
        XCTAssertEqual(rig.behindPlate, 0)
    }
}

final class SpoonBallPastPlateTests: XCTestCase {
    typealias F = SpoonBallFraming

    /// Past the plate a pitch goes straight into the mitt, starting exactly where it crossed: no curve the other
    /// way, no jump.
    func testPastPlateStartsAtThePlateAndEndsInTheMitt() {
        let plate = SIMD3<Float>(0.4, 1.1, 0)
        XCTAssertEqual(F.pastPlate(plate, after: 0), plate)
        XCTAssertEqual(F.pastPlate(plate, after: -1), plate, "never before the plate")
        let mitt = F.pastPlate(plate, after: F.mittSeconds)
        XCTAssertEqual(F.pastPlate(plate, after: 5), mitt, "rests in the mitt")
        // A straight line: the midpoint is halfway.
        let mid = F.pastPlate(plate, after: F.mittSeconds / 2)
        XCTAssertLessThan(simd_length(mid - (plate + mitt) / 2), 1e-5)
    }
}
