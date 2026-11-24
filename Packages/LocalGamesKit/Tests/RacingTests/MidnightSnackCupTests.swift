import XCTest
import GameCore
import RealtimeKit
@testable import Racing

/// The Midnight Snack Cup's scene tracks (`MidnightSnackCup`): each is in its story order and slot, passes the
/// circuit rules, warns before every hazard, its jumps can be made, the turntable holds you up, and its surfaces
/// drive like what they are (frost and milk slide, snow drags, cereal shakes the nose). How they race against
/// bots is in `RaceSceneTests.testEveryScenePlaysThrough` and the slow tier.
final class MidnightSnackCupTests: XCTestCase {
    typealias M = MidnightSnackCup

    func testScenesAreInStoryOrderInTheClassicMidnightSlots() {
        let slots = RaceScenes.slots(for: .midnight)
        XCTAssertEqual(Set(slots), Set(RaceCups.classicCups[2].tracks.compactMap {
            if case let .classic(i) = $0 { return i } else { return nil }
        }), "the classic Midnight Snack Cup's slots")
        for (i, scene) in M.scenes.enumerated() {
            XCTAssertEqual(scene.cup, .midnight, scene.name)
            XCTAssertEqual(scene.order, i, "\(scene.name) is race \(i + 1) of the story")
            XCTAssertEqual(scene.slot, slots[i], scene.name)
            XCTAssertEqual(RaceTracks.all[scene.slot].name, scene.name)
            XCTAssertEqual(RaceTracks.violations(of: RaceTracks.all[scene.slot]), [], scene.name)
            XCTAssertTrue(scene.art.hasPrefix("midnight."), scene.name)
        }
        XCTAssertEqual(M.scenes.map(\.name), ["Fridge Door", "Freezer Drawer", "Pantry Shelf", "Kitchen Counter"])
        let cup = try? XCTUnwrap(RaceCups.cup(2))
        XCTAssertEqual(cup?.name, "Midnight Snack Cup")
        XCTAssertEqual(cup?.tracks, slots.map { .classic($0) })
    }

    #if DEBUG
    /// Each circuit can be raced straight away from the launch argument `-LGDebugRaceTrack`, by its slot or its
    /// name in any spelling.
    func testEachCircuitHasADebugLaunchArgument() {
        for scene in M.scenes {
            XCTAssertEqual(RaceTracks.debugTrack(named: "\(scene.slot)"), .classic(scene.slot), scene.name)
            XCTAssertEqual(RaceTracks.debugTrack(named: scene.name), .classic(scene.slot), scene.name)
            XCTAssertEqual(RaceTracks.debugTrack(named: scene.name.replacingOccurrences(of: " ", with: "")),
                           .classic(scene.slot), scene.name)
        }
    }
    #endif

    func testRacesRunAboutNinetySeconds() {
        for scene in M.scenes {
            let lap = scene.track.length
            let laps = Racing.laps(lapLength: lap)
            let atPace = Double(laps) * lap / 255
            XCTAssertGreaterThan(atPace, 70, scene.name)
            XCTAssertLessThan(atPace, 110, scene.name)
            XCTAssertTrue((4200...6200).contains(lap), "\(scene.name): a lap of \(Int(lap))")
        }
    }

    /// The cup gets harder through the story, as the other scene cups do: the classic difficulty of each road never
    /// falls much, and the last is the hardest.
    func testTheStoryGetsHarder() {
        let difficulty = M.scenes.map { RaceTracks.all[$0.slot].stats.difficulty }
        print("Midnight Snack Cup difficulty: \(difficulty)")
        XCTAssertLessThanOrEqual(difficulty[0], difficulty[3], "\(difficulty)")
    }

