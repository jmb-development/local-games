import XCTest
import Foundation
import GameCore
import AppUI
import RealtimeKit
@testable import Baseball

/// The play controls drawn with the control kit (CONTROLS-DESIGN.md): where the fielding pair (Catch and Dive) and
/// the stick at rest, the runner controls (the picker, Go and Back, the hint) and the throw pad's plate sit on
/// every screen the game is played on, phones and an iPad, with the kit's own sizes, measured against what the
/// cameras keep clear (the corners the camera tests measure, and the zone, the pitch and the spoon ring as the
/// batting shots project them); the numbers the timing rings show; and which set of controls a phone shows when.
/// The touches are unchanged, so the behaviour suites (throw, chase, running) still cover what they send.
final class BaseballControlLayoutTests: XCTestCase {
    typealias B = Baseball
    typealias F = SpoonBallFraming
    typealias L = SpoonBallActionLayout

    /// A landscape screen and its safe area (leading, trailing, bottom), plus the iPad's thumb-reach insets, as the
    /// views add them (`spoonBallThumbReach`, `ThumbReach`; zero on a phone).
    struct Screen {
        var size: CGSize
        var leading: CGFloat
        var trailing: CGFloat
        var bottom: CGFloat

        var reachX: CGFloat { CGFloat(ThumbReach.sideInset(width: Double(size.width), height: Double(size.height))) }
        var reachY: CGFloat { CGFloat(ThumbReach.bottomInset(width: Double(size.width), height: Double(size.height))) }
        var isPhone: Bool { reachX == 0 && reachY == 0 }
        var safe: CGRect {
            CGRect(x: leading, y: 0, width: size.width - leading - trailing, height: size.height - bottom)
        }
        var name: String { "\(Int(size.width)) x \(Int(size.height)) (\(Int(leading))/\(Int(trailing))/\(Int(bottom)))" }

        /// The layout as the views place it: each corner moved in by the thumb reach.
        var actions: L {
            L(size: size, leading: leading + reachX, trailing: trailing + reachX, bottom: bottom + reachY)
        }

        /// The batting shot's layout, as the HUD draws it (no thumb reach: the HUD stays at the edges).
        var batting: SpoonBallLayout {
            SpoonBallLayout(size: size, leading: leading, trailing: trailing, bottom: bottom)
        }

        /// The screen for the projection.
        var projection: SIMD2<Float> { [Float(size.width), Float(size.height)] }
    }

    /// The SE, a notched 6.1-inch phone, the Dynamic Island phones (an island on one side only either way round
    /// too: the game turns with the phone) and a 12.9-inch iPad in landscape.
    static let screens: [Screen] = [
        Screen(size: CGSize(width: 667, height: 375), leading: 0, trailing: 0, bottom: 0),
        Screen(size: CGSize(width: 844, height: 390), leading: 47, trailing: 47, bottom: 21),
        Screen(size: CGSize(width: 852, height: 393), leading: 59, trailing: 59, bottom: 21),
        Screen(size: CGSize(width: 852, height: 393), leading: 59, trailing: 0, bottom: 21),
        Screen(size: CGSize(width: 852, height: 393), leading: 0, trailing: 59, bottom: 21),
        Screen(size: CGSize(width: 932, height: 430), leading: 59, trailing: 59, bottom: 21),
        Screen(size: CGSize(width: 1366, height: 1024), leading: 0, trailing: 0, bottom: 20),
    ]

    /// The corners of a phone's screen the cameras keep clear of the play in the field shot, as the camera tests
    /// measure them, each with 2 pt of margin: the catch disc's corner, 126 pt in from the safe area's bottom-right
    /// corner (`BaseballFollowCameraTests.hud`, `BaseballFramingTests`' `catchDisc`: x 541 on the SE, 667 on the
    /// 852 x 393 phone); the pitching pad's corner, 197 pt in and 177 pt up (`BaseballFramingTests`' `pad`: x 470,
    /// y 195 on the SE, x 595 on the wide phone); and the bottom-left column (`SpoonBallLayout.column`). Each runs
    /// to the screen's edges.
    struct KeptClear {
        var catchDisc: CGRect
        var padCorner: CGRect
        var column: CGRect

        init(_ screen: Screen) {
            let right = screen.safe.maxX, floor = screen.safe.maxY
            func corner(_ across: CGFloat, _ up: CGFloat) -> CGRect {
                CGRect(x: right - across, y: floor - up, width: screen.size.width - (right - across),
                       height: screen.size.height - (floor - up))
            }
            catchDisc = corner(126, 126)
            padCorner = corner(197, 177)
            column = screen.batting.column.insetBy(dx: -2, dy: -2)
        }
    }

