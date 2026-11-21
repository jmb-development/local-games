import XCTest
import GameCore
import RealtimeKit
@testable import Racing

/// The toy track's cross-section, what is scattered beside it, and how drawn karts move on their springs
/// (`RaceTrackShape`, `KartMotion`): all drawing only, so these pin down that karts sit on what is drawn under
/// them and that nothing beside the road ever stands on it.
final class RaceTrackShapeTests: XCTestCase {
    private var courses: [RaceCourse] {
        let classic = (0..<RaceTracks.count).map { RaceCourse.course(.classic($0)) }
        let generated = (1...6).map { RaceCourse.course(.generated(seed: UInt32($0) * 7919)) }
        return classic + generated
    }

    // MARK: Cross-section

    func testTheDeckIsFlatAndTheLipStepsUpThenTheSlabStepsDownToTheCloth() {
        let hw = 70.0, edge = RaceTrackShape.slabEdge(halfWidth: hw)
        for s in stride(from: -hw, through: hw, by: 7) {
            XCTAssertEqual(RaceTrackShape.surfaceHeight(lateral: s, berm: 4, halfWidth: hw), RaceTrackShape.deckTop)
        }
        // The lip: a small step up at the road's edge.
        let step = RaceTrackShape.surfaceHeight(lateral: hw + 0.01, berm: 0, halfWidth: hw)
            - RaceTrackShape.surfaceHeight(lateral: hw - 0.01, berm: 0, halfWidth: hw)
        XCTAssertEqual(step, RaceTrackShape.lipHeight, accuracy: 0.01)
        // Continuous everywhere else: the step off the slab eases down to the cloth (at most 1.5 x the lip's
        // 9.2 height over its 8 units on the steepest, banked side, so under 1 per half unit).
        for berm in [-6.0, 0, 6] {
            for s in stride(from: hw + 0.5, through: edge + RaceTrackShape.stepRun + 20, by: 0.5) {
                for side in [-1.0, 1.0] {
                    let a = RaceTrackShape.surfaceHeight(lateral: side * s, berm: berm, halfWidth: hw)
                    let b = RaceTrackShape.surfaceHeight(lateral: side * (s + 0.5), berm: berm, halfWidth: hw)
                    XCTAssertLessThan(abs(a - b), 1.0, "s \(side * s) berm \(berm)")
                }
            }
        }
        XCTAssertEqual(RaceTrackShape.surfaceHeight(lateral: edge + RaceTrackShape.stepRun, berm: 6, halfWidth: hw), 0)
        XCTAssertEqual(RaceTrackShape.surfaceHeight(lateral: -RaceTrackShape.railInner(halfWidth: hw), berm: -6,
                                                    halfWidth: hw), 0)
    }

    func testTheLipRisesOnlyOnTheOutsideOfABend() {
        let hw = 70.0, edge = RaceTrackShape.slabEdge(halfWidth: hw)
        let flat = RaceTrackShape.deckTop + RaceTrackShape.lipHeight
        // Outside on the left (a right-hand bend): the left lip rises, the right one stays flat.
        XCTAssertEqual(RaceTrackShape.surfaceHeight(lateral: -edge, berm: -5, halfWidth: hw), flat + 5, accuracy: 1e-9)
        XCTAssertEqual(RaceTrackShape.surfaceHeight(lateral: edge, berm: -5, halfWidth: hw), flat, accuracy: 1e-9)
        // And it slopes up outward, so a kart on it leans in.
        XCTAssertLessThan(RaceTrackShape.surfaceSlope(lateral: -hw - 5, berm: -5, halfWidth: hw), 0)
        XCTAssertGreaterThan(RaceTrackShape.surfaceSlope(lateral: hw + 5, berm: 5, halfWidth: hw), 0)
    }

    func testBendsBankTheirOutsideAndStraightsStayFlat() {
        // The oval runs clockwise on screen: every bend turns right, so its outside is on the left (negative).
        let oval = RaceTracks.classics[0].track   // the Breakfast Table oval (its slot has a scene now)
        let berms = RaceTrackShape.berms(oval.centerline.points)
        XCTAssertEqual(berms.count, oval.centerline.points.count)
        XCTAssertTrue(berms.allSatisfy { $0 <= 1e-9 })
        XCTAssertGreaterThan(berms.map(abs).max() ?? 0, 1, "the tight ends bank")
        XCTAssertLessThan(berms.map(abs).min() ?? 1, 0.2, "the long sides stay flat")
        XCTAssertTrue(berms.allSatisfy { abs($0) <= RaceTrackShape.maxBerm + 1e-9 })
        // A huge round track is near enough straight everywhere.
        let big = Track.oval(center: .zero, radiusX: 3000, radiusY: 3000, segments: 160, halfWidth: 70)
        XCTAssertTrue(RaceTrackShape.berms(big.centerline.points).allSatisfy { abs($0) < 1e-6 })
    }

    // MARK: Beside the road

    func testCrumbsLieOnTheClothBetweenTheSlabAndTheRail() {
        for course in courses {
            let track = course.track
            let bits = RaceTrackShape.verge(track, seed: 4, density: 1)
            if track.length > 2000 { XCTAssertGreaterThan(bits.count, 50) }
            for bit in bits {
                let near = track.closestPoint(to: bit.position).distance
                XCTAssertGreaterThan(near, RaceTrackShape.slabEdge(halfWidth: track.halfWidth) + 2)
                XCTAssertLessThan(near, RaceTrackShape.railInner(halfWidth: track.halfWidth) - 4)
                XCTAssertTrue((0..<RaceTrackShape.vergeChunks).contains(bit.chunk))
            }
            XCTAssertEqual(bits, RaceTrackShape.verge(track, seed: 4, density: 1), "the same on every phone")
            XCTAssertLessThan(RaceTrackShape.verge(track, seed: 4, density: 0.45).count, bits.count)
        }
    }