    func testEveryHazardWarnsAndSitsOnTheRoad() throws {
        for scene in M.scenes {
            let course = RaceCourse(scene: scene)
            let rules = try XCTUnwrap(course.scene)
            let lap = scene.track.length
            for h in scene.hazards {
                XCTAssertGreaterThanOrEqual(h.warn, RaceSceneCourse.minWarnSteps, scene.name)
                XCTAssertGreaterThanOrEqual(h.active, 20, "\(scene.name): long enough to matter")
                XCTAssertGreaterThanOrEqual(h.period, h.warn + h.active, scene.name)
                XCTAssertFalse(rules.isGap(atDistance: h.at * lap), "\(scene.name): not over a gap")
                XCTAssertLessThanOrEqual(abs(h.lateral) - h.halfWidth, scene.track.halfWidth, scene.name)
                if let e = h.event { XCTAssertTrue(scene.events.indices.contains(e), scene.name) }
            }
            XCTAssertFalse(scene.events.isEmpty, "\(scene.name): something happens part-way")
            for e in scene.events {
                XCTAssertGreaterThanOrEqual(e.laps.lowerBound, 2, "\(scene.name): never on the first lap")
                XCTAssertGreaterThanOrEqual(e.warn, RaceSceneCourse.minWarnSteps, scene.name)
            }
        }
    }

    /// Every stretch of road is written down (no plain deck anywhere: every bit of it is something).
    func testEveryStretchIsSomething() throws {
        for scene in M.scenes {
            let rules = try XCTUnwrap(RaceCourse(scene: scene).scene)
            let lap = scene.track.length
            for k in 0..<400 {
                let d = Double(k) / 400 * lap
                XCTAssertNotNil(rules.stretch(atDistance: d), "\(scene.name) at \(Double(k) / 400)")
            }
        }
    }

    /// Every gap is jumped from three ramps side by side, their lips at the gap's start, and is short enough to clear.
    func testEveryGapHasRampsAcrossTheRoadAtItsLip() {
        for scene in [M.freezerDrawer, M.pantryShelf] {
            let lap = scene.track.length
            for gap in scene.sections where gap.isGap {
                let lips = scene.pieces.filter { $0.kind == .ramp }
                    .filter { abs(($0.at * lap + CourseFeature.rampHalfLength) - gap.from * lap) < 8 }
                XCTAssertEqual(Set(lips.map(\.lateral)), [-46, 0, 46], "\(scene.name): ramps across the road")
                let length = (gap.to - gap.from) * lap
                XCTAssertGreaterThan(length, 30, scene.name)
                XCTAssertLessThan(length, 80, scene.name)
            }
        }
    }

    // MARK: Driving a scene

    private func state(on scene: RaceScene) -> Racing.State {
        let players = [PlayerInfo(id: PlayerID("p0"), name: "P0", colorIndex: 0)]
        var s = Racing.initialState(players: players, seed: 5)
        Racing.startRace(&s, on: .classic(scene.slot))
        s.phase = .racing
        s.laps = 4
        s.sceneOn = scene.events.map { _ -> Int? in nil }
        s.sceneLaps = scene.events.map { _ in 2 }
        return s
    }

    private func put(_ s: inout Racing.State, on course: RaceCourse, at f: Double, lateral: Double = 0,
                     speed: Double) {
        let pose = course.track.pose(atDistance: f * course.track.length, lateralOffset: lateral)
        s.racers[0].car = CarState(position: pose.position, heading: pose.heading, speed: speed)
        s.racers[0].segment = course.track.closestPoint(to: pose.position).segmentIndex
        s.racers[0].kart = KartState()
    }

    private func step(_ s: inout Racing.State, on course: RaceCourse, steer: Double = 0) {
        var effects: [GameEffect] = []
        s.raceSteps += 1
        if s.racers[0].hazardCooldown > 0 { s.racers[0].hazardCooldown -= 1 }
        s.racers[0].input = CarInput(steer: steer, throttle: 1)
        s.racers[0].inputAge = 0
        RaceSimulation.drive(&s, course: course, effects: &effects)
        RaceSceneRules.step(&s, course: course, effects: &effects)
    }

