import XCTest
import GameCore
import AppUI
import RealtimeKit
@testable import Racing

/// The props scattered on the cloth (`RaceScenery.scatter`) and everything else standing beside the road: whole
/// footprints stay off the road, the verge and the rails, off a hill's loaf and on the cloth, never overlap one
/// another, and never stand between the chase camera and my kart. Also the speed kick's Reduce Motion rule and the
/// race HUD's own colours.
final class RaceScatterTests: XCTestCase {
    /// Every classic circuit plus some generated ones.
    private var courses: [RaceCourse] {
        let classic = (0..<RaceTracks.count).map { RaceCourse.course(.classic($0)) }
        let generated = (1...12).map { RaceCourse.course(.generated(seed: UInt32($0) * 7919)) }
        return classic + generated
    }

    /// Every prop kind the scatter can pick.
    private let allThemes: [RaceTheme.Props] = [.trees, .cups, .blocks, .books, .bubbles, .candy]

    /// The scenery of `course` exactly as `Race3DScene.build` lays it out, with `props` in place of the circuit's
    /// own theme.
    private func layout(_ course: RaceCourse, props: RaceTheme.Props, seed: Int = 5)
        -> (bridges: [Double], landmarks: [RaceScenery.Landmark], trackside: [RaceTrackShape.Trackside],
            scattered: [RaceScenery.ScatterProp]) {
        let bridges = RaceScenery.bridgeDistances(course)
        let landmarks = RaceScenery.landmarks(course, bridges: bridges, seed: seed)
        let trackside = RaceTrackShape.trackside(course, bridges: bridges, landmarks: landmarks, seed: seed)
        let scattered = RaceScenery.scatter(course, props: props, bridges: bridges, landmarks: landmarks,
                                            trackside: trackside, seed: seed)
        return (bridges, landmarks, trackside, scattered)
    }

    func testScatteredFootprintsStayOnTheClothAndClearOfTheRoadAndTheRails() {
        var total = 0, boards = 0
        for course in courses {
            let track = course.track
            let rail = RaceTrackShape.railInner(halfWidth: track.halfWidth)
            for theme in allThemes {
                let props = layout(course, props: theme).scattered
                total += props.count
                for prop in props {
                    let near = track.closestPoint(to: prop.position).distance
                    // The whole footprint: past the rail's outer face (so past the drivable verge and its invisible
                    // wall), and inside the cloth.
                    XCTAssertGreaterThanOrEqual(near - prop.radius,
                                                rail + RaceTrackShape.railThickness + RaceScenery.scatterRailGap - 1e-6)
                    XCTAssertGreaterThan(near - prop.radius, track.halfWidth + RacePhysics.grassWidth)
                    XCTAssertLessThanOrEqual(near + prop.radius, RaceScenery.clothReach - RaceScenery.scatterClothGap + 1e-6)
                    // Never closer in than the old rule for a prop's middle.
                    XCTAssertGreaterThan(near, rail + 70)
                    XCTAssertTrue((0.85...1.25).contains(prop.scale))
                    XCTAssertEqual(prop.radius,
                                   RaceScenery.scatterRadius(garnish: prop.garnish, pick: prop.pick, theme: theme) * prop.scale,
                                   accuracy: 1e-9)
                    if prop.radius > 90 { boards += 1 }
                }
            }
        }
        XCTAssertGreaterThan(total, 2000, "the cloth stays dressed")
        XCTAssertGreaterThan(boards, 50, "big chopping boards still appear, moved out past the rails")
    }

    func testTheCompleteFootprintIsOnTheTableclothRectangle() {
        for course in courses {
            let plan = RaceScenery.roomPlan(for: course.track)
            for prop in layout(course, props: .trees).scattered {
                let d = prop.position - plan.centre
                XCTAssertLessThanOrEqual(abs(d.x) + prop.radius, plan.clothHalf.x)
                XCTAssertLessThanOrEqual(abs(d.y) + prop.radius, plan.clothHalf.y)
            }
        }
    }

    func testScatteredPropsNeverOverlapEachOtherOrTheOtherScenery() {
        for course in courses {
            for theme in allThemes {
                let l = layout(course, props: theme)
                let others = RaceScenery.scatterKeepOuts(course, bridges: l.bridges, landmarks: l.landmarks,
                                                         trackside: l.trackside)
                let breathingRoom = l.landmarks.map(\.position) + l.trackside.map(\.position)
                for (i, prop) in l.scattered.enumerated() {
                    XCTAssertTrue(breathingRoom.allSatisfy { $0.distance(to: prop.position) > RaceScenery.landmarkRadius + 70 })
                    for other in others {
                        XCTAssertGreaterThanOrEqual(prop.position.distance(to: other.centre), prop.radius + other.radius)
                    }
                    for later in l.scattered[(i + 1)...] {
                        XCTAssertGreaterThanOrEqual(prop.position.distance(to: later.position), prop.radius + later.radius)
                    }
                }
            }
        }
    }

