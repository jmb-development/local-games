import XCTest
import GameCore
import RealtimeKit
@testable import Racing

/// The "left half, right half" steering scheme (`HalvesSteering`): two plain touches become steer, brake and drift,
/// and drift needs a deliberate second thumb so it never starts by accident.
final class HalvesSteeringTests: XCTestCase {
    typealias Out = HalvesSteering.Output

    func testOneHalfSteersThatWay() {
        var h = HalvesSteering()
        XCTAssertEqual(h.update(left: false, right: false, at: 0), Out())
        XCTAssertEqual(h.update(left: true, right: false, at: 0.1), Out(steer: -1))
        XCTAssertEqual(h.update(left: false, right: true, at: 0.2), Out(steer: 1), "sliding across switches side")
        XCTAssertEqual(h.update(left: false, right: false, at: 0.3), Out())
    }

    func testBothHalvesTogetherBrake() {
        var h = HalvesSteering()
        XCTAssertEqual(h.update(left: true, right: true, at: 1), Out(brake: true), "both at once")
        XCTAssertEqual(h.update(left: true, right: true, at: 3), Out(brake: true), "keeps braking (reversing)")

        // Nearly together (the first thumb only just ahead) is still a brake, not a drift.
        var g = HalvesSteering()
        _ = g.update(left: false, right: true, at: 0)
        XCTAssertEqual(g.update(left: true, right: true, at: HalvesSteering.driftGap * 0.5), Out(brake: true))
        XCTAssertEqual(g.update(left: true, right: true, at: 2), Out(brake: true), "a brake never turns into a drift")
    }

    func testSteeringThenAddingTheOtherThumbDriftsTowardTheFirstSide() {
        var h = HalvesSteering()
        _ = h.update(left: false, right: true, at: 0)
        let added = 0.5
        XCTAssertEqual(h.update(left: true, right: true, at: added), Out(steer: 1),
                       "the second thumb must stay down a moment before the drift is asked for")
        XCTAssertEqual(h.update(left: true, right: true, at: added + HalvesSteering.driftArm / 2), Out(steer: 1))
        XCTAssertEqual(h.update(left: true, right: true, at: added + HalvesSteering.driftArm), Out(steer: 1, drift: true))
        XCTAssertEqual(h.update(left: true, right: true, at: added + 2), Out(steer: 1, drift: true), "holds the drift")
        // Lifting the second thumb lets the drift go and keeps steering.
        XCTAssertEqual(h.update(left: false, right: true, at: added + 2.1), Out(steer: 1))
    }

    func testABrushOfTheOtherHalfWhileSteeringDoesNotDrift() {
        var h = HalvesSteering()
        _ = h.update(left: true, right: false, at: 0)
        XCTAssertEqual(h.update(left: true, right: true, at: 1), Out(steer: -1))
        XCTAssertEqual(h.update(left: true, right: true, at: 1 + HalvesSteering.driftArm * 0.5), Out(steer: -1))
        XCTAssertEqual(h.update(left: true, right: false, at: 1 + HalvesSteering.driftArm * 0.8), Out(steer: -1),
                       "never asked for a drift")
    }

    func testLiftingOneThumbOfAPairStartsAfresh() {
        var h = HalvesSteering()
        _ = h.update(left: true, right: false, at: 0)
        _ = h.update(left: true, right: true, at: 1)
        XCTAssertTrue(h.update(left: true, right: true, at: 1.2).drift)
        // Lift the steering thumb: the other one now steers its own way, and counts as freshly pressed...
        XCTAssertEqual(h.update(left: false, right: true, at: 2), Out(steer: 1))
        // ...so putting the thumb straight back down brakes instead of starting a surprise drift.
        XCTAssertEqual(h.update(left: true, right: true, at: 2.05), Out(brake: true))
        // After a brake, lifting one thumb steers with the other.
        XCTAssertEqual(h.update(left: true, right: false, at: 3), Out(steer: -1))
    }