    func testTheScreensAreThePhonesAndAnIPad() {
        XCTAssertEqual(Self.screens[0].reachX, 0, "no thumb-reach inset on a phone")
        XCTAssertEqual(Self.screens[2].reachY, 0)
        XCTAssertGreaterThan(Self.screens.last!.reachX, 20, "the iPad's corners move in")
        XCTAssertGreaterThan(Self.screens.last!.reachY, 24)
        // The kept-clear corners are the camera tests' own rectangles on the two phones they measure.
        let se = KeptClear(Self.screens[0]), wide = KeptClear(Self.screens[2])
        XCTAssertEqual(se.catchDisc, CGRect(x: 541, y: 249, width: 126, height: 126))
        XCTAssertEqual(wide.catchDisc, CGRect(x: 667, y: 246, width: 185, height: 147))
        XCTAssertTrue(CGRect(x: 470, y: 195, width: 197, height: 180).contains(se.padCorner))
        XCTAssertTrue(CGRect(x: 595, y: 195, width: 257, height: 198).contains(wide.padCorner))
    }

    // MARK: The kit's sizes

    /// The play layouts use the kit's own numbers: the ring round an action button, and the base picker's size.
    func testTheKitGeometry() {
        XCTAssertEqual(SpoonBallKitGeometry.ringReach, 14)
        // 58 pt bases with All in the middle: the bases stand far enough out that a halo clears All by the gap.
        let spread = SpoonBallKitGeometry.pickerSpread(58, hasCentre: true)
        XCTAssertEqual(spread - 29 - SpoonBallKitGeometry.haloReach - SpoonBallKitGeometry.centreSide(58) / 2,
                       SpoonBallKitGeometry.centreGap, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(SpoonBallKitGeometry.centreSide(58), 44, "All is a whole touch target")
        XCTAssertEqual(SpoonBallKitGeometry.pickerSide(buttonSide: 72, hasCentre: false), 2 * 72 * 0.98 + 72 + 16,
                       accuracy: 1e-9)
        XCTAssertEqual(SpoonBallKitGeometry.pickerSide(buttonSide: 30, hasCentre: false),
                       SpoonBallKitGeometry.pickerSide(buttonSide: 52, hasCentre: false), "never smaller than 52 pt bases")
        // The runner picker (no best-throw halo): every base still clears All by the gap, and bases next to each
        // other (a quarter turn apart) stay clear of each other.
        let b = L.runnerBase, packed = SpoonBallKitGeometry.pickerSpread(b, hasCentre: true, halo: false)
        XCTAssertGreaterThanOrEqual(packed - b / 2 - SpoonBallKitGeometry.centreSide(b) / 2,
                                    SpoonBallKitGeometry.centreGap - 1e-9)
        XCTAssertGreaterThan(packed * 2.squareRoot(), b, "neighbouring bases apart")
        XCTAssertLessThan(L.pickerSide, SpoonBallKitGeometry.pickerSide(buttonSide: b, hasCentre: true))
        XCTAssertGreaterThanOrEqual(b, 44, "each base a whole touch target")
        XCTAssertGreaterThanOrEqual(SpoonBallKitGeometry.centreSide(b), 44, "All a whole touch target")
    }

    // MARK: Fielding

    /// On every screen: Catch (with its timing ring; Dive takes its place, never a second button), the stick at
    /// rest and its words sit wholly inside the safe area, clear of the app's chrome, the scoreboard, the play line
    /// up top and each other, Catch a whole touch target in reach of a thumb resting in the bottom-right corner. The
    /// stick at rest and its words are where the batting stick and its "Aim" rest, in the bottom-left column's
    /// place (the column steps aside while my side fields). On the phones, Catch sits in the corner the follow
    /// camera keeps clear for it, and its ring in the pitching pad's corner.
    func testTheFieldingControlsFitEveryScreen() {
        for screen in Self.screens {
            let l = screen.actions, at = screen.name
            let pieces = l.fieldingPieces
            XCTAssertFalse(pieces.contains { $0.name.contains("Dive") }, "one button: Dive is Catch's place")
            for (rect, name) in pieces {
                XCTAssertTrue(screen.safe.contains(rect), "\(name) \(rect) in the safe area on \(at)")
                for (hud, hudName) in l.hud(.play) + [(screen.batting.topSlot, "play line")] {
                    XCTAssertFalse(rect.intersects(hud), "\(name) over the \(hudName) on \(at)")
                }
            }
            for (i, a) in pieces.enumerated() {
                for b in pieces[(i + 1)...] {
                    XCTAssertFalse(a.rect.intersects(b.rect), "\(a.name) over \(b.name) on \(at)")
                }
            }
            // Where the batting stick and its "Aim" rest (each corner moved in by the thumb reach on an iPad, as the
            // batting controls are).
            let reached = SpoonBallLayout(size: screen.size, leading: screen.leading + screen.reachX,
                                          trailing: screen.trailing + screen.reachX, bottom: screen.bottom + screen.reachY)
            XCTAssertEqual(l.stickRest, reached.aimPad, "the stick rests where the batting stick does on \(at)")
            XCTAssertEqual(l.stickWords.minY, reached.aimLabel.minY, "the words where the Aim hint is on \(at)")
            if screen.isPhone {
                for rect in [l.stickRest, l.stickWords] {
                    XCTAssertTrue(screen.batting.column.contains(rect), "in the column's place on \(at)")
                }
            }
            XCTAssertGreaterThanOrEqual(l.primary.width, 44)
            Self.assertInReach([l.primary], on: screen)
            if screen.isPhone {
                let clear = KeptClear(screen)
                XCTAssertTrue(clear.catchDisc.contains(l.primary), "Catch in the catch disc's corner on \(at)")
                XCTAssertTrue(clear.padCorner.contains(l.primaryRing), "Catch's ring in the pad's corner on \(at)")
            }
        }
    }

    /// The stick at rest, and "Drag to run" over it, sit in the bottom-left corner the cameras keep clear of the play
    /// (the column's), so they cover neither the ball's path nor the catch. The words show for my first two chances
    /// in a game, each chance counted once.
    /// The thumbs' corners the decision framing keeps what a player reads out of (`SpoonBallFraming.thumbCorners`,
    /// in shares of the SE's half-width and of the half-height) cover every control under a thumb while a runner
    /// is sent or a throw picked, on every phone: the throw pad's plate, Go, Back and the runner hint on the right,
    /// the runner picker, the column's place and the fielding stick with its words on the left.
    func testTheThumbCornersCoverTheControls() {
        for screen in Self.screens where screen.isPhone {
            let w = Float(screen.size.width), h = Float(screen.size.height)
            let widen = (w / h) / F.followAspect
            func covered(_ x: CGFloat, _ y: CGFloat, right: Bool) -> Bool {
                let u = (Float(x) - w / 2) / (w / 2) * widen, v = (Float(y) - h / 2) / (h / 2)
                return F.thumbCorners.contains { c in
                    c.right == right && (right ? u >= c.across : -u >= c.across) && v >= c.top
                }
            }
            func covered(_ rect: CGRect, right: Bool) -> Bool {
                covered(right ? rect.minX : rect.maxX, rect.minY, right: right)
            }
            let l = screen.actions, at = screen.name
            let pad = SpoonBallThrowPad.Layout(size: screen.size, leading: screen.leading, trailing: screen.trailing,
                                               bottom: screen.bottom)
            // The plate is round: every point of its upper rim (and so all of it below).
            let plate = pad.plate
            for i in 0...36 {
                let a = Double.pi * (1 + Double(i) / 36)
                let x = plate.midX + plate.width / 2 * CGFloat(cos(a)), y = plate.midY + plate.height / 2 * CGFloat(sin(a))
                XCTAssertTrue(covered(x, y, right: true), "the throw pad's rim at (\(x), \(y)) in the corner on \(at)")
            }
            for (rect, name) in [(l.go, "Go"), (l.back, "Back"), (l.runnerHint(.play), "hint"), (l.primaryRing, "Catch ring")] {
                XCTAssertTrue(covered(rect, right: true), "\(name) \(rect) in the bottom-right corner on \(at)")
            }
            for (rect, name) in [(l.runnerPicker, "runner picker"), (screen.batting.column, "column"),
                                 (l.stickRest, "stick"), (l.stickWords, "Drag to run")] {
                XCTAssertTrue(covered(rect, right: false), "\(name) \(rect) in the bottom-left corner on \(at)")
            }
        }
        // A safe point's box lifts smoothly over a corner, and only near one.
        XCTAssertEqual(F.safeBox(across: 0, margin: 10).bottom, F.followBottom)
        XCTAssertLessThan(F.safeBox(across: 0.6, margin: 10).bottom, -0.185)
        XCTAssertLessThan(F.safeBox(across: -0.6, margin: 10).bottom, 0.029)
        var last = F.followBottom
        for i in 0...1000 {
            let b = F.safeBox(across: Float(i) / 1000, margin: 14).bottom
            XCTAssertLessThanOrEqual(b, last + 1e-6)
            XCTAssertLessThan(last - b, 0.015, "no step at \(i)")
            last = b
        }
    }

    func testTheStickAtRestStaysUnderThePlay() {
        for screen in Self.screens {
            let l = screen.actions, at = screen.name
            // The follow box's bottom edge, from the camera's own numbers (a share of the half-height).
            XCTAssertEqual(l.followFloor, screen.size.height / 2 * (1 + CGFloat(F.followBottom)), accuracy: 1e-4)
            for (rect, name) in [(l.stickRest, "stick at rest"), (l.stickWords, "Drag to run")] {
                if screen.isPhone {
                    XCTAssertTrue(KeptClear(screen).column.contains(rect), "\(name) in the kept-clear corner on \(at)")
                    XCTAssertFalse(rect.intersects(KeptClear(screen).catchDisc), "\(name) clear of the catch on \(at)")
                }
            }
        }

        var cue = SpoonBallStickCue()
        XCTAssertTrue(cue.showsWords(3), "the first chance")
        cue.note(3)
        cue.note(3)
        XCTAssertTrue(cue.showsWords(3), "the same chance drawn again")
        XCTAssertTrue(cue.showsWords(7), "the second chance")
        cue.note(7)
        XCTAssertTrue(cue.showsWords(7))
        XCTAssertFalse(cue.showsWords(9), "the third: the stick alone")
        cue.note(9)
        XCTAssertFalse(cue.showsWords(9))
        XCTAssertEqual(cue.seen, [3, 7])
    }

    // MARK: Running

    /// On every screen, in both moments (a steal during the pitch, a ball in play): Go, Back (in play only), the hint
    /// and the picker sit wholly inside the safe area, clear of the HUD that is up then (in play the chrome and the
    /// scoreboard; during a steal the batting shot's HUD as my phone draws it, the call slot too) and of each other,
    /// every touch target whole, Go and Back in reach of the right thumb. On the phones, with the ball in play, Go,
    /// Back and the hint sit in the pitching pad's corner and the picker in the bottom-left column's place: the
    /// corners the cameras keep clear of the play.
    func testTheRunnerControlsFitEveryScreen() {
        for screen in Self.screens {
            let l = screen.actions
            for moment in [L.RunnerMoment.steal, .play] {
                let at = "\(screen.name), \(moment)"
                let pieces = l.runningPieces(moment)
                for (rect, name) in pieces {
                    XCTAssertTrue(screen.safe.contains(rect), "\(name) \(rect) in the safe area on \(at)")
                    for (hud, hudName) in l.hud(moment) {
                        XCTAssertFalse(rect.intersects(hud), "\(name) over the \(hudName) on \(at)")
                    }
                }
                for (i, a) in pieces.enumerated() {
                    for b in pieces[(i + 1)...] {
                        XCTAssertFalse(a.rect.intersects(b.rect), "\(a.name) over \(b.name) on \(at)")
                    }
                }
                XCTAssertEqual(pieces.contains { $0.name == "Back" }, moment == .play, "Back only with the ball in play")
            }
            XCTAssertGreaterThanOrEqual(l.go.width, 44)
            XCTAssertGreaterThanOrEqual(l.back.width, 44)
            XCTAssertEqual(l.runnerPicker.width, L.pickerSide)
            Self.assertInReach([l.go, l.back], on: screen)
            // Go and Back are round: clear of each other by the gap at least.
            let gap = hypot(l.go.midX - l.back.midX, l.go.midY - l.back.midY) - l.go.width / 2 - l.back.width / 2
            XCTAssertGreaterThanOrEqual(gap, L.runGap - 1e-9, "on \(screen.name)")
            if screen.isPhone {
                let clear = KeptClear(screen)
                for (rect, name) in [(l.go, "Go"), (l.back, "Back"), (l.runnerHint(.play), "runner hint")] {
                    XCTAssertTrue(clear.padCorner.contains(rect), "\(name) \(rect) in the pad's corner on \(screen.name)")
                }
                XCTAssertTrue(clear.column.contains(l.runnerPicker), "the picker in the column's place on \(screen.name)")
                XCTAssertTrue(clear.padCorner.contains(l.runnerHint(.play)))
            }
        }
        // The numbers in `SpoonBallActionLayout`'s comment.
        let se = Self.screens[0].actions, wide = Self.screens[2].actions
        XCTAssertEqual(se.primary, CGRect(x: 541, y: 249, width: 108, height: 108))
        XCTAssertEqual(se.primaryRing, CGRect(x: 527, y: 235, width: 136, height: 136))
        XCTAssertEqual(se.go, CGRect(x: 551, y: 259, width: 108, height: 108))
        XCTAssertEqual(se.back, CGRect(x: 471, y: 283, width: 72, height: 72))
        XCTAssertEqual(se.runnerHint(.play), CGRect(x: 471, y: 201, width: 188, height: 52))
        XCTAssertEqual(se.runnerHint(.steal), CGRect(x: 12, y: 135, width: 186, height: 52))
        XCTAssertEqual(se.runnerPicker, CGRect(x: 12, y: 193, width: 174, height: 174))
        XCTAssertEqual(se.stickRest, CGRect(x: 12, y: 261, width: 104, height: 104))
        XCTAssertEqual(se.stickWords, CGRect(x: 12, y: 211, width: 150, height: 40))
        XCTAssertEqual(wide.stickRest, CGRect(x: 71, y: 258, width: 104, height: 104))
        XCTAssertEqual(wide.primary, CGRect(x: 667, y: 246, width: 108, height: 108))
        XCTAssertEqual(wide.go, CGRect(x: 677, y: 256, width: 108, height: 108))
        XCTAssertEqual(wide.back, CGRect(x: 597, y: 280, width: 72, height: 72))
        XCTAssertEqual(wide.runnerHint(.play), CGRect(x: 597, y: 198, width: 188, height: 52))
        XCTAssertEqual(wide.runnerHint(.steal), CGRect(x: 71, y: 132, width: 186, height: 52))
        XCTAssertEqual(wide.runnerPicker, CGRect(x: 71, y: 190, width: 174, height: 174))
    }

    /// During a steal (the pitch on its way) the runner controls are up over the batting shot and then the
    /// plate-side shot: nothing a player watches goes under them, as the game ships (`SpoonBallProportions`):
    /// the zone frame, the spoon ring at its biggest wherever the batter can aim it, and every pitch as drawn, from
    /// the hand into the mitt, on every phone, either way round. At the toy scale a steal's throw cuts to the
    /// diamond (`showsStealThrow`): there, home and every bag, where the throw and the tag are, stay clear too.
    func testAStealKeepsTheZoneAndThePitchClear() throws {
        XCTAssertEqual(SpoonBallProportions.figure, SpoonBallProportions.figureScale, "the size the game ships")
        let watched = Self.zoneAndPitch()
        XCTAssertGreaterThan(watched.count, 1000)
        for screen in Self.screens {
            let l = screen.actions
            let pieces = l.runningPieces(.steal)
            for shot in [F.batting, F.plateSide] {
                for (name, p) in watched {
                    // The pitch as the scene draws it: not past the plate where the low camera stops drawing it.
                    if name.hasPrefix("pitch"), !F.drawsBall(at: p, eye: shot.eye) { continue }
                    let s = try XCTUnwrap(shot.project(p, width: screen.projection.x, height: screen.projection.y), name)
                    let point = CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
                    for (rect, piece) in pieces {
                        XCTAssertFalse(rect.insetBy(dx: -2, dy: -2).contains(point),
                                       "\(name) under the \(piece) at \(s) on \(screen.name)")
                    }
                }
            }
            if F.cutsAtContact {
                for base in 0...3 {
                    let p = base == 0 ? SIMD3<Float>(0, F.boardTop, 0) : F.world(B.basePosition(base), height: F.boardTop)
                    let s = try XCTUnwrap(F.infield.project(p, width: screen.projection.x, height: screen.projection.y))
                    let point = CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
                    for (rect, piece) in pieces {
                        XCTAssertFalse(rect.insetBy(dx: -24, dy: -24).contains(point),
                                       "base \(base) by the \(piece) at \(s) on \(screen.name)")
                    }
                }
            }
        }
    }

    /// The zone frame's corners and edges, the spoon ring at its biggest (the lightest swing on Easy) wherever it can
    /// be aimed, and every pitch kind, grade and spot as drawn from the hand into the mitt (`SpoonBallPitchPath`).
    static func zoneAndPitch() -> [(String, SIMD3<Float>)] {
        var points: [(String, SIMD3<Float>)] = []
        let z = F.zoneOuter
        for (x, y) in [(-z, z), (z, z), (-z, -z), (z, -z), (0, z), (0, -z), (-z, 0), (z, 0)] {
            points.append(("zone \(x), \(y)", [x, F.zoneY + y, 0]))
        }
        let limit = B.batLimit, biggest = F.aimRadii(power: B.minimumSwingPower, difficulty: .easy)
        for (ax, ay) in [(-limit, limit), (limit, limit), (-limit, -limit), (limit, -limit), (0, limit), (0, -limit),
                         (-limit, 0), (limit, 0), (0, 0)] {
            let c = F.aimWorld(Vec2(ax, ay))
            for k in 0..<24 {
                let a = Float(k) / 24 * 2 * .pi
                points.append(("spoon ring at \(ax), \(ay)", c + [biggest.x * cos(a), biggest.y * sin(a), 0]))
            }
        }
        let edge = B.pitchLimit, corner = 1.3
        for kind in B.PitchKind.allCases {
            for grade in [B.PitchGrade.perfect, .good, .hanging] {
                for (x, y) in [(corner, corner), (-corner, corner), (corner, -corner), (-corner, -corner), (0, 0),
                               (edge, edge), (-edge, edge), (edge, -edge), (-edge, -edge)] {
                    let pitch = B.PitchRecord(number: 1, kind: kind, x: x, y: y, aimX: x, aimY: y, grade: grade)
                    let end = pitch.plateTime + SpoonBallPitchPath.catchSeconds(pitch)
                    for k in 0...40 {
                        points.append(("pitch \(kind) \(grade.title) \(x),\(y) at \(k)",
                                       SpoonBallPitchPath.drawn(pitch, at: end * Double(k) / 40)))
                    }
                }
            }
        }
        return points
    }

    /// Each button's centre in reach of a thumb resting in the bottom-right corner (the throw pad's measure: about
    /// 245 pt, and the thumb-reach inset more on an iPad).
    static func assertInReach(_ rects: [CGRect], on screen: Screen, file: StaticString = #filePath, line: UInt = #line) {
        let corner = CGPoint(x: screen.safe.maxX, y: screen.safe.maxY)
        for rect in rects {
            XCTAssertLessThanOrEqual(hypot(rect.midX - corner.x, rect.midY - corner.y),
                                     245 + hypot(screen.reachX, screen.reachY), "\(rect) on \(screen.name)",
                                     file: file, line: line)
        }
    }

    /// A runner's base on the picker carries a badge when running or waiting (not colour alone), and VoiceOver
    /// hears the state.
    func testTheRunnerPickerShowsRunningAndWaiting() {
        for mark in [RunnerPick.Mark.running, .safe, .scored, .out, .waiting] {
            let pick = RunnerPick(base: 2, start: 2, selected: true, mark: mark)
            XCTAssertEqual(pick.badge != nil, mark == .running || mark == .waiting, "\(mark)")
            XCTAssertFalse(pick.stateWords.isEmpty)
        }
        XCTAssertNotEqual(RunnerPick(base: 1, start: 1, selected: true, mark: .running).badge,
                          RunnerPick(base: 1, start: 1, selected: true, mark: .waiting).badge, "running and waiting apart")
    }

    // MARK: The throw pad's plate

    /// The round plate under the throw pad's bases stays inside the safe area and clear of the HUD on every screen,
    /// with the buttons inside it; and a live button gives one short pop as the pick opens, then stays still.
    func testTheThrowPadPlateFits() {
        for screen in Self.screens {
            for side in [SpoonBallThrowPad.buttonSide, SpoonBallThrowPad.largestButton] {
                let pad = SpoonBallThrowPad.Layout(size: screen.size, leading: screen.leading,
                                                   trailing: screen.trailing + screen.reachX,
                                                   bottom: screen.bottom + screen.reachY, buttonSide: side)
                let at = "\(screen.name) at \(side)"
                XCTAssertTrue(screen.safe.contains(pad.plate), "the plate \(pad.plate) in the safe area on \(at)")
                for (rect, name) in pad.hud {
                    XCTAssertFalse(pad.plate.intersects(rect), "the plate over the \(name) on \(at)")
                }
                for base in SpoonBallThrowPad.bases {
                    // Round: each button's circle inside the plate's circle.
                    let f = pad.frame(of: base)
                    let d = hypot(f.midX - pad.plate.midX, f.midY - pad.plate.midY)
                    XCTAssertLessThanOrEqual(d + f.width / 2, pad.plate.width / 2 + 1e-9, "\(base) on \(at)")
                    // At its biggest in the pop, a button still keeps inside the plate.
                    XCTAssertLessThanOrEqual(d + f.width / 2 * (1 + SpoonBallThrowPad.openPop),
                                             pad.plate.width / 2 + SpoonBallThrowPad.platePadding + 1e-9)
                }
            }
        }
        typealias P = SpoonBallThrowPad
        XCTAssertEqual(P.openPulse(since: nil), 1, "not live")
        XCTAssertEqual(P.openPulse(since: 0), 1, accuracy: 1e-12)
        XCTAssertEqual(P.openPulse(since: P.openPopSeconds / 2), 1 + P.openPop, accuracy: 1e-12)
        XCTAssertEqual(P.openPulse(since: P.openPopSeconds), 1, "over")
        XCTAssertEqual(P.openPulse(since: 3), 1, "still once it has popped")
        XCTAssertLessThan(P.openPopSeconds, 0.5, "short")
    }

    // MARK: Batting

    /// The batting controls (the kit's "Aim" hint, the stick at rest and the Swing disc) keep their rectangles on the
    /// iPad too, inside the safe area, apart. The Swing disc is drawn at its full size with its power ring inside
    /// its edge, so the button draws nothing past the disc the framing tests keep clear, and the label inside the
    /// ring still has room.
    func testTheBattingControlsFitTheIPad() {
        for screen in Self.screens {
            let l = SpoonBallLayout(size: screen.size, leading: screen.leading + screen.reachX,
                                    trailing: screen.trailing + screen.reachX, bottom: screen.bottom + screen.reachY)
            for rect in [l.aimPad, l.aimLabel, l.swingDisc, l.powerButton, l.buntButton] {
                XCTAssertTrue(screen.safe.contains(rect), "\(rect) on \(screen.name)")
            }
            XCTAssertFalse(l.aimLabel.intersects(l.aimPad))
        }
        XCTAssertGreaterThanOrEqual(SpoonBallKitGeometry.innerRingInset, 0, "the ring inside the disc's edge")
        let inside = SpoonBallLayout.discSize - 2 * (SpoonBallKitGeometry.innerRingInset + SpoonBallKitGeometry.ringWidth + 4)
        XCTAssertGreaterThanOrEqual(inside, 72, "room inside the ring for the symbol and \"Let go\"")
    }

    /// Power over Bunt just left of the Swing disc: touch targets over 44 pt, in the safe area
    /// (and the iPad's thumb reach), clear of each other, the disc, the call slot, the Steal button, the aim stick
    /// and the top row, each a short roll of the thumb from the disc (centre to centre under 200 pt). On every
    /// screen the batting controls are checked on.
    func testTheSwingButtonsSitBesideTheSwingDisc() {
        for screen in Self.screens {
            let l = SpoonBallLayout(size: screen.size, leading: screen.leading + screen.reachX,
                                    trailing: screen.trailing + screen.reachX, bottom: screen.bottom + screen.reachY)
            let disc = l.swingDisc, power = l.powerButton, bunt = l.buntButton
            for (rect, name) in [(power, "Power"), (bunt, "Bunt")] {
                XCTAssertGreaterThanOrEqual(min(rect.width, rect.height), 44, name)
                XCTAssertTrue(screen.safe.contains(rect), "\(name) on \(screen.name)")
                for (other, what) in l.battingHUD where what != "\(name) button" {
                    XCTAssertFalse(rect.intersects(other), "\(name) clear of the \(what) on \(screen.name)")
                }
                let reach = hypot(rect.midX - disc.midX, rect.midY - disc.midY)
                XCTAssertLessThan(reach, 200, "\(name) a short roll from the disc on \(screen.name)")
            }
            XCTAssertLessThan(power.maxX, disc.minX, "Power left of the disc")
            XCTAssertLessThan(bunt.maxX, disc.minX, "Bunt left of the disc")
            XCTAssertEqual(bunt.maxY, disc.maxY, accuracy: 0.5, "down on the disc's bottom line")
            XCTAssertLessThan(power.maxY, bunt.minY, "Power over it")
            XCTAssertEqual(power.midX, bunt.midX, accuracy: 0.5)
        }
        // The SE's numbers (the layout's comment).
        let se = SpoonBallLayout(size: CGSize(width: 667, height: 375))
        XCTAssertEqual(se.powerButton, CGRect(x: 482, y: 261, width: 50, height: 50))
        XCTAssertEqual(se.buntButton, CGRect(x: 482, y: 317, width: 50, height: 50))
    }

    // MARK: The rings

    /// The Catch ring: runs round to the top as the ball comes in, and its head is in the gold exactly while a
    /// press is in time (`Baseball.CatchCue.live`), before and after the ball arrives.
    func testTheCatchRingIsGoldExactlyWhileInTime() {
        let lead = B.catchCueLead
        for window in [0.05, 0.12, 0.3] {
            // Off the window's edges (a step of 0.01 s, offset so no sample lands on an edge).
            for i in 0...220 {
                let t = -lead - 0.2 + Double(i) * 0.01 + 0.0037
                // The ball arrives at 0.
                let cue = B.CatchCue(closing: min(max((0 - t) / lead, 0), 1), live: abs(t) <= window + 1e-9,
                                     window: min(1, window / lead))
                let ring = SpoonBallCatchRing.ring(cue)
                let gold = ring.window?.contains(ring.progress) ?? false
                XCTAssertEqual(gold, cue.live, "at \(t) with a \(window) s window")
                XCTAssertTrue((0...1).contains(ring.progress))
                if t >= 0 { XCTAssertEqual(ring.progress, 1, "full once the ball is there") }
                if t <= -lead { XCTAssertEqual(ring.progress, 0) }
            }
        }
    }

    // MARK: Run and Back

    /// The words on the round Run and Back buttons: one short word each (the arrow says which way), the whole call
    /// for VoiceOver, the base said the way the bases on the picker say it.
    func testTheRunnerButtonWords() {
        XCTAssertEqual(B.runTitle(go: true, to: 3), "Run to 3rd")
        XCTAssertEqual(B.runTitle(go: true, to: 4), "Run home")
        XCTAssertEqual(B.runTitle(go: false, to: 1), "Back to 1st")
        let off = RunnerButton(enabled: false, title: "Back", urgent: false)
        XCTAssertEqual(off.word, "Back", "with no word of its own, the title")
        for word in ["Run", "Back", "Steal"] { XCTAssertLessThanOrEqual(word.count, 5, "fits the disc") }
        // A runner's bag named: still short enough for the discs (one line, shrinking no further than 0.6).
        for base in 1...4 { XCTAssertLessThanOrEqual(B.sendWord(to: base).count, 11) }
        for kind in [RunnerHold.Kind.stay, .back, .stop] {
            for base in 1...(kind == .stop ? 4 : 3) {
                let hold = RunnerHold(base: base, to: nil, kind: kind, live: true, steerOnly: false)
                XCTAssertLessThanOrEqual(hold.word.count, 11, hold.word)
            }
        }
    }

    // MARK: Which controls are up

    /// The batter bats, the pitcher pitches and everyone else has no thumb controls while a pitch is aimed; a phone
    /// that is not in the match (watching) has none either.
    func testBattingAndPitchingPhones() throws {
        let sim = Table(playerCount: 4, seed: 5)
        let view = sim.publicView()
        XCTAssertEqual(view.phase, .aim)
        let batter = try XCTUnwrap(view.batter), pitcher = try XCTUnwrap(view.pitcher)
        for player in sim.players.map(\.id) {
            let phone = BaseballClient(me: player)
            phone.receive(view, at: 0)
            let set = SpoonBallControlSet.current(phone, view: view)
            switch player {
            case batter: XCTAssertEqual(set, .batting)
            case pitcher: XCTAssertEqual(set, .pitching)
            default: XCTAssertEqual(set, .idle, "\(player)")
            }
        }
        let watcher = BaseballClient(me: PlayerID("watching"))
        watcher.receive(view, at: 0)
        XCTAssertEqual(SpoonBallControlSet.current(watcher, view: view), .idle)
        XCTAssertFalse(watcher.runsRunners)
    }

    /// The batter's controls stay up from the aim through the pitch and the call that follows (a pitch taken), so
    /// nothing comes and goes between pitches; the pitcher's go once the pitch is thrown; a phone watching has
    /// nothing at any point.
    func testTheBattingSetStaysUpThroughTheCall() throws {
        var sim = Table(playerCount: 4, seed: 5)
        let batter = try XCTUnwrap(sim.state.batter), pitcher = try XCTUnwrap(sim.state.pitcher)
        try sim.send(.pitch(B.Aim(kind: .sizzler, x: 1.5, y: 1.5, accuracy: 1)), as: pitcher)
        let pitch = try XCTUnwrap(sim.state.pitch)
        var t = 0.0
        var called = 0
        /// Every phone's set now: the batter's is the batting set, a watcher's nothing, the pitcher's not the
        /// pitching set once the pitch is thrown.
        func check() {
            let view = sim.publicView()
            if view.call != nil { called += 1 }
            for (me, wanted) in [(batter, SpoonBallControlSet.batting), (PlayerID("watching"), .idle)] {
                let phone = BaseballClient(me: me)
                phone.receive(view, at: t)
                XCTAssertEqual(SpoonBallControlSet.current(phone, view: view), wanted, "\(me) in \(view.phase) at \(t)")
            }
            let mound = BaseballClient(me: pitcher)
            mound.receive(view, at: t)
            if view.phase != .aim {
                XCTAssertNotEqual(SpoonBallControlSet.current(mound, view: view), .pitching, "thrown: \(view.phase)")
            }
        }
        // The pitch on its way, taken as it goes by, then the call, until the next pitch is being aimed.
        while t < pitch.plateTime + 0.4 {
            check()
            try sim.tick(B.dt)
            t += B.dt
        }
        try sim.send(.take(pitch.number), as: batter)
        XCTAssertEqual(sim.state.call, .ball)
        while t < pitch.plateTime + 8, sim.state.phase != .aim {
            check()
            try sim.tick(B.dt)
            t += B.dt
        }
        check()
        XCTAssertGreaterThan(called, 10, "the call was up a while")
        XCTAssertEqual(sim.state.phase, .aim, "the next pitch is being aimed")
    }

    /// The runner stealing (`PublicView.stealBy`) has the runner controls during the pitch and no thumb set of their
    /// own (never the batting set: the stealer is never the batter), so the runner pad is all that is up, laid out
    /// for a steal (`RunnerMoment.steal`).
    func testAStealerHasTheRunnerControlsOnly() throws {
        var sim = Table(playerCount: 4, seed: 4)
        sim.overrideState(B.initialState(players: sim.players, seed: 4, chase: true, running: true, stealing: true))
        sim.state.bases = 0b010
        try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: 0, accuracy: 1)), as: try XCTUnwrap(sim.state.pitcher))
        let view = sim.publicView()
        XCTAssertEqual(view.phase, .pitch)
        let by = try XCTUnwrap(view.stealBy)
        XCTAssertNotEqual(by, view.batter, "the stealer is never the batter")
        let phone = BaseballClient(me: by)
        phone.receive(view, at: 0)
        XCTAssertTrue(phone.runsRunners)
        XCTAssertEqual(SpoonBallControlSet.current(phone, view: view), .idle)
        XCTAssertEqual(L.RunnerMoment(view.phase), .steal)
        XCTAssertEqual(L.RunnerMoment(.play), .play)
        // The pad's Back never works during the pitch: it is not shown then.
        XCTAssertFalse(phone.runButton(go: false, at: 0.05).enabled)
        XCTAssertTrue(phone.runButton(go: true, at: 0.05).enabled)
    }

    /// A throw being picked: the thrower gets the pad, the other fielders only the markers; a ball coming to a
    /// fielder who doesn't steer is a tap anywhere, and one they steer is the stick with Catch and Dive.
    func testFieldingPhones() throws {
        for chase in [false, true] {
            let t = try spoonBallThrowing(chase: chase)
            let view = t.sim.publicView()
            XCTAssertEqual(SpoonBallControlSet.current(t.phone, view: view), .throwPick(pad: true), "steering \(chase)")
            let others = t.sim.players.map(\.id).filter { $0 != t.thrower }
            for other in others {
                let phone = BaseballClient(me: other)
                phone.receive(view, at: 0)
                XCTAssertEqual(SpoonBallControlSet.current(phone, view: view), .throwPick(pad: false))
            }
        }
        // Before the catch: the chance is open on the fielder's phone.
        for chase in [false, true] {
            let (view, fielder) = try fieldingChance(chase: chase)
            let phone = BaseballClient(me: fielder)
            phone.steeringEnabled = chase
            phone.receive(view, at: 0)
            XCTAssertEqual(SpoonBallControlSet.current(phone, view: view), chase ? .stickFielding : .tapFielding)
        }
    }

    /// A grounder on its way to a fielder (the host's view as the ball is hit) and whose chance it is.
    private func fieldingChance(chase: Bool) throws -> (B.PublicView, PlayerID) {
        for seed in UInt64(1)...400 {
            var rng = GameRNG(seed: seed &* 17 &+ 3)
            var sim = Table(playerCount: 4, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: chase))
            guard let pitcher = sim.state.pitcher, let batter = sim.state.batter else { continue }
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: 0, accuracy: 1)), as: pitcher)
            guard let p = sim.state.pitch else { continue }
            while B.phaseElapsed(sim.state) < p.plateTime + 0.02 { try sim.tick(B.dt) }
            try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime, height: p.y + 0.3,
                                        power: Double.random(in: 0.2...0.7, using: &rng))), as: batter)
            guard let chance = sim.state.chance else { continue }
            let fielder = chance.by ?? sim.state.teams[1 - sim.state.half][0]
            return (sim.publicView(), fielder)
        }
        throw XCTSkip("no chance to field")
    }
}
