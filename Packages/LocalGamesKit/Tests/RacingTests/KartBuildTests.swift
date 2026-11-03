import XCTest
import GameCore
import RealtimeKit
@testable import Racing

/// Kitchen kart building: the parts cupboard is honest (every part a trade-off), builds travel as one small
/// number, the host drives each kart with its own stats (and the prediction and bots with the same ones), and
/// building is only allowed between races.
final class KartBuildTests: XCTestCase {
    // MARK: The cupboard

    func testEveryPartIsATradeOffAndNoPartBeatsAnother() {
        for slot in KartPart.Slot.allCases {
            let parts = KartParts.parts(slot)
            XCTAssertGreaterThanOrEqual(parts.count, 4, slot.title)
            XCTAssertEqual(parts.map(\.index), Array(parts.indices), "\(slot.title): indices are positions")
            XCTAssertEqual(Set(parts.map(\.name)).count, parts.count, "\(slot.title): names are unique")
            XCTAssertEqual(parts[0].stats, .zero, "\(slot.title): the first part is the plain middle one")
            for part in parts {
                XCTAssertEqual(part.stats.total, 0, "\(part.name): pays for everything it gives")
                XCTAssertTrue(part.stats.all.allSatisfy { abs($0) <= 1 }, "\(part.name): small steps")
                for other in parts where other != part {
                    XCTAssertFalse(part.stats.dominates(other.stats), "\(part.name) is strictly better than \(other.name)")
                }
            }
        }
        // ...so no finished kart is strictly better than another either.
        let all = KartBuild.all
        XCTAssertEqual(all.count, KartParts.bodies.count * KartParts.wheels.count * KartParts.toppings.count)
        for build in all { XCTAssertEqual(build.stats.total, 0) }
        let distinct = Array(Set(all.map(\.stats)))
        for a in distinct { for b in distinct { XCTAssertFalse(a.dominates(b), "\(a) beats \(b)") } }
    }

    func testBuildsTravelAsOneSmallNumber() throws {
        for build in KartBuild.all {
            XCTAssertEqual(KartBuild(code: build.code), build)
            XCTAssertLessThan(build.code, 1000)
            let data = try GameCoding.encode(build)
            XCTAssertEqual(String(decoding: data, as: UTF8.self), "\(build.code)")
            XCTAssertEqual(try GameCoding.decode(KartBuild.self, from: data), build)
        }
        XCTAssertEqual(KartBuild.standard.code, 0)
        for bad in [-1, 1000, 500, 40, 4, 999, 109] where !(KartBuild(code: bad)?.isValid ?? false) {
            XCTAssertNil(KartBuild(code: bad), "\(bad)")
        }
        // A part from a newer phone reads as the standard kart rather than breaking the view.
        XCTAssertEqual(try GameCoding.decode(KartBuild.self, from: Data("987".utf8)), .standard)
        XCTAssertEqual(KartBuild.standard.with(.wheels, 3).wheels, 3)
        XCTAssertEqual(KartBuild.standard.with(.wheels, 42), .standard, "no such part: unchanged")
    }

    func testComputerPlayersPickSensibleKarts() {
        XCTAssertGreaterThan(KartBuild.botChoices.count, 5)
        for build in KartBuild.botChoices {
            XCTAssertEqual(build.stats.weight, 0, "no dead weight in a race against the clock")
            XCTAssertTrue(build.stats.all.allSatisfy { abs($0) <= 1 })
        }
        var picks = Set<KartBuild>()
        for seed in 0..<40 as Range<UInt64> {
            for seat in 0..<6 {
                let pick = KartBuild.botPick(seed: seed, seat: seat)
                XCTAssertEqual(pick, KartBuild.botPick(seed: seed, seat: seat), "deterministic")
                XCTAssertTrue(KartBuild.botChoices.contains(pick))
                picks.insert(pick)
            }
        }
        XCTAssertGreaterThan(picks.count, 4, "the computer players don't all turn up in the same kart")

        var players = [PlayerInfo].sample(3)
        players[1].isBot = true
        players[2].isBot = true
        let s = Racing.initialState(players: players, seed: 9)
        XCTAssertEqual(s.racers[0].build, .standard, "a person's phone sends theirs")
        XCTAssertEqual(s.racers[1].build, KartBuild.botPick(seed: 9, seat: 1))
        XCTAssertEqual(s.racers[1].kart.build, s.racers[1].build, "the physics drives the bot's kart")
        // No random numbers are drawn for it: the match plays out exactly as before.
        XCTAssertEqual(s.rng, Racing.initialState(players: .sample(3), seed: 9).rng)
    }