    func testTheKeepOutsCoverEveryLandmarkJarStackAndBridgeFoot() {
        let course = courses.first { RaceScenery.bridgeDistances($0).count == 2 && !RaceTrackShape.trackside(
            $0, bridges: RaceScenery.bridgeDistances($0), landmarks: [], seed: 5).isEmpty }!
        let l = layout(course, props: .cups)
        let keepOuts = RaceScenery.scatterKeepOuts(course, bridges: l.bridges, landmarks: l.landmarks, trackside: l.trackside)
        let jars = l.trackside.reduce(0) { $0 + ($1.kind == .spiceRow ? $1.count : 1) }
        // Two feet per bridge, and the whisk's handle (six circles) on the first.
        XCTAssertEqual(keepOuts.count, l.landmarks.count + jars + 2 * l.bridges.count + 6)
    }

    func testPropsKeepOffAHillsRaisedLoaf() {
        var checked = 0
        for course in courses where course.features.contains(where: { $0.kind == .hill }) {
            let track = course.track
            let rail = RaceTrackShape.railInner(halfWidth: track.halfWidth)
            let loaf = RaceScenery.loafPoints(course)
            XCTAssertFalse(loaf.isEmpty)
            for theme in allThemes {
                for prop in layout(course, props: theme).scattered {
                    // Within the reach of a raised stretch of road, the footprint stays outside the loaf's crust.
                    let near = track.closestPoint(to: prop.position)
                    if course.roadHeight(atDistance: near.distanceAlong) > 0.01 {
                        XCTAssertGreaterThanOrEqual(near.distance - prop.radius, rail + RaceScenery.loafReach)
                        checked += 1
                    }
                    for p in loaf {
                        XCTAssertGreaterThanOrEqual(p.distance(to: prop.position), rail + RaceScenery.loafReach + prop.radius)
                    }
                }
            }
        }
        XCTAssertGreaterThan(checked, 20, "props still dress the stretches beside hills")
    }

    func testScatterIsTheSameOnEveryPhoneAndVariesBySeed() {
        let course = RaceCourse.course(3)
        XCTAssertEqual(layout(course, props: .cups, seed: 9).scattered, layout(course, props: .cups, seed: 9).scattered)
        XCTAssertNotEqual(layout(course, props: .cups, seed: 9).scattered.map(\.position),
                          layout(course, props: .cups, seed: 10).scattered.map(\.position))
    }

    /// The chase camera keeps my kart in sight, for the chase rigs and the countdown's grid shot: with my kart
    /// anywhere on the road and the camera up to 20 degrees off the road's direction (it lags in bends and a kart
    /// slides in a drift), nothing standing beside the road comes between them; with my kart pinned against the
    /// verge's invisible wall, no scattered prop does with the camera up to 12 degrees off (the camera itself is
    /// then over the rail, so a spice jar right beside it may cut in, as it always could). Each thing is one or
    /// two cylinders of footprint and height; the line runs from the camera down to 4 above the deck at my kart
    /// (the lowest point the camera aims at).
    func testNothingStandsBetweenTheChaseCameraAndMyKart() {
        let rigs = [RaceFraming.chaseWide, RaceFraming.gridWide, RaceFraming.chaseTall]
        let swings = [-20.0, 0, 20].map { $0 * .pi / 180 }
        let wallSwings = [-12.0, 0, 12].map { $0 * .pi / 180 }
        let deck = RaceTrackShape.deckTop
        var checks = 0
        for course in courses {
            let track = course.track
            let edge = track.halfWidth + RacePhysics.grassWidth - RacePhysics.carRadius
            for theme in allThemes {
                let l = layout(course, props: theme)
                let solids = Self.solids(l.landmarks, l.trackside, l.scattered, theme: theme)
                var d = 0.0
                while d < track.length {
                    let pose = track.pose(atDistance: d)
                    let right = Vec2(angle: pose.heading).perpendicular
                    for lateral in [-edge, -track.halfWidth, 0, track.halfWidth, edge] {
                        let kart = pose.position + right * lateral
                        let onWall = abs(lateral) > track.halfWidth
                        for swing in (onWall ? wallSwings : swings) {
                            for rig in rigs {
                                let eye = kart - Vec2(angle: pose.heading + swing) * rig.back
                                // Only nearby scenery can be in the way (cheap pre-filter).
                                for solid in solids where solid.centre.distance(to: kart) < rig.back + solid.radius + 1
                                    && (!onWall || solid.scattered || swing == 0) {
                                    checks += 1
                                    XCTAssertFalse(Self.blocks(solid, eye: eye, eyeHeight: rig.height + deck, kart: kart,
                                                               kartHeight: deck + 4),
                                                   "\(solid.what) at \(solid.centre) hides my kart at \(d) (\(lateral), \(swing))")
                                }
                            }
                        }
                    }
                    d += 25
                }
            }
        }
        XCTAssertGreaterThan(checks, 10_000)
    }

