import XCTest
import GameCore
import RealtimeKit
@testable import Racing

/// The shared base every scene track is built on: heights, open edges and gaps you fall into (and the tongs that
/// put you back), drifting platforms, warned timed hazards, surfaces and per-race events.
final class RaceSceneTests: XCTestCase {
    /// A test scene with one of everything, on a rounded rectangle about 5900 long.
    static let fixture: RaceScene = {
        let track = RaceScene.filleted([Vec2(-1100, -500), Vec2(1100, -500), Vec2(1100, 500), Vec2(-1100, 500)],
                                       radii: [300, 300, 300, 300], start: 0.3)
        return RaceScene(
            cup: .dinner, order: 0, name: "Test Kitchen", symbol: "fork.knife", theme: .meadow, track: track,
            art: "test.kitchen",
            pieces: [RaceScene.Piece(.ramp, at: 0.505)],
            levels: [RaceScene.Level(at: 0, height: 30), RaceScene.Level(at: 0.3, height: 60),
                     RaceScene.Level(at: 0.5, height: 30)],
            sections: [
                .ledge(from: 0.1, to: 0.2, surface: .board),
                .gap(from: 0.30, to: 0.36),
                .gap(from: 0.52, to: 0.53),
                RaceScene.Section(from: 0.6, to: 0.7, surface: .suds, right: .open),
                RaceScene.Section(from: 0.75, to: 0.8, surface: .gravy),
                RaceScene.Section(from: 0.85, to: 0.9, surface: .steel, after: (event: 0, surface: .gravy)),
                RaceScene.Section(from: 0.92, to: 0.96, surface: .iceCream),
            ],
            platforms: [RaceScene.Platform(at: 0.31, swing: 30, period: 240),
                        RaceScene.Platform(at: 0.33, lateral: 20, swing: 30, period: 240, phase: 0.5),
                        RaceScene.Platform(at: 0.35, swing: 30, period: 240, phase: 0.25)],
            hazards: [
                RaceScene.Hazard(at: 0.45, halfLength: 40, halfWidth: 40, period: 150, warn: 30, active: 20),
                RaceScene.Hazard(at: 0.65, lateral: 20, halfLength: 40, halfWidth: 50, round: false, period: 120,
                                 warn: 36, active: 12, effect: .knock(320)),
                RaceScene.Hazard(at: 0.88, period: 90, warn: 30, active: 15, event: 0),
            ],
            events: [RaceScene.Event(laps: 2...3, warn: 60)])
    }()

    private let course = RaceCourse(scene: RaceSceneTests.fixture)
    private var scene: RaceSceneCourse { course.scene! }
    private var lap: Double { course.track.length }

    private func state(_ n: Int = 1) -> Racing.State {
        let players = (0..<n).map { PlayerInfo(id: PlayerID("p\($0)"), name: "P\($0)", colorIndex: $0) }
        var s = Racing.initialState(players: players, seed: 5)
        Racing.startRace(&s, on: .classic(0))
        s.phase = .racing
        s.laps = 3
        s.sceneOn = [nil]
        s.sceneLaps = [2]
        return s
    }

    /// Puts racer `i` at lap fraction `f`, `lateral` across the road, heading along it.
    private func put(_ s: inout Racing.State, _ i: Int, at f: Double, lateral: Double = 0, speed: Double = 0) {
        let d = f * lap
        let pose = course.track.pose(atDistance: d, lateralOffset: lateral)
        s.racers[i].car = CarState(position: pose.position, heading: pose.heading, speed: speed)
        s.racers[i].segment = course.track.closestPoint(to: pose.position).segmentIndex
        s.racers[i].kart = KartState()
    }

    /// One host step of driving plus the scene (no items, no laps).
    private func step(_ s: inout Racing.State, input: CarInput = .none) {
        var effects: [GameEffect] = []
        s.raceSteps += 1
        for i in s.racers.indices where s.racers[i].hazardCooldown > 0 { s.racers[i].hazardCooldown -= 1 }
        for i in s.racers.indices { s.racers[i].input = input; s.racers[i].inputAge = 0 }
        RaceSimulation.drive(&s, course: course, effects: &effects)
        RaceSceneRules.step(&s, course: course, effects: &effects)
    }

    // MARK: Heights

