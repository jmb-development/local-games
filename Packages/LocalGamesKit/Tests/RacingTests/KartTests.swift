import XCTest
import GameCore
import RealtimeKit
import Networking
@testable import Racing

/// Kart extras: drifting and mini-boosts, boost pads, the rocket start, items, and prediction staying in step
/// with all of it.
final class KartTests: XCTestCase {
    /// A wide-open course (a road 2000 units wide round a small loop) so a kart can turn circles without ever
    /// leaving the road.
    let open = RaceCourse(bare: Track.oval(center: .zero, radiusX: 300, radiusY: 300, segments: 48, halfWidth: 2000))

    /// Runs `steps` kart steps with a fixed input (and the Drift button held or not).
    private func run(_ car: inout CarState, _ kart: inout KartState, _ input: CarInput, drift: Bool = false,
                     steps: Int, course: RaceCourse? = nil, segment: inout Int?) -> [RacePhysics.KartOutput] {
        var outs: [RacePhysics.KartOutput] = []
        for _ in 0..<steps {
            let out = RacePhysics.step(car, kart: kart, input: input, drift: drift, course: course ?? open,
                                       segment: segment, dt: Racing.dt)
            car = out.car; kart = out.kart; segment = out.segment
            outs.append(out)
        }
        return outs
    }

    private func tick(_ s: inout Racing.State, _ steps: Int = 1) throws {
        for _ in 0..<steps { _ = try Racing.reduce(&s, .tick(elapsed: Racing.dt)) }
    }

    // MARK: Drift

    func testDriftBuildsChargeAndLettingGoGivesATieredBoost() {
        XCTAssertEqual(RaceKart.tier(forDrift: 0), 0)
        XCTAssertEqual(RaceKart.tier(forDrift: 19), 0)
        XCTAssertEqual(RaceKart.tier(forDrift: 20), 1)
        XCTAssertEqual(RaceKart.tier(forDrift: 40), 2)
        XCTAssertEqual(RaceKart.tier(forDrift: 66), 3)
        XCTAssertEqual(RaceKart.tier(forDrift: 500), 3)

        for (holdSteps, tier) in [(10, 0), (25, 1), (45, 2), (80, 3)] {
            var car = CarState(position: Vec2(0, -300), heading: 0, speed: 240)
            var kart = KartState()
            var seg: Int? = nil
            let hold = run(&car, &kart, CarInput(steer: 0.85, throttle: 1), drift: true, steps: holdSteps, segment: &seg)
            XCTAssertEqual(kart.driftSide, 1, "holding Drift while turning at speed drifts")
            XCTAssertEqual(kart.drift, holdSteps)
            XCTAssertEqual(hold.map(\.driftBoost).max(), 0, "no boost while still drifting")
            if holdSteps >= 30 {
                XCTAssertLessThan(car.speed, 240 * RaceKart.driftSpeedFactor + 25, "a drift scrubs off speed")
            }
            // Hands off the arrows, or even steering the other way, keeps the slide going while Drift is held.
            _ = run(&car, &kart, CarInput(steer: 0, throttle: 1), drift: true, steps: 1, segment: &seg)
            XCTAssertEqual(kart.driftSide, 1)
            _ = run(&car, &kart, CarInput(steer: -1, throttle: 1), drift: true, steps: 1, segment: &seg)
            XCTAssertEqual(kart.driftSide, 1, "steering away only widens the slide")
            let release = run(&car, &kart, CarInput(steer: 0, throttle: 1), steps: 1, segment: &seg)
            XCTAssertEqual(kart.driftSide, 0, "letting go of Drift ends it")
            let charged = RaceKart.tier(forDrift: holdSteps + 2)
            XCTAssertEqual(release[0].driftBoost, charged)
            XCTAssertEqual(charged, tier)
            XCTAssertEqual(kart.boost, tier > 0 ? RaceKart.driftBoostSteps[tier - 1] : 0)
            if tier > 0 {
                let speedBefore = car.speed
                _ = run(&car, &kart, CarInput(steer: 0, throttle: 1), steps: 8, segment: &seg)
                XCTAssertGreaterThan(car.speed, max(speedBefore, 240) + 20, "the mini-boost pushes past top speed")
                XCTAssertLessThanOrEqual(car.speed, RaceKart.boostSpeed)
            }
        }

        // No drift when slow or braking, and none at all without the Drift button.
        var car = CarState(position: Vec2(0, -300), heading: 0, speed: 100)
        var kart = KartState()
        var seg: Int? = nil
        _ = run(&car, &kart, CarInput(steer: 1, throttle: 0.3), drift: true, steps: 5, segment: &seg)
        XCTAssertEqual(kart.driftSide, 0, "too slow to drift")
        car.speed = 240
        _ = run(&car, &kart, CarInput(steer: -1, throttle: 1), drift: true, steps: 30, segment: &seg)
        XCTAssertEqual(kart.driftSide, -1)
        _ = run(&car, &kart, CarInput(steer: 1, throttle: -1), drift: true, steps: 1, segment: &seg)
        XCTAssertEqual(kart.driftSide, 0, "braking ends a drift")
    }

