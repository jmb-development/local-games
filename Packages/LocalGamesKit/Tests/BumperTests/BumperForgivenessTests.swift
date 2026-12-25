import XCTest
import GameCore
import RealtimeKit
@testable import Bumper

/// The 1.1 playtest changes as invariants: a late correction at the rim can save you (a real bonk still can't be
/// shrugged off), pickups are milder and everyone can see them run out, the comeback pickup nudges toward whoever
/// is behind, and the toy never dips into the surface (or the butter on it) when it leans into a Bonk.
final class BumperForgivenessTests: XCTestCase {
    // MARK: Rim grip

    /// Slides a lone puck straight out (+x) from `start` at `speed`, holding `stick`, until it stops or falls.
    private func slide(from start: Double, speed: Double, stick: Vec2, radius: Double = Bumper.panRadius) -> Double {
        var p = Vec2(start, 0), v = Vec2(speed, 0)
        var furthest = p.x
        for _ in 0..<120 {
            BumperPhysics.move(position: &p, velocity: &v, stick: stick,
                               conditions: .init(radius: radius), dt: Bumper.dt)
            furthest = max(furthest, p.x)
            if p.x > radius || v.x <= 0 { break }
        }
        return furthest
    }

    /// Top speed: where pushing the stick and grip balance.
    private var topSpeed: Double { Bumper.accel / Bumper.friction }

    func testPullingBackAtTheRimSavesATopSpeedSlip() {
        // Pulling back only once the puck is well into the rim band: without the rim's grip it would go over.
        let start = Bumper.panRadius - Bumper.rimBand * 2 / 3
        XCTAssertGreaterThan(slide(from: start, speed: topSpeed, stick: Vec2(-1, 0), radius: .infinity),
                             Bumper.panRadius, "the same late correction on open iron runs past where the rim is")
        XCTAssertLessThan(slide(from: start, speed: topSpeed, stick: Vec2(-1, 0)), Bumper.panRadius,
                          "the rim's grip saves it")
    }

    func testRimGripNeedsAPullBackAndSparesTheMiddle() {
        let c = BumperPhysics.Conditions(radius: Bumper.panRadius)
        let nearRim = Vec2(Bumper.panRadius - Bumper.rimBand / 2, 0)
        XCTAssertGreaterThan(BumperPhysics.rimGrip(position: nearRim, stick: Vec2(-1, 0), conditions: c), 0)
        XCTAssertEqual(BumperPhysics.rimGrip(position: nearRim, stick: .zero, conditions: c), 0, "hands off: no help")
        XCTAssertEqual(BumperPhysics.rimGrip(position: nearRim, stick: Vec2(1, 0), conditions: c), 0,
                       "steering out: no help")
        XCTAssertEqual(BumperPhysics.rimGrip(position: Vec2(Bumper.panRadius / 2, 0), stick: Vec2(-1, 0), conditions: c),
                       0, "only near the rim")
        var dashing = c
        dashing.dashing = true
        XCTAssertEqual(BumperPhysics.rimGrip(position: nearRim, stick: Vec2(-1, 0), conditions: dashing), 0)
        // A half pull-back gets less help than a full one.
        XCTAssertLessThan(BumperPhysics.rimGrip(position: nearRim, stick: Vec2(-0.4, 0), conditions: c),
                          BumperPhysics.rimGrip(position: nearRim, stick: Vec2(-1, 0), conditions: c))
    }

    func testARealBonkStillKnocksAPuckOffDespiteThePullBack() {
        // A dashing puck hits a still one sitting just inside the rim band; the victim pulls back hard at once.
        let hit = BumperPhysics.hitImpulses(closing: topSpeed + Bumper.dashBoost, massA: 1, massB: 1, aDashing: true,
                                            bDashing: false, aJelly: false, bJelly: false)
        let start = Bumper.panRadius - Bumper.rimBand - 2 * Bumper.puckRadius
        XCTAssertGreaterThan(slide(from: start, speed: min(hit.deltaB, Bumper.maxSpeed), stick: Vec2(-1, 0)),
                             Bumper.panRadius)
    }