    /// Off the ramps at `ramp` at full tilt, across `laterals`, you clear the gap (or the milk) and land beyond it.
    private func assertJumpClears(_ scene: RaceScene, ramp: Double, landsPast: Double,
                                  laterals: [Double] = [-50, 0, 50],
                                  file: StaticString = #filePath, line: UInt = #line) {
        let course = RaceCourse(scene: scene)
        let lap = course.track.length
        for lateral in laterals {
            var s = state(on: scene)
            s.raceSteps = 10_000
            put(&s, on: course, at: ramp - 64 / lap, lateral: lateral, speed: RacePhysics.params.maxSpeed)
            var flew = false, fell = false
            for _ in 0..<60 {
                step(&s, on: course)
                flew = flew || s.racers[0].kart.air > 0
                fell = fell || s.racers[0].kart.fall > 0
            }
            XCTAssertTrue(flew, "\(scene.name), lateral \(lateral)", file: file, line: line)
            XCTAssertFalse(fell, "\(scene.name), lateral \(lateral): the jump lands", file: file, line: line)
            XCTAssertGreaterThan(course.track.closestPoint(to: s.racers[0].car.position).distanceAlong,
                                 landsPast * lap, "\(scene.name), lateral \(lateral)", file: file, line: line)
        }
    }

    func testTheIceTrayJumpLandsOnThePeas() {
        assertJumpClears(M.freezerDrawer, ramp: M.FreezerDrawer.ramp, landsPast: M.FreezerDrawer.gap.to)
    }

    func testTheToasterJumpLandsOnTheBreadBoard() {
        assertJumpClears(M.pantryShelf, ramp: M.PantryShelf.ramp, landsPast: M.PantryShelf.gap.to)
    }

    /// The oven-clock dash: off the spoon on the outside line, straight on, you land on the oven's front (not over
    /// its open edge) a good way into the milk.
    func testTheOvenClockDashLandsOnTheOven() {
        let k = M.KitchenCounter.self
        assertJumpClears(M.kitchenCounter, ramp: k.dashRamp, landsPast: k.milk.from, laterals: [k.dashLateral])
    }

    /// Across the turntable at full speed, on any line and at any point of its turn, you never fall: it is wider
    /// than the road and as long as the gap, however it has turned.
    func testTheTurntableHoldsYouUpAndCarriesYou() throws {
        let scene = M.kitchenCounter
        let course = RaceCourse(scene: scene)
        let rules = try XCTUnwrap(course.scene)
        let lap = course.track.length
        let t = M.KitchenCounter.turntable
        var carried = false
        for phase in stride(from: 0, to: 210, by: 15) {
            for lateral in [-50.0, 0, 50] {
                var s = state(on: scene)
                s.raceSteps = phase
                put(&s, on: course, at: t.from - 50 / lap, lateral: lateral, speed: RacePhysics.params.maxSpeed)
                var fell = false
                for _ in 0..<40 {
                    let before = s.racers[0].car.position
                    step(&s, on: course)
                    fell = fell || s.racers[0].kart.fall > 0
                    let d = course.track.closestPoint(to: before).distanceAlong
                    if rules.isGap(atDistance: d) && rules.carry(before, proj: course.track.closestPoint(to: before),
                                                                 step: s.raceSteps) != before {
                        carried = true
                    }
                }
                XCTAssertFalse(fell, "phase \(phase), lateral \(lateral)")
            }
        }
        XCTAssertTrue(carried, "the turntable moves you as it turns")
        for f in stride(from: t.from + 0.001, to: t.to, by: 0.003) {
            for step in stride(from: 0.0, to: 210, by: 7) {
                XCTAssertTrue(rules.isSolid(atDistance: f * lap, lateral: 0, step: step), "\(f) at \(step)")
                XCTAssertTrue(rules.isSolid(atDistance: f * lap, lateral: 60, step: step), "\(f) at \(step)")
                XCTAssertTrue(rules.isSolid(atDistance: f * lap, lateral: -60, step: step), "\(f) at \(step)")
            }
        }
    }

    // MARK: Surfaces