    /// Everything standing on the cloth beside the road as a cylinder: footprint radius and height above the cloth.
    private static func solids(_ landmarks: [RaceScenery.Landmark], _ trackside: [RaceTrackShape.Trackside],
                               _ scattered: [RaceScenery.ScatterProp], theme: RaceTheme.Props)
        -> [Solid] {
        // Landmarks and stacks stand far taller than the camera; a spice jar is 41 tall.
        var out = landmarks.map { Solid(what: "landmark \($0.pick)", centre: $0.position, radius: RaceScenery.landmarkRadius,
                                        height: 1000) }
        for spot in trackside {
            let forward = Vec2(angle: spot.heading)
            let half = Double(spot.count - 1) * RaceTrackShape.jarSpacing / 2
            if spot.kind == .spiceRow {
                for k in 0..<spot.count {
                    out.append(Solid(what: "spice jar", centre: spot.position + forward * (Double(k) * RaceTrackShape.jarSpacing - half),
                                     radius: RaceTrackShape.jarRadius, height: 45))
                }
            } else {
                out.append(Solid(what: "stack", centre: spot.position, radius: RaceTrackShape.stackRadius, height: 1000))
            }
        }
        for prop in scattered {
            let what = "\(prop.garnish ? "garnish" : "\(theme)") \(prop.pick)"
            let board = prop.garnish ? Int(prop.pick * 10) == 1 : (theme == .trees && prop.pick >= 0.6)
            if board {
                // A chopping board (11 tall) with a head of broccoli 32 from its middle (whichever way it is
                // turned) standing 65 tall.
                out.append(Solid(what: what, centre: prop.position, radius: prop.radius, height: 11 * prop.scale,
                                 scattered: true))
                out.append(Solid(what: what + " broccoli", centre: prop.position, radius: 45 * prop.scale,
                                 height: 65 * prop.scale, scattered: true))
            } else {
                out.append(Solid(what: what, centre: prop.position, radius: prop.radius,
                                 height: scatterHeight(prop, theme: theme) * prop.scale, scattered: true))
            }
        }
        return out
    }

    /// A cylinder standing on the cloth.
    private struct Solid {
        let what: String
        let centre: Vec2
        let radius: Double
        let height: Double
        var scattered = false
    }

    /// How tall each scattered prop stands (unscaled, its highest point, from the kit's sizes at the race's scale).
    private static func scatterHeight(_ prop: RaceScenery.ScatterProp, theme: RaceTheme.Props) -> Double {
        if prop.garnish {
            switch Int(prop.pick * 10) {
            case 0: return 70        // carrot and leaves
            case 1: return 65        // board with broccoli (see `solids`)
            case 2, 3, 4: return 6   // cutlery lying flat
            case 5: return 25        // cherry tomato
            case 6: return 5         // cookie
            case 7: return 30        // lemon
            case 8: return 11        // plate
            default: return 32       // bowl
            }
        }
        switch theme {
        case .trees: return prop.pick < 0.6 ? 90 : 65   // potted herb, or board with broccoli (see `solids`)
        case .cups: return 43
        case .blocks: return 90
        case .books: return 56
        case .bubbles: return 54
        case .candy: return 61
        }
    }

    /// Whether the cylinder `solid` cuts the straight line from the eye down to the kart.
    private static func blocks(_ solid: Solid, eye: Vec2,
                               eyeHeight: Double, kart: Vec2, kartHeight: Double) -> Bool {
        // Where along the line (0 at the eye, 1 at the kart) it is inside the footprint: solve |e + t v - c| < r.
        let v = kart - eye, w = eye - solid.centre
        let a = v.dot(v), b = 2 * w.dot(v), c = w.dot(w) - solid.radius * solid.radius
        guard a > 1e-12 else { return false }
        let disc = b * b - 4 * a * c
        guard disc > 0 else { return false }
        let t1 = (-b - disc.squareRoot()) / (2 * a), t2 = (-b + disc.squareRoot()) / (2 * a)
        let from = max(t1, 0), to = min(t2, 1)
        guard from < to else { return false }
        // The line drops toward the kart, so it is lowest inside the footprint at `to`.
        return eyeHeight + (kartHeight - eyeHeight) * to < solid.height
    }