    func testSpiceRowsAndStacksStandOutsideTheRailsClearOfEverything() {
        var rows = 0, stacks = 0
        for course in courses {
            let track = course.track
            let bridges = RaceScenery.bridgeDistances(course)
            let landmarks = RaceScenery.landmarks(course, bridges: bridges, seed: 5)
            let spots = RaceTrackShape.trackside(course, bridges: bridges, landmarks: landmarks, seed: 5)
            XCTAssertEqual(spots, RaceTrackShape.trackside(course, bridges: bridges, landmarks: landmarks, seed: 5))
            let rail = RaceTrackShape.railInner(halfWidth: track.halfWidth) + RaceTrackShape.railThickness
            for spot in spots {
                let forward = Vec2(angle: spot.heading)
                let half = Double(spot.count - 1) * RaceTrackShape.jarSpacing / 2
                let radius = spot.kind == .spiceRow ? RaceTrackShape.jarRadius : RaceTrackShape.stackRadius
                let points = spot.kind == .spiceRow
                    ? (0..<spot.count).map { spot.position + forward * (Double($0) * RaceTrackShape.jarSpacing - half) }
                    : [spot.position]
                for p in points {
                    XCTAssertGreaterThanOrEqual(track.closestPoint(to: p).distance, rail + radius - 2.5)
                    XCTAssertTrue(landmarks.allSatisfy { $0.position.distance(to: p) > RaceScenery.landmarkRadius + radius })
                }
                XCTAssertTrue(bridges.allSatisfy { abs($0 - spot.distance) > 250 })
                // On the side it says.
                let pose = track.pose(atDistance: spot.distance)
                let lateral = (spot.position - pose.position).dot(forward.perpendicular)
                XCTAssertEqual(lateral > 0 ? 1 : -1, spot.side)
                if spot.kind == .spiceRow { rows += 1 } else { stacks += 1 }
            }
        }
        XCTAssertGreaterThan(rows, 6)
        XCTAssertGreaterThan(stacks, 3)
    }

    // MARK: Kart springs

    /// Drives a `KartMotion` for `seconds` at 60 frames a second.
    private func run(_ motion: inout KartMotion, seconds: Double, speed: Double, turnRate: Double = 0,
                     height: (Double) -> Double = { _ in 0 }, start heading: Double = 0) {
        let dt = 1.0 / 60
        var h = heading
        var t = 0.0
        while t < seconds {
            motion.advance(heading: h, speed: speed, height: height(t), dt: dt)
            h += turnRate * dt
            t += dt
        }
    }

    func testWheelsRollForwardWithSpeedAndNeverStrobe() {
        var slow = KartMotion(), fast = KartMotion()
        slow.advance(heading: 0, speed: 0, height: 0, dt: 1.0 / 60)
        let before = slow.spin
        slow.advance(heading: 0, speed: 40, height: 0, dt: 0.1)
        XCTAssertEqual(slow.spin - before, -40 / KartMotion.wheelRadius * 0.1, accuracy: 1e-9, "the top rolls forward")
        fast.advance(heading: 0, speed: 0, height: 0, dt: 1.0 / 60)
        let start = fast.spin
        fast.advance(heading: 0, speed: 400, height: 0, dt: 0.05)
        XCTAssertEqual(abs(fast.spin - start), KartMotion.maxSpinRate * 0.05, accuracy: 1e-9)
    }

    func testARightTurnSteersRightAndLeansTheBodyOut() {
        var motion = KartMotion()
        // Heading increasing turns right (clockwise on screen): 2 rad/s at 200 units/s.
        run(&motion, seconds: 1, speed: 200, turnRate: 2)
        XCTAssertGreaterThan(motion.steer, 0.1)
        XCTAssertLessThanOrEqual(motion.steer, KartMotion.maxSteer + 1e-9)
        XCTAssertLessThan(motion.roll, -0.03, "the top leans left, out of a right-hand bend")
        var straight = KartMotion()
        run(&straight, seconds: 1, speed: 200)
        XCTAssertEqual(straight.steer, 0, accuracy: 1e-6)
        XCTAssertEqual(straight.roll, 0, accuracy: 1e-6)
    }

    func testPullingAwaySquatsAndALandingSquashesThenSettles() {
        var motion = KartMotion()
        let dt = 1.0 / 60
        var speed = 0.0
        for _ in 0..<20 {
            speed += 170 * dt
            motion.advance(heading: 0, speed: speed, height: 0, dt: dt)
        }
        XCTAssertGreaterThan(motion.pitch, 0.01, "the nose lifts as it pulls away")
        XCTAssertLessThanOrEqual(motion.pitch, KartMotion.maxPitch + 0.02)

        var jump = KartMotion()
        run(&jump, seconds: 0.5, speed: 200, height: { _ in 20 })
        jump.advance(heading: 0, speed: 200, height: 0, dt: dt)
        var peak = 0.0
        for _ in 0..<12 {
            jump.advance(heading: 0, speed: 200, height: 0, dt: dt)
            peak = max(peak, jump.squash)
        }
        XCTAssertGreaterThan(peak, 0.05, "it squashes on landing")
        run(&jump, seconds: 2, speed: 200)
        XCTAssertEqual(jump.squash, 0, accuracy: 0.01, "and settles")
        // A long frame (a hitch) never blows the springs up.
        jump.advance(heading: 0.5, speed: 200, height: 0, dt: 0.1)
        XCTAssertTrue(abs(jump.roll) <= 0.5 && abs(jump.pitch) <= 0.5 && abs(jump.squash) <= 0.8)
    }
}
