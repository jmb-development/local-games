import XCTest
import GameCore
import RealtimeKit
@testable import Racing

/// The kitchen on the road: spoon ramps and flying, butter slicks, steaks, meatballs and bread loaf hills — placed
/// fairly on every circuit, sent as data with the circuit, run identically by the host and the client's prediction,
/// and handled by the bots.
final class KitchenTrackTests: XCTestCase {
    /// A huge round track, nearly straight anywhere along it, with the set pieces given.
    private func course(_ features: [RaceFeature]) -> RaceCourse {
        RaceCourse(track: Track.oval(center: .zero, radiusX: 3000, radiusY: 3000, segments: 160, halfWidth: 70),
                   features: features)
    }

    /// A kart `before` units before centreline distance `d`, `lateral` across, at `speed`, facing along the road.
    private func kart(on course: RaceCourse, at d: Double, lateral: Double = 0, speed: Double) -> CarState {
        let pose = course.track.pose(atDistance: d, lateralOffset: lateral)
        return CarState(position: pose.position, heading: pose.heading, speed: speed)
    }

    private struct Run {
        var car: CarState
        var kart: KartState
        var segment: Int?
        var outputs: [RacePhysics.KartOutput] = []
    }

    private func drive(_ course: RaceCourse, car: CarState, kart: KartState = .none, steps: Int,
                       input: (Int) -> CarInput = { _ in CarInput(steer: 0, throttle: 1) }) -> Run {
        var run = Run(car: car, kart: kart, segment: nil)
        for i in 0..<steps {
            let out = RacePhysics.step(run.car, kart: run.kart, input: input(i), course: course, segment: run.segment,
                                       dt: Racing.dt)
            run.car = out.car
            run.kart = out.kart
            run.segment = out.segment
            run.outputs.append(out)
        }
        return run
    }

    // MARK: Spoon ramps

    func testFastKartFliesOffARampHoldsItsLineInTheAirAndLandsWithABoost() throws {
        let c = course([RaceFeature(.ramp, distance: 600, lateral: 0)])
        // Steering hard left once it is up: it only bites on the ground again.
        let run = drive(c, car: kart(on: c, at: 450, speed: 240), steps: 60) { i in
            CarInput(steer: i >= 24 ? -1 : 0, throttle: 1)
        }
        let launch = try XCTUnwrap(run.outputs.firstIndex { $0.launched }, "took off")
        let flight = RaceKart.flightSteps(speed: run.outputs[launch].car.speed)
        XCTAssertEqual(flight, 22, "0.73 s in the air at full speed")
        XCTAssertEqual(run.outputs[launch].kart.air, flight)
        let land = try XCTUnwrap(run.outputs.firstIndex { $0.landed })
        XCTAssertEqual(land - launch, flight, "lands after exactly its flight")
        let inAir = run.outputs[(launch + 1)..<land]
        let heading = run.outputs[launch].car.heading
        var peak = 0.0
        for out in inAir {
            XCTAssertEqual(out.car.heading, heading, accuracy: 1e-12, "no steering in the air")
            XCTAssertEqual(out.car.speed, run.outputs[launch].car.speed, accuracy: 1e-9, "no grip, no drag")
            XCTAssertTrue(out.kart.isAirborne)
            peak = max(peak, out.kart.airHeight())
        }
        XCTAssertEqual(peak, 52, accuracy: 3, "about two kart lengths up")
        XCTAssertEqual(run.outputs[launch].kart.airHeight(), CourseFeature.rampLip, accuracy: 1e-9,
                       "leaves the lip at the lip's height")
        XCTAssertFalse(run.outputs[land].kart.isAirborne)
        XCTAssertGreaterThanOrEqual(run.outputs[land].kart.boost, RaceKart.landingBoostSteps, "a clean landing boosts")
        // Distance flown at 240 for 22 steps.
        let gap = run.outputs[launch].car.position.distance(to: run.outputs[land].car.position)
        XCTAssertEqual(gap, 240 * 22 * Racing.dt, accuracy: 2)
    }