    /// During the countdown both halves brake however they went down (one long before the other included), so
    /// the rocket start is always armed, and the brake carries on past Go until a thumb lifts.
    func testCountdownBothHalvesAlwaysBrakeForTheRocketStart() {
        var h = HalvesSteering()
        XCTAssertEqual(h.update(left: true, right: false, at: 0, starting: true), Out(steer: -1))
        XCTAssertEqual(h.update(left: true, right: true, at: 1, starting: true), Out(brake: true),
                       "the second thumb long after the first still brakes in the countdown")
        XCTAssertEqual(h.update(left: true, right: true, at: 1.5, starting: true), Out(brake: true))
        XCTAssertEqual(h.update(left: true, right: true, at: 2), Out(brake: true), "Go: still braking until let go")
        XCTAssertEqual(h.update(left: false, right: false, at: 2.05), Out(), "let go at Go")
    }

    /// A quick thumb swap (the new side goes down a moment before the old one lifts) never drifts.
    func testAQuickThumbSwapDoesNotDrift() {
        var h = HalvesSteering()
        _ = h.update(left: true, right: false, at: 0)
        XCTAssertEqual(h.update(left: true, right: true, at: 1), Out(steer: -1))
        XCTAssertEqual(h.update(left: true, right: true, at: 1.1), Out(steer: -1), "100 ms of overlap: no drift")
        XCTAssertEqual(h.update(left: false, right: true, at: 1.11), Out(steer: 1))
    }

    func testResetForgetsEverything() {
        var h = HalvesSteering()
        _ = h.update(left: true, right: false, at: 0)
        h.reset()
        // Both down together after a reset is a brake, not a drift off the forgotten old touch.
        XCTAssertEqual(h.update(left: true, right: true, at: 5), Out(brake: true))
    }

    func testStoredSchemeFallsBackToTheDefault() {
        XCTAssertEqual(RaceSteering(stored: nil), RaceSteering.defaultScheme)
        XCTAssertEqual(RaceSteering(stored: "nonsense"), RaceSteering.defaultScheme)
        XCTAssertEqual(RaceSteering(stored: "buttons"), .buttons)
        XCTAssertEqual(RaceSteering(stored: "halves"), .halves)
        for scheme in RaceSteering.allCases {
            XCTAssertFalse(scheme.title.isEmpty)
            XCTAssertFalse(scheme.explanation.isEmpty)
        }
    }

    /// End to end through the client's steering ramp and the real kart physics: steering with one half, then
    /// adding the other thumb, really starts a drift on the host, and letting go gives the mini-boost.
    func testHalvesDriftWorksWithTheRealPhysics() {
        let open = RaceCourse(bare: Track.oval(center: .zero, radiusX: 300, radiusY: 300, segments: 48, halfWidth: 2000))
        var car = CarState(position: Vec2(0, -300), heading: 0, speed: 240)
        var kart = KartState()
        var seg: Int? = nil
        var halves = HalvesSteering()
        var ramp = SteerRamp()
        var sawDrift = false
        var boost = 0
        for step in 0..<150 {
            let t = Double(step) * Racing.dt
            // Right half from the start; the left thumb joins at 0.4 s and lifts at 1.8 s.
            let out = halves.update(left: t >= 0.4 && t < 1.8, right: true, at: t)
            let steer = ramp.update(target: Double(out.steer), dt: Racing.dt) * SteerRamp.lockScale(speed: car.speed)
            let input = CarInput(steer: steer, throttle: out.brake ? -1 : 1)
            let result = RacePhysics.step(car, kart: kart, input: input, drift: out.drift, course: open,
                                          segment: seg, dt: Racing.dt)
            car = result.car; kart = result.kart; seg = result.segment
            if kart.driftSide == 1 { sawDrift = true }
            boost = max(boost, result.driftBoost)
            XCTAssertFalse(out.brake, "steering then adding a thumb never brakes")
        }
        XCTAssertTrue(sawDrift, "the slide started")
        XCTAssertGreaterThan(boost, 0, "letting go gave a mini-boost")
    }
}
