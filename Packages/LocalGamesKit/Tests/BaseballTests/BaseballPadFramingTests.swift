import XCTest
import Foundation
import GameCore
import AppUI
import RealtimeKit
#if canImport(simd)
import simd
#endif
@testable import Baseball

/// Spoon Ball on an iPad held sideways (4:3 up to about 1.5:1), against the SE it was framed on: the shots along the
/// pitch read as they do on a phone (`SpoonBallNarrowScreen.alongThePitch`), and the thumb controls sit low in the
/// bottom corners, in from the edges where the hands hold an iPad (`ThumbReach`), clear of what the player watches.
final class BaseballPadFramingTests: XCTestCase {
    typealias B = Baseball
    typealias F = SpoonBallFraming
    typealias Screen = BaseballControlLayoutTests.Screen

    override func setUp() {
        super.setUp()
        SpoonBallShipped.setUp()
    }

    /// The SE, the phone every shot was framed on.
    let se = SIMD2<Float>(667, 375)

    /// iPads held sideways, smallest to biggest (the mini, an 11-inch, the 13-inch), and a landscape game letterboxed
    /// to 4:3 at the bottom of an upright 13-inch iPad (`ScreenLayout.gameFrame`).
    static let pads: [Screen] = [
        Screen(size: CGSize(width: 1133, height: 744), leading: 0, trailing: 0, bottom: 20),
        Screen(size: CGSize(width: 1180, height: 820), leading: 0, trailing: 0, bottom: 20),
        Screen(size: CGSize(width: 1210, height: 834), leading: 0, trailing: 0, bottom: 20),
        Screen(size: CGSize(width: 1376, height: 1032), leading: 0, trailing: 0, bottom: 20),
        Screen(size: CGSize(width: 1032, height: 774), leading: 0, trailing: 0, bottom: 20),
    ]

    private func box(_ shot: F.Shot, _ points: [SIMD3<Float>], on size: SIMD2<Float>) throws -> CGRect {
        let s = try points.map { try XCTUnwrap(shot.project($0, width: size.x, height: size.y)) }
        let xs = s.map(\.x), ys = s.map(\.y)
        return CGRect(x: CGFloat(xs.min()!), y: CGFloat(ys.min()!), width: CGFloat(xs.max()! - xs.min()!),
                      height: CGFloat(ys.max()! - ys.min()!))
    }

    private var zoneCorners: [SIMD3<Float>] {
        let e = F.zoneOuter
        return [[-e, F.zoneY + e, 0], [e, F.zoneY + e, 0], [-e, F.zoneY - e, 0], [e, F.zoneY - e, 0]]
    }

    /// A piece's outline (foot ring, shoulders, cap), as `BaseballFramingTests` measures it.
    private func figure(_ feet: SIMD3<Float>) -> [SIMD3<Float>] {
        var all: [SIMD3<Float>] = []
        for k in 0..<24 {
            let a = Float(k) / 24 * 2 * .pi
            for (h, r) in [(Float(0), F.figureRadius), (0.8 * F.figureHeight, 0.8 * F.figureRadius),
                           (F.figureHeight, 0.35 * F.figureRadius)] {
                all.append(feet + [r * cos(a), h, r * sin(a)])
            }
        }
        return all
    }

    /// Only the part of `rect` on a screen `width` wide.
    private func onScreen(_ rect: CGRect, width: CGFloat) -> CGRect {
        rect.intersection(CGRect(x: 0, y: rect.minY, width: width, height: rect.height))
    }

    // MARK: The shots along the pitch

    /// The batting shot (and the batting side's pitch shot, the same picture at the toy scale) on an iPad reads as
    /// on the SE: the zone takes the same share of the height, centred, the pitcher standing in its opening, the
    /// back wall's foot at the middle (no taller band of wall over the zone than a phone shows), and the batter,
    /// still the near piece at the left edge, taking no more of the width than on the SE. (Widened like the field
    /// shots, the zone was a quarter of the height and the whole batter stood in the left third under a band of
    /// wall: John's iPad screenshots.)
    func testTheBattingShotReadsLikeThePhone() throws {
        for shot in [F.batting, F.plateSide] {
            XCTAssertEqual(shot.widening, SpoonBallNarrowScreen.alongThePitch)
            let seZone = try box(shot, zoneCorners, on: se)
            let seBatter = onScreen(try box(shot, figure(F.batterSpot), on: se), width: CGFloat(se.x))
            for pad in Self.pads {
                let size = pad.projection, at = pad.name
                let w = CGFloat(size.x), h = CGFloat(size.y)
                let zone = try box(shot, zoneCorners, on: size)
                XCTAssertEqual(zone.height / h, seZone.height / CGFloat(se.y), accuracy: 0.01, "the zone's share on \(at)")
                XCTAssertEqual(zone.midY / h, seZone.midY / CGFloat(se.y), accuracy: 0.01, "the zone's height on \(at)")
                XCTAssertEqual(zone.midX, w / 2, accuracy: 1, "centred on \(at)")
                let pitcher = try box(shot, figure(F.world(B.fielderHomes[0], height: F.moundTop)), on: size)
                XCTAssertTrue(pitcher.minX > zone.minX && pitcher.maxX < zone.maxX, "the pitcher in the zone's opening on \(at)")
                let foot = try XCTUnwrap(shot.project([0, 0, F.backWallZ], width: size.x, height: size.y))
                XCTAssertEqual(CGFloat(foot.y) / h, 0.5, accuracy: 0.1, "the wall's foot about the middle on \(at)")
                let batter = onScreen(try box(shot, figure(F.batterSpot), on: size), width: w)
                XCTAssertLessThan(batter.maxX, zone.minX - 12, "the batter well left of the zone on \(at)")
                XCTAssertLessThanOrEqual(batter.minX, 30, "the batter at the left edge on \(at)")
                XCTAssertLessThanOrEqual(batter.width / w, seBatter.width / CGFloat(se.x) + 0.01,
                                         "the batter no wider a share than on the SE on \(at)")
                XCTAssertGreaterThan(batter.height, 2 * zone.height, "still the near piece on \(at)")
            }
        }
    }