    // MARK: Stats in the physics

    private let open = RaceCourse(bare: Track.oval(center: .zero, radiusX: 3000, radiusY: 3000, segments: 96,
                                                   halfWidth: 3000))
    /// Three pips of top speed (paid for in pickup and grip).
    private let speedy = KartBuild(body: 1, wheels: 3, topping: 2)
    /// Three pips of grip (paid for in speed and weight).
    private let grippy = KartBuild(body: 2, wheels: 2, topping: 1)
    /// Pickup (paid for in weight).
    private let quick = KartBuild(body: 2, wheels: 1, topping: 0)
    /// Weight (paid for in pickup and grip).
    private let heavy = KartBuild(body: 4, wheels: 0, topping: 3)

    private func drive(_ build: KartBuild, steer: Double = 0, steps: Int, from speed: Double = 0)
        -> (car: CarState, speeds: [Double], turned: Double) {
        var car = CarState(position: Vec2(0, -3000), heading: 0, speed: speed)
        var kart = KartState(build: build)
        var seg: Int? = nil
        var speeds: [Double] = []
        var turned = 0.0
        for _ in 0..<steps {
            let out = RacePhysics.step(car, kart: kart, input: CarInput(steer: steer, throttle: 1), course: open,
                                       segment: seg, dt: Racing.dt)
            turned += AngleMath.shortestDifference(from: car.heading, to: out.car.heading)
            car = out.car; kart = out.kart; seg = out.segment
            XCTAssertEqual(kart.build, build, "the build stays with the kart")
            speeds.append(car.speed)
        }
        return (car, speeds, turned)
    }

    func testSpeedPickupAndGripTradeOffAgainstEachOther() {
        XCTAssertEqual(speedy.stats, KartStats(speed: 3, accel: -2, grip: -1, weight: 0))
        XCTAssertEqual(grippy.stats, KartStats(speed: -2, accel: 0, grip: 3, weight: -1))
        XCTAssertEqual(quick.stats.accel, 2)

        // Top speed after a long straight.
        let top = { (b: KartBuild) in self.drive(b, steps: 300).car.speed }
        XCTAssertGreaterThan(top(speedy), top(.standard) + 8, "speed parts raise the top speed")
        XCTAssertLessThan(top(grippy), top(.standard) - 5, "grip parts give some of it up")
        XCTAssertLessThanOrEqual(top(speedy), RacePhysics.params.maxSpeed * 1.07)

        // Pickup: time to reach 180 from a standing start.
        func stepsTo(_ v: Double, _ b: KartBuild) -> Int { drive(b, steps: 200).speeds.firstIndex { $0 >= v } ?? 999 }
        XCTAssertLessThan(stepsTo(180, quick), stepsTo(180, .standard) - 3, "pickup parts get going sooner")
        XCTAssertGreaterThan(stepsTo(180, speedy), stepsTo(180, .standard) + 3, "speed parts are slower to get going")

        // Grip: how far the kart turns at full lock at a steady 200.
        let turn = { (b: KartBuild) in self.drive(b, steer: 1, steps: 30, from: 200).turned }
        XCTAssertGreaterThan(turn(grippy), turn(.standard) * 1.08, "grip parts turn tighter")
        XCTAssertLessThan(turn(speedy), turn(.standard) * 0.98, "speed parts run wider")
        XCTAssertGreaterThan(RacePhysics.turnRate(atSpeed: 200, kart: KartState(build: grippy)),
                             RacePhysics.turnRate(atSpeed: 200, kart: KartState(build: speedy)))
    }