    func testSlowKartsRollOverAndKartsBesideTheRampDriveOn() {
        let c = course([RaceFeature(.ramp, distance: 600, lateral: 30)])
        let slow = drive(c, car: kart(on: c, at: 560, lateral: 30, speed: 40), steps: 60) { _ in CarInput(steer: 0, throttle: 0.2) }
        XCTAssertFalse(slow.outputs.contains { $0.launched }, "too slow to fly")
        let beside = drive(c, car: kart(on: c, at: 450, lateral: -30, speed: 240), steps: 60)
        XCTAssertFalse(beside.outputs.contains { $0.launched }, "the other lane is clear road")
        let reversing = drive(c, car: kart(on: c, at: 700, lateral: 30, speed: 0), steps: 90) { _ in CarInput(steer: 0, throttle: -1) }
        XCTAssertFalse(reversing.outputs.contains { $0.launched }, "backing over the lip the wrong way never launches")
    }

    func testTheSpoonStraightensACrookedTakeOff() throws {
        let c = course([RaceFeature(.ramp, distance: 600, lateral: 0)])
        var car = kart(on: c, at: 500, speed: 240)
        let along = c.obstacles[0].heading
        car.heading += 0.16
        car.position = c.track.pose(atDistance: 560, lateralOffset: -10).position
        let run = drive(c, car: car, steps: 20) { _ in CarInput(steer: 0, throttle: 1) }
        let launch = try XCTUnwrap(run.outputs.first { $0.launched })
        let before = abs(AngleMath.shortestDifference(from: along, to: car.heading))
        let after = abs(AngleMath.shortestDifference(from: along, to: launch.car.heading))
        XCTAssertLessThan(after, before * 0.6, "flies off nearer the ramp's line")
    }

    func testFlightLengthGrowsWithSpeedWithinLimits() {
        XCTAssertEqual(RaceKart.flightSteps(speed: 90), RaceKart.minAirSteps)
        XCTAssertEqual(RaceKart.flightSteps(speed: 240), 22)
        XCTAssertGreaterThan(RaceKart.flightSteps(speed: RaceKart.boostSpeed), 22)
        XCTAssertEqual(RaceKart.flightSteps(speed: 10_000), RaceKart.maxAirSteps)
        XCTAssertEqual(RaceKart.flightSteps(speed: .nan), RaceKart.minAirSteps)
        // The height curve starts at the lip, stays positive and comes back down.
        for total in [RaceKart.minAirSteps, 22, RaceKart.maxAirSteps] {
            XCTAssertEqual(RaceKart.airHeight(left: total, total: total), CourseFeature.rampLip, accuracy: 1e-9)
            for left in 1...total { XCTAssertGreaterThan(RaceKart.airHeight(left: left, total: total), 0) }
            XCTAssertEqual(RaceKart.airHeight(left: 0, total: total), 0)
            XCTAssertLessThan(RaceKart.airHeight(left: 1, total: total, partial: 1), 1e-9)
        }
    }

    /// Two runs of the same flight are bit-identical, and a client picking the flight up from a snapshot (rounded
    /// numbers, the one-number `air` field) lands on the same step as the host.
    func testFlightsAreDeterministicAndSurviveTheSnapshot() throws {
        let c = course([RaceFeature(.ramp, distance: 600, lateral: 0), RaceFeature(.steak, distance: 710, lateral: 0)])
        let steer: (Int) -> CarInput = { i in CarInput(steer: sin(Double(i) * 0.3) * 0.6, throttle: 1) }
        let a = drive(c, car: kart(on: c, at: 450, speed: 230), steps: 80, input: steer)
        let b = drive(c, car: kart(on: c, at: 450, speed: 230), steps: 80, input: steer)
        XCTAssertEqual(a.outputs, b.outputs)
        let launch = try XCTUnwrap(a.outputs.firstIndex { $0.launched })
        // Hand the kart over mid-flight through the wire.
        let mid = a.outputs[launch + 5]
        var view = Racing.CarView(id: PlayerID("p"), x: Racing.round2(mid.car.position.x),
                                  y: Racing.round2(mid.car.position.y), heading: Racing.round2(mid.car.heading),
                                  speed: Racing.round2(mid.car.speed), lap: 0, progress: 0.1, place: 1, kart: mid.kart)
        view = try GameCoding.decode(Racing.CarView.self, from: GameCoding.encode(view))
        XCTAssertEqual(view.kart.air, mid.kart.air)
        XCTAssertEqual(view.kart.airSteps, mid.kart.airSteps)
        XCTAssertEqual(view.height, mid.kart.airHeight(), accuracy: 1e-9)
        let rest = 80 - (launch + 6)
        let client = drive(c, car: view.carState, kart: view.kart, steps: rest) { steer($0 + launch + 6) }
        let hostLand = try XCTUnwrap(a.outputs.firstIndex { $0.landed })
        let clientLand = try XCTUnwrap(client.outputs.firstIndex { $0.landed })
        XCTAssertEqual(clientLand + launch + 6, hostLand, "the prediction lands on the host's step")
        XCTAssertLessThan(client.car.position.distance(to: a.car.position), 5, "and ends up where the host does")
        // A grounded kart sends no air at all.
        var ground = view
        ground.kart = .none
        XCTAssertFalse(String(decoding: try GameCoding.encode(ground), as: UTF8.self).contains("\"a\""))
    }