    // MARK: Camera and HUD

    func testReduceMotionDropsTheSpeedKick() {
        let rig = RaceFraming.chaseWide
        func fov(_ fraction: Double, reduceMotion: Bool = false) -> Double {
            RaceFraming.fov(rig, speedFraction: fraction, reduceMotion: reduceMotion, width: 852, height: 393)
        }
        XCTAssertEqual(fov(0), rig.fov)
        // Below the art cap the kick is the same straight line in speed.
        XCTAssertEqual(fov(0.5), rig.fov + rig.speedFOV * 0.5, accuracy: 1e-12)
        // At top speed it reaches the cap (see `testSpeedKickStaysUnderTheArtCap`), and a boost, which runs past
        // top speed, adds nothing beyond it.
        XCTAssertGreaterThan(fov(1), fov(0.5))
        XCTAssertLessThanOrEqual(fov(1), rig.fov + rig.speedFOV)
        XCTAssertEqual(fov(3), fov(1.25))
        XCTAssertEqual(fov(-1), rig.fov)
        XCTAssertEqual(fov(.nan), rig.fov)
        for fraction in [0, 0.5, 1, 1.25, 3] {
            XCTAssertEqual(fov(fraction, reduceMotion: true), rig.fov)
            // On every screen, upright too.
            for (w, h) in [(667.0, 375.0), (375, 667), (0, 0)] {
                XCTAssertEqual(RaceFraming.fov(RaceFraming.chaseTall, speedFraction: fraction, reduceMotion: true,
                                               width: w, height: h), RaceFraming.chaseTall.fov)
            }
        }
    }

    /// Art direction 7: "Racing speed FOV kick capped at +6°", speed and boost together, on every screen. The
    /// fields of view are horizontal; the cap holds on the vertical one (the axis the spec states them in), and
    /// the horizontal one never grows by more than its own uncapped kick.
    func testSpeedKickStaysUnderTheArtCap() {
        let cap = Double(AppTheme.Motion.maxFOVKick)
        XCTAssertEqual(cap, 6)
        // Sideways: the smallest supported phone (iPhone SE), a current one, a Pro Max and an iPad. Upright: the
        // same, turned.
        let landscape: [(Double, Double)] = [(667, 375), (852, 393), (932, 430), (1194, 834)]
        let portrait = landscape.map { ($0.1, $0.0) }
        let blends = stride(from: 0.0, through: 1, by: 0.25).map {
            RaceFraming.gridWide.mixed(with: RaceFraming.chaseWide, $0)
        }
        let cases = landscape.flatMap { s in blends.map { (rig: $0, w: s.0, h: s.1) } }
            + portrait.map { (rig: RaceFraming.chaseTall, w: $0.0, h: $0.1) }
        let fractions = stride(from: 0.0, through: 1.25, by: 0.05).map { $0 } + [1, 1.25, 2, 3, 100]
        for c in cases {
            let rest = RaceFraming.verticalFOV(horizontal: c.rig.fov, width: c.w, height: c.h)
            var last = c.rig.fov
            for f in fractions.sorted() {
                let h = RaceFraming.fov(c.rig, speedFraction: f, reduceMotion: false, width: c.w, height: c.h)
                let v = RaceFraming.verticalFOV(horizontal: h, width: c.w, height: c.h)
                XCTAssertLessThanOrEqual(v - rest, cap + 1e-9, "\(c.w) x \(c.h), rig fov \(c.rig.fov), speed \(f)")
                XCTAssertGreaterThanOrEqual(h, last, "the view never narrows as the kart speeds up")
                XCTAssertLessThanOrEqual(h, c.rig.fov + c.rig.speedFOV * min(f, 1.25) + 1e-9)
                last = h
            }
        }

        // The smallest supported phone, sideways, chase camera: uncapped, top speed would add about 6.7 degrees
        // vertically and a boost about 8.5. Both now hold at exactly 6.
        let se = (w: 667.0, h: 375.0), rig = RaceFraming.chaseWide
        let rest = RaceFraming.verticalFOV(horizontal: rig.fov, width: se.w, height: se.h)
        XCTAssertEqual(rest, 53.7, accuracy: 0.1)
        let uncappedTop = RaceFraming.verticalFOV(horizontal: rig.fov + rig.speedFOV, width: se.w, height: se.h)
        let uncappedBoost = RaceFraming.verticalFOV(horizontal: rig.fov + rig.speedFOV * 1.25, width: se.w,
                                                    height: se.h)
        XCTAssertEqual(uncappedTop - rest, 6.7, accuracy: 0.1)
        XCTAssertEqual(uncappedBoost - rest, 8.5, accuracy: 0.1)
        for f in [1.0, 1.25, 3] {
            let h = RaceFraming.fov(rig, speedFraction: f, reduceMotion: false, width: se.w, height: se.h)
            XCTAssertEqual(RaceFraming.verticalFOV(horizontal: h, width: se.w, height: se.h) - rest, cap,
                           accuracy: 1e-9, "speed \(f)")
            XCTAssertEqual(h, 91.2, accuracy: 0.1)
        }
        // Below the cap, the same straight line as before: half speed adds 4 horizontally (about 3.3 vertically).
        XCTAssertEqual(RaceFraming.fov(rig, speedFraction: 0.5, reduceMotion: false, width: se.w, height: se.h),
                       rig.fov + 4, accuracy: 1e-12)

        // The grid shot has no kick at all, and the two conversions undo each other.
        XCTAssertEqual(RaceFraming.fov(RaceFraming.gridWide, speedFraction: 1.25, reduceMotion: false,
                                       width: se.w, height: se.h), RaceFraming.gridWide.fov)
        for (w, h) in landscape + portrait {
            let v = RaceFraming.verticalFOV(horizontal: 84, width: w, height: h)
            XCTAssertEqual(RaceFraming.horizontalFOV(vertical: v, width: w, height: h), 84, accuracy: 1e-9)
        }
        // Before the view has a size, the kick still stops at 6 (horizontally).
        XCTAssertEqual(RaceFraming.fov(rig, speedFraction: 1.25, reduceMotion: false, width: 0, height: 0),
                       rig.fov + cap)
    }

