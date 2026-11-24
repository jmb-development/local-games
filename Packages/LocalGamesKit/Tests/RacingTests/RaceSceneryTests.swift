import XCTest
import GameCore
import RealtimeKit
@testable import Racing

/// The kitchen round the circuit (`RaceScenery`): the room, haze, landmarks and bridges never touch the road and
/// always enclose it, on every classic circuit and a spread of generated ones.
final class RaceSceneryTests: XCTestCase {
    /// Every classic circuit plus some generated ones.
    private var courses: [RaceCourse] {
        let classic = (0..<RaceTracks.count).map { RaceCourse.course(.classic($0)) }
        let generated = (1...12).map { RaceCourse.course(.generated(seed: UInt32($0) * 7919)) }
        return classic + generated
    }

    func testTheRoomEnclosesTheCircuitAndAllItsScenery() {
        for course in courses {
            let track = course.track
            let plan = RaceScenery.roomPlan(for: track)
            for p in track.centerline.points {
                let d = p - plan.centre
                // The cloth covers the road and everything scattered beside it.
                XCTAssertLessThanOrEqual(abs(d.x) + RaceScenery.clothReach, plan.clothHalf.x + 1e-6)
                XCTAssertLessThanOrEqual(abs(d.y) + RaceScenery.clothReach, plan.clothHalf.y + 1e-6)
                // The haze ring stays clear of the road, the grass and its barriers.
                XCTAssertLessThan(d.length + track.halfWidth + RacePhysics.grassWidth, plan.hazeRadius)
            }
            XCTAssertGreaterThan(plan.roomHalf.x, plan.clothHalf.x)
            XCTAssertGreaterThan(plan.roomHalf.y, plan.clothHalf.y)
            XCTAssertGreaterThanOrEqual(plan.wallGap, Double(46 * RaceScenery.roomUnit) - 1e-6)
            // The backdrop dome encloses the room, and from anywhere on the circuit its far side stays inside the
            // camera's far plane (9000), so the backdrop never shows holes.
            XCTAssertGreaterThan(plan.domeRadius, plan.cornerDistance)
            XCTAssertLessThan(plan.domeRadius + plan.trackRadius + 100, 9000)
        }
    }

    func testTheHazeSitsInsideTheNearestWallsWhereTheCircuitLeavesRoom() {
        // The Breakfast Table oval (its slot has a scene track now, but the oval still shows the room's shape).
        let plan = RaceScenery.roomPlan(for: RaceTracks.classics[0].track)
        XCTAssertLessThan(plan.hazeRadius, plan.nearestWall, "the oval leaves room: the walls are softened")
    }

    func testLandmarksStandBesideTheRoadNeverOnIt() {
        var total = 0
        for course in courses {
            let track = course.track
            let bridges = RaceScenery.bridgeDistances(course)
            let marks = RaceScenery.landmarks(course, bridges: bridges, seed: 5)
            total += marks.count
            for mark in marks {
                let near = track.closestPoint(to: mark.position)
                // Clear of the road, the grass and the invisible wall, with the prop's footprint.
                XCTAssertGreaterThanOrEqual(near.distance, track.halfWidth + RacePhysics.grassWidth + RaceScenery.landmarkRadius)
                // Close enough to whoosh past (just beyond the barrier).
                XCTAssertLessThan(abs(mark.position.distance(to: track.point(atDistance: mark.distance))),
                                  RaceScenery.landmarkClearance(track) + 10)
                XCTAssertTrue(bridges.allSatisfy { abs($0 - mark.distance) > 200 }, "not under a bridge")
                XCTAssertTrue(course.features.allSatisfy { $0.kind != .hill || abs($0.distance - mark.distance) > $0.halfSize.length + 150 },
                              "not against a hill's raised loaf")
                XCTAssertTrue((0..<RaceScenery.landmarkKinds).contains(mark.pick))
                // Facing the road: its front (+Z after turning by `facing`) points at the nearest road point.
                let front = Vec2(sin(mark.facing), cos(mark.facing))
                XCTAssertGreaterThan(front.dot((near.point - mark.position).normalized), 0.99)
            }
            // Spread round the lap.
            if track.length > 3000 { XCTAssertGreaterThanOrEqual(marks.count, 2, "\(track.length)") }
        }
        XCTAssertGreaterThan(total, 40)
    }