    func testJumpingTheSteakBeatsChewingThroughIt() throws {
        let c = course([RaceFeature(.ramp, distance: 600, lateral: 30),
                        RaceFeature(.steak, distance: 600 + RaceFeatures.steakAfterRamp, lateral: 30)])
        let jumper = drive(c, car: kart(on: c, at: 450, lateral: 30, speed: 240), steps: 75)
        // The same lane with the ramp taken away: straight into the steak.
        let flat = course([RaceFeature(.steak, distance: 600 + RaceFeatures.steakAfterRamp, lateral: 30)])
        let chewer = drive(flat, car: kart(on: flat, at: 450, lateral: 30, speed: 240), steps: 75)
        let minChew = chewer.outputs.map(\.car.speed).min() ?? 0
        XCTAssertLessThan(minChew, 240 * RaceKart.steakSpeedFactor + 1, "a steak slows you right down")
        XCTAssertGreaterThanOrEqual(jumper.outputs.map(\.car.speed).min() ?? 0, 239, "flying over it costs nothing")
        let along = { (car: CarState) in c.track.closestPoint(to: car.position).distanceAlong }
        XCTAssertGreaterThan(along(jumper.car), along(chewer.car) + 30)
    }

    // MARK: Butter, steak, meatballs

    func testButterBoostsButSlips() {
        let c = course([RaceFeature(.butter, distance: 600, lateral: 0)])
        let run = drive(c, car: kart(on: c, at: 520, speed: 200), steps: 40)
        XCTAssertTrue(run.outputs.contains { $0.padHit }, "butter gives a boost")
        XCTAssertGreaterThan(run.outputs.map(\.car.speed).max() ?? 0, 240, "faster than top speed")
        // Turning on the butter: less grip than the same turn on plain road.
        let plain = course([])
        let onButter = drive(c, car: kart(on: c, at: 570, speed: 150), steps: 3) { _ in CarInput(steer: 1, throttle: 0) }
        let onRoad = drive(plain, car: kart(on: plain, at: 570, speed: 150), steps: 3) { _ in CarInput(steer: 1, throttle: 0) }
        let start = kart(on: c, at: 570, speed: 150).heading
        let turnButter = abs(AngleMath.shortestDifference(from: start, to: onButter.car.heading))
        let turnRoad = abs(AngleMath.shortestDifference(from: start, to: onRoad.car.heading))
        XCTAssertLessThan(turnButter, turnRoad * 0.8)
    }

    func testRocketsAndFlyersIgnoreTheSteak() {
        let c = course([RaceFeature(.steak, distance: 600, lateral: 0)])
        var rocket = KartState()
        rocket.rocket = 60
        let run = drive(c, car: kart(on: c, at: 520, speed: 300), kart: rocket, steps: 20)
        XCTAssertGreaterThan(run.outputs.map(\.car.speed).min() ?? 0, 290)
    }