    /// Ordinary cornering never drifts: a held turn at top speed, for as long as you like, stays a plain turn
    /// (no speed scrubbed, no sparks, no boost), and the button alone on a straight does nothing either.
    func testHeldTurnsNeverDriftWithoutTheButton() {
        var car = CarState(position: Vec2(0, -300), heading: 0, speed: 240)
        var kart = KartState()
        var seg: Int? = nil
        let outs = run(&car, &kart, CarInput(steer: 1, throttle: 1), steps: 120, segment: &seg)
        XCTAssertEqual(kart.driftSide, 0)
        XCTAssertEqual(outs.map(\.driftBoost).max(), 0)
        XCTAssertEqual(kart.boost, 0)
        _ = run(&car, &kart, CarInput(steer: 0.3, throttle: 1), drift: true, steps: 20, segment: &seg)
        XCTAssertEqual(kart.driftSide, 0, "a gentle steer with Drift held is not a drift yet")
        _ = run(&car, &kart, CarInput(steer: 0.6, throttle: 1), drift: true, steps: 1, segment: &seg)
        XCTAssertEqual(kart.driftSide, 1, "turning in with Drift held starts one")
    }

    /// Mid-drift the steering sets how tight the slide is, and full lock into the bend turns tighter than the
    /// kart can on grip alone (the reward for committing to it).
    func testDriftSteeringSetsTheSlideAndTurnsTighterThanGrip() {
        XCTAssertEqual(RaceKart.driftSteer(1, side: 1), 1, accuracy: 1e-9)
        XCTAssertEqual(RaceKart.driftSteer(0, side: -1), -RaceKart.driftSteerBase, accuracy: 1e-9)
        XCTAssertGreaterThan(RaceKart.driftSteer(-1, side: 1), 0, "steering away still slides toward the bend")
        for wanted in [-1.0, -0.4, 0.2, 0.7, 1.0] {
            let raw = RaceKart.steerForDrift(wanted: wanted, side: 1)
            let back = RaceKart.driftSteer(raw, side: 1)
            XCTAssertEqual(back, min(max(wanted, RaceKart.driftSteerBase - RaceKart.driftSteerRange), 1), accuracy: 1e-9)
        }
        func heading(after steps: Int, drift: Bool) -> Double {
            var car = CarState(position: Vec2(0, -300), heading: 0, speed: 200)
            var kart = KartState()
            var seg: Int? = nil
            var turned = 0.0
            for _ in 0..<steps {
                let before = car.heading
                _ = run(&car, &kart, CarInput(steer: 1, throttle: 1), drift: drift, steps: 1, segment: &seg)
                turned += AngleMath.shortestDifference(from: before, to: car.heading)
            }
            return turned
        }
        XCTAssertGreaterThan(heading(after: 30, drift: true), heading(after: 30, drift: false) * 1.05)
    }

    func testDriftOnTheGrassFizzlesWithoutABoost() {
        let course = RaceCourse.course(6)
        let pose = course.track.pose(atDistance: 400, lateralOffset: course.track.halfWidth - 5)
        var car = CarState(position: pose.position, heading: pose.heading, speed: 240)
        var kart = KartState()
        kart.driftSide = 1
        kart.drift = 50
        var seg: Int? = nil
        // Steering hard right (toward the right-hand grass) runs off the road mid-drift.
        let outs = run(&car, &kart, CarInput(steer: 1, throttle: 1), drift: true, steps: 20, course: course,
                       segment: &seg)
        XCTAssertTrue(outs.contains(where: \.offTrack))
        XCTAssertEqual(kart.driftSide, 0)
        XCTAssertEqual(outs.map(\.driftBoost).max(), 0)
    }

    // MARK: Boost pads and the rocket start

    func testEveryCourseHasPadsAndBoxesOnTheRoadAwayFromTheGrid() {
        let ids: [RaceTrackID] = RaceTracks.all.map(\.id) + [.generated(seed: 1), .generated(seed: 42), .generated(seed: 2024)]
        var classicsWithTwoPads = 0
        for id in ids {
            let course = RaceCourse.course(id)
            let track = course.track
            let name = RaceTracks.info(id).name
            XCTAssertTrue(course === RaceCourse.course(id), "cached")
            // Built again from scratch, the way a race builds it (a scene keeps only its reachable pads).
            let again = RaceCourse(circuit: RaceCircuit.build(RaceTracks.info(id)))
            XCTAssertEqual(again.pads, course.pads, "\(name): deterministic")
            XCTAssertEqual(again.boxes, course.boxes, "\(name): deterministic")
            XCTAssertGreaterThanOrEqual(course.pads.count, 1, name)
            if !id.isGenerated && course.pads.count >= 2 { classicsWithTwoPads += 1 }
            XCTAssertLessThanOrEqual(course.pads.count, 3, name)
            XCTAssertTrue([6, 9].contains(course.boxes.count), name)
            for pad in course.pads {
                XCTAssertLessThanOrEqual(abs(pad.lateral) + BoostPad.halfWidth, track.halfWidth, name)
                XCTAssertGreaterThan(pad.distance, 300, "\(name): clear of the grid and the first run")
                XCTAssertLessThan(pad.distance, track.length - 200, name)
            }
            for box in course.boxes {
                XCTAssertTrue(track.isInside(box.center, halfWidth: track.halfWidth - 20), name)
                XCTAssertGreaterThan(box.distance, 300, name)
                for pad in course.pads { XCTAssertGreaterThan(abs(pad.distance - box.distance), 100, name) }
            }
        }
        XCTAssertGreaterThanOrEqual(classicsWithTwoPads, 9, "most classics have two or three pads")
    }