    func testSceneryIsTheSameOnEveryPhone() {
        let course = RaceCourse.course(3)
        let bridges = RaceScenery.bridgeDistances(course)
        XCTAssertEqual(RaceScenery.landmarks(course, bridges: bridges, seed: 9),
                       RaceScenery.landmarks(course, bridges: bridges, seed: 9))
        XCTAssertEqual(RaceScenery.roomPlan(for: course.track), RaceScenery.roomPlan(for: course.track))
        XCTAssertNotEqual(RaceScenery.landmarks(course, bridges: bridges, seed: 9).map(\.pick),
                          RaceScenery.landmarks(course, bridges: bridges, seed: 10).map(\.pick))
    }

    func testBridgesStandOnStraightRoadClearOfRampsAndHills() {
        for course in courses {
            let bridges = RaceScenery.bridgeDistances(course)
            XCTAssertLessThanOrEqual(bridges.count, 2)
            for d in bridges {
                XCTAssertTrue(course.features.allSatisfy { abs($0.distance - d) > ($0.kind == .hill ? 520 : 420) })
            }
            if bridges.count == 2 { XCTAssertGreaterThan(abs(bridges[0] - bridges[1]), 900) }
        }
    }

    func testTrackPiecesDivideTheLapEvenly() {
        for course in courses {
            let lap = course.track.length
            let piece = RaceScenery.pieceLength(lapLength: lap)
            let count = lap / piece
            XCTAssertEqual(count, count.rounded(), accuracy: 1e-6)
            XCTAssertEqual(piece, RaceScenery.trackPiece, accuracy: 30)
        }
    }

    // MARK: Camera framing

    /// The two landscape screens that matter: the smallest supported phone and a current one, with their safe
    /// areas (no inset on the SE; the Dynamic Island side and the home indicator on the 852).
    private let screens = [RaceFraming.Viewport(width: 667, height: 375),
                           RaceFraming.Viewport(width: 852, height: 393, top: 0, leading: 59, bottom: 21, trailing: 59)]

    /// The corners of my kart's box (30 long, 20 wide, 21 tall to the helmet) on the deck, for a rig's camera.
    private func kartBox(_ rig: RaceFraming.Rig, on v: RaceFraming.Viewport, at x: Double = 0,
                         z: Double = 0) -> [RaceFraming.ScreenPoint?] {
        var out: [RaceFraming.ScreenPoint?] = []
        for dx in [-15.0, 15] { for y in [0.0, 21] { for dz in [-10.0, 10] {
            out.append(RaceFraming.project((x + dx, y, z + dz), eye: (-rig.back, rig.height, 0),
                                           target: (rig.lookAhead, 4, 0), fov: rig.fov, width: v.width, height: v.height))
        } } }
        return out
    }

    func testTheGridShotFramesMyKartBetweenTheNumeralAndTheCaption() {
        for v in screens {
            let box = kartBox(RaceFraming.gridWide, on: v).compactMap { $0 }
            XCTAssertEqual(box.count, 8)
            let top = box.map(\.y).min() ?? 0, bottom = box.map(\.y).max() ?? 0
            let left = box.map(\.x).min() ?? 0, right = box.map(\.x).max() ?? 0
            // Under the HUD row (96) and most of the 88 pt numeral hanging from it.
            XCTAssertGreaterThan(top, 170, "\(v.width)")
            // Above the one-line caption: 8 pt off the safe area's bottom and about 30 pt tall.
            XCTAssertLessThan(bottom, v.height - v.bottom - 8 - 30, "\(v.width)")
            // In the middle, between the thumbs, and big enough to read (wider than 80 pt).
            XCTAssertEqual((left + right) / 2, v.width / 2, accuracy: 1)
            XCTAssertGreaterThan(right - left, 80)
        }
        // The chase camera alone would put the kart's wheels behind the caption on the bigger phone.
        let chase = kartBox(RaceFraming.chaseWide, on: screens[1]).compactMap { $0 }
        XCTAssertGreaterThan(chase.map(\.y).max() ?? 0, screens[1].height - screens[1].bottom - 8 - 30)
    }