    func testThePredictionUsesTheRimGripToo() {
        // The client's prediction moves its own puck with the host's physics, rim included.
        var predictor = PuckPredictor()
        predictor.record(stick: Vec2(-1, 0), seq: 1, at: 0)
        let start = Vec2(Bumper.panRadius - Bumper.rimBand / 2, 0)
        predictor.reconcile(position: start, velocity: Vec2(topSpeed, 0), dashAck: 0, butter: Vec2(1e6, 0),
                            heavy: false, radius: Bumper.panRadius, at: 0.3)
        var p = start, v = Vec2(topSpeed, 0)
        var t = 0.3 - predictor.rtt
        while t < 0.3 - 1e-9 {
            let h = min(Bumper.dt, 0.3 - t)
            BumperPhysics.move(position: &p, velocity: &v, stick: Vec2(-1, 0),
                               conditions: .init(radius: Bumper.panRadius), dt: h)
            t += h
        }
        XCTAssertEqual(try XCTUnwrap(predictor.render(at: 0.3)).x, p.x, accuracy: 1e-6)
    }

    // MARK: The cold start

    /// While the pan is cold nobody goes over, from anywhere on it: not hit by Bonk after Bonk with the stick still
    /// held, not pushed steadily, not holding the stick out themselves. Once it is hot the same shoving knocks them off.
    func testNobodyFallsWhileThePanIsCold() throws {
        enum Doing: CaseIterable { case nothing, holdingOut }
        func fellAt(from start: Double, _ doing: Doing, startingAt first: Int, steps: Int) -> Int? {
            var s = fightState(players: 2, positions: [Vec2(start - 170, 0), Vec2(start, 0)])
            s.fightSteps = first
            s.pucks[0].velocity = Vec2(topSpeed, 0)
            for k in 1...steps {
                for i in 0...1 { s.pucks[i].inputAge = 0 }
                s.pucks[0].stick = Vec2(1, 0)
                s.pucks[0].dashQueued = 1   // Bonk whenever it is ready
                s.pucks[1].stick = doing == .holdingOut ? Vec2(1, 0) : .zero
                simulate(&s, steps: 1)
                if s.pucks[1].status != .active { return k }
            }
            return nil
        }
        for start in stride(from: 150.0, through: Bumper.panRadius - 10, by: 30) {
            for doing in Doing.allCases {
                XCTAssertNil(fellAt(from: start, doing, startingAt: 0, steps: Bumper.coldSteps), "from \(start), \(doing)")
                XCTAssertNotNil(fellAt(from: start, doing, startingAt: Bumper.hotStep, steps: 90),
                                "from \(start), \(doing)")
            }
        }
    }

    /// The hold doesn't end all at once: a toy already leaned on at the rim has a second to roll away, while a Bonk
    /// knocks it off before then.
    func testTheColdRimLetsGoSlowlyOfAToyLeanedOn() {
        func falls(bonk: Bool) -> Int? {
            let rim = Bumper.panRadius - 1
            var s = fightState(players: 2, positions: [Vec2(rim - (bonk ? 150 : 44), 0), Vec2(rim, 0)])
            s.fightSteps = Bumper.coldSteps
            for k in 1...200 {
                s.pucks[0].inputAge = 0
                s.pucks[0].stick = Vec2(1, 0)
                if bonk, k == 1 { s.pucks[0].dashQueued = 6 }
                simulate(&s, steps: 1)
                if s.pucks[1].status != .active { return k }
            }
            return nil
        }
        XCTAssertGreaterThan(falls(bonk: false) ?? 0, 30)
        XCTAssertLessThan(falls(bonk: true) ?? 999, 30)
    }