    func testBoostPadGivesABurstOfSpeed() throws {
        let course = RaceCourse.course(6)
        let pad = try XCTUnwrap(course.pads.first)
        let start = course.track.pose(atDistance: pad.distance - 120, lateralOffset: pad.lateral)
        var car = CarState(position: start.position, heading: start.heading, speed: 240)
        var kart = KartState()
        var seg: Int? = nil
        let outs = run(&car, &kart, CarInput(steer: 0, throttle: 1), steps: 20, course: course, segment: &seg)
        XCTAssertEqual(outs.filter(\.padHit).count, 1, "one burst per pass")
        XCTAssertGreaterThan(kart.boost, RaceKart.padBoostSteps - 15)
        XCTAssertGreaterThan(car.speed, 260)
        // The plain step (no pads) is the old physics exactly.
        var plain = CarState(position: start.position, heading: start.heading, speed: 240)
        var segPlain: Int? = nil
        for _ in 0..<20 {
            let out = RacePhysics.step(plain, input: CarInput(steer: 0, throttle: 1), track: course.track,
                                       segment: segPlain, dt: Racing.dt)
            plain = out.car; segPlain = out.segment
        }
        XCTAssertEqual(plain.speed, 240)
    }

    func testRocketStartForLettingGoOfTheBrakeRightAtGo() throws {
        func launch(brakeAtGo: Bool, letGoAfter: Int) throws -> KartState {
            var sim = GameSimulator<Racing>.quickRace(playerCount: 2, seed: 3)
            try sim.step(Racing.countdownSteps - 20)
            try sim.send(.input(steer: 0, throttle: brakeAtGo ? -1 : 0, seq: 1), as: sim[0])
            try sim.step(20 + letGoAfter)
            try sim.send(.input(steer: 0, throttle: 1, seq: 2), as: sim[0])
            try sim.step()
            return sim.racer(sim[0]).kart
        }
        XCTAssertGreaterThan(try launch(brakeAtGo: true, letGoAfter: 3).boost, RaceKart.launchBoostSteps - 3)
        XCTAssertEqual(try launch(brakeAtGo: true, letGoAfter: 20).boost, 0, "too late")
        XCTAssertEqual(try launch(brakeAtGo: false, letGoAfter: 0).boost, 0, "no brake, no rocket start")
        // Holding the brake through the countdown never moves the kart early.
        var sim = GameSimulator<Racing>.quickRace(playerCount: 1, seed: 3)
        let grid = sim.publicView().cars
        try sim.send(.input(steer: 0, throttle: -1, seq: 1), as: sim[0])
        try sim.step(Racing.countdownSteps - 1)
        XCTAssertEqual(sim.publicView().cars, grid)
    }

    // MARK: Items

    func testItemOddsFavourTheBackOfThePack() {
        for cars in 2...6 {
            let leader = Set(RaceItem.odds(place: 1, of: cars).map(\.item))
            XCTAssertFalse(leader.contains(.toasterRocket), "the leader never gets the big catch-up item")
            XCTAssertFalse(leader.contains(.syrupStorm), "or the item that targets the leader")
            let last = Dictionary(uniqueKeysWithValues: RaceItem.odds(place: cars, of: cars).map { ($0.item, $0.weight) })
            XCTAssertGreaterThanOrEqual(last[.toasterRocket] ?? 0, 20)
            XCTAssertEqual(RaceItem.odds(place: cars, of: cars).reduce(0) { $0 + $1.weight }, 100)
        }
        var rng = GameRNG(seed: 9)
        var counts: [RaceItem: Int] = [:]
        for _ in 0..<2000 { counts[RaceItems.roll(place: 6, cars: 6, rng: &rng), default: 0] += 1 }
        XCTAssertEqual(Set(counts.keys), Set(RaceItem.odds(place: 6, of: 6).map(\.item)))
        XCTAssertEqual(Double(counts[.toasterRocket] ?? 0) / 2000, 0.25, accuracy: 0.04)
        // Six items, each with its own name, symbol and blurb.
        XCTAssertEqual(RaceItem.allCases.count, 6)
        XCTAssertEqual(Set(RaceItem.allCases.map(\.name)).count, 6)
        XCTAssertEqual(Set(RaceItem.allCases.map(\.symbol)).count, 6)
        XCTAssertTrue(RaceItem.allCases.allSatisfy { !$0.blurb.isEmpty })
    }

    func testDrivingThroughABoxGivesAnItemAndTheBoxComesBack() throws {
        var s = makeState(players: 2, trackID: 6)
        let course = RaceCourse.course(6)
        let box = course.boxes[1]
        let pose = course.track.pose(atDistance: box.distance - 8, lateralOffset: box.lateral)
        s.racers[0].car = CarState(position: pose.position, heading: pose.heading, speed: 200)
        s.racers[0].segment = course.track.closestPoint(to: pose.position).segmentIndex
        try tick(&s)
        XCTAssertNotNil(s.racers[0].item)
        XCTAssertFalse(Racing.publicView(s).hasBox(1), "the box is gone")
        XCTAssertTrue(Racing.publicView(s).hasBox(0))
        XCTAssertEqual(Racing.publicView(s).cars[0].item, s.racers[0].item, "the held item is public")
        try tick(&s, RaceCourse.boxRespawnSteps)
        XCTAssertTrue(Racing.publicView(s).hasBox(1), "and comes back")
        XCTAssertNil(Racing.publicView(s).boxesTaken)

        // A time trial has no boxes at all.
        var solo = makeState(players: 1, trackID: 6)
        solo.racers[0].car = s.racers[0].car
        solo.racers[0].car.position = box.center
        try tick(&solo)
        XCTAssertNil(solo.racers[0].item)
        XCTAssertEqual(Racing.publicView(solo).noItems, true)
        XCTAssertFalse(Racing.publicView(solo).hasBox(1))
    }