    func testHeavyKartsWinBumps() {
        func knocks(a: KartBuild, b: KartBuild) -> (a: Double, b: Double) {
            var s = makeState(players: 2)
            s.racers[0].car = CarState(position: Vec2(0, -520), heading: 0, speed: 180)
            s.racers[1].car = CarState(position: Vec2(2, -520), heading: .pi, speed: 180)
            s.racers[0].kart.build = a
            s.racers[1].kart.build = b
            var effects: [GameEffect] = []
            RaceSimulation.collide(&s, effects: &effects)
            return ((s.racers[0].car.velocity + s.racers[0].kart.push - Vec2(180, 0)).length,
                    (s.racers[1].car.velocity + s.racers[1].kart.push - Vec2(-180, 0)).length)
        }
        let even = knocks(a: .standard, b: .standard)
        XCTAssertEqual(even.a, even.b, accuracy: 1e-6)
        XCTAssertEqual(heavy.stats.weight, 2)
        let bump = knocks(a: heavy, b: quick)
        XCTAssertLessThan(bump.a, bump.b * 0.6, "the Butter Dish shrugs off the light Teacup")
        XCTAssertGreaterThan(heavy.massFactor, 1)
        XCTAssertLessThan(quick.massFactor, 1)
    }

    // MARK: Building before a race

    func testBuildingBeforeTheRaceAndBetweenCupRaces() throws {
        var sim = GameSimulator<Racing>(playerCount: 2, seed: 3)
        try sim.send(.build(speedy.code), as: sim[0])
        XCTAssertEqual(sim.racer(sim[0]).build, speedy)
        XCTAssertEqual(sim.publicView().car(sim[0])?.kartBuild, speedy, "everyone sees my kart on the vote screen")
        XCTAssertEqual(sim.publicView().car(sim[0])?.build, speedy.code)
        XCTAssertNil(sim.publicView().car(sim[1])?.build, "the standard kart sends nothing")
        try sim.send(.build(grippy.code), as: sim[0])   // changing your mind is fine
        try sim.send(.choose(.cup(0)), as: sim[0])
        try sim.send(.choose(.cup(0)), as: sim[1])
        XCTAssertEqual(sim.state.phase, .countdown)
        XCTAssertEqual(sim.racer(sim[0]).kart.build, grippy, "the kart lines up with its parts")
        XCTAssertEqual(sim.publicView().car(sim[0])?.kart.build, grippy)
        try sim.send(.build(heavy.code), as: sim[1])   // a late phone during the countdown still counts
        XCTAssertEqual(sim.racer(sim[1]).kart.build, heavy)
        try sim.skipCountdown()
        XCTAssertThrowsError(try sim.send(.build(0), as: sim[0])) {
            XCTAssertEqual(($0 as? GameError)?.message, "Kart parts can only be swapped between races")
        }
        try sim.autodrive(until: { $0.phase == .standings })
        XCTAssertEqual(sim.state.phase, .standings)
        try sim.send(.build(quick.code), as: sim[0])
        try sim.send(.ready, as: sim[0])
        try sim.send(.ready, as: sim[1])
        XCTAssertEqual(sim.state.phase, .countdown)
        XCTAssertEqual(sim.racer(sim[0]).kart.build, quick, "the new parts are on for the next race")
        XCTAssertEqual(sim.racer(sim[1]).kart.build, heavy, "and the others keep theirs")
        XCTAssertEqual(try sim.codableRoundTrip(), sim.state)
    }