    func testLevelsEaseBetweenHeightsAndWrapRoundTheLap() {
        XCTAssertFalse(course.isFlat)
        XCTAssertEqual(course.roadHeight(atDistance: 0), 30, accuracy: 1e-6)
        XCTAssertEqual(course.roadHeight(atDistance: 0.3 * lap), 60, accuracy: 1e-6)
        XCTAssertEqual(course.roadHeight(atDistance: 0.5 * lap), 30, accuracy: 1e-6)
        var last = 30.0
        for k in 1...30 {
            let h = course.roadHeight(atDistance: Double(k) / 100 * lap)
            XCTAssertGreaterThanOrEqual(h, last - 1e-9, "climbs steadily to the top")
            last = h
        }
        // No step anywhere round the lap, the start line included.
        var prev = course.roadHeight(atDistance: lap - 1)
        for k in 0...600 {
            let h = course.roadHeight(atDistance: Double(k) / 600 * lap)
            XCTAssertLessThan(abs(h - prev), 1.5)
            prev = h
        }
    }

    // MARK: Edges and falling

    func testOpenEdgesDropAndWallsDont() {
        let ledge = 0.15 * lap
        XCTAssertTrue(scene.isSolid(atDistance: ledge, lateral: 0, step: 0))
        XCTAssertTrue(scene.isSolid(atDistance: ledge, lateral: 75, step: 0), "the lip")
        XCTAssertFalse(scene.isSolid(atDistance: ledge, lateral: 85, step: 0))
        XCTAssertFalse(scene.isSolid(atDistance: ledge, lateral: -85, step: 0))
        // Open on the right only.
        XCTAssertFalse(scene.isSolid(atDistance: 0.65 * lap, lateral: 90, step: 0))
        XCTAssertTrue(scene.isSolid(atDistance: 0.65 * lap, lateral: -110, step: 0))
        // Plain road: the classic verge and wall.
        XCTAssertTrue(scene.isSolid(atDistance: 0.05 * lap, lateral: 130, step: 0))
    }

    func testAKartOffTheEdgeFallsAndTheTongsPutItBackAboutTwoSecondsLater() {
        var s = state()
        put(&s, 0, at: 0.15, lateral: 90, speed: 200)
        s.racers[0].kart.boost = 20
        s.racers[0].item = .jellyShield
        step(&s)
        XCTAssertEqual(s.racers[0].kart.fall, RaceSceneRules.fallSteps, "over the edge")
        XCTAssertEqual(s.racers[0].kart.boost, 0, "a fall ends a boost")
        XCTAssertEqual(s.racers[0].item, .jellyShield, "but keeps the item")
        let fellAt = s.racers[0].car.position
        var steps = 0
        var heights: [Double] = []
        while s.racers[0].kart.fall > 0 && steps < 200 {
            step(&s, input: CarInput(steer: 1, throttle: 1))
            heights.append(s.racers[0].kart.airHeight())
            steps += 1
        }
        XCTAssertEqual(steps, RaceSceneRules.fallSteps, "two seconds, whatever the controls say")
        XCTAssertEqual(Double(steps) * Racing.dt, 2, accuracy: 0.05)
        let back = s.racers[0].car
        XCTAssertEqual(back.speed, 0)
        XCTAssertLessThan(abs(course.track.lateralOffset(of: back.position)), RaceTracks.halfWidth * 0.5,
                          "put down on the road, not on the edge")
        XCTAssertLessThan(back.position.distance(to: fellAt), 120, "beside where it fell")
        XCTAssertLessThan(heights.min() ?? 0, -30, "dropped out of sight")
        XCTAssertGreaterThan(heights.max() ?? 0, 30, "and came back in the tongs")
        XCTAssertEqual(heights.last ?? 1, 0, accuracy: 1e-9, "down on the road at the end")
        // It drives off again.
        for _ in 0..<15 { step(&s, input: CarInput(steer: 0, throttle: 1)) }
        XCTAssertEqual(s.racers[0].kart.fall, 0)
        XCTAssertGreaterThan(s.racers[0].car.speed, 50)
    }

