import XCTest
import GameCore
import RealtimeKit
@testable import Racing

final class RacingGameTests: XCTestCase {
    func testInfo() {
        XCTAssertEqual(Racing.info.id, "racing")
        XCTAssertEqual(Racing.info.tickRate, 30)
        XCTAssertTrue(Racing.info.sendsViewsUnreliably)
        XCTAssertEqual(Racing.info.minPlayers, 1)
        XCTAssertEqual(Racing.info.maxPlayers, 6)
        XCTAssertEqual(Racing.info.minimumAge, 6)
        XCTAssertEqual(Set(Racing.info.categories), [.realtime, .kids, .solo])
        XCTAssertFalse(Racing.info.rules.isEmpty)
        XCTAssertTrue(Racing.info.rules.contains("\n\n"))
    }

    func testInitialGridAndTrackChoice() {
        let tracks = Set((1...200).map { Racing.initialState(players: .sample(2), seed: UInt64($0)).trackID })
        XCTAssertTrue(tracks.isSuperset(of: RaceTracks.all.map(\.id)), "every classic gets picked by some seed")
        XCTAssertTrue(tracks.contains(where: \.isGenerated), "and so do generated circuits")
        let sim = GameSimulator<Racing>.quickRace(playerCount: 6, seed: 5)
        let view = sim.publicView()
        XCTAssertEqual(view.phase, .countdown)
        XCTAssertEqual(view.countdown, 3)
        XCTAssertEqual(view.cars.map(\.id), sim.ids, "seat order")
        XCTAssertEqual(view.cars.map(\.place), [1, 2, 3, 4, 5, 6], "grid order is the starting order")
        XCTAssertNil(sim.result)
    }

    // MARK: Countdown