    func testIllegalBuilds() throws {
        var sim = GameSimulator<Racing>(playerCount: 2, seed: 4)
        XCTAssertThrowsError(try sim.send(.build(9_999), as: sim[0])) {
            XCTAssertEqual(($0 as? GameError)?.message, "That part isn't in the cupboard")
        }
        XCTAssertThrowsError(try sim.send(.build(-5), as: sim[0]))
        XCTAssertThrowsError(try sim.send(.build(0), as: PlayerID("stranger")))
        XCTAssertEqual(sim.racer(sim[0]).build, .standard, "nothing changed")
        try sim.playerLeft(sim[1])
        XCTAssertThrowsError(try sim.send(.build(0), as: sim[1]), "a player who left can't build")
    }

    func testPlayerLeavingAfterBuildingStillEndsCleanly() throws {
        var sim = GameSimulator<Racing>(playerCount: 3, seed: 8)
        for (i, id) in sim.ids.enumerated() { try sim.send(.build(KartBuild.all[i * 17].code), as: id) }
        for id in sim.ids { try sim.send(.choose(.random), as: id) }
        try sim.skipCountdown()
        try sim.autodrive(maxSteps: 200)
        try sim.playerLeft(sim[1])
        try sim.autodrive()
        XCTAssertNotNil(sim.result)
        XCTAssertEqual(try sim.codableRoundTrip(), sim.state)
    }

    // MARK: The wire and the prediction

    func testBuildRidesInTheSnapshotAndThePredictionDrivesIt() throws {
        var car = Racing.CarView(id: PlayerID("a"), x: 0, y: 0, heading: 0, speed: 200, lap: 0, progress: 0, place: 1,
                                 kart: KartState(build: speedy))
        XCTAssertEqual(car.build, speedy.code)
        XCTAssertEqual(car.kart.build, speedy)
        let decoded = try GameCoding.decode(Racing.CarView.self, from: GameCoding.encode(car))
        XCTAssertEqual(decoded.kart, KartState(build: speedy))
        car.kart = .none
        XCTAssertNil(car.build)
        XCTAssertFalse(String(decoding: try GameCoding.encode(car), as: UTF8.self).contains("\"kb\""))

        // Replaying the host's kart with its build reproduces the host exactly.
        let course = open
        var host = CarState(position: Vec2(0, -3000), heading: 0, speed: 0)
        var hostKart = KartState(build: speedy)
        var seg: Int? = nil
        let input = CarInput(steer: 0.3, throttle: 1)
        for _ in 0..<24 {
            let out = RacePhysics.step(host, kart: hostKart, input: input, course: course, segment: seg, dt: Racing.dt)
            host = out.car; hostKart = out.kart; seg = out.segment
        }
        var p = CarPredictor()
        var t = 0.0
        for _ in 0..<31 { p.record(input, at: t); t += Racing.dt }
        p.acknowledge(1, at: 0)
        p.reconcile(server: CarState(position: Vec2(0, -3000), heading: 0, speed: 0), kart: KartState(build: speedy),
                    at: 0, course: course)
        p.advance(to: 24 * Racing.dt + 1e-9, course: course)
        XCTAssertEqual(p.kart.build, speedy)
        XCTAssertEqual(p.state?.position.distance(to: host.position) ?? .infinity, 0, accuracy: 1e-6)
    }

    @MainActor
    func testBotsDriveTheirOwnKartsAndStillFinish() async throws {
        let arena = BotArena<Racing>(skills: [.hard, .medium, .easy], seed: 21)
        _ = arena.run(timeLimit: 300)
        XCTAssertTrue(arena.isOver)
        XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
        let builds = arena.state.racers.map(\.build)
        XCTAssertTrue(builds.allSatisfy { KartBuild.botChoices.contains($0) })
        XCTAssertNotNil(arena.state.racers.first?.finishTime, "the hard bot gets round in its own kart")
    }
}