    func testTheStartRibbonSitsUnderTheHUDCardsAndAboveTheNumeralFromEveryGridSlot() {
        let rig = RaceFraming.gridWide
        for v in screens {
            for slot in 0..<6 {
                // My kart's distance behind the line (`RaceGrid.pose`), and the ribbon's grid-facing side.
                let row = Double(slot / 2), right = slot % 2 == 1
                let behind = RaceGrid.firstRow + row * RaceGrid.rowSpacing + (right ? RaceGrid.rowSpacing / 2 : 0)
                let x = behind - RaceFraming.ribbonDepth / 2
                func y(_ h: Double) -> Double {
                    RaceFraming.project((x, h - RaceTrackShape.deckTop, 0), eye: (-rig.back, rig.height, 0),
                                        target: (rig.lookAhead, 4, 0), fov: rig.fov, width: v.width,
                                        height: v.height)?.y ?? -1
                }
                let top = y(RaceFraming.ribbonTop), bottom = y(RaceFraming.ribbonBottom)
                // Under the HUD cards (they end about 56 pt down) and over the numeral's digits (from 126 pt).
                XCTAssertGreaterThan(top, 60, "\(v.width) slot \(slot)")
                XCTAssertLessThan(bottom, 110, "\(v.width) slot \(slot)")
            }
        }
        // Above the camera as it passes after Go: at most 44.7 over the road base (a rocket start from pole while
        // the grid shot is still easing down), so the camera never goes through the ribbon.
        XCTAssertGreaterThanOrEqual(RaceFraming.ribbonBottom - 2, 44.7)
        XCTAssertGreaterThan(RaceFraming.ribbonBottom, RaceFraming.chaseWide.height + RaceTrackShape.deckTop + 4)
    }

    func testTheCountdownShowsThreeTwoOneWithTheTrackLabelOverTheThreeOnly() {
        // Three seconds, three numerals: the first second is "3" (it used to be the track card instead).
        XCTAssertEqual(Double(Racing.countdownSteps) * Racing.dt, 3, accuracy: 1e-9)
        XCTAssertEqual(RaceFormat.countdownNumeral(remaining: 3), 3)
        XCTAssertEqual(RaceFormat.countdownNumeral(remaining: 2.01), 3)
        XCTAssertEqual(RaceFormat.countdownNumeral(remaining: 2), 2)
        XCTAssertEqual(RaceFormat.countdownNumeral(remaining: 1.5), 2)
        XCTAssertEqual(RaceFormat.countdownNumeral(remaining: 0.2), 1)
        XCTAssertEqual(RaceFormat.countdownNumeral(remaining: 0), 1)
        XCTAssertTrue(RaceFormat.showsTrackLabel(remaining: 2.5))
        XCTAssertFalse(RaceFormat.showsTrackLabel(remaining: 1.5))
        XCTAssertFalse(RaceFormat.showsTrackLabel(remaining: 0.5))
        XCTAssertEqual(RaceFormat.trackLabel(name: "Toy Box Hairpins", difficulty: "Medium"),
                       "Toy Box Hairpins · Medium track")
        XCTAssertEqual(RaceFormat.trackLabel(name: "Toy Box Hairpins", difficulty: "Medium", cupRace: 1, cupRaces: 4),
                       "Toy Box Hairpins · Race 2 of 4")
    }

    func testTheGridShotEasesIntoTheChaseCameraAfterGo() {
        XCTAssertEqual(RaceFraming.rig(wide: true, countingDown: true, raceTime: 0), RaceFraming.gridWide)
        XCTAssertEqual(RaceFraming.rig(wide: true, countingDown: false, raceTime: RaceFraming.handOff),
                       RaceFraming.chaseWide)
        XCTAssertEqual(RaceFraming.rig(wide: true, countingDown: false, raceTime: 60), RaceFraming.chaseWide)
        XCTAssertEqual(RaceFraming.rig(wide: false, countingDown: true, raceTime: 0), RaceFraming.chaseTall)
        var last = -1.0
        for k in 0...24 {
            let t = RaceFraming.chaseBlend(countingDown: false, raceTime: Double(k) * 0.05)
            XCTAssertGreaterThanOrEqual(t, last)
            last = t
        }
        // Both look gently down the road, and the camera's elevation over my kart (its height over its distance
        // back) stays at or above the Racing chase camera's floor of 18 degrees (`AppTheme.TabletopCamera`).
        for rig in [RaceFraming.gridWide, RaceFraming.chaseWide] {
            XCTAssertGreaterThan(rig.pitch, 10)
            XCTAssertLessThan(rig.pitch, 25)
            XCTAssertGreaterThanOrEqual(atan2(rig.height - 9, rig.back) * 180 / .pi, 18)
        }
    }

    func testOnTheGridRacersBehindMeAreHiddenAndFadeInAfterGo() {
        // The grid: the kart one row back in my column is 34 behind, the other column 17 ahead or behind.
        XCTAssertEqual(RaceFraming.rivalOpacity(along: -34, distance: 70, countingDown: true, raceTime: 0), 0)
        XCTAssertEqual(RaceFraming.rivalOpacity(along: -17, distance: 100, countingDown: true, raceTime: 0), 0)
        XCTAssertEqual(RaceFraming.rivalOpacity(along: 17, distance: 120, countingDown: true, raceTime: 0), 1)
        // Side by side is not behind.
        XCTAssertEqual(RaceFraming.rivalOpacity(along: -3, distance: 104, countingDown: true, raceTime: 0), 1)
        // After Go they fade in, then stay solid.
        let half = RaceFraming.rivalOpacity(along: -34, distance: 120, countingDown: false, raceTime: RaceFraming.fadeIn / 2)
        XCTAssertEqual(half, 0.5, accuracy: 1e-9)
        XCTAssertEqual(RaceFraming.rivalOpacity(along: -34, distance: 120, countingDown: false, raceTime: 5), 1)
    }