    func testDriftButtonLabelsReadOnEveryChargeColour() {
        XCTAssertEqual(RaceHUDLook.sparks.count, 4)
        // Tiers 1 to 3 fill the button; the label must meet 4.5:1 on each.
        for fill in RaceHUDLook.sparks.dropFirst() {
            XCTAssertGreaterThanOrEqual(RaceHUDLook.sparkLabel.contrast(with: fill), 4.5, fill.hexString)
        }
        // No pure black or white in a world colour.
        for c in RaceHUDLook.sparks + [RaceHUDLook.sparkLabel] {
            XCTAssertNotEqual(c, .white)
            XCTAssertNotEqual(c, HexColor(0x000000))
        }
    }

    func testRaceHUDTextReadsInBothModes() {
        // The solid HUD surfaces with their inks, "No item" (secondary ink on oat), the wrong-way bubble and a
        // held Brake (label on tomato), and the item button and flash pill in my colour (its readable label).
        for dark in [false, true] {
            for high in [false, true] {
                let ink = DesignTokens.Ink.primary.resolved(dark: dark, highContrast: high)
                let secondary = DesignTokens.Ink.secondary.resolved(dark: dark, highContrast: high)
                for surface in [DesignTokens.Surface.card, DesignTokens.Surface.oat] {
                    let fill = surface.resolved(dark: dark, highContrast: high)
                    XCTAssertGreaterThanOrEqual(ink.contrast(with: fill), 4.5)
                    XCTAssertGreaterThanOrEqual(secondary.contrast(with: fill), 4.5)
                }
                // `AppTheme.Label.onTomato` resolves `DesignTokens.label(on:)` per mode.
                let tomato = DesignTokens.Accent.tomato.resolved(dark: dark)
                XCTAssertGreaterThanOrEqual(DesignTokens.label(on: tomato).contrast(with: tomato), 4.5, tomato.hexString)
            }
        }
        for i in 0..<PlayerPalette.count {
            // `Color.readableLabel(onButtonPaletteIndex:)`: ink on the light fills, white on the rest.
            let tint = PlayerTint(buttonIndex: i)
            let label = tint.prefersDarkLabel ? DesignTokens.Ink.primary.light : HexColor.white
            XCTAssertGreaterThanOrEqual(label.contrast(with: tint.hex), 4.5, PlayerTint.name(forIndex: i))
        }
    }
}
