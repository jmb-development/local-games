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
        /// Batting shot: the one-row turn strip (330 x 30, 4 pt down, ending 8 pt left of the scoreboard).
        var turnStrip: CGRect
        /// Batting shot: the call slot (200 x 66), 12 pt in from the right, its bottom 120 pt above the bottom of
        /// the safe area (just over the Swing disc).
        var battingBlock: CGRect
        /// Batting shot: the 108 pt Swing disc with its power ring, 8 pt from the corner of the safe area.
        var swingDisc: CGRect
        /// The catch disc (fielding), 16 pt from the corner.
        var catchDisc: CGRect
        var chips: CGRect
        var pad: CGRect
        /// The bottom-left column in the field and pitching shots (`SpoonBallHUD`: 12 pt margin + 200 pt wide, its
        /// top 182 pt above the bottom of the safe area, which is 21 pt up on the 852 x 393 phone).
        var callSlot: CGRect
        /// Below this the home indicator and the bottom edge.
        var notesTop: Float

        /// Every HUD rectangle of the batting shot.
        var battingHUD: [(CGRect, String)] {
            [(chrome, "chrome"), (scoreboard, "scoreboard"), (turnStrip, "turn strip"), (battingBlock, "call slot"),
             (swingDisc, "Swing disc")]
        }
    }

    /// iPhone SE (no insets in landscape) and an 852 x 393 phone (59 pt Dynamic Island insets left and right, 21 at
    /// the bottom). Each rectangle is the element with 2 pt of margin.
    private let phones: [Screen] = [
        Screen(size: [667, 375], inset: 0,
               chrome: CGRect(x: 0, y: 0, width: 94, height: 50),
               scoreboard: CGRect(x: 477, y: 0, width: 190, height: 48),
               turnStrip: CGRect(x: 139, y: 0, width: 334, height: 36),
               battingBlock: CGRect(x: 453, y: 187, width: 214, height: 70),
               swingDisc: CGRect(x: 549, y: 257, width: 118, height: 118),
               catchDisc: CGRect(x: 541, y: 249, width: 126, height: 126),
               chips: CGRect(x: 0, y: 175, width: 190, height: 200),
               pad: CGRect(x: 470, y: 195, width: 197, height: 180),
               callSlot: CGRect(x: 0, y: 191, width: 215, height: 184),
               notesTop: 367),
        Screen(size: [852, 393], inset: 59,
               chrome: CGRect(x: 0, y: 0, width: 153, height: 50),
               scoreboard: CGRect(x: 603, y: 0, width: 249, height: 48),
               turnStrip: CGRect(x: 265, y: 0, width: 334, height: 36),
               battingBlock: CGRect(x: 579, y: 184, width: 273, height: 70),
               swingDisc: CGRect(x: 675, y: 254, width: 177, height: 139),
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

    /// The cookie mound's top (`SpoonBallScene.moundTop`).
    private let moundTop: Float = SpoonBallFraming.boardTop + 1.08

    /// The zone frame's outer edge, from the middle (the chalk bars and their dark edge).
    private let zoneEdge: Float = SpoonBallFraming.zoneScale * 1.12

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
        for pitch in pitchKinds {
            for k in 0...10 {
                let t = B.windup + pitch.flight * Double(k) / 10
                all.append(("\(pitch.kind) \(pitch.x),\(pitch.y) at \(k)", F.drawnPitch(B.pitchPoint(pitch, at: t))))
            }
        }
        return all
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

    /// The batting shot is the view the owner asked for: low behind the plate, centred and square on, looking
    /// straight out at the pitcher. It is the one shot exempt from the 35 degree minimum elevation; its field of
    /// view stays inside the tabletop grammar.
    func testTheBattingShotIsLowBehindThePlate() throws {
        let shot = F.batting
        XCTAssertEqual(shot.eye, [0, 10.5, 15])
        XCTAssertEqual(shot.look, [0, 5.1, 0])
        XCTAssertEqual(shot.fieldOfView, 45)
        XCTAssertEqual(shot.elevation, 19.8, accuracy: 0.2, "low: about 20 degrees down (exempt from the 35 minimum)")
        XCTAssertEqual(shot.azimuth, 0, accuracy: 0.01, "straight behind home")
        // Behind the catcher and above their crouched top, below the batter's and the pitcher's eye-line by far
        // less than the old 35 units up.
        XCTAssertGreaterThan(shot.eye.z, F.catcherSpot.z + F.figureRadius, "behind the catcher")
        XCTAssertGreaterThan(shot.eye.y, F.catcherSpot.y + F.catcherHeight, "above the catcher")
        XCTAssertLessThan(shot.eye.y, 12)
        for size in screens {
            let plate = try XCTUnwrap(shot.project([0, F.boardTop, 0], width: size.x, height: size.y))
            let mound = try XCTUnwrap(shot.project(F.world(B.fielderHomes[0], height: 0), width: size.x, height: size.y))
            XCTAssertEqual(plate.x, size.x / 2, accuracy: 1)
            XCTAssertEqual(mound.x, size.x / 2, accuracy: 1)
            XCTAssertLessThan(mound.y, plate.y)
        }
    }

    /// The strike-zone frame is upright, square to the camera, centred, large (at least 120 pt wide inside the
    /// chalk everywhere: 141 at the top and 127 at the bottom on the SE, because the camera looks a little down on
    /// it) and wholly clear of every HUD element and control.
    func testTheZoneFrameIsBigCentredAndClearOfTheHUD() throws {
        for phone in phones {
            let size = phone.size
            let half = F.zoneScale
            let tl = try XCTUnwrap(F.batting.project([-half, F.zoneY + half, 0], width: size.x, height: size.y))
            let tr = try XCTUnwrap(F.batting.project([half, F.zoneY + half, 0], width: size.x, height: size.y))
            let bl = try XCTUnwrap(F.batting.project([-half, F.zoneY - half, 0], width: size.x, height: size.y))
            let br = try XCTUnwrap(F.batting.project([half, F.zoneY - half, 0], width: size.x, height: size.y))
            XCTAssertGreaterThanOrEqual(tr.x - tl.x, 120, "wide on \(size)")
            XCTAssertGreaterThanOrEqual(br.x - bl.x, 120, "wide on \(size)")
            XCTAssertGreaterThanOrEqual(bl.y - tl.y, 110, "tall on \(size)")
            XCTAssertEqual((tl.x + tr.x) / 2, size.x / 2, accuracy: 0.5, "centred on \(size)")
            XCTAssertEqual(tl.y, tr.y, accuracy: 0.01, "level")
            XCTAssertEqual(tl.x, bl.x, accuracy: 8, "upright: its sides lean in by only a few points")
            XCTAssertEqual(tl.x - bl.x, br.x - tr.x, accuracy: 0.01, "and evenly: it faces the camera")
            let zone = try zoneBox(F.batting, on: size)
            XCTAssertGreaterThan(Float(zone.minX), phone.inset + 16)
            XCTAssertLessThan(Float(zone.maxX), size.x - phone.inset - 16)
            XCTAssertGreaterThan(Float(zone.minY), 50, "below the top strip on \(size)")
            XCTAssertLessThan(Float(zone.maxY), phone.notesTop)
            for (rect, what) in phone.battingHUD {
                XCTAssertFalse(zone.intersects(rect), "the zone under the \(what) on \(size): \(zone)")
            }
        }
        // The numbers in the framing comment.
        let se = try zoneBox(F.batting, on: [667, 375])
        XCTAssertEqual(Float(se.minX), 254, accuracy: 1.5)
        XCTAssertEqual(Float(se.maxX), 413, accuracy: 1.5)
        XCTAssertEqual(Float(se.minY), 144, accuracy: 1.5)
        XCTAssertEqual(Float(se.maxY), 281, accuracy: 1.5)
    }

    /// The pitcher is wholly on screen above the zone (their feet show through its top), clear of the HUD, and by
    /// distance alone under half the batter's size.
    func testThePitcherShowsOverTheZoneAndSmaller() throws {
        for phone in phones {
            let size = phone.size
            let zone = try zoneBox(F.batting, on: size)
            let pitcher = try silhouette(F.batting, feet: F.world(B.fielderHomes[0], height: moundTop), on: size)
            let batter = try silhouette(F.batting, feet: F.batterSpot, on: size)
            XCTAssertGreaterThan(pitcher.minY, 50, "the pitcher's head below the top strip on \(size)")
            XCTAssertLessThan(pitcher.minY, zone.minY - 40, "head and shoulders above the zone on \(size)")
            XCTAssertLessThan(pitcher.maxY, zone.midY, "nothing of the pitcher in the zone's lower half on \(size)")
            XCTAssertEqual(Float(pitcher.midX), size.x / 2, accuracy: 1)
            XCTAssertLessThan(pitcher.height, batter.height * 0.5, "clearly smaller with distance on \(size)")
            XCTAssertLessThan(pitcher.width, batter.width * 0.5)
            XCTAssertGreaterThan(pitcher.height, 60, "and still a readable piece")
            for (rect, what) in phone.battingHUD {
                XCTAssertFalse(pitcher.intersects(rect), "the pitcher under the \(what) on \(size)")
            }
        }
    }

    /// The pitched ball comes straight at the camera: it stays on screen clear of the HUD all the way, grows
    /// about twofold from the hand to the plate, and crosses the zone plane exactly where the pitch is aimed (the
    /// same spot the spoon ring is drawn at for that aim).
    func testThePitchComesAtTheCameraAndGrows() throws {
        for phone in phones {
            let size = phone.size
            let focal = size.y / 2 / tan(F.batting.fieldOfView / 2 * .pi / 180)
            var points: [(String, SIMD3<Float>)] = [("ball in hand", F.handSpot)]
            for pitch in pitchKinds {
                var lastDepth = Float.infinity
                for k in 0...10 {
                    let t = B.windup + pitch.flight * Double(k) / 10
                    let p = F.drawnPitch(B.pitchPoint(pitch, at: t))
                    points.append(("\(pitch.kind) \(pitch.x),\(pitch.y) at \(k)", p))
                    let (depth, _) = try XCTUnwrap(F.batting.depthAndPoint(p, width: size.x, height: size.y))
                    XCTAssertLessThan(depth, lastDepth, "always nearer: it only grows")
                    lastDepth = depth
                }
                // Where it crosses: the zone plane, at the pitch's own spot, which is where a ring aimed there sits.
                let cross = F.drawnPitch(B.pitchPoint(pitch, at: pitch.plateTime))
                XCTAssertEqual(cross, [Float(pitch.x) * F.zoneScale, F.zoneY + Float(pitch.y) * F.zoneScale, 0])
                let onScreen = try XCTUnwrap(F.batting.project(cross, width: size.x, height: size.y))
                let ring = try XCTUnwrap(F.batting.project(F.aimWorld(Vec2(pitch.x, pitch.y)), width: size.x, height: size.y))
                XCTAssertEqual(simd_distance(onScreen, ring), 0, accuracy: 2.5, "the ring marks the crossing on \(size)")
            }
            try check(F.batting, points, on: phone, avoiding: phone.battingHUD)
            let (plateDepth, _) = try XCTUnwrap(F.batting.depthAndPoint([0, F.zoneY, 0], width: size.x, height: size.y))
            let (handDepth, _) = try XCTUnwrap(F.batting.depthAndPoint(F.handSpot, width: size.x, height: size.y))
            XCTAssertGreaterThan(handDepth / plateDepth, 1.9, "it grows about twofold on the way in")
            // Drawn at `plateBallScale`: a quarter of the zone wide at the plate, and still a clear dot in the hand.
            let scale = F.ballScale(distance: plateDepth, behindPlate: 1)
            XCTAssertEqual(scale, F.plateBallScale)
            let atPlate = 2 * F.ballRadius * scale * focal / plateDepth
            let inHand = 2 * F.ballRadius * scale * focal / handDepth
            XCTAssertGreaterThan(atPlate, 30, "on \(size)")
            XCTAssertLessThan(atPlate, 40, "small enough that its crossing point reads on \(size)")
            XCTAssertGreaterThan(inHand, 14, "on \(size)")
        }
        XCTAssertEqual(F.ballScale(distance: 40, behindPlate: 0), 1, "true size in the other close shot")
        XCTAssertEqual(F.ballScale(distance: 153, behindPlate: 0), 1.5, accuracy: 1e-5, "the far boost still applies")
    }

    /// The batter stands beside the plate on the third-base side, wholly in frame, clear of the HUD and not over
    /// the zone; the catcher crouches straight behind the plate and its top shows under the zone, never over it
    /// or over a strike's last stretch.
    func testTheBatterAndTheCatcherStandClearOfTheZone() throws {
        XCTAssertLessThan(F.batterSpot.x, 0, "the third-base side")
        XCTAssertEqual(F.catcherSpot.x, 0, "straight behind the plate")
        XCTAssertEqual(F.catcherSpot.z, 5.5, accuracy: 1e-5)
        XCTAssertEqual(F.catcherHeight, 3.3, accuracy: 1e-4)
        for phone in phones {
            let size = phone.size
            let zone = try zoneBox(F.batting, on: size)
            let batter = try silhouette(F.batting, feet: F.batterSpot, on: size)
            XCTAssertLessThan(batter.maxX, zone.minX - 20, "the batter beside the zone, not over it, on \(size)")
            XCTAssertGreaterThan(Float(batter.minX), phone.inset + 12, "wholly in frame on \(size)")
            XCTAssertGreaterThan(batter.minY, 50)
            XCTAssertLessThan(Float(batter.maxY), size.y - (phone.inset > 0 ? 21 : 0) - 2, "feet above the bottom edge and the home bar on \(size)")
            for (rect, what) in phone.battingHUD {
                XCTAssertFalse(batter.intersects(rect), "the batter under the \(what) on \(size): \(batter)")
            }
            let catcher = try silhouette(F.batting, feet: F.catcherSpot, height: F.catcherHeight, on: size)
            XCTAssertGreaterThan(catcher.minY, zone.maxY + 4, "the catcher's top under the zone on \(size)")
            XCTAssertLessThan(catcher.minY, CGFloat(size.y) - 40, "and showing at the bottom of the screen")
            XCTAssertEqual(Float(catcher.midX), size.x / 2, accuracy: 1, "bottom centre")
            XCTAssertFalse(catcher.intersects(batter), "on \(size)")
            for (rect, what) in phone.battingHUD {
                XCTAssertFalse(catcher.intersects(rect), "the catcher under the \(what) on \(size): \(catcher)")
            }
            // A strike's last stretch (the final fifth of its flight, to every corner of the zone) stays above
            // the catcher's top, even at the ball's drawn size.
            let edge = 1 + B.ballRadius
            for (x, y) in [(-edge, -edge), (0, -edge), (edge, -edge)] {
                let pitch = B.PitchRecord(number: 1, kind: .sizzler, x: x, y: y, aimX: x, aimY: y)
                XCTAssertTrue(pitch.isStrike)
                for k in 8...10 {
                    let p = F.drawnPitch(B.pitchPoint(pitch, at: B.windup + pitch.flight * Double(k) / 10))
                    let s = try XCTUnwrap(F.batting.project(p, width: size.x, height: size.y))
                    XCTAssertLessThan(CGFloat(s.y), catcher.minY, "a low strike at \(k) behind the catcher on \(size)")
                }
            }
        }
    }

    /// The spoon reaches the aim ring: held level from the batter's hands, its bowl is on the ring's middle
    /// wherever the ring is within the hands' travel, and still inside the ring at the far ends of its range.
    func testTheSpoonReachesTheAimRing() {
        XCTAssertEqual(F.spoonPivot.x + F.spoonReach, 0, accuracy: 0.01)
        for (x, y) in [(0.0, 0.0), (0.6, 1.2), (-0.8, -1.6), (0.3, -0.7)] {
            let hands = F.spoonPivot(aim: Vec2(x, y))
            let bowl = hands + [F.spoonReach, 0, 0]
            let ring = F.aimWorld(Vec2(x, y))
            XCTAssertEqual(bowl.x, ring.x, accuracy: 0.01, "on the ring at \(x), \(y)")
            XCTAssertEqual(bowl.y, ring.y, accuracy: 0.01)
        }
        // Across the whole strike zone the bowl stays inside even the smallest ring (beyond the zone the hands
        // run out of travel and the bowl trails the ring).
        for x in [-1.0, 1.0] {
            let bowl = F.spoonPivot(aim: Vec2(x, 0)) + [F.spoonReach, 0, 0]
            let ring = F.aimWorld(Vec2(x, 0))
            XCTAssertLessThan(abs(bowl.x - ring.x), F.aimRadii(power: 1).x, "inside even the smallest ring at \(x)")
            // The hands never leave the batter's body.
            XCTAssertLessThanOrEqual(abs(F.spoonPivot(aim: Vec2(x, 0)).x - F.batterSpot.x), F.figureRadius + 1.7)
        }
    }

    /// The spoon ring faces the camera on the zone plane, with a line of at least 2 pt and a centre mark, wholly
    /// on screen wherever it can be aimed. At its biggest (a tap's ring) it is clear
    /// of every HUD element while it is aimed in the middle half of the zone, and its centre mark always is; at
    /// the far corners of its range the ring's rim can run behind the call slot.
    func testTheSpoonRingReadsAndStaysOnScreen() throws {
        let limit = B.batLimit
        for phone in phones {
            let size = phone.size
            let focal = size.y / 2 / tan(F.batting.fieldOfView / 2 * .pi / 180)
            let (depth, _) = try XCTUnwrap(F.batting.depthAndPoint(F.aimWorld(.zero), width: size.x, height: size.y))
            // `SpoonBallScene` draws the ring's butter line 0.14 of its radii wide and its centre dot 0.44 across.
            let smallest = F.aimRadii(power: 1)
            XCTAssertGreaterThanOrEqual(0.14 * smallest.y * focal / depth, 2, "the line on \(size)")
            XCTAssertGreaterThanOrEqual(0.44 * focal / depth, 8, "the centre mark on \(size)")
            XCTAssertGreaterThan(2 * smallest.x * focal / depth, 50, "the ring itself, fully loaded, on \(size)")
            let biggest = F.aimRadii(power: B.minimumSwingPower)
            func ring(_ ax: Double, _ ay: Double) -> [(String, SIMD3<Float>)] {
                let c = F.aimWorld(Vec2(ax, ay))
                var all: [(String, SIMD3<Float>)] = [("spoon ring's middle at \(ax), \(ay)", c)]
                for k in 0..<24 {
                    let a = Float(k) / 24 * 2 * .pi
                    all.append(("spoon ring at \(ax), \(ay)", c + [biggest.x * cos(a), biggest.y * sin(a), 0]))
                }
                return all
            }
            var anywhere: [(String, SIMD3<Float>)] = []
            for (ax, ay) in [(-limit, limit), (limit, limit), (-limit, -limit), (limit, -limit), (0, limit), (0, -limit)] {
                anywhere += ring(ax, ay)
            }
            for (name, p) in anywhere {
                let s = try XCTUnwrap(F.batting.project(p, width: size.x, height: size.y), name)
                // (Down to the home bar: at its very lowest the ring's rim is 6 pt above it on the wide phone.)
                let bottom = size.y - (phone.inset > 0 ? 21 : 0) - 4
                XCTAssertTrue(s.x > phone.inset + 4 && s.x < size.x - phone.inset - 4 && s.y > 4 && s.y < bottom,
                              "\(name) off the screen at \(s) on \(size)")
            }
            var inZone: [(String, SIMD3<Float>)] = []
            for (ax, ay) in [(-0.5, 0.5), (0.5, 0.5), (-0.5, -0.5), (0.5, -0.5), (0.0, 0.0)] { inZone += ring(ax, ay) }
            // (The batter stands in the ring's way on the left, as a batter does; the HUD never does.)
            try check(F.batting, inZone, on: phone, avoiding: phone.battingHUD)
            // The centre mark is clear of the HUD wherever the ring goes.
            for (ax, ay) in [(-limit, limit), (limit, limit), (-limit, -limit), (limit, -limit)] {
                try check(F.batting, [("ring centre at \(ax), \(ay)", F.aimWorld(Vec2(ax, ay)))], on: phone,
                          avoiding: phone.battingHUD)
            }
        }
    }

    /// The timing cue for this view: a frame in the zone plane that closes on the zone frame as the ball comes
    /// and meets it as the ball crosses. It starts inside the screen, clear of the top strip, and never reaches
    /// under the board.
    func testTheTimingFrameClosesOnTheZone() throws {
        XCTAssertEqual(F.timingFrameHalf(closure: 1), F.timingFrameClosed, accuracy: 1e-6)
        XCTAssertEqual(F.timingFrameHalf(closure: 2), F.timingFrameClosed, accuracy: 1e-6, "it stays closed after")
        XCTAssertEqual(F.timingFrameHalf(closure: 0), F.timingFrameClosed * (1 + F.timingFrameSpread), accuracy: 1e-5)
        XCTAssertLessThan(F.timingFrameHalf(closure: 0.6), F.timingFrameHalf(closure: 0.4))
        XCTAssertGreaterThan(F.timingFrameClosed, zoneEdge, "closed, it sits just outside the zone frame")
        XCTAssertLessThan(F.timingFrameClosed - zoneEdge, 0.3)
        XCTAssertEqual(F.ringRadius(closure: 0, base: 2.6), 2.6 * (1 + F.ringSpread), accuracy: 1e-5, "the glove ring")
        let pitch = B.PitchRecord(number: 1, kind: .sizzler, x: 0, y: 0, aimX: 0, aimY: 0)
        XCTAssertEqual(B.ringClosure(pitch, at: pitch.plateTime), 1, accuracy: 1e-9)
        XCTAssertEqual(B.ringClosure(pitch, at: B.windup), 0, accuracy: 1e-9)
        let open = F.timingFrameHalf(closure: 0)
        for phone in phones {
            let size = phone.size
            let corners: [(String, SIMD3<Float>)] = [("open frame top-left", [-open, F.zoneY + open, 0]),
                                                     ("open frame top-right", [open, F.zoneY + open, 0]),
                                                     ("open frame left foot", [-open, F.boardTop + 0.1, 0]),
                                                     ("open frame right foot", [open, F.boardTop + 0.1, 0])]
            try check(F.batting, corners, on: phone, avoiding: [(phone.chrome, "chrome"), (phone.scoreboard, "scoreboard"),
                                                                (phone.turnStrip, "turn strip"), (phone.swingDisc, "Swing disc")])
            // Its line (0.16 world units) is well over 2 pt.
            let focal = size.y / 2 / tan(F.batting.fieldOfView / 2 * .pi / 180)
            let (depth, _) = try XCTUnwrap(F.batting.depthAndPoint([0, F.zoneY, 0], width: size.x, height: size.y))
            XCTAssertGreaterThan(0.16 * focal / depth, 4)
        }
    }

    /// The zone lights up at the moment: full inside the Perfect band, warming just before, gone soon after.
    func testTheZoneGlowsAtTheMoment() {
        for flight in [0.72, 1.0, 1.4] {
            let perfect = B.timingWindow(flight: flight) * B.perfectFraction
            XCTAssertEqual(F.zoneGlow(closure: 1, flight: flight), 1)
            XCTAssertEqual(F.zoneGlow(closure: 1 + 0.9 * perfect / flight, flight: flight), 1)
            XCTAssertEqual(F.zoneGlow(closure: 1 - 0.9 * perfect / flight, flight: flight), 1)
            XCTAssertEqual(F.zoneGlow(closure: 0.5, flight: flight), 0, "nothing early in the flight")
            XCTAssertEqual(F.zoneGlow(closure: 1 + 0.5 / flight, flight: flight), 0, "gone after")
            let before = 1 - (perfect + 0.12) / flight
            XCTAssertGreaterThan(F.zoneGlow(closure: before, flight: flight), 0, "warming up")
            XCTAssertLessThan(F.zoneGlow(closure: before, flight: flight), 0.6, "but clearly not yet")
        }
    }

    /// From this low the whole field is in the picture: every fielder, every base and a runner leading off each
    /// one is wholly on screen and clear of the chrome, the scoreboard, the turn strip, the call slot and the Swing
    /// disc, and the batter's mark token lies where the shot can see it.
    func testTheWholeFieldSitsClearOfTheBattingHUD() throws {
        for phone in phones {
            let size = phone.size
            for (i, home) in B.fielderHomes.enumerated() where i > 1 {
                let box = try silhouette(F.batting, feet: F.world(home, height: i >= 6 ? F.placematTop : F.boardTop), on: size)
                XCTAssertGreaterThan(box.minY, 36, "fielder \(i) below the top edge and the turn strip on \(size)")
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
            }
            var points: [(String, SIMD3<Float>)] = (1...3).map { ("base \($0)", fieldPoint(B.basePosition($0), F.boardTop)) }
            points.append(("plate", [0, F.boardTop, 0]))
            points.append(("batter's token", F.batterSpot + F.batterTokenOffsetBehindPlate))
            try check(F.batting, points, on: phone, avoiding: phone.battingHUD)
        }
    }

    // MARK: The pitching shot (the pitcher's own phone)

    /// The pitching shot is centred and square on from raised behind the plate, inside the tabletop grammar.
    func testThePitchingShotIsRaisedBehindThePlate() throws {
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
        XCTAssertLessThan(F.handSpot.y, F.figureHeight, "below the top of the piece")
        for phone in phones {
            let size = phone.size
            for shot in [F.batting, F.pitching] {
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
        for phone in phones {
            try check(F.pitching, pitchMustSee, on: phone,
                      avoiding: [(phone.chrome, "chrome"), (phone.scoreboard, "scoreboard"), (phone.chips, "chips"),
                                 (phone.pad, "pad")])
            // The zone is still a good size for the pitcher to see where the pitch went.
            let zone = try zoneBox(F.pitching, on: phone.size)
            XCTAssertGreaterThan(zone.width, 60, "on \(phone.size)")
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

    /// The field shot: the whole mug fence sits below the top strip (no cups behind the scoreboard or the chrome).
    func testTheFieldShotKeepsTheFenceInTheClear() throws {
        let mugTop = F.placematTop + 9.5 * 1.5   // `KitchenProps.mug` is 9.5 cm tall at 1.5 units per cm
        for phone in phones {
            let size = phone.size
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