    /// The fall and the platform ride are in the kart's own physics, so my phone's prediction runs them exactly as
    /// the host does.
    func testFallsAndPlatformRidesAreInTheSharedKartPhysics() {
        let pose = course.track.pose(atDistance: 0.15 * lap, lateralOffset: 78)
        let car = CarState(position: pose.position, heading: pose.heading + 0.6, speed: 200)
        let out = RacePhysics.step(car, kart: KartState(), input: CarInput(steer: 0, throttle: 1), course: course,
                                   segment: nil, dt: Racing.dt, moment: RaceSceneMoment(step: 10))
        XCTAssertTrue(out.fell)
        XCTAssertEqual(out.kart.fall, RaceSceneRules.fallSteps)
        XCTAssertEqual(out.car.speed, 0)
        let raft = scene.rafts[0]
        let spot = scene.platformSpot(raft, step: 39)
        let on = course.track.pose(atDistance: spot.distance, lateralOffset: spot.lateral)
        let parked = CarState(position: on.position, heading: on.heading, speed: 0)
        let ride = RacePhysics.step(parked, kart: KartState(), input: .none, course: course, segment: nil,
                                    dt: Racing.dt, moment: RaceSceneMoment(step: 40))
        XCTAssertFalse(ride.fell)
        let now = scene.platformSpot(raft, step: 40)
        XCTAssertEqual(course.track.lateralOffset(of: ride.car.position), now.lateral, accuracy: 1)
    }

    func testFallingIntoAGapPutsYouDownPastIt() throws {
        var s = state()
        put(&s, 0, at: 0.525, speed: 100)
        step(&s)
        XCTAssertGreaterThan(s.racers[0].kart.fall, 0, "no road in a gap")
        for _ in 0..<RaceSceneRules.fallSteps { step(&s) }
        let d = course.track.closestPoint(to: s.racers[0].car.position).distanceAlong
        XCTAssertEqual(d, 0.53 * lap + RaceSceneRules.clearAfterGap, accuracy: 2)
        XCTAssertTrue(scene.isSolid(atDistance: d, lateral: 0, step: Double(s.raceSteps)))
    }

    func testAKartInTheAirFliesOverAGapFromTheRamp() {
        var s = state()
        put(&s, 0, at: 0.495, speed: RaceKart.rampMinSpeed + 150)
        var fell = false
        var flew = false
        for _ in 0..<60 {
            step(&s, input: CarInput(steer: 0, throttle: 1))
            flew = flew || s.racers[0].kart.air > 0
            fell = fell || s.racers[0].kart.fall > 0
        }
        XCTAssertTrue(flew)
        XCTAssertFalse(fell, "the jump clears the gap")
        XCTAssertGreaterThan(course.track.closestPoint(to: s.racers[0].car.position).distanceAlong, 0.53 * lap)
    }

    func testAFallingKartIsOutOfEveryonesWay() {
        var s = state(2)
        put(&s, 0, at: 0.15, lateral: 90)
        step(&s)
        XCTAssertTrue(s.racers[0].isAirborne, "nobody bumps it")
        XCTAssertTrue(s.racers[0].isAboveBoxes, "it takes no box")
        var effects: [GameEffect] = []
        XCTAssertFalse(RaceItems.hit(0, in: &s, effects: &effects), "nothing hits it")
    }

    // MARK: Platforms

    func testPlatformsDriftAndOnlyThemHoldYouUpInAGap() {
        let raft = scene.rafts[0]
        let a = scene.platformSpot(raft, step: 0), b = scene.platformSpot(raft, step: 60)
        XCTAssertNotEqual(a.lateral, b.lateral, accuracy: 1, "it drifts")
        XCTAssertLessThanOrEqual(abs(b.lateral - raft.platform.lateral), raft.platform.swing + 1e-9)
        XCTAssertTrue(scene.isSolid(atDistance: a.distance, lateral: a.lateral, step: 0))
        XCTAssertFalse(scene.isSolid(atDistance: a.distance, lateral: a.lateral + 60, step: 0), "beside it: water")
        XCTAssertFalse(scene.isSolid(atDistance: 0.34 * lap, lateral: -60, step: 0))
    }

    func testAPlatformCarriesAKartStandingOnIt() {
        var s = state()
        let raft = scene.rafts[0]
        // Find a moment it is moving sideways, and park the kart on it.
        s.raceSteps = 40
        let spot = scene.platformSpot(raft, step: 40)
        let pose = course.track.pose(atDistance: spot.distance, lateralOffset: spot.lateral)
        s.racers[0].car = CarState(position: pose.position, heading: pose.heading, speed: 0)
        s.racers[0].segment = course.track.closestPoint(to: pose.position).segmentIndex
        for _ in 0..<20 { step(&s, input: CarInput(steer: 0, throttle: 0)) }
        XCTAssertEqual(s.racers[0].kart.fall, 0, "still on it")
        let now = scene.platformSpot(raft, step: Double(s.raceSteps))
        XCTAssertEqual(course.track.lateralOffset(of: s.racers[0].car.position), now.lateral, accuracy: 3,
                       "carried along with it")
    }