    /// While I bat on an iPad, the zone, the spoon ring at its biggest wherever it can be aimed and every pitch as
    /// drawn stay on screen, clear of the top row and of every batting control as the views place them (each corner
    /// moved in by the thumb reach), the Steal button and Toggle bunt included.
    func testTheZoneAndThePitchStayClearOfTheBattingControls() throws {
        let watched = BaseballControlLayoutTests.zoneAndPitch()
        for pad in Self.pads {
            let size = pad.projection, at = pad.name
            let hud = pad.batting, thumbs = pad.thumbs
            let keepOut: [(CGRect, String)] = [(hud.chrome, "chrome"), (hud.turnStrip, "turn strip"),
                                               (hud.scoreboard, "scoreboard"), (thumbs.aimPad, "aim stick"),
                                               (thumbs.aimLabel, "Aim"), (thumbs.swingDisc, "Swing"),
                                               (thumbs.powerButton, "Power"), (thumbs.buntToggle, "Toggle bunt"),
                                               (thumbs.stealButton, "Steal")]
            for shot in [F.batting, F.plateSide] {
                var problems: [String] = []
                for (name, p) in watched {
                    if name.hasPrefix("pitch"), !F.drawsBall(at: p, eye: shot.eye) { continue }
                    let s = try XCTUnwrap(shot.project(p, width: size.x, height: size.y), name)
                    let point = CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
                    if !pad.safe.insetBy(dx: 4, dy: 4).contains(point) { problems.append("\(name) off screen at \(s)") }
                    for (rect, what) in keepOut where rect.insetBy(dx: -2, dy: -2).contains(point) {
                        problems.append("\(name) under the \(what) at \(s)")
                    }
                    if problems.count >= 3 { break }
                }
                XCTAssertEqual(problems, [], "on \(at)")
            }
        }
    }

