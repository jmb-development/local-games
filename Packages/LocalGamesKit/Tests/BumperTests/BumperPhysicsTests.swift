import XCTest
import GameCore
import RealtimeKit
@testable import Bumper

/// Motion, hits, falls and the shrinking pan, on hand-built states.
final class BumperPhysicsTests: XCTestCase {
    // MARK: Motion

    func testStickAcceleratesToATopSpeedAndFrictionStopsACoastingPuck() {
        var s = fightState(players: 2, positions: [Vec2(-200, 0), Vec2(0, 200)])
        s.contestants = 2
        s.pucks[0].stick = Vec2(1, 0)
        simulate(&s, steps: 30)
        let top = Bumper.accel / Bumper.friction
        let speed = s.pucks[0].velocity.length
        XCTAssertGreaterThan(speed, top * 0.9, "a second of full stick gets near top speed")
        XCTAssertLessThanOrEqual(speed, top + 1)
        XCTAssertGreaterThan(s.pucks[0].position.x, -200 + 150)
        // Let go: it slides on a little, then stops.
        s.pucks[0].stick = .zero
        let before = s.pucks[0].position.x
        simulate(&s, steps: 10)
        XCTAssertGreaterThan(s.pucks[0].position.x, before + 20, "momentum carries it on")
        simulate(&s, steps: 50)
        XCTAssertLessThan(s.pucks[0].velocity.length, 2, "grip stops it")
    }

    func testButterIsSlipperyAndHardToSteerOn() {
        var grip = Vec2.zero, slide = Vec2.zero
        var pg = Vec2.zero, ps = Vec2.zero
        grip = Vec2(200, 0)
        slide = Vec2(200, 0)
        for _ in 0..<15 {
            BumperPhysics.move(position: &pg, velocity: &grip, stick: .zero, conditions: .init(), dt: Bumper.dt)
            BumperPhysics.move(position: &ps, velocity: &slide, stick: .zero, conditions: .init(onButter: true),
                               dt: Bumper.dt)
        }
        XCTAssertGreaterThan(slide.length, grip.length * 2, "butter keeps a puck sliding")
        var v1 = Vec2.zero, v2 = Vec2.zero, p1 = Vec2.zero, p2 = Vec2.zero
        BumperPhysics.move(position: &p1, velocity: &v1, stick: Vec2(0, 1), conditions: .init(), dt: Bumper.dt)
        BumperPhysics.move(position: &p2, velocity: &v2, stick: Vec2(0, 1), conditions: .init(onButter: true),
                           dt: Bumper.dt)
        XCTAssertLessThan(v2.length, v1.length * 0.6, "and the stick barely bites")
    }

    func testNonFinitePuckIsRescued() {
        var p = Vec2(.nan, 0), v = Vec2(.infinity, 1)
        BumperPhysics.move(position: &p, velocity: &v, stick: .zero, conditions: .init(), dt: Bumper.dt)
        XCTAssertTrue(p.isFinite && v.isFinite)
    }

    // MARK: Hits

    /// Knockback grows with the closing speed, the bonk makes a hit push harder than a plain elastic bounce, and
    /// the separated pucks never overlap.
    func testKnockbackIsProportionalToClosingSpeed() {
        func knock(_ speed: Double) -> (Bumper.State, Double) {
            var s = fightState(players: 2, positions: [Vec2(-60, 0), Vec2(-60 + 2 * Bumper.puckRadius + 1, 0)])
            s.pucks[0].velocity = Vec2(speed, 0)
            var effects: [GameEffect] = []
            BumperSimulation.step(&s, effects: &effects)
            return (s, s.pucks[1].velocity.x)
        }
        let (slowState, slow) = knock(150)
        let (_, fast) = knock(300)
        XCTAssertGreaterThan(slow, 150 * 0.9, "the hit puck flies off faster than a plain elastic bounce would")
        XCTAssertEqual(fast / slow, 2, accuracy: 0.15, "twice the closing speed, twice the knock")
        XCTAssertLessThan(slowState.pucks[0].velocity.x, 30, "the hitter is stopped (or bounced back)")
        let gap = slowState.pucks[0].position.distance(to: slowState.pucks[1].position)
        XCTAssertGreaterThanOrEqual(gap, 2 * Bumper.puckRadius - 1e-6)
        XCTAssertEqual(slowState.pucks[1].lastHitBy, slowState.pucks[0].id)
    }

    func testHitImpulsesConserveMomentumWithoutSpecials() {
        let (da, db) = BumperPhysics.hitImpulses(closing: 200, massA: 1, massB: 2.6, aDashing: false, bDashing: false,
                                                 aJelly: false, bJelly: false)
        XCTAssertEqual(da * 1, db * 2.6, accuracy: 1e-9, "equal and opposite impulses")
        XCTAssertEqual(BumperPhysics.hitImpulses(closing: -5, massA: 1, massB: 1, aDashing: true, bDashing: false,
                                                 aJelly: false, bJelly: false).deltaB, 0)
    }