    func testTheColdRimLetsGoEvenlyAndOnlyAtTheRim() {
        XCTAssertEqual(BumperPhysics.cold(atFightStep: 0), 1)
        XCTAssertEqual(BumperPhysics.cold(atFightStep: Double(Bumper.coldSteps)), 1)
        XCTAssertEqual(BumperPhysics.cold(atFightStep: Double(Bumper.coldSteps) + Double(Bumper.coldFadeSteps) / 2), 0.5)
        XCTAssertEqual(BumperPhysics.cold(atFightStep: Double(Bumper.coldSteps + Bumper.coldFadeSteps)), 0)
        // It is over before the pan starts to shrink, and nowhere but at the rim.
        XCTAssertLessThan(Bumper.coldSteps + Bumper.coldFadeSteps, Bumper.shrinkDelaySteps)
        let cold = BumperPhysics.Conditions(radius: Bumper.panRadius, cold: 1)
        XCTAssertEqual(BumperPhysics.coldGrip(position: Vec2(Bumper.panRadius - Bumper.coldBand - 1, 0), conditions: cold), 0)
        XCTAssertGreaterThan(BumperPhysics.coldGrip(position: Vec2(Bumper.panRadius - 5, 0), conditions: cold), 0)
        // It holds against sliding out, not against coming back in.
        var p = Vec2(Bumper.panRadius - 10, 0), q = p
        var v = Vec2(-100, 0), w = v
        BumperPhysics.move(position: &p, velocity: &v, stick: .zero, conditions: cold, dt: Bumper.dt)
        BumperPhysics.move(position: &q, velocity: &w, stick: .zero, conditions: .init(radius: Bumper.panRadius), dt: Bumper.dt)
        XCTAssertEqual(p, q)
    }

    /// My own phone slides my toy the way the host does, cold rim included, right through the moment it lets go.
    func testThePredictionKnowsTheColdRim() throws {
        for step in [10, Bumper.coldSteps - 2, Bumper.coldSteps + 20, 400] {
            var predictor = PuckPredictor()
            predictor.record(stick: Vec2(1, 0), seq: 1, at: 0)
            let start = Vec2(Bumper.panRadius - Bumper.coldBand, 0)
            predictor.reconcile(position: start, velocity: Vec2(200, 0), dashAck: 0, butter: Vec2(1e6, 0), heavy: false,
                                radius: Bumper.panRadius, fightStep: step, at: 0.3)
            var p = start, v = Vec2(200, 0)
            let lead = predictor.rtt
            for k in 0..<3 {
                BumperPhysics.move(position: &p, velocity: &v, stick: Vec2(1, 0),
                                   conditions: .init(radius: Bumper.panRadius,
                                                     cold: BumperPhysics.cold(atFightStep: Double(step + k))), dt: lead / 3)
            }
            XCTAssertEqual(try XCTUnwrap(predictor.render(at: 0.3)).x, p.x, accuracy: 0.2, "from step \(step)")
        }
    }

    func testTheViewTellsTheFightStep() throws {
        var s = fightState(players: 2, positions: [Vec2(-150, 0), Vec2(150, 0)])
        for step in [0, 1, 89, 240, 1349] {
            s.fightSteps = step
            XCTAssertEqual(Bumper.publicView(s).fightStep, step)
        }
        s.phase = .countdown
        XCTAssertNil(Bumper.publicView(s).fightStep)
    }

    // MARK: Pickups