    /// How far a kart ends up from where it was pointed after a second of full lock at 220 from `f`: on a skiddy
    /// surface it slides out of the turn.
    private func slideAfterTurning(on scene: RaceScene, at f: Double, moment: RaceSceneMoment = .none) -> Double {
        let course = RaceCourse(scene: scene)
        let pose = course.track.pose(atDistance: f * course.track.length)
        var car = CarState(position: pose.position, heading: pose.heading, speed: 220)
        var kart = KartState()
        var slid = 0.0
        for _ in 0..<12 {
            let out = RacePhysics.step(car, kart: kart, input: CarInput(steer: 1, throttle: 1), course: course,
                                       segment: nil, dt: Racing.dt, moment: moment)
            slid += out.kart.push.length * Racing.dt
            car = out.car
            kart = out.kart
        }
        return slid
    }

    func testFrostAndMilkSlideAndMilkSlidesMore() {
        let fridge = M.fridgeDoor
        let frost = slideAfterTurning(on: fridge, at: 0.02)
        let plain = slideAfterTurning(on: fridge, at: (M.FridgeDoor.rim.from + M.FridgeDoor.rim.to) / 2)
        XCTAssertGreaterThan(frost, 6, "a frosty shelf slides")
        XCTAssertLessThan(plain, 0.5, "the plastic rim doesn't")
        let k = M.KitchenCounter.self
        let milk = slideAfterTurning(on: M.kitchenCounter, at: (k.milk.from + k.milk.to) / 2)
        XCTAssertGreaterThan(milk, frost * 1.2, "milk is slipperier than frost")
        XCTAssertLessThan(RaceScene.Surface.milk.grip, RaceScene.Surface.frost.grip)
    }

    func testSnowDragsAndCrunches() {
        let course = RaceCourse(scene: M.freezerDrawer)
        let pose = course.track.pose(atDistance: 0.05 * course.track.length)
        var car = CarState(position: pose.position, heading: pose.heading, speed: RacePhysics.params.maxSpeed)
        var kart = KartState()
        for _ in 0..<30 {
            let out = RacePhysics.step(car, kart: kart, input: CarInput(steer: 0, throttle: 1), course: course,
                                       segment: nil, dt: Racing.dt)
            car = out.car
            kart = out.kart
        }
        XCTAssertLessThan(car.speed, RacePhysics.params.maxSpeed * 0.9, "packed snow holds you back")
        XCTAssertGreaterThan(RaceScene.Surface.snow.shimmy, 0, "and crunches under the wheels")
    }

    /// Driving straight with the wheel still over cereal, the nose shakes from side to side (and comes back:
    /// it never builds into a turn); on the wooden shelf it doesn't move.
    func testCerealShakesTheNoseAndNeverSteersYou() {
        func swings(at f: Double) -> (largest: Double, net: Double) {
            let course = RaceCourse(scene: M.pantryShelf)
            let pose = course.track.pose(atDistance: f * course.track.length)
            var car = CarState(position: pose.position, heading: pose.heading, speed: RacePhysics.params.maxSpeed)
            var kart = KartState()
            var largest = 0.0
            for _ in 0..<20 {
                let out = RacePhysics.step(car, kart: kart, input: CarInput(steer: 0, throttle: 1), course: course,
                                           segment: nil, dt: Racing.dt)
                largest = max(largest, abs(AngleMath.shortestDifference(from: car.heading, to: out.car.heading)))
                car = out.car
                kart = out.kart
            }
            return (largest, abs(AngleMath.shortestDifference(from: pose.heading, to: car.heading)))
        }
        let field = M.PantryShelf.field
        let cereal = swings(at: field.from + 0.01)
        XCTAssertGreaterThan(cereal.largest, 0.01, "the nose shakes over the cereal")
        XCTAssertLessThan(cereal.net, 0.15, "but it doesn't steer you")
        XCTAssertEqual(swings(at: 0.02).largest, 0, accuracy: 1e-9, "the shelf is smooth")
    }