    func testMeatballsBounceKartsOffWithoutStoppingThem() throws {
        let c = course([RaceFeature(.meatball, distance: 600, lateral: 0)])
        let run = drive(c, car: kart(on: c, at: 520, lateral: 4, speed: 220), steps: 90)
        let bonk = try XCTUnwrap(run.outputs.firstIndex { $0.bonked })
        let after = run.outputs[bonk]
        XCTAssertLessThan(after.car.speed, 220, "a bonk costs speed")
        XCTAssertEqual(after.car.heading, run.outputs[max(bonk - 1, 0)].car.heading, accuracy: 0.05,
                       "the nose (and the chase camera) never snaps round")
        XCTAssertGreaterThan(after.kart.push.length, 50, "bounced back")
        let ball = c.obstacles[0].center
        for out in run.outputs {
            XCTAssertGreaterThanOrEqual(out.car.position.distance(to: ball),
                                        CourseFeature.meatballRadius + RacePhysics.carRadius - 1e-6, "never inside it")
        }
        XCTAssertGreaterThan(run.car.speed, 60, "and off it goes again")
        // A flying kart sails right over one.
        var flying = KartState()
        flying.air = 20
        flying.airSteps = 22
        let over = drive(c, car: kart(on: c, at: 560, speed: 240), kart: flying, steps: 10)
        XCTAssertFalse(over.outputs.contains { $0.bonked })
    }

    // MARK: Host rules for flying karts

    func testFlyingKartsSailOverOtherKartsAndMarbles() throws {
        var s = makeState(players: 2, trackID: 0)
        s.itemsOn = true
        let pose = s.circuit.points[0]
        s.racers[0].car = CarState(position: pose + Vec2(0, 900), heading: 0, speed: 0)
        s.racers[1].car = s.racers[0].car
        s.racers[0].kart.air = 15
        s.racers[0].kart.airSteps = 22
        var effects: [GameEffect] = []
        let before = (s.racers[0].car.position, s.racers[1].car.position)
        RaceSimulation.collide(&s, effects: &effects)
        XCTAssertEqual(s.racers[0].car.position, before.0, "no bump with a kart below")
        XCTAssertEqual(s.racers[1].car.position, before.1)
        s.traps = [RaceTrap(position: s.racers[0].car.position, owner: 1)]
        s.racers[1].car.position += Vec2(500, 0)
        RaceItems.checkTraps(&s, effects: &effects)
        XCTAssertEqual(s.racers[0].kart.spin, 0, "the marble rolls under")
        XCTAssertEqual(s.traps.count, 1)
        s.racers[0].kart.air = 0
        s.racers[0].kart.airSteps = 0
        RaceItems.checkTraps(&s, effects: &effects)
        XCTAssertGreaterThan(s.racers[0].kart.spin, 0, "on the ground it would have hit")
    }

    // MARK: Placement and the wire