    func testDashHitsKnockHarderAndIronIsHardToShove() {
        let base = BumperPhysics.hitImpulses(closing: 300, massA: 1, massB: 1, aDashing: false, bDashing: false,
                                             aJelly: false, bJelly: false)
        let dash = BumperPhysics.hitImpulses(closing: 300, massA: 1, massB: 1, aDashing: true, bDashing: false,
                                             aJelly: false, bJelly: false)
        XCTAssertGreaterThan(dash.deltaB, base.deltaB * 1.2, "a dashing puck knocks harder")
        XCTAssertEqual(dash.deltaA, base.deltaA, accuracy: 1e-9, "but takes no extra itself")
        let iron = BumperPhysics.hitImpulses(closing: 300, massA: 1, massB: Bumper.heavyMass, aDashing: true,
                                             bDashing: false, aJelly: false, bJelly: false)
        XCTAssertLessThan(iron.deltaB, dash.deltaB, "cast iron is harder to shove")
        XCTAssertGreaterThan(iron.deltaA, dash.deltaA, "and the light one bounces off it")
        let jelly = BumperPhysics.hitImpulses(closing: 300, massA: 1, massB: 1, aDashing: false, bDashing: false,
                                              aJelly: false, bJelly: true)
        XCTAssertGreaterThan(jelly.deltaA, base.deltaA, "bumping into jelly flings you")
        XCTAssertLessThan(jelly.deltaB, base.deltaB, "and the jelly soaks it up")
    }

    // MARK: Falling off and the shrinking pan

    func testFallingOffTheRimAnimatesThenIsOutAndCreditsTheHitter() {
        var s = fightState(players: 3, positions: [Vec2(0, 0), Vec2(Bumper.panRadius - 2, 0), Vec2(-100, 0)])
        s.contestants = 3
        s.fightSteps = Bumper.hotStep
        s.pucks[1].velocity = Vec2(200, 0)
        s.pucks[1].lastHitBy = s.pucks[0].id
        s.pucks[1].lastHitAt = s.fightSteps - 10
        let effects = simulate(&s, steps: 1)
        XCTAssertEqual(s.pucks[1].status, .falling)
        XCTAssertEqual(s.pucks[0].knockouts, 1)
        XCTAssertEqual(announcements(effects), ["Ava knocked Ben off the pan"])
        XCTAssertTrue(effects.contains(.haptic(.heavy, players: [s.pucks[1].id])))
        XCTAssertEqual(Bumper.publicView(s).puck(s.pucks[1].id)?.status, .falling)
        simulate(&s, steps: Bumper.fallSteps)
        XCTAssertEqual(s.pucks[1].status, .out)
        XCTAssertGreaterThan(s.pucks[1].position.length, Bumper.panRadius)
        XCTAssertEqual(s.phase, .fight, "two pucks still on the pan")
    }

    func testFallWithoutARecentHitIsASlide() {
        var s = fightState(players: 3, positions: [Vec2(0, 0), Vec2(-100, 0), Vec2(0, Bumper.panRadius - 1)])
        s.contestants = 3
        s.fightSteps = 300
        s.pucks[2].velocity = Vec2(0, 100)
        s.pucks[2].lastHitBy = s.pucks[0].id
        s.pucks[2].lastHitAt = 100   // long ago
        let effects = simulate(&s, steps: 1)
        XCTAssertEqual(announcements(effects), ["Cleo slid off the pan"])
        XCTAssertEqual(s.pucks[0].knockouts, 0)
    }

    func testTeeteringOnTheRimIsStillOn() {
        var s = fightState(players: 2, positions: [Vec2(Bumper.panRadius - 1, 0), Vec2(-50, 0)])
        s.contestants = 2
        simulate(&s, steps: 1)
        XCTAssertEqual(s.pucks[0].status, .active, "half hanging over the rim is fine")
    }

    func testThePanShrinksAfterADelayDownToAMinimum() {
        XCTAssertEqual(BumperPhysics.radius(atFightStep: 0), Bumper.panRadius)
        XCTAssertEqual(BumperPhysics.radius(atFightStep: Bumper.shrinkDelaySteps), Bumper.panRadius)
        XCTAssertEqual(BumperPhysics.radius(atFightStep: Bumper.shrinkDelaySteps + 30), Bumper.panRadius - 30 * Bumper.shrinkPerStep,
                       accuracy: 1e-9)
        XCTAssertEqual(BumperPhysics.radius(atFightStep: Bumper.roundTimeLimitSteps), Bumper.minRadius)
        // It reaches the minimum before the time limit, so crowded rounds force a finish.
        let reach = Bumper.shrinkDelaySteps + Int(((Bumper.panRadius - Bumper.minRadius) / Bumper.shrinkPerStep).rounded(.up))
        XCTAssertLessThan(reach, Bumper.roundTimeLimitSteps)

        var s = fightState(players: 2, positions: [Vec2(-200, 0), Vec2(200, 0)])
        s.contestants = 2
        simulate(&s, steps: Bumper.shrinkDelaySteps + 60)
        XCTAssertEqual(s.radius, Bumper.panRadius - 60 * Bumper.shrinkPerStep, accuracy: 1e-6)
        XCTAssertEqual(Bumper.publicView(s).radius, Bumper.panRadius - 60 * Bumper.shrinkPerStep, accuracy: 0.05)
        // A puck parked near the old rim falls once the edge passes it.
        XCTAssertEqual(s.pucks[0].status, .active)
        simulate(&s, steps: Int((Bumper.panRadius - 200) / Bumper.shrinkPerStep))
        XCTAssertNotEqual(s.pucks[0].status, .active)
    }