    func testUsePressesRideOnEveryInputSoADroppedPacketNeverLosesOne() throws {
        var s = makeState(players: 2, trackID: 6)
        let me = s.racers[0].id
        s.racers[0].item = .pepperPuff
        _ = try Racing.reduce(&s, .action(.input(steer: 0, throttle: 1, seq: 1, uses: 1), from: me))
        try tick(&s)
        XCTAssertNil(s.racers[0].item, "used")
        XCTAssertGreaterThan(s.racers[0].kart.boost, RaceKart.pepperBoostSteps - 3)
        XCTAssertEqual(Racing.privateView(s, for: me).uses, 1, "the host echoes the count")
        // The same count again (a heartbeat) is not a new press.
        s.racers[0].item = .jellyShield
        _ = try Racing.reduce(&s, .action(.input(steer: 0, throttle: 1, seq: 2, uses: 1), from: me))
        try tick(&s)
        XCTAssertEqual(s.racers[0].item, .jellyShield)
        // The packet carrying press 2 is lost; the next one (count 2) still triggers.
        _ = try Racing.reduce(&s, .action(.input(steer: 0, throttle: 1, seq: 4, uses: 2), from: me))
        try tick(&s)
        XCTAssertNil(s.racers[0].item)
        XCTAssertGreaterThan(s.racers[0].shield, 0)
        // A late copy of an old packet does nothing.
        s.racers[0].item = .marbleDrop
        _ = try Racing.reduce(&s, .action(.input(steer: 0, throttle: 1, seq: 3, uses: 2), from: me))
        try tick(&s)
        XCTAssertEqual(s.racers[0].item, .marbleDrop)
        // A rebuilt screen counting from 0 again (its numbering restarted too) sets a new baseline instead of firing.
        _ = try Racing.reduce(&s, .action(.input(steer: 0, throttle: 1, seq: 200, uses: 2), from: me))
        _ = try Racing.reduce(&s, .action(.input(steer: 0, throttle: 1, seq: 1, uses: 0), from: me))
        XCTAssertEqual(s.racers[0].usesSeen, 0)
        try tick(&s)
        XCTAssertEqual(s.racers[0].item, .marbleDrop)
        // A negative count is scrambled.
        XCTAssertThrowsError(try Racing.reduce(&s, .action(.input(steer: 0, throttle: 1, seq: 9, uses: -1), from: me)))
        // Inputs from phones that predate items (no count) are fine and press nothing.
        _ = try Racing.reduce(&s, .action(.input(steer: 0, throttle: 1, seq: 10), from: me))
        try tick(&s)
        XCTAssertEqual(s.racers[0].item, .marbleDrop)

        // The client side: a tap is counted, sent at once, and a rebuilt client continues from the host's echo.
        let client = RaceClient(me: me)
        client.receive(Racing.PrivateView(), at: 0)
        guard case let .input(_, _, _, none, _)? = client.action(for: CarInput(steer: 0, throttle: 1), at: 1) else {
            return XCTFail()
        }
        XCTAssertNil(none)
        client.useItem()
        guard case let .input(_, _, _, one, _)? = client.action(for: CarInput(steer: 0, throttle: 1), at: 1.01) else {
            return XCTFail("a press goes out straight away, before the heartbeat")
        }
        XCTAssertEqual(one, 1)
        let rebuilt = RaceClient(me: me)
        rebuilt.receive(Racing.PrivateView(ack: 40, uses: 7), at: 0)
        rebuilt.useItem()
        guard case let .input(_, _, seq, uses, _)? = rebuilt.action(for: .none, at: 1) else { return XCTFail() }
        XCTAssertEqual(uses, 8)
        XCTAssertEqual(seq, 41)
    }