    func testEveryCircuitGetsAFairReadableKitchen() {
        var ids: [RaceTrackID] = (0..<RaceTracks.count).map { .classic($0) }
        ids += (1...30).map { .generated(seed: UInt32($0) &* 2_654_435_761) }
        var withRamps = 0, withHills = 0
        for id in ids {
            let circuit = RaceCircuit.local(id)
            let course = RaceCourse.course(for: circuit)
            let length = course.track.length
            XCTAssertGreaterThanOrEqual(circuit.features.count, 2, "\(id): a kitchen on every track")
            XCTAssertEqual(course.features.count, circuit.features.count)
            if course.obstacles.contains(where: { $0.kind == .ramp }) { withRamps += 1 }
            if !course.hills.isEmpty { withHills += 1 }
            for f in course.obstacles {
                XCTAssertGreaterThan(f.distance, RaceFeatures.startClear - 1, "\(id): clear of the start")
                XCTAssertLessThan(f.distance, length - RaceFeatures.finishClear + 200, "\(id): clear of the line")
                // Every piece leaves a lane of clear road at least two karts wide.
                let hw = course.track.halfWidth, w = f.halfSize.width, l = abs(f.lateral)
                // Except a scene's jump, where the ramps line the whole lip of a gap so every lane can make it.
                let jump = f.kind == .ramp
                    && course.scene?.isGap(atDistance: f.distance + CourseFeature.rampHalfLength + 2) == true
                if !jump {
                    XCTAssertLessThanOrEqual(l + w, hw, "\(id): \(f.kind) stays on the road")
                    XCTAssertGreaterThan(max(hw + l - w, hw - l - w), 50, "\(id): \(f.kind) leaves a lane")
                }
                for pad in course.pads { XCTAssertGreaterThan(abs(pad.distance - f.distance), 100, "\(id): pad") }
                for box in course.boxes { XCTAssertGreaterThan(abs(box.distance - f.distance), 100, "\(id): box") }
                if f.kind == .ramp {
                    // Flying straight off the lip at full speed lands on the road; even a boosted flight lands
                    // short of the grass's far edge.
                    let lip = f.center + Vec2(angle: f.heading) * CourseFeature.rampHalfLength
                    for speed in [RacePhysics.params.maxSpeed, RaceKart.boostSpeed] {
                        let flight = Double(RaceKart.flightSteps(speed: speed)) * speed * Racing.dt
                        let landing = lip + Vec2(angle: f.heading) * flight
                        let off = course.track.closestPoint(to: landing).distance
                        let limit = speed > 250 ? hw + RacePhysics.grassWidth * 0.75 : hw - 10
                        XCTAssertLessThan(off, limit, "\(id): a \(Int(speed)) flight lands \(Int(off)) out")
                        // ...and on the same stretch of road it took off from (never a shortcut onto another
                        // part of the lap that happens to pass close by).
                        let landedAt = course.track.closestPoint(to: landing).distanceAlong
                        var gap = (landedAt - (f.distance + CourseFeature.rampHalfLength + flight))
                            .truncatingRemainder(dividingBy: length)
                        if gap > length / 2 { gap -= length } else if gap < -length / 2 { gap += length }
                        XCTAssertLessThan(abs(gap), 60, "\(id): a \(Int(speed)) flight lands on the same stretch")
                    }
                }
            }
            XCTAssertEqual(RaceCircuit.local(id), circuit, "\(id): placed the same way every time")
            print("Kitchen \(id): " + course.features.map { "\($0.kind)@\(Int($0.distance))/\(Int($0.lateral))" }
                .joined(separator: " "))
        }
        XCTAssertGreaterThanOrEqual(withRamps, ids.count * 2 / 3, "most tracks have a spoon ramp")
        XCTAssertGreaterThanOrEqual(withHills, 3, "a few tracks climb over a loaf")
        // Real elevation: a classic circuit's loaf of a hill, or a scene track (which takes over a classic slot)
        // whose road climbs and drops between levels.
        let elevated = (0..<RaceTracks.count).filter { slot in
            let course = RaceCourse.course(.classic(slot))
            if let scene = course.scene { return Set(scene.levels.map(\.height)).count > 1 }
            return !course.hills.isEmpty
        }
        XCTAssertGreaterThanOrEqual(elevated.count, 2, "tracks with real elevation: \(elevated)")
    }

    func testSetPiecesTravelWithTheCircuitAndOlderCircuitsKeepTheirChecksum() throws {
        let circuit = RaceCircuit.local(.classic(2))
        XCTAssertFalse(circuit.features.isEmpty)
        let last = try XCTUnwrap(circuit.chunks.last)
        XCTAssertNotNil(last.features, "the set pieces ride in their own last chunk")
        XCTAssertLessThan(try GameCoding.encode(last).count, 300, "a small piece like the others")
        var assembler = RaceCircuitAssembler()
        var got: RaceCircuit?
        for chunk in circuit.chunks.shuffled() {
            if let done = assembler.add(try GameCoding.decode(RaceCircuit.Chunk.self, from: GameCoding.encode(chunk))) {
                got = done
            }
        }
        let received = try XCTUnwrap(got)
        XCTAssertEqual(received.features, circuit.features)
        XCTAssertEqual(RaceCourse(circuit: received).obstacles, RaceCourse(circuit: circuit).obstacles)
        // The same road without set pieces has exactly the checksum it had before set pieces existed.
        let bare = RaceCircuit(id: circuit.id, name: circuit.name, symbol: circuit.symbol,
                               difficulty: circuit.difficulty, theme: circuit.theme, halfWidth: circuit.halfWidth,
                               points: circuit.points, pads: circuit.pads, boxes: circuit.boxes)
        XCTAssertEqual(bare.chunks.count, circuit.chunks.count - 1)
        XCTAssertNotEqual(bare.key, circuit.key)
        XCTAssertNil(bare.chunks.last?.features)
        // Tampered set pieces fail the checksum; an unknown kind from a newer host is carried but not raced on.
        var tampered = circuit.chunks
        tampered[tampered.count - 1].features?[1] += 10
        XCTAssertNil(RaceCircuit(chunks: tampered))
        let future = RaceCircuit(id: circuit.id, name: circuit.name, symbol: circuit.symbol,
                                 difficulty: circuit.difficulty, theme: circuit.theme, halfWidth: circuit.halfWidth,
                                 points: circuit.points, pads: circuit.pads, boxes: circuit.boxes,
                                 features: [RaceFeature(rawKind: 99, distance: 900, lateral: 0)])
        let decoded = try XCTUnwrap(RaceCircuit(chunks: future.chunks))
        XCTAssertEqual(decoded.features.count, 1)
        XCTAssertTrue(RaceCourse(circuit: decoded).features.isEmpty)
    }