    func testARivalRightInFrontOfTheCameraTurnsSeeThroughButOneAlongsideMeDoesNot() {
        let rig = RaceFraming.chaseWide
        // Alongside me, a column over (30 to the side): about 85 from the camera.
        let alongside = (rig.back * rig.back + 30 * 30 + (rig.height - 9) * (rig.height - 9)).squareRoot()
        XCTAssertEqual(RaceFraming.rivalOpacity(along: 0, distance: alongside, countingDown: false, raceTime: 30), 1)
        // A row behind me in my lane: about 49 from the camera, between it and my kart.
        let behind = ((rig.back - 34) * (rig.back - 34) + (rig.height - 9) * (rig.height - 9)).squareRoot()
        let o = RaceFraming.rivalOpacity(along: -34, distance: behind, countingDown: false, raceTime: 30)
        XCTAssertLessThan(o, 0.6)
        XCTAssertGreaterThanOrEqual(o, RaceFraming.nearFloor)
        XCTAssertEqual(RaceFraming.rivalOpacity(along: -60, distance: 5, countingDown: false, raceTime: 30),
                       RaceFraming.nearFloor)
    }

    func testNameCardsKeepOffTheHUDTheControlsAndTheBottom() {
        for v in screens {
            // In the middle of the road ahead: shows.
            XCTAssertTrue(RaceFraming.nameCardFits(x: v.width / 2, y: v.height * 0.4, halfWidth: 50, halfHeight: 17,
                                                   in: v, shown: false))
            // Over the HUD row: hidden.
            XCTAssertFalse(RaceFraming.nameCardFits(x: v.width / 2, y: 90, halfWidth: 50, halfHeight: 17, in: v, shown: true))
            // Over the item button above Drift in the bottom-trailing corner: hidden.
            let itemTop = v.height - v.bottom - 8 - 108 - 12 - 64
            XCTAssertFalse(RaceFraming.nameCardFits(x: v.width - v.trailing - 60, y: itemTop + 10, halfWidth: 50,
                                                    halfHeight: 17, in: v, shown: true))
            // Down by the steering arrows or my kart: hidden.
            XCTAssertFalse(RaceFraming.nameCardFits(x: 200, y: v.height - 60, halfWidth: 50, halfHeight: 17, in: v,
                                                    shown: true))
            // Off screen: hidden.
            XCTAssertFalse(RaceFraming.nameCardFits(x: -80, y: v.height * 0.4, halfWidth: 50, halfHeight: 17, in: v,
                                                    shown: true))
        }
        // "Rivet" at Go in the owner's screenshot (852 x 393): a card centred at (655, 232), 126 x 50 pt, right
        // beside the item button. Hidden now.
        XCTAssertFalse(RaceFraming.nameCardFits(x: 655, y: 232, halfWidth: 63, halfHeight: 25, in: screens[1], shown: true))
    }

    func testNameCardsShowWhole() {
        for v in screens {
            // Half off the leading edge (the near rival in the owner's iPad shot): hidden, even if it was showing a
            // moment ago once it is more than a quarter off.
            XCTAssertFalse(RaceFraming.nameCardFits(x: 10, y: v.height * 0.4, halfWidth: 50, halfHeight: 17, in: v,
                                                    shown: false))
            XCTAssertFalse(RaceFraming.nameCardFits(x: 10, y: v.height * 0.4, halfWidth: 50, halfHeight: 17, in: v,
                                                    shown: true))
            // Just inside the trailing edge, just under the HUD row and so above the controls: shows.
            XCTAssertTrue(RaceFraming.nameCardFits(x: v.width - 60, y: v.top + RaceFraming.hudBand + 8 + 17 + 2,
                                                   halfWidth: 50, halfHeight: 17, in: v, shown: false))
        }
    }