    // MARK: Pickups

    func testPickupsSpawnAndGrantAnEffectThatWearsOff() throws {
        var s = fightState(players: 2, positions: [Vec2(-200, 0), Vec2(200, 0)])
        s.contestants = 2
        s.nextPickupAt = 1
        simulate(&s, steps: 1)
        let pickup = try XCTUnwrap(s.pickup)
        XCTAssertLessThanOrEqual(pickup.position.length, s.radius * 0.6 + 1e-9)
        XCTAssertNotNil(Bumper.publicView(s).pickup)
        s.pucks[0].position = pickup.position
        let effects = simulate(&s, steps: 1)
        XCTAssertNil(s.pickup)
        XCTAssertEqual(s.pucks[0].effect, pickup.kind)
        XCTAssertTrue(effects.contains(.haptic(.success, players: [s.pucks[0].id])))
        XCTAssertEqual(Bumper.publicView(s).puck(s.pucks[0].id)?.effect, pickup.kind)
        XCTAssertNotNil(Bumper.privateView(s, for: s.pucks[0].id).effectLeft)
        simulate(&s, steps: Bumper.effectSteps)
        XCTAssertNil(s.pucks[0].effect)
        XCTAssertEqual(s.nextPickupAt, 2 + Bumper.pickupGapSteps)
    }

    func testPickupVanishesWhenTheShrinkingPanReachesIt() {
        var s = fightState(players: 2, positions: [Vec2(0, -40), Vec2(0, 40)])
        s.contestants = 2
        let spot = Vec2(150, 0)
        // The pan is shrinking, and its edge is a few steps from swallowing the spot.
        s.fightSteps = (0...Bumper.roundTimeLimitSteps).first {
            BumperPhysics.radius(atFightStep: $0) - Bumper.pickupRadius <= spot.length + 8
        }!
        s.pickup = Bumper.Pickup(kind: .iron, position: spot, expiresAt: .max)
        simulate(&s, steps: 1)
        XCTAssertNotNil(s.pickup, "still well inside the edge")
        var guardSteps = 0
        while s.pickup != nil && guardSteps < 60 {
            simulate(&s, steps: 1)
            guardSteps += 1
        }
        XCTAssertNil(s.pickup, "the hot rim swallowed it")
        XCTAssertEqual(s.phase, .fight)
        XCTAssertGreaterThan(spot.length, s.radius - Bumper.pickupRadius)
        XCTAssertLessThanOrEqual(spot.length, BumperPhysics.radius(atFightStep: s.fightSteps - 1) - Bumper.pickupRadius,
                                 "it went the step the edge reached it, not before")
        XCTAssertEqual(s.nextPickupAt, s.fightSteps + Bumper.pickupGapSteps)
        XCTAssertNil(Bumper.publicView(s).pickup)
        XCTAssertNil(s.pucks[0].effect, "nobody got it")
    }

    func testEffectWearsOffInTheViewsToo() {
        var s = fightState(players: 2, positions: [Vec2(-100, 0), Vec2(100, 0)])
        s.contestants = 2
        s.pucks[0].effect = .jelly
        s.pucks[0].effectLeft = 3
        let id = s.pucks[0].id
        simulate(&s, steps: 2)
        XCTAssertEqual(Bumper.publicView(s).puck(id)?.effect, .jelly)
        XCTAssertNotNil(Bumper.privateView(s, for: id).effectLeft)
        simulate(&s, steps: 1)
        XCTAssertNil(s.pucks[0].effect)
        XCTAssertNil(Bumper.publicView(s).puck(id)?.effect)
        XCTAssertNil(Bumper.privateView(s, for: id).effectLeft)
        XCTAssertEqual(s.pucks[0].mass, 1)
    }

    func testUntakenPickupExpires() {
        var s = fightState(players: 2, positions: [Vec2(-250, 0), Vec2(250, 0)])
        s.contestants = 2
        s.pickup = Bumper.Pickup(kind: .jelly, position: Vec2(0, 0), expiresAt: 10)
        simulate(&s, steps: 10)
        XCTAssertNil(s.pickup)
        XCTAssertEqual(s.nextPickupAt, 10 + Bumper.pickupGapSteps)
    }
}
