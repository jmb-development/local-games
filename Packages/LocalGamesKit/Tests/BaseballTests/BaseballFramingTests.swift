import XCTest
import GameCore
import RealtimeKit
import simd
@testable import Baseball

/// The cameras must show what each moment needs on every phone shape, keep it clear of the HUD, and make the pitch
/// long and big enough to time.
final class BaseballFramingTests: XCTestCase {
    typealias B = Baseball
    typealias F = SpoonBallFraming

    /// The smallest landscape screen (iPhone SE) and a wide one (Pro Max).
    let screens: [SIMD2<Float>] = [[667, 375], [932, 430]]

    private func fieldPoint(_ p: Vec2, _ height: Float) -> SIMD3<Float> { F.world(p, height: height) }

    /// Everything a player tracks: every fielder at home (feet and head), the bases, the plate, the zone frame,
    /// the pitcher's hand and the batter.
    private var tracked: [(String, SIMD3<Float>)] {
        var all: [(String, SIMD3<Float>)] = [
            ("plate", [0, 0, 0]),
            ("zone top", [0, F.zoneY + F.zoneScale * 1.12, 0]),
            ("zone left", [-F.zoneScale * 1.12, F.zoneY, 0]),
            ("zone right", [F.zoneScale * 1.12, F.zoneY, 0]),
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
            // The fence (its feet) too, corner to corner.
            for degrees in stride(from: -45.0, through: 45.0, by: 15) {
                let s = try XCTUnwrap(F.project(fieldPoint(B.polar(101.5, degrees), 0), width: size.x, height: size.y))
                XCTAssertTrue(s.x > 0 && s.x < size.x && s.y > 0 && s.y < size.y, "fence at \(degrees) on \(size)")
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

    /// The pieces are toys against the board: both kinds the same height, a foot well under a third of the way
    /// between bases (under a fifth), and still readable in the deep outfield of the field shot on the smallest
    /// phone (over 21 pt tall). They read apart by silhouette, not size: the mill is the slimmer of the two.
    func testThePiecesAreToySizedAndStillRead() throws {
        let size: SIMD2<Float> = [667, 375]
        let salt = SpoonBallPieces.height(.saltShaker), foot = SpoonBallPieces.footRadius(.saltShaker)
        for i in 6...8 {
            let feet = fieldPoint(B.fielderHomes[i], F.placematTop)
            let top = try XCTUnwrap(F.project(feet + [0, salt, 0], width: size.x, height: size.y))
            let front = try XCTUnwrap(F.project(feet + [0, 0, foot], width: size.x, height: size.y))
            XCTAssertGreaterThan(front.y - top.y, 21, "outfielder \(i)")
        }
        XCTAssertEqual(SpoonBallPieces.kind(team: 0), .saltShaker, "Tomatoes")
        XCTAssertEqual(SpoonBallPieces.kind(team: 1), .pepperMill, "Basils")
        XCTAssertEqual(SpoonBallPieces.height(.pepperMill), SpoonBallPieces.height(.saltShaker), accuracy: 1e-4, "same height")
        XCTAssertEqual(F.figureHeight, SpoonBallPieces.pieceHeight, accuracy: 1e-4)
        XCTAssertLessThan(2 * F.figureRadius, Float(B.baseDistance) / 5, "a foot under a fifth of the base path")
        XCTAssertLessThan(F.figureHeight, Float(B.baseDistance) / 4)
        XCTAssertLessThan(SpoonBallPieces.footRadius(.pepperMill), SpoonBallPieces.footRadius(.saltShaker) - 0.4,
                          "they differ by silhouette")
    }

    /// In the pitch shot the pitcher (and every infielder) looks smaller than the batter in front only because
    /// they are further from the camera: narrower and shorter on screen, with every piece the same size.
    func testThePitcherIsSmallerThanTheBatterByPerspective() throws {
        let moundTop = F.boardTop + 1.08
        for phone in phones {
            let size = phone.size
            func extent(_ feet: SIMD3<Float>) throws -> (width: Float, height: Float) {
                let l = try XCTUnwrap(F.batting.project(feet + [-F.figureRadius, F.figureHeight / 2, 0], width: size.x, height: size.y))
                let r = try XCTUnwrap(F.batting.project(feet + [F.figureRadius, F.figureHeight / 2, 0], width: size.x, height: size.y))
                let top = try XCTUnwrap(F.batting.project(feet + [0, F.figureHeight, 0], width: size.x, height: size.y))
                let bottom = try XCTUnwrap(F.batting.project(feet, width: size.x, height: size.y))
                return (r.x - l.x, bottom.y - top.y)
            }
            let batter = try extent(F.batterSpot)
            let pitcher = try extent(F.world(B.fielderHomes[0], height: moundTop))
            XCTAssertGreaterThan(batter.width / pitcher.width, 1.3, "on \(size)")
            // Seen more from above, the near batter is foreshortened: on screen it is still a little taller.
            XCTAssertGreaterThan(batter.height / pitcher.height, 1.02, "on \(size)")
            for i in 2...5 {
                let infielder = try extent(F.world(B.fielderHomes[i], height: F.boardTop))
                XCTAssertLessThan(infielder.width, pitcher.width, "infielder \(i) on \(size)")
            }
        }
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
        /// The batting controls: the power picker (three 44 pt chips) over the 108 pt Swing disc, 16 pt from the
        /// corner of the safe area.
        var swingControls: CGRect
        /// The catch disc alone (fielding).
        var catchDisc: CGRect
        var chips: CGRect
        var pad: CGRect
        /// The bottom-left column (`SpoonBallHUD`: 12 pt margin + 200 pt wide, its top 182 pt above the bottom of
        /// the safe area, which is 21 pt up on the 852 x 393 phone).
        var callSlot: CGRect
        /// Below this the home indicator and the bottom edge.
        var notesTop: Float
    }

    /// iPhone SE (no insets in landscape) and an 852 x 393 phone (59 pt Dynamic Island insets left and right, 21 at
    /// the bottom).
    private let phones: [Screen] = [
        Screen(size: [667, 375], inset: 0,
               chrome: CGRect(x: 0, y: 0, width: 94, height: 50),
               scoreboard: CGRect(x: 477, y: 0, width: 190, height: 48),
               swingControls: CGRect(x: 541, y: 101, width: 126, height: 274),
               catchDisc: CGRect(x: 541, y: 249, width: 126, height: 126),
               chips: CGRect(x: 0, y: 175, width: 190, height: 200),
               pad: CGRect(x: 470, y: 195, width: 197, height: 180),
               callSlot: CGRect(x: 0, y: 191, width: 215, height: 184),
               notesTop: 367),
        Screen(size: [852, 393], inset: 59,
               chrome: CGRect(x: 0, y: 0, width: 153, height: 50),
               scoreboard: CGRect(x: 603, y: 0, width: 249, height: 48),
               swingControls: CGRect(x: 667, y: 98, width: 185, height: 295),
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

    /// What must be seen while a pitch is up: the pitcher (feet, head and both sides), the ball in the hand and
    /// all along its drawn flight for pitches to every corner, the plate and the zone frame, the batter (and the
    /// far side of their foot), and the closed timing ring round the plate.
    private var pitchMustSee: [(String, SIMD3<Float>)] {
        let ring = F.plateRingRadius, h = F.boardTop
        let moundTop = F.boardTop + 1.08   // the cookie mound (`SpoonBallScene.moundTop`)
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
        all += circle("closed ring", radius: ring, height: h)
        let edge = F.zoneScale * 1.12
        for (x, y) in [(-edge, edge), (edge, edge), (-edge, -edge), (edge, -edge)] {
            all.append(("zone corner \(x), \(y)", [x, F.zoneY + y, 0]))
        }
        for pitch in pitchKinds {
            for k in 0...10 {
                let t = B.windup + pitch.flight * Double(k) / 10
                all.append(("\(pitch.kind) \(pitch.x),\(pitch.y) at \(k)", F.drawnPitch(B.pitchPoint(pitch, at: t))))
            }
        }
        return all
    }

    /// Points round a ring on the board, every 10 degrees.
    private func circle(_ name: String, radius: Float, height: Float) -> [(String, SIMD3<Float>)] {
        stride(from: 0, to: 360, by: 10).map { (d: Int) -> (String, SIMD3<Float>) in
            let a = Float(d) * .pi / 180
            return ("\(name) at \(d) deg", [radius * cos(a), height, radius * sin(a)])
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

    /// The pitch shot is centred and square on from behind the plate, inside the tabletop grammar, and the
    /// pitcher's phone sees the same picture as everyone else's.
    func testThePitchShotIsCentredBehindThePlate() {
        for shot in [F.batting, F.pitching] {
            XCTAssertGreaterThanOrEqual(shot.fieldOfView, 38)
            XCTAssertLessThanOrEqual(shot.fieldOfView, 45)
            XCTAssertGreaterThanOrEqual(shot.elevation, 35)
            XCTAssertLessThanOrEqual(shot.elevation, 55)
            XCTAssertEqual(shot.azimuth, 0, accuracy: 0.01, "straight behind home")
            XCTAssertEqual(shot.eye.x, 0)
            XCTAssertEqual(shot.look.x, 0)
            XCTAssertGreaterThan(shot.eye.z, 0, "behind the plate")
        }
        XCTAssertEqual(F.batting.elevation, 41, accuracy: 0.3)
        XCTAssertEqual(F.batting, F.pitching)
        // The plate is in the middle of the screen across, the pitcher straight above it.
        for size in screens {
            let plate = F.batting.project([0, F.boardTop, 0], width: size.x, height: size.y)!
            let mound = F.batting.project(F.world(B.fielderHomes[0], height: 0), width: size.x, height: size.y)!
            XCTAssertEqual(plate.x, size.x / 2, accuracy: 1)
            XCTAssertEqual(mound.x, size.x / 2, accuracy: 1)
            XCTAssertLessThan(mound.y, plate.y)
        }
    }

    /// Nothing stands between the pitch camera and the plate: the stepped-aside catcher's silhouette (and the
    /// batter's) covers none of the plate's ring, the zone frame or the pitch's last stretch.
    func testNobodyStandsOverThePlateInThePitchShot() throws {
        let ring = F.plateRingRadius
        var guarded: [SIMD3<Float>] = circle("ring", radius: ring, height: F.boardTop).map(\.1)
        let edge = F.zoneScale * 1.12
        guarded += [[-edge, F.zoneY + edge, 0], [edge, F.zoneY + edge, 0], [-edge, F.zoneY - edge, 0], [edge, F.zoneY - edge, 0]]
        for phone in phones {
            let size = phone.size
            for (who, spot) in [("catcher", F.catcherCloseSpot), ("batter", F.batterSpot)] {
                var xs: [Float] = [], ys: [Float] = []
                for k in 0..<12 {
                    let a = Float(k) / 12 * 2 * .pi
                    for h in [Float(0), F.figureHeight] {
                        let p = try XCTUnwrap(F.batting.project(spot + [F.figureRadius * cos(a), h, F.figureRadius * sin(a)],
                                                                width: size.x, height: size.y))
                        xs.append(p.x)
                        ys.append(p.y)
                    }
                }
                let box = CGRect(x: CGFloat(xs.min()!), y: CGFloat(ys.min()!), width: CGFloat(xs.max()! - xs.min()!),
                                 height: CGFloat(ys.max()! - ys.min()!))
                for p in guarded {
                    let s = try XCTUnwrap(F.batting.project(p, width: size.x, height: size.y))
                    XCTAssertFalse(box.contains(CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))), "the \(who) covers \(p) on \(size)")
                }
            }
        }
    }

    /// The tomato waits beside the pitcher, not over the head, and leaves the hand onto its true line.
    func testTheBallWaitsBesideThePitcher() throws {
        let pitcher = F.world(B.fielderHomes[0], height: 0)
        XCTAssertGreaterThan(F.handSpot.x - pitcher.x, F.figureRadius + F.ballRadius, "out to the side")
        XCTAssertLessThan(F.handSpot.y, F.figureHeight, "below the top of the piece")
        for phone in phones {
            let size = phone.size
            let hand = try XCTUnwrap(F.batting.project(F.handSpot, width: size.x, height: size.y))
            let side = try XCTUnwrap(F.batting.project(pitcher + [F.figureRadius, F.figureHeight / 2, 0], width: size.x, height: size.y))
            XCTAssertGreaterThan(hand.x, side.x + 8, "clear of the pitcher's body on \(size)")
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

    /// The batting shot: the pitcher, the whole flight to every corner, the plate, the batter and the ring are all
    /// in the free middle of both phones, clear of the turn pill, the scoreboard, the swing disc and the notes.
    func testTheBattingShotShowsTheWholePitchClearOfTheHUD() throws {
        for phone in phones {
            var points = pitchMustSee
            // The open ring at the release too (it starts big and closes).
            points += circle("open ring", radius: F.approachRadius(closure: 0), height: F.boardTop)
            // The pitch's shadow on the board, all the way in.
            for (name, p) in pitchMustSee where name.contains(" at ") && !name.contains("ring") {
                points.append(("shadow of \(name)", [p.x, F.boardTop, p.z]))
            }
            // The spoon ring at its biggest (a soft swing) wherever it can be aimed.
            let r = F.aimRadii(power: B.SwingPower.soft.value)
            let limit = B.batLimit
            for (ax, ay) in [(-limit, limit), (limit, limit), (-limit, -limit), (limit, -limit), (0, 0)] {
                let c = F.aimWorld(Vec2(ax, ay))
                for (dx, dy) in [(-r.x, 0), (r.x, 0), (0, r.y), (0, -r.y)] as [(Float, Float)] {
                    points.append(("spoon ring at \(ax), \(ay)", c + [dx, dy, 0]))
                }
            }
            try check(F.batting, points, on: phone,
                      avoiding: [(phone.chrome, "chrome"), (phone.scoreboard, "scoreboard"), (phone.swingControls, "swing controls"),
                                 (phone.callSlot, "bottom-left column")])
        }
    }

    /// The pitching shot: the same things, clear of the pitch chips (bottom-left) and the pad (bottom-right).
    func testThePitchingShotShowsTheZoneClearOfThePad() throws {
        for phone in phones {
            try check(F.pitching, pitchMustSee, on: phone,
                      avoiding: [(phone.chrome, "chrome"), (phone.scoreboard, "scoreboard"), (phone.chips, "chips"),
                                 (phone.pad, "pad")])
        }
    }

    /// The pitch travels a long way down the batting shot toward the player (it went about 75 pt in the field
    /// camera), the tomato grows as it comes, and the ring is clearly bigger than the ball.
    func testThePitchTravelsALongWayInTheBattingShot() throws {
        let release = F.pitchWorld(B.PitchPoint(x: B.releasePoint.x, y: B.releasePoint.y, depth: 0, released: true))
        let contact = SIMD3<Float>(0, F.zoneY, 0)
        for phone in phones {
            let size = phone.size
            let old = try XCTUnwrap(F.field.project(release, width: size.x, height: size.y))
                - XCTUnwrap(F.field.project(contact, width: size.x, height: size.y))
            let from = try XCTUnwrap(F.batting.project(release, width: size.x, height: size.y))
            let to = try XCTUnwrap(F.batting.project(contact, width: size.x, height: size.y))
            XCTAssertLessThan(simd_length(old), 105, "the field camera's short flight (87 pt on the SE)")
            XCTAssertGreaterThan(simd_length(from - to), 115, "a long flight on \(size)")
            XCTAssertGreaterThan(to.y - from.y, 110, "down the screen, toward the player")
            XCTAssertEqual(to.x, size.x / 2, accuracy: 1, "into the middle of the screen")
            // The ball at the plate.
            let left = try XCTUnwrap(F.batting.project(contact - [F.ballRadius, 0, 0], width: size.x, height: size.y))
            let right = try XCTUnwrap(F.batting.project(contact + [F.ballRadius, 0, 0], width: size.x, height: size.y))
            let (depth, _) = try XCTUnwrap(F.batting.depthAndPoint(contact, width: size.x, height: size.y))
            let focal = size.y / 2 / tan(F.batting.fieldOfView / 2 * .pi / 180)
            XCTAssertGreaterThan(2 * F.ballRadius * focal / depth, 20, "the tomato is about 22 pt across at the plate")
            let (handDepth, _) = try XCTUnwrap(F.batting.depthAndPoint(F.handSpot, width: size.x, height: size.y))
            XCTAssertGreaterThan(handDepth / depth, 1.15, "and grows on the way in")
            XCTAssertGreaterThan(simd_length(right - left), 15)
            // The closed ring spans well over twice the ball.
            let ringL = try XCTUnwrap(F.batting.project([-F.plateRingRadius, F.boardTop, 0], width: size.x, height: size.y))
            let ringR = try XCTUnwrap(F.batting.project([F.plateRingRadius, F.boardTop, 0], width: size.x, height: size.y))
            XCTAssertGreaterThan(simd_length(ringR - ringL), 2 * 2 * F.ballRadius * focal / depth)
            // The ball is drawn at true size here.
            XCTAssertEqual(F.ballBoost(distance: simd_distance(release, F.batting.eye)), 1)
        }
    }

    func testRingClosesSteadilyOnThePlate() {
        XCTAssertEqual(F.approachRadius(closure: 1), F.plateRingRadius, accuracy: 1e-6)
        XCTAssertEqual(F.approachRadius(closure: 2), F.plateRingRadius, accuracy: 1e-6, "it stays closed after")
        XCTAssertEqual(F.approachRadius(closure: 0), F.plateRingRadius * (1 + F.plateRingSpread), accuracy: 1e-5)
        XCTAssertLessThan(F.approachRadius(closure: 0.6), F.approachRadius(closure: 0.4))
        XCTAssertEqual(F.ringRadius(closure: 0, base: 2.6), 2.6 * (1 + F.ringSpread), accuracy: 1e-5, "the glove ring")
        let pitch = B.PitchRecord(number: 1, kind: .sizzler, x: 0, y: 0, aimX: 0, aimY: 0)
        XCTAssertEqual(B.ringClosure(pitch, at: pitch.plateTime), 1, accuracy: 1e-9)
        XCTAssertEqual(B.ringClosure(pitch, at: B.windup), 0, accuracy: 1e-9)
    }

    /// The plate lights up at the moment: full inside the Perfect band, warming just before, gone soon after.
    func testThePlateGlowsAtTheMoment() {
        for flight in [0.72, 1.0, 1.4] {
            let perfect = B.timingWindow(flight: flight) * B.perfectFraction
            XCTAssertEqual(F.plateGlow(closure: 1, flight: flight), 1)
            XCTAssertEqual(F.plateGlow(closure: 1 + 0.9 * perfect / flight, flight: flight), 1)
            XCTAssertEqual(F.plateGlow(closure: 1 - 0.9 * perfect / flight, flight: flight), 1)
            XCTAssertEqual(F.plateGlow(closure: 0.5, flight: flight), 0, "nothing early in the flight")
            XCTAssertEqual(F.plateGlow(closure: 1 + 0.5 / flight, flight: flight), 0, "gone after")
            let before = 1 - (perfect + 0.12) / flight
            XCTAssertGreaterThan(F.plateGlow(closure: before, flight: flight), 0, "warming up")
            XCTAssertLessThan(F.plateGlow(closure: before, flight: flight), 0.6, "but clearly not yet")
        }
    }

    /// The batter stands clear of the zone frame, and the spoon at contact reaches the middle of the plate.
    func testTheBatterStandsBesideThePlate() {
        XCTAssertLessThan(F.batterSpot.x + F.figureRadius, -F.zoneScale * 1.12)
        XCTAssertEqual(F.spoonPivot.x + F.spoonReach, 0, accuracy: 0.01)
        // The pitcher's hand is in front of the mound.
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

    /// A piece's silhouette on screen (its foot circle at the feet and at head height), as a box.
    private func silhouette(_ shot: F.Shot, feet: SIMD3<Float>, on size: SIMD2<Float>) throws -> CGRect {
        // The foot ring, the body's shoulder and the cap (a salt's dome narrows to a point, a mill's knob is
        // slimmer still), so the box is the piece's own outline, a little generous.
        var xs: [Float] = [], ys: [Float] = []
        let rings: [(height: Float, radius: Float)] = [(0, F.figureRadius), (0.8 * F.figureHeight, 0.8 * F.figureRadius),
                                                       (F.figureHeight, 0.35 * F.figureRadius)]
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

    /// In the pitch shot every fielder is either wholly on screen, clear of the top strip (the chrome and the
    /// scoreboard) and the controls, or wholly above the top edge (the outfielders): no head runs under the HUD
    /// and nobody is cut in half by the edge.
    func testFarFieldersAreClearOfTheTopStripInThePitchShot() throws {
        let moundTop = F.boardTop + 1.08
        for phone in phones {
            let size = phone.size
            for (i, home) in B.fielderHomes.enumerated() where i != 1 {
                let ground: Float = i == 0 ? moundTop : i >= 6 ? F.placematTop : F.boardTop
                let box = try silhouette(F.batting, feet: F.world(home, height: ground), on: size)
                if box.maxY < 0 { continue }   // wholly above the picture
                XCTAssertGreaterThan(box.minY, 4, "fielder \(i) cut by the top edge on \(size)")
                for (rect, what) in [(phone.chrome, "chrome"), (phone.scoreboard, "scoreboard"),
                                     (phone.swingControls, "swing controls"), (phone.callSlot, "bottom-left column"),
                                     (phone.chips, "chips"), (phone.pad, "pad")] {
                    XCTAssertFalse(box.intersects(rect), "fielder \(i) under the \(what) on \(size): \(box)")
                }
            }
            for i in 6...8 {
                let box = try silhouette(F.batting, feet: F.world(B.fielderHomes[i], height: F.placematTop), on: size)
                XCTAssertLessThan(box.maxY, 0, "outfielder \(i) out of the pitch shot altogether on \(size)")
            }
            // The batter and the stepped-aside catcher clear the bottom-left column and the controls too.
            for (who, spot) in [("batter", F.batterSpot), ("catcher", F.catcherCloseSpot)] {
                let box = try silhouette(F.batting, feet: spot, on: size)
                for (rect, what) in [(phone.swingControls, "swing controls"), (phone.callSlot, "bottom-left column"),
                                     (phone.chips, "chips"), (phone.pad, "pad")] {
                    XCTAssertFalse(box.intersects(rect), "the \(who) under the \(what) on \(size): \(box)")
                }
                XCTAssertLessThan(Float(box.maxY), phone.notesTop, "the \(who) above the bottom edge on \(size)")
            }
        }
    }

    /// A runner waiting on a base stands beside the fielder there, not in front of them, in both shots.
    func testRunnersStandBesideTheFieldersOnTheBases() throws {
        for shot in [F.batting, F.field] {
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

    /// The field shot: the nearest piece (the catcher, to the front of its foot) stands clear of the bottom edge,
    /// and the whole mug fence sits below the top strip (no cups behind the scoreboard or the chrome).
    func testTheFieldShotKeepsTheCatcherAndTheFenceInTheClear() throws {
        let mugTop = F.placematTop + 9.5 * 1.5   // `KitchenProps.mug` is 9.5 cm tall at 1.5 units per cm
        for phone in phones {
            let size = phone.size
            let catcher = try silhouette(F.field, feet: F.world(B.fielderHomes[1], height: F.boardTop), on: size)
            XCTAssertLessThan(Float(catcher.maxY), phone.notesTop - 8, "catcher above the bottom edge on \(size)")
            for degrees in stride(from: -45.0, through: 45.0, by: 7.5) {
                let foot = fieldPoint(B.polar(B.fenceDistance + 3.5, degrees), 0)
                for dx in [Float(-6.3), 0, 6.3] {
                    let top = try XCTUnwrap(F.field.project([foot.x + dx, mugTop, foot.z], width: size.x, height: size.y))
                    let point = CGPoint(x: CGFloat(top.x), y: CGFloat(top.y))
                    XCTAssertFalse(phone.scoreboard.contains(point), "mug at \(degrees) under the scoreboard on \(size)")
                    XCTAssertFalse(phone.chrome.contains(point), "mug at \(degrees) under the chrome on \(size)")
                }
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

    // MARK: Which shot, and the move between shots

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
        XCTAssertEqual(F.shotKind(for: pitcher, at: 0), .pitching)

        try sim.send(.pitch(B.Aim(kind: .swirl, x: 0, y: 0, accuracy: 1)), as: sim[1])
        batter.receive(sim.publicView(), at: 1)
        pitcher.receive(sim.publicView(), at: 1)
        let pitch = try XCTUnwrap(sim.state.pitch)
        XCTAssertEqual(F.shotKind(for: batter, at: 1.5), .batting)
        XCTAssertEqual(F.shotKind(for: pitcher, at: 1.5), .pitching)

        // My own contact: the batting shot holds a moment for the burst, then follows the ball out.
        let at = try 1 + XCTUnwrap(hitSwing).time
        _ = try XCTUnwrap(batter.swing(at: at))
        XCTAssertNotNil(batter.myContact)
        XCTAssertEqual(F.shotKind(for: batter, at: at + 0.05), .batting)
        XCTAssertEqual(F.shotKind(for: batter, at: at + F.contactHold + 0.01), .field)

        // Everyone else pulls out once the play arrives.
        for _ in 0..<Int((pitch.plateTime + 0.05) * B.stepRate) { try sim.tick(B.dt) }
        try sim.send(.swing(B.Swing(pitch: pitch.number, time: pitch.plateTime)), as: sim[0])
        let play = sim.publicView()
        XCTAssertTrue(play.hit != nil || play.chance != nil)
        pitcher.receive(play, at: 5)
        XCTAssertEqual(F.shotKind(for: pitcher, at: 5.05), .pitching)
        XCTAssertEqual(F.shotKind(for: pitcher, at: 5 + F.contactHold + 0.01), .field)
        batter.receive(play, at: 5)
        XCTAssertEqual(F.shotKind(for: batter, at: 5.5), .field)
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
        XCTAssertEqual(F.shotKind(for: batter, at: 11), .batting, "no bounce out and back between pitches")
    }

    /// The move: starts gently, never overshoots, and has settled within about half a second; a cut is instant.
    func testTheCameraGlidesAndSettles() {
        var rig = SpoonBallCamera(.field)
        XCTAssertEqual(rig.eye, F.field.eye)
        XCTAssertEqual(rig.closeness, 0)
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
        XCTAssertGreaterThan(rig.closeness, 0.95)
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
        XCTAssertEqual(rig.closeness, 0)
    }
}