    func testNameCardsNeverDrawTallerThanAPhonesOnAnyScreen() {
        // From a phone to the 13-inch iPad (more points per unit), at every distance from just past the camera out.
        for width in [667.0, 852, 956, 1133, 1376] {
            let k = RaceFraming.pointsPerUnit(fov: 60, width: width)
            for depth in stride(from: 20.0, through: 400, by: 10) {
                let distanceScale = min(max(depth / 170, 0.38), 1)
                let s = RaceFraming.nameCardScale(distanceScale: distanceScale, worldHeight: 12, depth: depth,
                                                  pointsPerUnit: k)
                XCTAssertLessThanOrEqual(12 * s * k / depth, RaceFraming.maxNameCardHeight + 1e-9)
                XCTAssertLessThanOrEqual(s, distanceScale)
                XCTAssertGreaterThan(s, 0)
            }
        }
    }

    func testNameCardsInAPackNeverOverlap() {
        // Three karts bunched up (the owner's Sprocket / Pixel / Byte pile): the nearest card shows, the ones it
        // would cover wait; a card well clear of it shows too.
        let cards = [
            RaceFraming.NameCardRect(x: 500, y: 300, halfWidth: 50, halfHeight: 17, depth: 120),
            RaceFraming.NameCardRect(x: 560, y: 305, halfWidth: 50, halfHeight: 17, depth: 100),
            RaceFraming.NameCardRect(x: 530, y: 290, halfWidth: 50, halfHeight: 17, depth: 140),
            RaceFraming.NameCardRect(x: 200, y: 300, halfWidth: 50, halfHeight: 17, depth: 160),
        ]
        let shown = RaceFraming.visibleNameCards(cards)
        XCTAssertEqual(shown, [false, true, false, true])
        // Whatever the arrangement, no two shown cards overlap.
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<50 {
            let pile = (0..<6).map { _ in
                RaceFraming.NameCardRect(x: Double.random(in: 0...600, using: &rng),
                                         y: Double.random(in: 0...300, using: &rng),
                                         halfWidth: 50, halfHeight: 17, depth: Double.random(in: 20...300, using: &rng))
            }
            let on = RaceFraming.visibleNameCards(pile)
            for i in pile.indices where on[i] {
                for j in pile.indices where j > i && on[j] {
                    let a = pile[i], b = pile[j]
                    XCTAssertFalse(abs(a.x - b.x) < 100 && abs(a.y - b.y) < 34)
                }
            }
        }
    }

    func testANameCardOnTheEdgeDoesNotFlicker() {
        let v = screens[1]
        // The HUD edge is at 100: a card whose top is 4 below it keeps showing but does not come back yet.
        let y = v.top + RaceFraming.hudBand + 4 + 17
        XCTAssertTrue(RaceFraming.nameCardFits(x: v.width / 2, y: y, halfWidth: 50, halfHeight: 17, in: v, shown: true))
        XCTAssertFalse(RaceFraming.nameCardFits(x: v.width / 2, y: y, halfWidth: 50, halfHeight: 17, in: v, shown: false))
    }

    func testProjectionPutsTheTargetInTheMiddle() {
        let p = RaceFraming.project((90, 4, 0), eye: (-74, 38, 0), target: (90, 4, 0), fov: 84, width: 852, height: 393)
        XCTAssertEqual(p?.x ?? 0, 426, accuracy: 1e-6)
        XCTAssertEqual(p?.y ?? 0, 196.5, accuracy: 1e-6)
        // Behind the camera: nothing.
        XCTAssertNil(RaceFraming.project((-200, 0, 0), eye: (-74, 38, 0), target: (90, 4, 0), fov: 84, width: 852,
                                         height: 393))
        // Right of travel (+z) lands right of the middle.
        let right = RaceFraming.project((0, 4, 30), eye: (-74, 38, 0), target: (90, 4, 0), fov: 84, width: 852, height: 393)
        XCTAssertGreaterThan(right?.x ?? 0, 426)
    }

    // MARK: The track's look

    func testEveryCircuitsFondantStandsOutFromItsWaferAndIcing() {
        let ids = (0..<RaceTracks.count).map { RaceTrackID.classic($0) }
            + (1...24).map { RaceTrackID.generated(seed: UInt32($0) * 7919) }
        for id in ids {
            let fondant = RaceTrackLook.fondant(RaceCircuit.local(id).theme)
            // A colour, never grey tarmac.
            XCTAssertGreaterThan(RaceTrackLook.saturation(fondant), 0.12, "\(id)")
            // Lighter than the wafer kerbs and darker than the piped icing, so both edges read.
            XCTAssertGreaterThan(fondant.luminance, RaceTrackLook.wafer.luminance, "\(id)")
            XCTAssertGreaterThanOrEqual(fondant.contrast(with: RaceTrackLook.wafer), 1.3, "\(id)")
            XCTAssertGreaterThanOrEqual(fondant.contrast(with: RaceTrackLook.icing), 1.15, "\(id)")
        }
    }
}