    // MARK: Hazards

    func testEveryHazardWarnsForASecondBeforeItActs() {
        for scene in RaceScenes.all + [Self.fixture] {
            for h in scene.hazards {
                XCTAssertGreaterThanOrEqual(h.warn, RaceSceneCourse.minWarnSteps, "\(scene.name)")
                XCTAssertGreaterThan(h.active, 0)
                XCTAssertGreaterThanOrEqual(h.period, h.warn + h.active, "\(scene.name)")
            }
        }
        let trap = scene.traps[0]
        var sequence: [RaceSceneCourse.Phase] = []
        for step in 0..<150 {
            let p = scene.phase(trap, step: Double(step), events: .none).phase
            if sequence.last != p { sequence.append(p) }
        }
        XCTAssertEqual(sequence, [.idle, .warning, .acting])
    }

    func testAHazardCatchesAKartOnlyWhileItActsAndOnlyOnce() {
        var s = state(2)
        let trap = scene.traps[0]
        let actStart = trap.hazard.period - trap.hazard.active
        put(&s, 0, at: 0.45)
        put(&s, 1, at: 0.45)
        s.racers[1].shield = 100
        // Warning: nothing yet.
        s.raceSteps = actStart - 2
        step(&s)
        XCTAssertEqual(s.racers[0].kart.spin, 0)
        // Acting: caught.
        step(&s)
        XCTAssertEqual(s.racers[0].kart.spin, RaceKart.spinSteps)
        XCTAssertEqual(s.racers[1].kart.spin, 0, "the shield took it")
        XCTAssertEqual(s.racers[1].shield, 0)
        for _ in 0..<(trap.hazard.active - 1) {
            put(&s, 1, at: 0.45)
            step(&s)
            XCTAssertEqual(s.racers[1].kart.spin, 0, "once per go")
        }
    }

    func testAKnockNextToAnOpenEdgeCanPutYouOff() {
        var s = state()
        let trap = scene.traps[1]
        put(&s, 0, at: 0.65, lateral: 40, speed: 120)
        s.raceSteps = trap.hazard.period - trap.hazard.active - 1
        var fell = false
        for _ in 0..<40 {
            step(&s, input: CarInput(steer: 0, throttle: 0.5))
            fell = fell || s.racers[0].kart.fall > 0
        }
        XCTAssertTrue(fell, "shoved right, off the open side")
    }

    // MARK: Events

    func testEventsComeOnAtAPickedLapAfterAWarning() {
        var s = state()
        var picked = Set<Int>()
        for seed in 0..<40 {
            var t = Racing.initialState(players: [PlayerInfo(id: PlayerID("a"), name: "A", colorIndex: 0)],
                                        seed: UInt64(seed))
            t.laps = 4
            RaceSceneRules.pickEventLaps(&t, scene: Self.fixture)
            picked.insert(t.sceneLaps[0])
            XCTAssertEqual(t.sceneOn, [nil])
        }
        XCTAssertEqual(picked, [2, 3], "lap 2 or lap 3")
        // On lap 1 nothing; the leader starting lap 2 sets it off, and it is on after its warning.
        s.sceneLaps = [2]
        put(&s, 0, at: 0.1)
        step(&s)
        XCTAssertNil(s.sceneOn[0])
        s.racers[0].lap = 1
        step(&s)
        let on = try? XCTUnwrap(s.sceneOn[0])
        XCTAssertEqual(on, s.raceSteps + 60)
        let trap = scene.traps[2]
        let before = RaceSceneMoment(on: s.sceneOn, step: s.raceSteps)
        XCTAssertEqual(scene.phase(trap, step: Double(s.raceSteps), events: before).phase, .idle)
        var seen = Set<RaceSceneCourse.Phase>()
        for k in 0..<200 {
            let t = s.raceSteps + 60 + k
            seen.insert(scene.phase(trap, step: Double(t), events: RaceSceneMoment(on: s.sceneOn, step: t)).phase)
        }
        XCTAssertEqual(seen, [.idle, .warning, .acting], "it runs once the event is on")
    }

    // MARK: Surfaces