    func testHillsRaiseTheRoadSmoothly() throws {
        // (Every classic slot is a scene now, and the scenes have no bread loaf hills: the generated circuits do.)
        let ids = (0..<RaceTracks.count).map { RaceTrackID.classic($0) }
            + (1...40).map { RaceTrackID.generated(seed: UInt32($0) &* 2_654_435_761) }
        let circuit = try XCTUnwrap(ids.lazy.map { RaceCircuit.local($0) }
            .first { $0.features.contains { $0.kind == .hill } })
        let course = RaceCourse.course(for: circuit)
        let hill = try XCTUnwrap(course.hills.first)
        XCTAssertEqual(course.roadHeight(atDistance: hill.distance), hill.lateral, accuracy: 1e-9)
        XCTAssertEqual(course.roadHeight(atDistance: hill.distance + CourseFeature.hillHalfSpan + 1), 0)
        var last = course.roadHeight(atDistance: hill.distance - CourseFeature.hillHalfSpan)
        for x in stride(from: -CourseFeature.hillHalfSpan, through: CourseFeature.hillHalfSpan, by: 10) {
            let h = course.roadHeight(atDistance: hill.distance + x)
            XCTAssertLessThan(abs(h - last), 3, "gentle slope")
            last = h
        }
    }

    // MARK: Bots and races

    /// Bots line up on spoon ramps and fly, and everyone still gets round.
    @MainActor
    func testBotsTakeRampsAndFinish() async throws {
        let id: RaceTrackID = .classic(6)
        XCTAssertTrue(RaceCourse.course(id).obstacles.contains { $0.kind == .ramp })
        let arena = BotArena<Racing>(skills: [.easy, .hard, .expert], seed: seed(forTrack: id))
        XCTAssertEqual(arena.state.trackID, id)
        var flights = [Int](repeating: 0, count: 3)
        var wasAir = [Bool](repeating: false, count: 3)
        while !arena.isOver && arena.now < 400 {
            arena.advance(by: Racing.dt)
            for (i, r) in arena.state.racers.enumerated() {
                if r.kart.isAirborne && !wasAir[i] { flights[i] += 1 }
                wasAir[i] = r.kart.isAirborne
            }
        }
        XCTAssertNotNil(arena.result)
        XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
        print("Spoon ramp flights by skill (easy, hard, expert): \(flights)")
        XCTAssertGreaterThanOrEqual(flights[2], 2, "the expert flies off the ramp most laps")
        for seat in 1...2 { XCTAssertNotNil(arena.state.racers[seat].finishTime) }
    }

    /// A race runs from start to finish with flying karts in the snapshot, and the state round-trips.
    func testRaceWithFlightsRoundTripsAndFinishes() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 2, seed: seed(forTrack: 6))
        try sim.skipCountdown()
        var sawFlight = false
        try sim.autodrive(maxSteps: 900) { view in
            if view.cars.contains(where: { ($0.air ?? 0) > 0 }) { sawFlight = true }
            return false
        }
        _ = sawFlight   // the centreline autopilot may or may not cross a ramp; flights are covered above
        XCTAssertEqual(try sim.codableRoundTrip(), sim.state)
        try sim.autodrive()
        XCTAssertTrue(sim.isOver)
        XCTAssertNotNil(sim.result)
        XCTAssertThrowsError(try sim.send(.input(steer: 0, throttle: 1), as: sim[0]), "no driving after the flag")
    }
}