    func testEffectRingRunsDownAndEndsWithTheEffect() throws {
        var s = fightState(players: 2, positions: [Vec2(-150, 0), Vec2(150, 0)])
        s.contestants = 2
        s.pickup = Bumper.Pickup(kind: .jelly, position: Vec2(-150, 0), expiresAt: .max)
        simulate(&s, steps: 1)
        let id = s.pucks[0].id
        XCTAssertEqual(s.pucks[0].effect, .jelly)
        var last = try XCTUnwrap(Bumper.publicView(s).puck(id)?.effectShare)
        XCTAssertGreaterThan(last, 0.95, "a fresh pickup shows a full ring")
        XCTAssertNil(Bumper.publicView(s).puck(s.pucks[1].id)?.effectShare, "no effect, no ring")
        var steps = 0
        while s.pucks[0].effect != nil, steps < 1000 {
            simulate(&s, steps: 1)
            steps += 1
            let share = Bumper.publicView(s).puck(id)?.effectShare
            if s.pucks[0].effect == nil {
                XCTAssertNil(share, "the ring is gone when the effect ends")
            } else {
                let now = try XCTUnwrap(share)
                XCTAssertLessThanOrEqual(now, last)
                last = now
            }
        }
        XCTAssertNil(s.pucks[0].effect)
        // The bars drawn follow the share: all at full, fewer as it runs down, none at the end.
        XCTAssertEqual(BumperStage.effectRingBars(share: 1), BumperStage.effectRingSegments)
        XCTAssertLessThan(BumperStage.effectRingBars(share: 0.5), BumperStage.effectRingSegments)
        XCTAssertGreaterThan(BumperStage.effectRingBars(share: 0.01), 0, "a sliver left still shows")
        XCTAssertEqual(BumperStage.effectRingBars(share: nil), 0)
        XCTAssertEqual(BumperStage.effectRingBars(share: 0), 0)
    }

    func testEffectsLastAFewSecondsAndStayMilderThanADash() {
        let seconds = Double(Bumper.effectSteps) * Bumper.dt
        XCTAssertTrue((4.0...5.0).contains(seconds), "\(seconds) s")
        // Cast iron and jelly change a hit less than a Bonk does: a Bonk is still the big hit.
        let base = BumperPhysics.hitImpulses(closing: 300, massA: 1, massB: 1, aDashing: false, bDashing: false,
                                             aJelly: false, bJelly: false)
        let dash = BumperPhysics.hitImpulses(closing: 300, massA: 1, massB: 1, aDashing: true, bDashing: false,
                                             aJelly: false, bJelly: false)
        let jelly = BumperPhysics.hitImpulses(closing: 300, massA: 1, massB: 1, aDashing: false, bDashing: false,
                                              aJelly: true, bJelly: false)
        let iron = BumperPhysics.hitImpulses(closing: 300, massA: Bumper.heavyMass, massB: 1, aDashing: false,
                                             bDashing: false, aJelly: false, bJelly: false)
        XCTAssertGreaterThan(jelly.deltaB, base.deltaB)
        XCTAssertGreaterThan(iron.deltaB, base.deltaB)
        XCTAssertLessThan(jelly.deltaB, dash.deltaB)
        XCTAssertLessThan(iron.deltaB, dash.deltaB)
    }

    /// The comeback nudge: with someone behind on round wins, the pickup lands on the trailing player's side.
    func testComebackPickupLandsNearerTheTrailingPlayer() throws {
        var nearer = 0
        let seeds: [UInt64] = Array(1...40)
        for seed in seeds {
            var s = fightState(players: 3, positions: [Vec2(-150, 40), Vec2(160, 0), Vec2(120, -90)])
            s.rng = GameRNG(seed: seed)
            s.contestants = 3
            s.pucks[0].wins = 0                // behind
            s.pucks[1].wins = 2                // leading
            s.pucks[2].wins = 1
            s.nextPickupAt = 1
            simulate(&s, steps: 1)
            let pickup = try XCTUnwrap(s.pickup, "seed \(seed)")
            let toTrailing = pickup.position.distance(to: s.pucks[0].position)
            let toLeader = pickup.position.distance(to: s.pucks[1].position)
            if toTrailing < toLeader { nearer += 1 }
            XCTAssertLessThanOrEqual(pickup.position.length, s.radius * 0.6 + 1e-9, "still well on the pan")
        }
        XCTAssertEqual(nearer, seeds.count, "every comeback pickup lands nearer the trailing player")
    }