    func testEachItemDoesItsJob() throws {
        let course = RaceCourse.course(2)
        let track = course.track
        /// Two karts on the long straight: kart 0 at `d0`, kart 1 at `d1`, both at `speed`.
        func lineUp(_ d0: Double, _ d1: Double, speed: Double = 200) -> Racing.State {
            var s = makeState(players: 2, trackID: 2)
            s.boxes = Array(repeating: 1000, count: course.boxes.count)   // keep the boxes out of the way
            for (i, d) in [d0, d1].enumerated() {
                let pose = track.pose(atDistance: d, lateralOffset: 0)
                s.racers[i].car = CarState(position: pose.position, heading: pose.heading, speed: speed)
                let proj = track.closestPoint(to: pose.position)
                s.racers[i].segment = proj.segmentIndex
                s.racers[i].progress = track.progress(atDistance: proj.distanceAlong)
                s.racers[i].nextCheckpoint = min(Racing.checkpoints, Int(s.racers[i].progress * 4) + 1)
                s.racers[i].input = CarInput(steer: 0, throttle: 1)
            }
            return s
        }
        func use(_ item: RaceItem, by i: Int, in s: inout Racing.State) throws {
            s.racers[i].item = item
            s.racers[i].wantsItem = true
            try tick(&s)
        }
        // The straightest stretch of a classic track no cup's scene takes.
        let straight: Double = {
            let lap = track.length
            func heading(_ d: Double) -> Double {
                track.pose(atDistance: (d.truncatingRemainder(dividingBy: lap) + lap).truncatingRemainder(dividingBy: lap),
                           lateralOffset: 0).heading
            }
            var best = 0.0, leastTurn = Double.infinity
            for d in stride(from: 0.0, to: lap, by: 50) {
                var turn = 0.0
                for x in stride(from: d - 500, to: d + 500, by: 25) {
                    turn += abs(remainder(heading(x + 25) - heading(x), 2 * .pi))
                }
                if turn < leastTurn { leastTurn = turn; best = d }
            }
            return best
        }()

        // Cork Shot: flies ahead, curves onto the kart in front and spins it out.
        var s = lineUp(straight - 200, straight)
        try use(.corkShot, by: 0, in: &s)
        XCTAssertEqual(s.shots.count, 1)
        XCTAssertEqual(Racing.publicView(s).shots?.first?.kind, .cork)
        var spun = false
        for _ in 0..<60 where !spun {
            try tick(&s)
            spun = s.racers[1].kart.spin > 0
        }
        XCTAssertTrue(spun, "the cork caught the kart ahead")
        XCTAssertTrue(s.shots.isEmpty)
        // A spin-out slows the kart but never stops it dead, and it recovers.
        try tick(&s, RaceKart.spinSteps)
        XCTAssertGreaterThanOrEqual(s.racers[1].car.speed, RaceKart.spinFloorSpeed - 1)
        XCTAssertLessThan(s.racers[1].car.speed, 120)
        XCTAssertEqual(s.racers[1].kart.spin, 0)

        // Jelly Shield blocks the cork, and pops.
        s = lineUp(straight - 200, straight)
        try use(.jellyShield, by: 1, in: &s)
        XCTAssertTrue(Racing.publicView(s).cars[1].isShielded)
        try use(.corkShot, by: 0, in: &s)
        try tick(&s, 40)
        XCTAssertEqual(s.racers[1].kart.spin, 0, "the shield took the hit")
        XCTAssertEqual(s.racers[1].shield, 0, "and popped")

        // Marble Drop: lands behind; the kart behind rolls over it and spins; the dropper is safe from it.
        s = lineUp(straight, straight - 120)
        try use(.marbleDrop, by: 0, in: &s)
        XCTAssertEqual(s.traps.count, RaceItems.marblesPerDrop, "three marbles in a fan")
        for t in s.traps {
            XCTAssertLessThan((t.position - s.racers[0].car.position).dot(s.racers[0].car.forward), 0, "behind the dropper")
        }
        let across = s.traps.map { ($0.position - s.racers[0].car.position).dot(s.racers[0].car.forward.perpendicular) }
        XCTAssertEqual((across.max() ?? 0) - (across.min() ?? 0), 2 * RaceItems.marbleSpread, accuracy: 0.01)
        spun = false
        for _ in 0..<40 where !spun {
            try tick(&s)
            spun = s.racers[1].kart.spin > 0
        }
        XCTAssertTrue(spun)
        XCTAssertEqual(s.racers[0].kart.spin, 0)
        XCTAssertTrue(s.traps.isEmpty, "one hit scatters the whole fan")
        XCTAssertEqual(s.hits.filter { $0.kind == .marble }.count, 1, "one fan, one hit")

        // A shielded kart driving through a fan loses the shield and is not then spun by the next marble.
        s = lineUp(straight, straight - 120)
        try use(.jellyShield, by: 1, in: &s)
        try use(.marbleDrop, by: 0, in: &s)
        try tick(&s, 40)
        XCTAssertEqual(s.racers[1].shield, 0, "the shield popped")
        XCTAssertEqual(s.racers[1].kart.spin, 0, "and nothing spun the kart after it")

        // Dropped while hugging the edge, the whole fan still lands on the road.
        s = lineUp(straight, straight - 400)
        let edgePose = track.pose(atDistance: straight, lateralOffset: track.halfWidth - 6)
        s.racers[0].car = CarState(position: edgePose.position, heading: edgePose.heading, speed: 200)
        try use(.marbleDrop, by: 0, in: &s)
        XCTAssertEqual(s.traps.count, RaceItems.marblesPerDrop)
        for t in s.traps {
            XCTAssertLessThanOrEqual(track.closestPoint(to: t.position).distance, track.halfWidth - 7.9, "on the road")
        }

        // Syrup Storm: falls on the leader after a short warning, slowing them; the second kart is spared.
        s = lineUp(straight - 300, straight)
        try use(.syrupStorm, by: 0, in: &s)
        XCTAssertEqual(Racing.publicView(s).shots?.first?.kind, .syrup)
        XCTAssertNotNil(Racing.publicView(s).shots?.first?.landsIn)
        try tick(&s, RaceItems.syrupFallSteps + 1)
        XCTAssertGreaterThan(s.racers[1].kart.sticky, 0)
        try tick(&s, 20)
        XCTAssertLessThan(s.racers[1].car.speed, 175, "syrup slows the leader right down")
        XCTAssertEqual(s.racers[0].kart.sticky, 0)
        // ...and the leader using it hits second place.
        s = lineUp(straight - 300, straight)
        try use(.syrupStorm, by: 1, in: &s)
        try tick(&s, RaceItems.syrupFallSteps + 1)
        XCTAssertGreaterThan(s.racers[0].kart.sticky, 0)

        // A kart right beside the leader gets splashed too; the thrower never does.
        s = makeState(players: 3, trackID: 2)
        s.boxes = Array(repeating: 1000, count: course.boxes.count)
        for (i, offset) in [(0, -300.0), (1, 0.0), (2, -10.0)] {
            let pose = track.pose(atDistance: straight + offset, lateralOffset: i == 2 ? 30 : 0)
            s.racers[i].car = CarState(position: pose.position, heading: pose.heading, speed: 200)
            let proj = track.closestPoint(to: pose.position)
            s.racers[i].segment = proj.segmentIndex
            s.racers[i].progress = track.progress(atDistance: proj.distanceAlong)
            s.racers[i].nextCheckpoint = min(Racing.checkpoints, Int(s.racers[i].progress * 4) + 1)
            s.racers[i].input = CarInput(steer: 0, throttle: 1)
        }
        try use(.syrupStorm, by: 0, in: &s)
        try tick(&s, RaceItems.syrupFallSteps + 1)
        XCTAssertGreaterThan(s.racers[1].kart.sticky, 0, "the leader")
        XCTAssertGreaterThan(s.racers[2].kart.sticky, 0, "the kart beside the leader is splashed")
        XCTAssertEqual(s.racers[0].kart.sticky, 0)

        // Pepper Puff and Toaster Rocket: boosts; the rocket also shrugs off hits.
        s = lineUp(straight - 300, straight)
        try use(.pepperPuff, by: 0, in: &s)
        try tick(&s, 10)
        XCTAssertGreaterThan(s.racers[0].car.speed, RacePhysics.params.maxSpeed + 20)
        try use(.toasterRocket, by: 1, in: &s)
        try tick(&s, 20)
        XCTAssertGreaterThan(s.racers[1].car.speed, RaceKart.boostSpeed)
        var fx: [GameEffect] = []
        XCTAssertFalse(RaceItems.hit(1, in: &s, effects: &fx), "the rocket can't be spun")
        XCTAssertEqual(s.racers[1].kart.spin, 0)

        // Using with nothing held does nothing; finished karts are ghosts.
        s = lineUp(straight - 300, straight)
        s.racers[0].wantsItem = true
        try tick(&s)
        XCTAssertTrue(s.shots.isEmpty && s.traps.isEmpty)
        s.racers[1].finishTime = 10
        XCTAssertFalse(RaceItems.hit(1, in: &s, effects: &fx))
    }