    /// The pitcher's own view from behind the mound on an iPad reads as on the SE (the zone the same share of the
    /// height), and the zone, the batter and every pitch stay on screen and clear of the pitching controls (the
    /// stick, the chips and Throw, each corner moved in by the thumb reach) and of the timing meter.
    func testThePitchersViewReadsLikeThePhone() throws {
        let watched = BaseballControlLayoutTests.zoneAndPitch().filter { !$0.0.hasPrefix("spoon") }
        for shot in [F.moundSide(third: false), F.moundSide(third: true)] {
            XCTAssertEqual(shot.widening, SpoonBallNarrowScreen.alongThePitch)
            let seZone = try box(shot, zoneCorners, on: se)
            for pad in Self.pads {
                let size = pad.projection, at = pad.name
                let zone = try box(shot, zoneCorners, on: size)
                XCTAssertEqual(zone.height / CGFloat(size.y), seZone.height / CGFloat(se.y), accuracy: 0.01, "on \(at)")
                let layout = pad.pitching
                let keepOut = layout.pieces.filter { $0.name != "picture plate" && $0.name != "timing meter" }
                    + [(pad.timingMeter, "timing meter"), (pad.batting.scoreboard, "scoreboard")]
                var problems: [String] = []
                for (name, p) in watched + figure(F.batterSpot).map({ ("batter", $0) }) {
                    let s = try XCTUnwrap(shot.project(p, width: size.x, height: size.y), name)
                    let point = CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))
                    if !pad.safe.insetBy(dx: 4, dy: 4).contains(point) { problems.append("\(name) off screen at \(s)") }
                    for (rect, what) in keepOut where rect.contains(point) { problems.append("\(name) under the \(what) at \(s)") }
                    if problems.count >= 3 { break }
                }
                XCTAssertEqual(problems, [], "on \(at)")
            }
        }
    }

    // MARK: The controls near the thumbs

    /// Every thumb control of every set (batting, pitching, fielding, running, the throw pad) on an iPad sits low in
    /// its bottom corner where a hand holding the iPad by its side reaches: in from the side and up off the bottom
    /// by at least the thumb-reach inset and not much more, its top below the middle of the screen, its centre
    /// within the throw pad's reach of the corner the thumb rests in. Nothing is pinned to the top of the screen
    /// (the timing meter, which shows where the thumb isn't, is the one piece up top, by design). The sizes stay
    /// the phone's in points: an iPad's point is as big as a phone's (the mini) or bigger (the 13-inch's is a
    /// quarter bigger), and the thumb is the same thumb.
    func testOnAnIPadTheControlsSitLowInTheThumbsCorners() {
        for pad in Self.pads {
            let at = pad.name, safe = pad.safe
            XCTAssertGreaterThan(pad.reachX, 0, "a big screen on \(at)")
            let b = pad.thumbs, p = pad.pitching, a = pad.actions
            let throwPad = SpoonBallThrowPad.Layout(size: pad.size, leading: pad.leading, trailing: pad.trailing + pad.reachX,
                                                    bottom: pad.bottom + pad.reachY).plate
            let left: [(CGRect, String)] = [(b.aimPad, "aim stick"), (b.aimLabel, "Aim"), (p.stick, "pitching stick"),
                                             (p.chips, "pitch chips"), (a.stickRest, "fielding stick"),
                                             (a.stickWords, "Drag to run"), (a.runnerPicker, "runner picker"),
                                             (a.runnerHint(.steal), "steal hint")]
            let right: [(CGRect, String)] = [(b.swingDisc, "Swing"), (b.powerButton, "Power"), (b.buntToggle, "Toggle bunt"),
                                              (b.stealButton, "Steal"), (p.throwButton, "Throw"), (p.meter, "Throw meter"),
                                              (p.hint, "pitch hint"), (p.plate, "picture plate"), (a.primaryRing, "Catch"),
                                              (a.go, "Go"), (a.back, "Back"), (a.runnerHint(.play), "runner hint"),
                                              (throwPad, "throw pad")]
            let reach = 245 + hypot(pad.reachX, pad.reachY)
            for (pieces, isLeft) in [(left, true), (right, false)] {
                let corner = CGPoint(x: isLeft ? safe.minX : safe.maxX, y: safe.maxY)
                for (rect, name) in pieces {
                    XCTAssertTrue(safe.contains(rect), "\(name) in the safe area on \(at)")
                    XCTAssertGreaterThan(rect.minY, safe.midY, "\(name) low, below the middle, on \(at)")
                    XCTAssertLessThanOrEqual(hypot(rect.midX - corner.x, rect.midY - corner.y), reach,
                                             "\(name) \(rect) in the thumb's reach of its corner on \(at)")
                    let side = isLeft ? rect.minX - safe.minX : safe.maxX - rect.maxX
                    XCTAssertGreaterThanOrEqual(side, pad.reachX, "\(name) in from the edge on \(at)")
                    XCTAssertGreaterThanOrEqual(safe.maxY - rect.maxY, pad.reachY, "\(name) up off the bottom on \(at)")
                }
                // The piece in the corner (the stick, the swing, the Throw meter round its disc, Catch, Go) hugs the
                // thumb's corner.
                let corners = isLeft ? [b.aimPad, p.stick, a.stickRest] : [b.swingDisc, p.meter, a.primaryRing, a.go]
                for rect in corners {
                    XCTAssertLessThanOrEqual((isLeft ? rect.minX - safe.minX : safe.maxX - rect.maxX) - pad.reachX, 16, "on \(at)")
                    XCTAssertLessThanOrEqual(safe.maxY - rect.maxY - pad.reachY, 16, "on \(at)")
                }
            }
            // Clear of the top row, and the sets' pieces clear of each other.
            for (rect, name) in left + right {
                for (hud, what) in [(pad.batting.chrome, "chrome"), (pad.batting.turnStrip, "turn strip"),
                                    (pad.batting.scoreboard, "scoreboard"), (pad.timingMeter, "timing meter")] {
                    XCTAssertFalse(rect.intersects(hud), "\(name) over the \(what) on \(at)")
                }
            }
            for set in [b.battingHUD.filter { !["chrome", "turn strip", "scoreboard"].contains($0.name) },
                        p.pieces.filter { !["picture plate", "meter", "timing meter"].contains($0.name) }] {
                for (i, x) in set.enumerated() {
                    for y in set[(i + 1)...] {
                        XCTAssertFalse(x.rect.intersects(y.rect), "\(x.name) over \(y.name) on \(at)")
                    }
                }
            }
        }
    }
}

extension BaseballControlLayoutTests.Screen {
    /// The batting controls as the views place them: each corner moved in by the thumb reach (`spoonBallThumbReach`).
    var thumbs: SpoonBallLayout {
        SpoonBallLayout(size: size, leading: leading + reachX, trailing: trailing + reachX, bottom: bottom + reachY)
    }

    /// The pitch's timing meter, top-right under the scoreboard: not a thumb control, so not moved in.
    var timingMeter: CGRect {
        SpoonBallPitchingLayout(size: size, leading: leading, trailing: trailing, bottom: bottom).timingMeter
    }

    /// The pitching controls as the views place them (`PitchingControls`: each corner moved in by the thumb reach).
    var pitching: SpoonBallPitchingLayout {
        SpoonBallPitchingLayout(size: size, leading: leading + reachX, trailing: trailing + reachX, bottom: bottom + reachY)
    }
}