    func testSurfacesSlipAndDragAndChangeWithEventsAndLaps() {
        func turn(at f: Double, moment: RaceSceneMoment = .none) -> Double {
            let pose = course.track.pose(atDistance: f * lap)
            let car = CarState(position: pose.position, heading: pose.heading, speed: 250)
            let out = RacePhysics.step(car, kart: KartState(), input: CarInput(steer: 1, throttle: 1),
                                       course: course, segment: nil, dt: Racing.dt, moment: moment)
            return abs(AngleMath.shortestDifference(from: car.heading, to: out.car.heading))
        }
        XCTAssertLessThan(turn(at: 0.65), turn(at: 0.05) * 0.7, "soap suds are slippery")
        XCTAssertLessThan(turn(at: 0.94, moment: RaceSceneMoment(lap: 2)), turn(at: 0.94) * 0.85,
                          "ice cream melts lap by lap")
        let gravy = scene.surface(atDistance: 0.87 * lap, events: RaceSceneMoment(on: [100], step: 120))
        XCTAssertEqual(gravy.look, .gravy, "the steel turns to gravy once the event is on")
        XCTAssertEqual(scene.surface(atDistance: 0.87 * lap, events: RaceSceneMoment(on: [100], step: 90)).look, .steel)
        // Gravy holds you back.
        let pose = course.track.pose(atDistance: 0.77 * lap)
        var car = CarState(position: pose.position, heading: pose.heading, speed: RacePhysics.params.maxSpeed)
        var kart = KartState()
        for _ in 0..<30 {
            let out = RacePhysics.step(car, kart: kart, input: CarInput(steer: 0, throttle: 1), course: course,
                                       segment: nil, dt: Racing.dt)
            car = out.car
            kart = out.kart
        }
        XCTAssertLessThan(car.speed, RacePhysics.params.maxSpeed * 0.8)
    }

    // MARK: Wire

    func testAFallRidesInTheAirNumberAndEventsInMyPrivateView() throws {
        var k = KartState()
        k.fall = 50
        var view = Racing.CarView(id: PlayerID("a"), x: 0, y: 0, heading: 0, speed: 0, lap: 0, progress: 0, place: 1)
        view.kart = k
        XCTAssertEqual(view.air, -50)
        let back = try GameCoding.decode(Racing.CarView.self, from: GameCoding.encode(view))
        XCTAssertEqual(back.kart.fall, 50)
        XCTAssertEqual(back.kart.air, 0)
        XCTAssertLessThan(back.height, 0, "drawn dropping")
        var s = state()
        s.sceneOn = [nil, 240]
        let priv = Racing.privateView(s, for: PlayerID("p0"))
        XCTAssertEqual(priv.events, [-1, 240])
        let decoded = try GameCoding.decode(Racing.PrivateView.self, from: GameCoding.encode(priv))
        XCTAssertEqual(RaceSceneMoment(wire: decoded.events).on, [nil, 240])
        XCTAssertNil(Racing.privateView(state(), for: PlayerID("p0")).events.flatMap { $0 == [-1] ? nil : $0 })
    }

    // MARK: Pads, boxes and the registry

    func testPadsAndBoxesStayOutOfGapsAndHazards() {
        let spots = [RaceCircuit.Spot(distance: 0.33 * lap, lateral: 0), RaceCircuit.Spot(distance: 0.45 * lap, lateral: 0),
                     RaceCircuit.Spot(distance: 0.05 * lap, lateral: 0)]
        let kept = spots.filter { RaceScenes.isReachable(distance: $0.distance, lateral: $0.lateral, scene: scene) }
        XCTAssertEqual(kept.map(\.distance), [spots[2].distance])
        // Placing a scene's pads and boxes keeps only reachable ones, the same however its course is built.
        for scene in RaceScenes.all {
            let course = RaceCourse.course(.classic(scene.slot))
            guard let rules = course.scene else { XCTFail("\(scene.name): raced as a scene"); continue }
            for pad in course.pads {
                XCTAssertTrue(RaceScenes.isReachable(distance: pad.distance, lateral: pad.lateral, scene: rules))
            }
            for box in course.boxes {
                XCTAssertTrue(RaceScenes.isReachable(distance: box.distance, lateral: box.lateral, scene: rules))
            }
            XCTAssertEqual(RaceCourse(id: course.id, track: course.track).pads, course.pads, scene.name)
            XCTAssertEqual(RaceCourse(id: course.id, track: course.track).boxes, course.boxes, scene.name)
        }
    }