    // MARK: Prediction

    /// The client predicts its own kart with the same kart physics: replaying the host's state with the same
    /// inputs gives exactly the host's kart (drift charge, boosts from pads and drifts, the lot).
    func testPredictionMatchesTheHostThroughDriftsAndPads() throws {
        // A huge, wide oval: room to drift in circles without leaving the road, with pads placed as on any course.
        let course = RaceCourse(id: .generated(seed: 77), track: Track.oval(center: .zero, radiusX: 2600, radiusY: 1600,
                                                                            segments: 160, halfWidth: 1000))
        let track = course.track
        let pad = try XCTUnwrap(course.pads.first)
        let start = track.pose(atDistance: pad.distance - 100, lateralOffset: pad.lateral)
        var host = CarState(position: start.position, heading: start.heading, speed: 220)
        var hostKart = KartState()
        var hostSeg: Int? = nil
        let dt = Racing.dt
        // Script: straight over the pad, then a long hard turn with Drift held (a drift), then let go.
        func input(at t: Double) -> CarInput {
            if t < 1.5 { return CarInput(steer: 0, throttle: 1) }
            if t < 3.0 { return CarInput(steer: 0.8, throttle: 1) }
            return CarInput(steer: 0, throttle: 1)
        }
        func drift(at t: Double) -> Bool { t >= 1.4 && t < 3.0 }
        var t = 0.0
        var sawPad = false, sawDriftBoost = false
        for _ in 0..<120 {
            let out = RacePhysics.step(host, kart: hostKart, input: input(at: t), drift: drift(at: t), course: course,
                                       segment: hostSeg, dt: dt)
            host = out.car; hostKart = out.kart; hostSeg = out.segment
            sawPad = sawPad || out.padHit
            sawDriftBoost = sawDriftBoost || out.driftBoost > 0
            t += dt
        }
        XCTAssertTrue(sawPad)
        XCTAssertTrue(sawDriftBoost)

        // Exact replay: from the host's state at time 1.0 with zero lag, advancing to 4.0 reproduces the host.
        var replayHost = CarState(position: start.position, heading: start.heading, speed: 220)
        var replayKart = KartState()
        var seg: Int? = nil
        var time = 0.0
        for _ in 0..<30 {
            let out = RacePhysics.step(replayHost, kart: replayKart, input: input(at: time), drift: drift(at: time),
                                       course: course, segment: seg, dt: dt)
            replayHost = out.car; replayKart = out.kart; seg = out.segment
            time += dt
        }
        var p = CarPredictor()
        var tt = 0.0
        for _ in 0..<30 { p.record(input(at: tt), drift: drift(at: tt), at: tt); tt += dt }
        p.acknowledge(1, at: 0)   // rtt sample 0: no lead
        p.reconcile(server: replayHost, kart: replayKart, at: time, course: course)
        for _ in 30..<120 {
            p.record(input(at: tt), drift: drift(at: tt), at: tt)   // inputs arrive as made (1.5 s of history)
            tt += dt
            p.advance(to: tt, course: course)
        }
        XCTAssertEqual(tt, t)
        XCTAssertEqual(p.state?.position.distance(to: host.position) ?? .infinity, 0, accuracy: 1e-6)
        XCTAssertEqual(p.kart, hostKart)
    }

