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
        XCTAssertTrue(tracks.isSuperset(of: [0, 1, 2]), "every classic gets picked by some seed")
        XCTAssertTrue(tracks.contains(where: \.isGenerated), "and so do generated circuits")
        let sim = GameSimulator<Racing>(playerCount: 6, seed: 5)
        let view = sim.publicView()
        XCTAssertEqual(view.phase, .countdown)
        XCTAssertEqual(view.countdown, 3)
        XCTAssertEqual(view.cars.map(\.id), sim.ids, "seat order")
        XCTAssertEqual(view.cars.map(\.place), [1, 2, 3, 4, 5, 6], "grid order is the starting order")
        XCTAssertNil(sim.result)
    }

    // MARK: Countdown

    func testCountdownBecomesRacingAfter90Ticks() throws {
        var sim = GameSimulator<Racing>(playerCount: 2, seed: 3)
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
        var sim = GameSimulator<Racing>(playerCount: 1, seed: 3)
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
        var sim = GameSimulator<Racing>(playerCount: 2, seed: seed(forTrack: 0))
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
            XCTAssertLessThanOrEqual(abs(r.car.speed), RacePhysics.params.maxSpeed + 1e-9)
            let track = RaceTracks.track(sim.state.trackID)
            XCTAssertLessThanOrEqual(track.closestPoint(to: r.car.position).distance,
                                     track.halfWidth + RacePhysics.grassWidth + 1)
        }
    }

    func testBrakeAndReverse() throws {
        var sim = GameSimulator<Racing>(playerCount: 1, seed: 2)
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

    func testCollisionsSeparateCarsAndSlowTheRammer() {
        var s = makeState(players: 2)
        s.racers[0].car.position = Vec2(0, -520)
        s.racers[0].car.heading = 0
        s.racers[0].car.speed = 200
        s.racers[1].car.position = Vec2(12, -520)
        s.racers[1].car.heading = 0
        s.racers[1].car.speed = 100
        RaceSimulation.collide(&s)
        let a = s.racers[0].car, b = s.racers[1].car
        XCTAssertGreaterThanOrEqual(a.position.distance(to: b.position), RacePhysics.carRadius * 2 - 1e-9)
        XCTAssertEqual(a.position.x, -5, accuracy: 1e-9, "equal mass: both move half the overlap")
        XCTAssertEqual(b.position.x, 17, accuracy: 1e-9)
        XCTAssertEqual(a.speed, 170, accuracy: 1e-9, "the car behind loses speed")
        XCTAssertEqual(b.speed, 100, accuracy: 1e-9, "the car in front driving away keeps its speed")
        // Finished cars are ghosts.
        s.racers[1].car.position = Vec2(1, -520)
        s.racers[1].finishTime = 50
        let before = s.racers[0].car.position
        RaceSimulation.collide(&s)
        XCTAssertEqual(s.racers[0].car.position, before)
    }

    func testCarsOnTheGridNeverOverlap() throws {
        var sim = GameSimulator<Racing>(playerCount: 6, seed: 9)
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
        var sim = GameSimulator<Racing>(playerCount: 2, seed: 4)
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
        var sim = GameSimulator<Racing>(playerCount: 3, seed: 4)
        try sim.playerLeft(sim[2])
        XCTAssertThrowsError(try sim.send(.input(steer: 0, throttle: 1), as: sim[2]))
    }

    func testInputsAreClampedAndStaleOnesIgnored() throws {
        var sim = GameSimulator<Racing>(playerCount: 1, seed: 4)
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
        var sim = GameSimulator<Racing>(playerCount: 1, seed: 4)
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
        var sim = GameSimulator<Racing>(playerCount: 3, seed: 8)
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
        var sim = GameSimulator<Racing>(players: long, seed: 11)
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
        var sim = GameSimulator<Racing>(playerCount: 3, seed: 8)
        try sim.skipCountdown()
        try sim.send(.input(steer: 0.731, throttle: 0.917, seq: 77), as: sim[1])
        try sim.step()
        let json = String(decoding: try GameCoding.encode(sim.publicView()), as: UTF8.self)
        for secret in ["0.731", "0.917", "77", "steer", "throttle", "rng", "seq", "input", "s0"] {
            XCTAssertFalse(json.contains(secret), "public view leaks \(secret): \(json)")
        }
        XCTAssertEqual(sim.privateView(for: sim[1]).ack, 77)
        XCTAssertEqual(sim.privateView(for: sim[0]).ack, 0, "ack is per player")
        XCTAssertEqual(sim.privateView(for: PlayerID("stranger")), Racing.PrivateView())
        let priv = String(decoding: try GameCoding.encode(sim.privateView(for: sim[0])), as: UTF8.self)
        XCTAssertFalse(priv.contains("p2") || priv.contains("p3"))
    }

    // MARK: Determinism

    func testSimulationIsDeterministic() throws {
        func run() throws -> Racing.State {
            var sim = GameSimulator<Racing>(playerCount: 4, seed: 21)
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