    func testCountdownBecomesRacingAfter90Ticks() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 2, seed: 3)
        let start = sim.publicView().cars
        try sim.send(.input(steer: 0, throttle: 1), as: sim[0])
        try sim.step(89)
        XCTAssertEqual(sim.publicView().phase, .countdown)
        XCTAssertEqual(sim.publicView().countdown, 0.03, accuracy: 0.001)
        XCTAssertEqual(sim.publicView().cars, start, "cars are held on the grid during the countdown")
        try sim.step()
        XCTAssertEqual(sim.publicView().phase, .racing)
        XCTAssertEqual(sim.publicView().countdown, 0)
        XCTAssertTrue(sim.effects.contains(.haptic(.medium, players: [])), "GO buzz")
        XCTAssertEqual(sim.publicView().tick, 90)
    }

    func testTicksUseFixedStepsAndCapBacklog() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 1, seed: 3)
        try sim.tick(Racing.dt / 2)
        XCTAssertEqual(sim.publicView().tick, 0)
        try sim.tick(Racing.dt / 2)
        XCTAssertEqual(sim.publicView().tick, 1)
        try sim.tick(10)   // a long stall: at most 5 steps
        XCTAssertEqual(sim.publicView().tick, 6)
        try sim.tick(-1)
        try sim.tick(.nan)
        XCTAssertEqual(sim.publicView().tick, 6)
    }

    // MARK: Driving

    func testCarsAccelerateTurnAndStayBounded() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 2, seed: seed(forTrack: 0))
        try sim.skipCountdown()
        let a = sim[0], b = sim[1]
        let h0 = sim.racer(a).car.heading
        for _ in 0..<20 {
            try sim.send(.input(steer: 1, throttle: 1), as: a)
            try sim.send(.input(steer: -1, throttle: 1), as: b)
            try sim.step()
        }
        let ra = sim.racer(a), rb = sim.racer(b)
        XCTAssertGreaterThan(ra.car.speed, 80)
        XCTAssertGreaterThan(AngleMath.shortestDifference(from: h0, to: ra.car.heading), 0.2, "steer +1 turns right (clockwise)")
        XCTAssertLessThan(AngleMath.shortestDifference(from: h0, to: rb.car.heading), -0.2, "steer -1 turns left")
        // Full throttle forever never exceeds the top speed, and the car stays near the road.
        for _ in 0..<300 {
            try sim.send(.input(steer: 0.3, throttle: 1), as: a)
            try sim.step()
            let r = sim.racer(a)
            XCTAssertLessThanOrEqual(abs(r.car.speed), RaceKart.boostSpeed + 1e-9)
            let track = RaceTracks.track(sim.state.trackID)
            XCTAssertLessThanOrEqual(track.closestPoint(to: r.car.position).distance,
                                     track.halfWidth + RacePhysics.grassWidth + 1)
        }
    }

    func testBrakeAndReverse() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 1, seed: 2)
        try sim.skipCountdown()
        for _ in 0..<30 { try sim.send(.input(steer: 0, throttle: 1), as: sim[0]); try sim.step() }
        let fast = sim.racer(sim[0]).car.speed
        for _ in 0..<10 { try sim.send(.input(steer: 0, throttle: -1), as: sim[0]); try sim.step() }
        XCTAssertLessThan(sim.racer(sim[0]).car.speed, fast)
        for _ in 0..<60 { try sim.send(.input(steer: 0, throttle: -1), as: sim[0]); try sim.step() }
        XCTAssertLessThan(sim.racer(sim[0]).car.speed, 0, "holding brake reverses")
        XCTAssertGreaterThanOrEqual(sim.racer(sim[0]).car.speed, -RacePhysics.params.maxReverseSpeed)
    }

    func testOffTrackSlowsTheCar() {
        let track = RaceTracks.track(0)
        let onRoad = track.pose(atDistance: 300)
        let offRoad = track.pose(atDistance: 300, lateralOffset: track.halfWidth + 30)
        var on = CarState(position: onRoad.position, heading: onRoad.heading, speed: 240)
        var off = CarState(position: offRoad.position, heading: onRoad.heading, speed: 240)
        var segOn: Int? = nil, segOff: Int? = nil
        var wasOff = false
        for _ in 0..<30 {
            let a = RacePhysics.step(on, input: CarInput(steer: 0, throttle: 1), track: track, segment: segOn, dt: Racing.dt)
            let b = RacePhysics.step(off, input: CarInput(steer: 0, throttle: 1), track: track, segment: segOff, dt: Racing.dt)
            on = a.car; segOn = a.segment
            off = b.car; segOff = b.segment
            wasOff = wasOff || b.offTrack
            XCTAssertFalse(a.offTrack)
        }
        XCTAssertTrue(wasOff)
        XCTAssertEqual(on.speed, 240, accuracy: 1)
        XCTAssertEqual(off.speed, 240 * RacePhysics.offTrackSpeedFactor, accuracy: 1, "capped at 40% on the grass")
    }

    func testOuterWallStopsCarsLeavingTheGrass() {
        let track = RaceTracks.track(0)
        let pose = track.pose(atDistance: 500, lateralOffset: track.halfWidth + 40)
        // Drive straight out, at right angles to the road.
        var car = CarState(position: pose.position, heading: pose.heading + .pi / 2, speed: 96)
        var seg: Int? = nil
        for _ in 0..<120 {
            let out = RacePhysics.step(car, input: CarInput(steer: 0, throttle: 1), track: track, segment: seg, dt: Racing.dt)
            car = out.car; seg = out.segment
        }
        let d = track.closestPoint(to: car.position).distance
        XCTAssertLessThanOrEqual(d, track.halfWidth + RacePhysics.grassWidth - RacePhysics.carRadius + 1e-6)
    }

    func testNonFiniteCarIsRescued() {
        let track = RaceTracks.track(1)
        let bad = CarState(position: Vec2(.nan, 3), heading: 0, speed: 50)
        let out = RacePhysics.step(bad, input: .none, track: track, segment: nil, dt: Racing.dt)
        XCTAssertTrue(out.car.position.isFinite)
        XCTAssertEqual(out.car.speed, 0)
    }

    /// Two karts `gap` apart along x, A behind B, both facing +x.
    private func bumpState(speedA: Double, speedB: Double, gap: Double = 12, sideways: Double = 0) -> Racing.State {
        var s = makeState(players: 2)
        s.racers[0].car = CarState(position: Vec2(0, -520), heading: 0, speed: speedA)
        s.racers[1].car = CarState(position: Vec2(gap, -520 + sideways), heading: 0, speed: speedB)
        return s
    }

    /// Bumper karts (behaviour changed on purpose: before, the rammer just lost 15% and the kart in front was
    /// untouched). A rear-end shunt passes momentum forward, separates the karts, wobbles both and buzzes both.
    func testRearEndBumpPassesMomentumForward() {
        var s = bumpState(speedA: 200, speedB: 100)
        var effects: [GameEffect] = []
        RaceSimulation.collide(&s, effects: &effects)
        let a = s.racers[0], b = s.racers[1]
        XCTAssertGreaterThanOrEqual(a.car.position.distance(to: b.car.position), RacePhysics.carRadius * 2 - 1e-9)
        let overlap = 2 * RacePhysics.carRadius - 12
        XCTAssertEqual(a.car.position.x, -overlap / 2, accuracy: 1e-9, "equal mass: both move half the overlap")
        XCTAssertEqual(b.car.position.x, 12 + overlap / 2, accuracy: 1e-9)
        XCTAssertLessThan(a.car.speed, 170, "the kart behind loses speed")
        XCTAssertGreaterThan(b.car.speed, 130, "the kart in front is shunted forward")
        // Momentum (speed plus knockback along x) is shared, not created: elastic-ish, never more than before.
        let total = a.car.speed + a.kart.push.x + b.car.speed + b.kart.push.x
        XCTAssertEqual(total, 300, accuracy: 1, "equal masses keep the total momentum")
        XCTAssertLessThan(a.kart.push.x, 0, "knocked back")
        XCTAssertEqual(a.kart.wobble, RaceKart.wobbleSteps)
        XCTAssertEqual(b.kart.wobble, RaceKart.wobbleSteps)
        XCTAssertEqual(effects, [.haptic(.medium, players: [a.id, b.id])], "both drivers feel it")
        // Straight after, a second touch doesn't buzz again.
        s.racers[1].car.position = Vec2(a.car.position.x + 15, -520)
        effects = []
        RaceSimulation.collide(&s, effects: &effects)
        XCTAssertEqual(effects, [])
        // Finished karts are ghosts.
        s.racers[1].car.position = Vec2(a.car.position.x + 1, -520)
        s.racers[1].finishTime = 50
        let before = s.racers[0]
        RaceSimulation.collide(&s, effects: &effects)
        XCTAssertEqual(s.racers[0], before)
    }

    /// The heavier (boosting, shielded, rocketing) kart wins the bump; a side-by-side rub shoves both apart
    /// sideways; a Toaster Rocket spins out whatever it hits.
    func testBoostedAndShieldedKartsWinBumpsAndRubsShoveSideways() {
        func changes(_ setUp: (inout Racing.State) -> Void) -> (a: Double, b: Double) {
            var s = bumpState(speedA: 180, speedB: 180, gap: 2, sideways: 0)
            s.racers[1].car.heading = .pi   // head-on
            setUp(&s)
            var effects: [GameEffect] = []
            RaceSimulation.collide(&s, effects: &effects)
            return ((s.racers[0].car.velocity + s.racers[0].kart.push - Vec2(180, 0)).length,
                    (s.racers[1].car.velocity + s.racers[1].kart.push - Vec2(-180, 0)).length)
        }
        let even = changes { _ in }
        XCTAssertEqual(even.a, even.b, accuracy: 1e-6, "equal karts share the knock")
        let boosted = changes { $0.racers[0].kart.boost = 10 }
        XCTAssertLessThan(boosted.a, boosted.b * 0.7, "the boosting kart is knocked less")
        let shielded = changes { $0.racers[1].shield = 100 }
        XCTAssertLessThan(shielded.b, shielded.a * 0.6, "the shielded kart is knocked less")

        var s = bumpState(speedA: 200, speedB: 200, gap: 0, sideways: 2 * RacePhysics.carRadius - 4)
        var effects: [GameEffect] = []
        RaceSimulation.collide(&s, effects: &effects)
        XCTAssertLessThan(s.racers[0].kart.push.y, -10, "shoved to the left")
        XCTAssertGreaterThan(s.racers[1].kart.push.y, 10, "shoved to the right")
        XCTAssertEqual(s.racers[0].car.speed, 200, accuracy: 1e-9, "a rub doesn't stop anyone")

        s = bumpState(speedA: 300, speedB: 150)
        s.racers[0].kart.rocket = 30
        RaceSimulation.collide(&s, effects: &effects)
        XCTAssertEqual(s.racers[1].kart.spin, RaceKart.spinSteps, "the rocket spins out the kart it hits")
        XCTAssertEqual(s.racers[0].kart.spin, 0)
        XCTAssertGreaterThan(s.racers[0].car.speed, 250, "and barely slows")
    }

    /// Knockback is part of the shared physics: it carries the kart sideways, fades within half a second and
    /// bounces off the outer wall.
    func testKnockbackFadesAndBouncesOffTheWall() {
        let course = RaceCourse.course(0)
        let pose = course.track.pose(atDistance: 600)
        var car = CarState(position: pose.position, heading: pose.heading, speed: 150)
        var kart = KartState()
        kart.push = Vec2(angle: pose.heading).perpendicular * 200
        var seg: Int? = nil
        var moved = 0.0
        for _ in 0..<35 {
            let before = car.position
            let out = RacePhysics.step(car, kart: kart, input: CarInput(steer: 0, throttle: 1), course: course,
                                       segment: seg, dt: Racing.dt)
            moved += (out.car.position - before).dot(Vec2(angle: pose.heading).perpendicular)
            car = out.car; kart = out.kart; seg = out.segment
        }
        XCTAssertGreaterThan(moved, 30, "shoved sideways")
        XCTAssertEqual(kart.push, .zero, "and the knock has faded")
        // Pushed hard at the wall: it bounces back instead of sticking.
        let edge = course.track.pose(atDistance: 900, lateralOffset: course.track.halfWidth + RacePhysics.grassWidth - 15)
        car = CarState(position: edge.position, heading: edge.heading, speed: 100)
        kart = KartState()
        kart.push = Vec2(angle: edge.heading).perpendicular * 250
        let out = RacePhysics.step(car, kart: kart, input: .none, course: course, segment: nil, dt: Racing.dt)
        XCTAssertLessThan(out.kart.push.dot(Vec2(angle: edge.heading).perpendicular), 0, "bounced back inward")
    }

    func testCarsOnTheGridNeverOverlap() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 6, seed: 9)
        try sim.skipCountdown()
        for _ in 0..<60 {
            for id in sim.ids { try sim.send(.input(steer: 0, throttle: 1), as: id) }
            try sim.step()
            let cars = sim.state.racers.map(\.car.position)
            for i in cars.indices { for j in cars.indices where j > i {
                XCTAssertGreaterThan(cars[i].distance(to: cars[j]), RacePhysics.carRadius * 2 - 0.5)
            } }
        }
    }

    // MARK: Input validation and expiry

    func testIllegalActions() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 2, seed: 4)
        XCTAssertThrowsError(try sim.send(.input(steer: 0, throttle: 1), as: PlayerID("stranger"))) {
            XCTAssertEqual(($0 as? GameError)?.message, "You're not driving in this race")
        }
        XCTAssertThrowsError(try sim.send(.input(steer: .nan, throttle: 1), as: sim[0]))
        XCTAssertThrowsError(try sim.send(.input(steer: 0, throttle: .infinity), as: sim[0]))
        XCTAssertThrowsError(try sim.send(.input(steer: 0, throttle: 1, seq: -3), as: sim[0]))
        XCTAssertEqual(sim.racer(sim[0]).input, .none, "rejected input changed nothing")
        try sim.playerLeft(sim[1])
        XCTAssertTrue(sim.isOver)
        XCTAssertThrowsError(try sim.send(.input(steer: 0, throttle: 1), as: sim[0])) {
            XCTAssertEqual($0 as? GameError, .gameOver)
        }
    }

    func testDepartedPlayerCannotDrive() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 3, seed: 4)
        try sim.playerLeft(sim[2])
        XCTAssertThrowsError(try sim.send(.input(steer: 0, throttle: 1), as: sim[2]))
    }

    func testInputsAreClampedAndStaleOnesIgnored() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 1, seed: 4)
        try sim.send(.input(steer: 5, throttle: -9, seq: 4), as: sim[0])
        XCTAssertEqual(sim.racer(sim[0]).input, CarInput(steer: 1, throttle: -1))
        XCTAssertEqual(sim.privateView(for: sim[0]).ack, 4)
        try sim.send(.input(steer: 0.2, throttle: 1, seq: 3), as: sim[0])   // arrived late: ignored, no error
        XCTAssertEqual(sim.racer(sim[0]).input, CarInput(steer: 1, throttle: -1))
        XCTAssertEqual(sim.privateView(for: sim[0]).ack, 4)
        try sim.send(.input(steer: 0.2, throttle: 1, seq: 5), as: sim[0])
        XCTAssertEqual(sim.racer(sim[0]).input.steer, 0.2)
        XCTAssertEqual(sim.privateView(for: sim[0]).ack, 5)
    }

    func testInputsExpireAfterOneSecondOfSilence() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 1, seed: 4)
        try sim.skipCountdown()
        try sim.send(.input(steer: 1, throttle: 1), as: sim[0])
        try sim.step(Racing.inputTimeoutSteps)
        XCTAssertEqual(sim.racer(sim[0]).input, CarInput(steer: 1, throttle: 1), "still held after 29 silent steps")
        let speed = sim.racer(sim[0]).car.speed
        try sim.step()
        XCTAssertEqual(sim.racer(sim[0]).input, .none, "neutral after a second of silence")
        try sim.step(30)
        XCTAssertLessThan(sim.racer(sim[0]).car.speed, speed, "coasting slows the car")
        // A fresh input takes over again.
        try sim.send(.input(steer: 0, throttle: 1), as: sim[0])
        XCTAssertEqual(sim.racer(sim[0]).input.throttle, 1)
    }

    // MARK: Codable and views

    func testCodableRoundTripAndViewDecoding() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 3, seed: 8)
        try sim.skipCountdown()
        try sim.autodrive(maxSteps: 100)
        let decoded = try sim.codableRoundTrip()
        XCTAssertEqual(decoded, sim.state)
        let pub = sim.publicView()
        XCTAssertEqual(try GameCoding.decode(Racing.PublicView.self, from: GameCoding.encode(pub)), pub)
        let priv = sim.privateView(for: sim[0])
        XCTAssertEqual(try GameCoding.decode(Racing.PrivateView.self, from: GameCoding.encode(priv)), priv)
        let action = Racing.Action.input(steer: 0.5, throttle: -1, seq: 9)
        XCTAssertEqual(try GameCoding.decode(Racing.Action.self, from: GameCoding.encode(action)), action)
    }

    func testPublicViewForSixCarsIsUnder1point5KB() throws {
        let long = (0..<6).map { PlayerInfo(id: PlayerID("Player-\($0)-8F3A2C9E1B"), name: "Racer \($0)", colorIndex: $0) }
        var sim = GameSimulator<Racing>.quickRace(players: long, seed: 11)
        try sim.skipCountdown()
        try sim.autodrive(maxSteps: 400)
        let pub = sim.publicView()
        XCTAssertEqual(pub.cars.count, 6)
        let size = try GameCoding.encode(pub).count
        XCTAssertLessThan(size, 1500, "public view is \(size) bytes")
        for car in pub.cars {
            for v in [car.x, car.y, car.heading, car.speed, car.progress] {
                XCTAssertEqual(v, (v * 100).rounded() / 100, "rounded to 2 decimals")
            }
        }
        XCTAssertLessThan(try GameCoding.encode(sim.privateView(for: long[0].id)).count, 80)
    }

    /// Nothing secret should leak: no player's raw controls, RNG state or input bookkeeping, and the public view is
    /// the same bytes for everyone. A private view only describes its own player.
    func testNoInformationLeak() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 3, seed: 8)
        try sim.skipCountdown()
        try sim.send(.input(steer: 0.731, throttle: 0.917, seq: 98_765), as: sim[1])
        try sim.step()
        let json = String(decoding: try GameCoding.encode(sim.publicView()), as: UTF8.self)
        for secret in ["0.731", "0.917", "98765", "steer", "throttle", "rng", "seq", "input", "s0"] {
            XCTAssertFalse(json.contains(secret), "public view leaks \(secret): \(json)")
        }
        XCTAssertEqual(sim.privateView(for: sim[1]).ack, 98_765)
        XCTAssertEqual(sim.privateView(for: sim[0]).ack, 0, "ack is per player")
        XCTAssertEqual(sim.privateView(for: PlayerID("stranger")), Racing.PrivateView())
        let priv = String(decoding: try GameCoding.encode(sim.privateView(for: sim[0])), as: UTF8.self)
        XCTAssertFalse(priv.contains("p2") || priv.contains("p3"))
    }

    // MARK: Determinism

    func testSimulationIsDeterministic() throws {
        func run() throws -> Racing.State {
            var sim = GameSimulator<Racing>.quickRace(playerCount: 4, seed: 21)
            try sim.skipCountdown()
            for step in 0..<600 {
                for (i, id) in sim.ids.enumerated() {
                    let steer = sin(Double(step + i * 13) / 17)
                    try sim.send(.input(steer: steer, throttle: i == 3 && step % 50 < 10 ? -1 : 1, seq: step + 1), as: id)
                }
                try sim.step()
            }
            return sim.state
        }
        let first = try run(), second = try run()
        XCTAssertEqual(first, second)
        XCTAssertEqual(try GameCoding.encode(first.racers), try GameCoding.encode(second.racers), "bit-identical cars")
        XCTAssertGreaterThan(first.raceSteps, 500)
    }
}