    /// Latency, a knock from another kart (host only) and boosts: the predicted kart stays close to the host's
    /// and corrections stay small and smooth.
    func testPredictionReconcilesKnocksSmoothly() throws {
        let course = RaceCourse.course(6)
        let track = course.track
        let start = track.pose(atDistance: 700)
        var server = CarState(position: start.position, heading: start.heading, speed: 200)
        var serverKart = KartState()
        var serverSeg: Int? = nil, serverInput = CarInput.none
        let latency = 0.04, frame = 1.0 / 60, dt = Racing.dt
        var predictor = CarPredictor(), sender = RaceInputSender()
        var toHost: [(at: Double, input: CarInput, seq: Int)] = []
        var acks: [(at: Double, seq: Int)] = []
        var snaps: [(at: Double, car: CarState, kart: KartState)] = []
        var nextTick = dt, t = 0.0
        var history: [(time: Double, car: CarState)] = [(0, server)]
        var errors: [Double] = []
        var samples: [(time: Double, shown: Vec2)] = []
        var lastShown: Vec2?
        var maxFrameJump = 0.0
        while t < 5 {
            t += frame
            let seen = predictor.render(at: t) ?? server
            let view = Racing.CarView(id: PlayerID("me"), x: seen.position.x, y: seen.position.y, heading: seen.heading,
                                      speed: seen.speed, lap: 0, progress: 0, place: 1)
            let input = CarInput(steer: autopilot(view, track: track).steer, throttle: 1)
            if sender.shouldSend(input, at: t) { toHost.append((t + latency, input, predictor.record(input, at: t))) }
            while let m = toHost.first, m.at <= t { serverInput = m.input; acks.append((t + latency, m.seq)); toHost.removeFirst() }
            while nextTick <= t {
                // Every 1.5 s another kart knocks mine sideways (host only).
                if Int(nextTick / dt) % 45 == 0 { serverKart.push = Vec2(angle: server.heading).perpendicular * 150 }
                let out = RacePhysics.step(server, kart: serverKart, input: serverInput, course: course,
                                           segment: serverSeg, dt: dt)
                server = out.car; serverKart = out.kart; serverSeg = out.segment
                history.append((nextTick, server))
                snaps.append((nextTick + latency, server, serverKart))
                nextTick += dt
            }
            while let a = acks.first, a.at <= t { predictor.acknowledge(a.seq, at: t); acks.removeFirst() }
            while let s = snaps.first, s.at <= t {
                predictor.reconcile(server: s.car, kart: s.kart, at: t, course: course)
                snaps.removeFirst()
            }
            predictor.advance(to: t, course: course)
            guard t > 1, let shown = predictor.render(at: t) else { continue }
            if let lastShown { maxFrameJump = max(maxFrameJump, shown.position.distance(to: lastShown)) }
            lastShown = shown.position
            samples.append((t, shown.position))
        }
        // Compare with where the host had the kart when an input sent at that moment would have reached it.
        for (time, shown) in samples {
            guard let i = history.lastIndex(where: { $0.time <= time + latency }), i + 1 < history.count else { continue }
            let a = history[i], b = history[i + 1]
            errors.append(shown.distance(to: a.car.position.lerp(to: b.car.position, (time + latency - a.time) / (b.time - a.time))))
        }
        XCTAssertGreaterThan(errors.count, 100)
        let mean = errors.reduce(0, +) / Double(max(errors.count, 1))
        print(String(format: "Kart prediction with knocks: mean error %.2f, worst %.2f, biggest frame step %.2f",
                     mean, errors.max() ?? 0, maxFrameJump))
        XCTAssertLessThan(mean, 8, "the prediction stays close to the host despite knocks it can't foresee")
        XCTAssertLessThan(maxFrameJump, 300 * frame + 4, "no visible snap between frames")
    }

    // MARK: Snapshot size and coding