    func testEventsTurnTheRoadSlippery() throws {
        let cases: [(RaceScene, (from: Double, to: Double), RaceScene.Surface.Look)] = [
            (M.fridgeDoor, M.FridgeDoor.drip, .milk),
            (M.freezerDrawer, M.FreezerDrawer.iceSheet, .frost),
            (M.pantryShelf, M.PantryShelf.canyonSpill, .cereal),
            (M.kitchenCounter, M.KitchenCounter.spread, .milk),
        ]
        for (scene, range, look) in cases {
            let rules = try XCTUnwrap(RaceCourse(scene: scene).scene)
            let d = (range.from + range.to) / 2 * scene.track.length
            XCTAssertNotEqual(rules.surface(atDistance: d, events: RaceSceneMoment(on: [nil], step: 500)).look, look,
                              scene.name)
            XCTAssertNotEqual(rules.surface(atDistance: d, events: RaceSceneMoment(on: [600], step: 550)).look, look,
                              "\(scene.name): not while it warns")
            XCTAssertEqual(rules.surface(atDistance: d, events: RaceSceneMoment(on: [600], step: 650)).look, look,
                           scene.name)
        }
    }

    func testHeightsClimbAndDropWhereTheStorySays() {
        func height(_ scene: RaceScene, _ f: Double) -> Double {
            let course = RaceCourse(scene: scene)
            return course.roadHeight(atDistance: f * course.track.length)
        }
        let f = M.FridgeDoor.self
        XCTAssertEqual(height(M.fridgeDoor, 0.1), f.bin, accuracy: 0.5, "the bottom bin")
        XCTAssertEqual(height(M.fridgeDoor, 0.45), f.middle, accuracy: 0.5, "the middle shelf")
        XCTAssertEqual(height(M.fridgeDoor, 0.7), f.top, accuracy: 0.5, "the top shelf")
        let z = M.FreezerDrawer.self
        XCTAssertEqual(height(M.freezerDrawer, z.cubes.from + z.bumpEvery * 2.5), z.snow + z.bump, accuracy: 0.5,
                       "over an ice cube")
        XCTAssertEqual(height(M.freezerDrawer, z.cubes.from + z.bumpEvery * 3), z.snow, accuracy: 0.5,
                       "between two")
        XCTAssertEqual(height(M.freezerDrawer, z.gap.from - 0.002), z.tray, accuracy: 1, "the ice tray")
        XCTAssertEqual(height(M.freezerDrawer, 0.52), z.bag, accuracy: 0.5, "the bag of peas")
        let p = M.PantryShelf.self
        XCTAssertEqual(height(M.pantryShelf, 0.1), p.shelf, accuracy: 0.5, "the shelf")
        XCTAssertEqual(height(M.pantryShelf, 0.55), 0, accuracy: 0.5, "the counter")
        XCTAssertEqual(height(M.pantryShelf, p.gap.from - 0.002), p.toaster, accuracy: 1, "the toaster's top")
        let k = M.KitchenCounter.self
        XCTAssertEqual(height(M.kitchenCounter, k.turntableMiddle), k.floor, accuracy: 0.5, "in the microwave")
        XCTAssertEqual(height(M.kitchenCounter, (k.oven.from + k.milk.from) / 2), 0, accuracy: 0.5, "the oven's front")
    }

    /// The open edges are where the story puts them: the fridge door's edge, the ice tray's end and the bag of
    /// peas, the toaster, the oven's front (the dash's spoon on that side).
    func testOpenEdgesWhereTheStorySaysThem() throws {
        func edges(_ scene: RaceScene, _ f: Double) throws -> (RaceScene.Edge, RaceScene.Edge) {
            let rules = try XCTUnwrap(RaceCourse(scene: scene).scene)
            let d = f * scene.track.length
            return (rules.edge(atDistance: d, lateral: -1), rules.edge(atDistance: d, lateral: 1))
        }
        XCTAssertTrue(try edges(M.fridgeDoor, 0.7) == (.wall, .open))
        XCTAssertTrue(try edges(M.fridgeDoor, 0.1) == (.wall, .wall))
        XCTAssertTrue(try edges(M.freezerDrawer, 0.52) == (.open, .open))
        XCTAssertTrue(try edges(M.pantryShelf, 0.68) == (.open, .open))
        XCTAssertTrue(try edges(M.kitchenCounter, (M.KitchenCounter.oven.from + M.KitchenCounter.milk.from) / 2) == (.wall, .open))
        XCTAssertGreaterThan(M.KitchenCounter.dashLateral, 0, "the dash runs along the open side")
    }
}