    func testScenesTakeTheirCupsClassicSlotsOneAtATime() {
        XCTAssertEqual(Set(RaceScenes.slots(for: .dinner)).intersection(RaceScenes.slots(for: .cookout)), [])
        XCTAssertEqual(RaceScenes.slots(for: .dinner), RaceCups.classicCups[0].tracks.map {
            guard case let .classic(i) = $0 else { return -1 }
            return i
        }.sorted { a, b in RaceScenes.slots(for: .dinner).firstIndex(of: a)! < RaceScenes.slots(for: .dinner).firstIndex(of: b)! })
        XCTAssertEqual(Set(RaceScenes.slots(for: .cookout)), Set(RaceCups.classicCups[1].tracks.compactMap {
            if case let .classic(i) = $0 { return i } else { return nil }
        }))
        XCTAssertEqual(RaceTracks.all.count, RaceTracks.classics.count + RaceScenes.slots(for: .bakeSale).count,
                       "a cup never loses a track; the Bake Sale Cup's slots come after the classics")
        XCTAssertEqual(RaceScenes.slots(for: .bakeSale), Array(RaceTracks.classics.count..<RaceTracks.count))
        for scene in RaceScenes.all {
            XCTAssertEqual(RaceTracks.all[scene.slot].name, scene.name)
            XCTAssertNotNil(RaceCourse.course(.classic(scene.slot)).scene, "\(scene.name) races as a scene")
        }
        // A classic slot nobody has taken races exactly as before.
        if let free = (0..<RaceTracks.classics.count).first(where: { RaceScenes.scene(slot: $0) == nil }) {
            XCTAssertNil(RaceCourse.course(.classic(free)).scene)
            XCTAssertEqual(RaceTracks.all[free].name, RaceTracks.classics[free].name)
        }
    }

    // MARK: Every real scene

    /// Every scene in the cups: its hazards warn, its pads and boxes sit on solid road, it gets a sensible number of
    /// laps, and a field of bots gets round it (falls happen but don't stop anyone finishing).
    @MainActor
    func testEveryScenePlaysThrough() async throws {
        for scene in RaceScenes.all {
            let course = RaceCourse.course(.classic(scene.slot))
            let rules = try XCTUnwrap(course.scene, scene.name)
            let lap = course.track.length
            XCTAssertTrue((4200...6200).contains(lap), "\(scene.name): a lap of \(Int(lap))")
            for h in scene.hazards { XCTAssertGreaterThanOrEqual(h.warn, RaceSceneCourse.minWarnSteps, scene.name) }
            for pad in course.pads {
                XCTAssertFalse(rules.isGap(atDistance: pad.distance), "\(scene.name): a pad in a gap")
            }
            for e in scene.events { XCTAssertGreaterThanOrEqual(e.laps.lowerBound, 2, "\(scene.name): events wait a lap") }

            let skills: [BotSkill] = [.easy, .medium, .hard, .expert]
            let arena = BotArena<Racing>(skills: skills, seed: RacingBotTests.seed(forTrack: .classic(scene.slot), after: 30))
            XCTAssertEqual(arena.state.trackID, .classic(scene.slot))
            var falls = [Int](repeating: 0, count: skills.count), caught = 0
            var wasFalling = [Bool](repeating: false, count: skills.count)
            var wasCaught = [Bool](repeating: false, count: skills.count)
            while !arena.isOver && arena.now < 400 {
                arena.advance(by: Racing.dt)
                for (i, r) in arena.state.racers.enumerated() {
                    if r.kart.fall > 0 && !wasFalling[i] { falls[i] += 1 }
                    wasFalling[i] = r.kart.fall > 0
                    if r.hazardCooldown > 0 && !wasCaught[i] { caught += 1 }
                    wasCaught[i] = r.hazardCooldown > 0
                }
            }
            let result = try XCTUnwrap(arena.result, scene.name)
            XCTAssertTrue(arena.rejections.isEmpty, "\(scene.name): \(arena.rejections)")
            XCTAssertNotNil(arena.state.sceneOn.first ?? 0, "\(scene.name): the event came on")
            for seat in 2...3 {
                XCTAssertNotNil(arena.state.racers[seat].finishTime, "\(scene.name): \(skills[seat]) finished")
            }
            XCTAssertLessThan(falls[3], arena.state.laps * 2, "\(scene.name): the expert mostly stays on")
            XCTAssertGreaterThan(caught, 0, "\(scene.name): hazards catch someone")
            print("\(scene.name): lap \(Int(lap)), \(arena.state.laps) laps, falls by skill \(falls), caught \(caught), "
                  + result.standings.map { $0.detail ?? "" }.joined(separator: ", "))
        }
    }
}