    func testBusySnapshotOfSixKartsWithItemsStaysUnder2KB() throws {
        let long = (0..<6).map { PlayerInfo(id: PlayerID("Player-\($0)-8F3A2C9E1B"), name: "Racer \($0)", colorIndex: $0) }
        var s = Racing.initialState(players: long, seed: 11)
        s.phase = .racing
        s.mode = .cup(3)   // the cup tag rides on every view of a cup race too
        s.raceSteps = 3000
        for i in s.racers.indices {
            s.racers[i].car = CarState(position: Vec2(-1234.567 + Double(i), 987.654), heading: -2.345678, speed: 287.654)
            s.racers[i].progress = 0.876543
            s.racers[i].lap = 2
            var k = KartState()
            k.boost = 23; k.rocket = 61; k.spin = 17; k.sticky = 33; k.wobble = 7; k.drift = 55; k.driftSide = -1
            k.push = Vec2(-123.456, 98.765); k.launch = 9
            k.air = 17; k.airSteps = 28   // every kart mid-flight off a spoon ramp
            k.build = KartBuild(body: 4, wheels: 3, topping: 3)   // every kart custom-built (3 digits each)
            s.racers[i].kart = k
            s.racers[i].item = .toasterRocket
            s.racers[i].shield = 199
        }
        s.boxes = s.boxes.map { _ in 50 }
        s.shots = (0..<6).map { RaceShot(kind: $0 % 2 == 0 ? .cork : .syrup, owner: $0, age: 3, target: 1,
                                         position: Vec2(-1111.111, 2222.222), heading: 1.23456) }
        s.traps = (0..<RaceItems.maxTraps).map { RaceTrap(position: Vec2(-1111.111, 2222.222), owner: $0 % 6) }
        let pub = Racing.publicView(s)
        let size = try GameCoding.encode(pub).count
        print("Busiest racing snapshot: \(size) bytes")
        XCTAssertLessThan(size, 2000, "a worst-case snapshot fits the 2 KB unreliable channel")
        XCTAssertEqual(try GameCoding.decode(Racing.PublicView.self, from: GameCoding.encode(pub)), pub)
        let car = pub.cars[0]
        XCTAssertEqual(car.kart.drift, 55)
        XCTAssertEqual(car.kart.driftSide, -1)
        XCTAssertEqual(car.kart.push, Vec2(-123.5, 98.8))
        XCTAssertEqual(car.item, .toasterRocket)
        XCTAssertEqual(car.kart.build, KartBuild(body: 4, wheels: 3, topping: 3))
        // A quiet kart sends none of the extras.
        var quiet = pub.cars[0]
        quiet.kart = .none
        quiet.item = nil
        quiet.shield = nil
        let json = String(decoding: try GameCoding.encode(quiet), as: UTF8.self)
        XCTAssertEqual(car.kart.air, 17)
        XCTAssertEqual(car.kart.airSteps, 28)
        for key in ["\"b\"", "\"sp\"", "\"d\"", "\"kx\"", "\"it\"", "\"sh\"", "\"kb\"", "\"a\""] {
            XCTAssertFalse(json.contains(key), json)
        }
        // The busy view above carried whichever circuit chunk was due. Swap in every chunk of every classic and a
        // spread of generated circuits (road points and the kitchen set pieces included): each still fits.
        let withoutChunk = pub.circuit == nil ? size : try GameCoding.encode({ var p = pub; p.circuit = nil; return p }()).count
        var ids: [RaceTrackID] = (0..<RaceTracks.count).map { .classic($0) }
        ids += (1...20).map { .generated(seed: UInt32($0) &* 2_654_435_761) }
        var worst = 0
        for id in ids {
            for chunk in RaceCircuit.local(id).chunks {
                var p = pub
                p.circuit = chunk
                worst = max(worst, try GameCoding.encode(p).count)
            }
        }
        print("Busiest racing snapshot with any circuit chunk: \(worst) bytes (\(withoutChunk) without one)")
        // This view is far busier than any real race (every kart flying, spinning, drifting and rocketing at
        // once), so it is only a ceiling: one that big would go reliably, not be lost.
        XCTAssertLessThanOrEqual(worst, 2000, "even the impossible worst case stays about 2 KB")
        let wire = try WireCodec.encode(.publicView(GameCoding.encode(pub), seq: 9_999_999)).count
        print("Busiest racing snapshot as sent: \(wire) bytes")
    }

    /// What the host really sends, measured on the wire (the view is base64 inside a JSON envelope, so it costs
    /// about a third more than its own bytes): six bots deep into a race, with every circuit chunk in turn, fit
    /// SharePlay's 2 KB unreliable channel.
    func testSixKartRaceSnapshotsFitTheUnreliableChannelAsSent() throws {
        let long = (0..<6).map { PlayerInfo(id: PlayerID("Player-\($0)-8F3A2C9E1B"), name: "Racer \($0)", colorIndex: $0) }
        var sim = GameSimulator<Racing>.quickRace(players: long, seed: 7)
        for (n, id) in sim.ids.enumerated() { try sim.send(.build(KartBuild.all[(n * 17 + 5) % KartBuild.all.count].code), as: id) }
        var worst = 0, views = 0
        try sim.autodrive(maxSteps: 30 * 45) { pub in
            guard pub.phase == .racing, let data = try? GameCoding.encode(pub),
                  let wire = try? WireCodec.encode(.publicView(data, seq: 9_999_999)) else { return false }
            worst = max(worst, wire.count + 2)
            views += 1
            return false
        }
        print("Six-kart race: biggest snapshot as sent \(worst) bytes over \(views) views")
        XCTAssertGreaterThan(views, 300, "the race really ran")
        XCTAssertLessThanOrEqual(worst, 2048, "real race snapshots go unreliably, as they should")
    }

    func testOlderPayloadsStillDecode() throws {
        // An input from a phone that predates items.
        let old = Data(#"{"input":{"steer":0.5,"throttle":1,"seq":3}}"#.utf8)
        XCTAssertEqual(try GameCoding.decode(Racing.Action.self, from: old), .input(steer: 0.5, throttle: 1, seq: 3))
        let new = Racing.Action.input(steer: 0.5, throttle: 1, seq: 3, uses: 2)
        XCTAssertEqual(try GameCoding.decode(Racing.Action.self, from: GameCoding.encode(new)), new)
        // A private view and a snapshot from a host that predates items.
        let priv = Data(#"{"bestLap":31.5,"place":2,"ack":40}"#.utf8)
        XCTAssertNil(try GameCoding.decode(Racing.PrivateView.self, from: priv).uses)
        let view = Data(#"{"t":5,"ph":"racing","cd":0,"rt":1,"tr":3,"n":3,"c":[{"i":"p1","x":1,"y":2,"h":0,"s":100,"l":0,"p":0.1,"r":1}]}"#.utf8)
        let decoded = try GameCoding.decode(Racing.PublicView.self, from: view)
        XCTAssertEqual(decoded.cars[0].kart, .none)
        XCTAssertTrue(decoded.hasBox(0))
    }

    func testStateWithItemsRoundTrips() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 4, seed: seed(forTrack: 9))
        try sim.skipCountdown()
        try sim.autodrive(maxSteps: 900)
        XCTAssertEqual(try sim.codableRoundTrip(), sim.state)
    }
}