    func testLevelScoresKeepTheUsualPickupAndItIsDeterministic() throws {
        func spawn(wins: [Int], seed: UInt64) throws -> Vec2 {
            var s = fightState(players: 3, positions: [Vec2(-150, 40), Vec2(160, 0), Vec2(120, -90)])
            s.rng = GameRNG(seed: seed)
            s.contestants = 3
            for (i, w) in wins.enumerated() { s.pucks[i].wins = w }
            s.nextPickupAt = 1
            simulate(&s, steps: 1)
            return try XCTUnwrap(s.pickup).position
        }
        var differs = false
        for seed: UInt64 in 1...20 {
            XCTAssertEqual(try spawn(wins: [0, 2, 1], seed: seed), try spawn(wins: [0, 2, 1], seed: seed),
                           "same seed and inputs, same pickup")
            // Level scores: the score makes no difference to where it lands.
            XCTAssertEqual(try spawn(wins: [1, 1, 1], seed: seed), try spawn(wins: [2, 2, 2], seed: seed))
            if try spawn(wins: [1, 1, 1], seed: seed) != spawn(wins: [0, 2, 1], seed: seed) { differs = true }
        }
        XCTAssertTrue(differs, "being behind does move it")
    }

    // MARK: First to winsNeeded

    func testFirstToWinsNeededEndsTheMatch() throws {
        for players in [2, 4] {
            var s = fightState(players: players, positions: [Vec2(0, 0)] + (1..<players).map { Vec2(Bumper.panRadius + 5, Double($0)) })
            s.contestants = players
            s.fightSteps = Bumper.hotStep
            s.round = 3
            s.pucks[0].wins = s.winsNeeded - 2
            simulate(&s, steps: 1)
            XCTAssertEqual(s.roundWinner, s.pucks[0].id)
            XCTAssertFalse(s.matchDecided, "one short of \(s.winsNeeded) with \(players) players")
            s = fightState(players: players, positions: [Vec2(0, 0)] + (1..<players).map { Vec2(Bumper.panRadius + 5, Double($0)) })
            s.contestants = players
            s.fightSteps = Bumper.hotStep
            s.round = 4
            s.pucks[0].wins = s.winsNeeded - 1
            simulate(&s, steps: 1)
            XCTAssertTrue(s.matchDecided, "reaching \(s.winsNeeded) with \(players) players")
            simulate(&s, steps: Bumper.roundOverSteps)
            XCTAssertEqual(s.phase, .finished)
        }
    }

    // MARK: Scene

    /// Leaning into a Bonk, the low edge of the drawn skirt stays above the surface and the butter lying on it.
    func testALeaningToyStaysOnTheSurface() {
        let drawnRadius = Bumper.puckRadius * BumperStage.toyDrawScale * 1.06   // widest squash
        for tilt in stride(from: 0.0, through: 0.5, by: 0.02) {
            let lowEdge = BumperStage.tiltLift(tilt) - drawnRadius * sin(tilt)
            XCTAssertGreaterThanOrEqual(lowEdge, -1e-9, "tilt \(tilt)")
        }
        XCTAssertEqual(BumperStage.tiltLift(0), 0)
    }

    func testAnOldSnapshotWithoutTheRingStillDecodes() throws {
        let json = #"{"t":5,"ph":"f","n":1,"wn":3,"cd":0,"r":280,"b":[0,0],"p":[{"i":"a","x":1,"y":2,"u":0,"v":0,"h":0,"s":0,"w":0,"e":"i"}]}"#
        let view = try GameCoding.decode(Bumper.PublicView.self, from: Data(json.utf8))
        XCTAssertEqual(view.pucks.first?.effect, .iron)
        XCTAssertNil(view.pucks.first?.effectShare)
        XCTAssertEqual(BumperStage.effectRingBars(share: view.pucks.first?.effectShare), 0)
    }
}
