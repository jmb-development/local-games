import XCTest
import GameCore
import RealtimeKit
@testable import Racing

/// The Cookout Cup's scene tracks (`CookoutCup`): each is in its story order and slot, passes the circuit rules,
/// warns before every hazard, and its jumps can be made. How they race against bots is in the slow tier
/// (`RacingBotTests` drives every track in `RaceTracks.all`, scenes included).
final class CookoutCupTests: XCTestCase {
    private func lapLength(_ scene: RaceScene) -> Double { scene.track.length }

    func testScenesAreInStoryOrderInTheirOwnSlots() {
        let slots = RaceScenes.slots(for: .cookout)
        for (i, scene) in CookoutCup.scenes.enumerated() {
            XCTAssertEqual(scene.cup, .cookout, scene.name)
            XCTAssertEqual(scene.order, i, "\(scene.name) is race \(i + 1) of the story")
            XCTAssertEqual(scene.slot, slots[i], scene.name)
            XCTAssertEqual(RaceTracks.all[scene.slot].name, scene.name)
            XCTAssertEqual(RaceTracks.violations(of: RaceTracks.all[scene.slot]), [], scene.name)
            XCTAssertTrue(scene.art.hasPrefix("cookout."), scene.name)
        }
        XCTAssertEqual(CookoutCup.scenes.map(\.name).first, "Patio Picnic")
    }

    func testRacesRunAboutNinetySeconds() {
        for scene in CookoutCup.scenes {
            let laps = Racing.laps(lapLength: lapLength(scene))
            let atPace = Double(laps) * lapLength(scene) / 255
            XCTAssertGreaterThan(atPace, 70, scene.name)
            XCTAssertLessThan(atPace, 110, scene.name)
        }
    }

    func testEveryHazardWarnsAndSitsOnTheRoad() {
        for scene in CookoutCup.scenes {
            let course = RaceCourse(scene: scene)
            let rules = try! XCTUnwrap(course.scene)
            for h in scene.hazards {
                XCTAssertGreaterThanOrEqual(h.warn, RaceSceneCourse.minWarnSteps, scene.name)
                XCTAssertGreaterThanOrEqual(h.active, 20, "\(scene.name): long enough to matter")
                XCTAssertGreaterThanOrEqual(h.period, h.warn + h.active, scene.name)
                XCTAssertFalse(rules.isGap(atDistance: h.at * lapLength(scene)), "\(scene.name): not over a gap")
                XCTAssertLessThanOrEqual(abs(h.lateral) - h.halfWidth, scene.track.halfWidth, scene.name)
            }
            for e in scene.events {
                XCTAssertGreaterThanOrEqual(e.laps.lowerBound, 2, "\(scene.name): never on the first lap")
                XCTAssertGreaterThanOrEqual(e.warn, RaceSceneCourse.minWarnSteps, scene.name)
            }
        }
    }

    /// Every gap is jumped from three ramps side by side, their lips at the gap's start, and is short enough to clear.
    func testEveryGapHasRampsAcrossTheRoadAtItsLip() {
        for scene in CookoutCup.scenes {
            let lap = lapLength(scene)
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

    private let picnic = RaceCourse(scene: CookoutCup.patioPicnic)
    private let grill = RaceCourse(scene: CookoutCup.grillsOn)
    private let garden = RaceCourse(scene: CookoutCup.gardenGames)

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

    private func step(_ s: inout Racing.State, on course: RaceCourse) {
        var effects: [GameEffect] = []
        s.raceSteps += 1
        if s.racers[0].hazardCooldown > 0 { s.racers[0].hazardCooldown -= 1 }
        s.racers[0].input = CarInput(steer: 0, throttle: 1)
        s.racers[0].inputAge = 0
        RaceSimulation.drive(&s, course: course, effects: &effects)
        RaceSceneRules.step(&s, course: course, effects: &effects)
    }

    /// Off the ramps at `ramp` at full tilt, across any of the road's width, you clear the gap and land beyond it.
    private func assertJumpClears(_ scene: RaceScene, course: RaceCourse, ramp: Double, gapTo: Double,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let lap = course.track.length
        for lateral in [-50.0, 0, 50] {
            var s = state(on: scene)
            put(&s, on: course, at: ramp - 0.012 * 5348 / lap, lateral: lateral, speed: RacePhysics.params.maxSpeed)
            var flew = false, fell = false
            for _ in 0..<70 {
                step(&s, on: course)
                flew = flew || s.racers[0].kart.air > 0
                fell = fell || s.racers[0].kart.fall > 0
            }
            XCTAssertTrue(flew, "\(scene.name), lateral \(lateral)", file: file, line: line)
            XCTAssertFalse(fell, "\(scene.name), lateral \(lateral): the jump clears the gap", file: file, line: line)
            XCTAssertGreaterThan(course.track.closestPoint(to: s.racers[0].car.position).distanceAlong, gapTo * lap,
                                 "\(scene.name), lateral \(lateral)", file: file, line: line)
        }
    }

    // MARK: Patio Picnic

    /// Up the cooler lid at full tilt, across any of the road's width, you land on the bench.
    func testTheCoolerLidJumpLandsOnTheBench() {
        assertJumpClears(CookoutCup.patioPicnic, course: picnic, ramp: CookoutCup.PatioPicnic.ramp,
                         gapTo: CookoutCup.PatioPicnic.gap.to)
    }

    /// Off the bench's side you fall, and the tongs put you back.
    func testTheBenchHasNoSides() throws {
        let rules = try XCTUnwrap(picnic.scene)
        let d = 0.65 * picnic.track.length
        XCTAssertEqual(rules.edge(atDistance: d, lateral: -1), .open)
        XCTAssertEqual(rules.edge(atDistance: d, lateral: 1), .open)
        // Along the table the plates are on the left, the drop on the right.
        let table = 0.02 * picnic.track.length
        XCTAssertEqual(rules.edge(atDistance: table, lateral: -1), .wall)
        XCTAssertEqual(rules.edge(atDistance: table, lateral: 1), .open)
    }

    func testTheLemonadeMakesTheEndOfTheTableStickyOnceItsOver() throws {
        let rules = try XCTUnwrap(picnic.scene)
        let d = (CookoutCup.PatioPicnic.spill.from + CookoutCup.PatioPicnic.spill.to) / 2 * picnic.track.length
        let before = rules.surface(atDistance: d, events: RaceSceneMoment(on: [nil], step: 500))
        let warning = rules.surface(atDistance: d, events: RaceSceneMoment(on: [600], step: 550))
        let after = rules.surface(atDistance: d, events: RaceSceneMoment(on: [600], step: 650))
        XCTAssertEqual(before.speed, 1)
        XCTAssertEqual(warning.speed, 1, "not until it's gone over")
        XCTAssertLessThan(after.speed, 0.8)
        XCTAssertEqual(after.look, .cloth)
    }

    func testHeightsClimbAndDropWhereTheStorySays() {
        let lap = picnic.track.length
        func height(_ f: Double) -> Double { picnic.roadHeight(atDistance: f * lap) }
        XCTAssertEqual(height(0.1), 95, accuracy: 0.5, "on the table")
        XCTAssertEqual(height(0.43), 0, accuracy: 0.5, "on the decking")
        XCTAssertEqual(height(CookoutCup.PatioPicnic.gap.from - 0.002), 60, accuracy: 1, "the cooler's top")
        XCTAssertEqual(height(0.65), 45, accuracy: 0.5, "the bench")
        XCTAssertEqual(height(0.018), 109, accuracy: 0.5, "a ruck in the cloth")
    }
}

extension CookoutCupTests {
    // MARK: Grill's On

    /// Up the hot dog pack at full tilt, across any of the road's width, you land on the side shelf.
    func testTheHotDogPackJumpLandsOnTheShelf() {
        assertJumpClears(CookoutCup.grillsOn, course: grill, ramp: CookoutCup.GrillsOn.ramp,
                         gapTo: CookoutCup.GrillsOn.gap.to)
    }

    /// The spatula shoves you toward the open front of the grate; the warming rack has no sides at all.
    func testTheFrontAndTheRackAreOpen() throws {
        let rules = try XCTUnwrap(grill.scene)
        let lap = grill.track.length
        let front = (CookoutCup.GrillsOn.front.from + CookoutCup.GrillsOn.front.to) / 2 * lap
        XCTAssertEqual(rules.edge(atDistance: front, lateral: -1), .open)
        XCTAssertEqual(rules.edge(atDistance: front, lateral: 1), .wall)
        let rack = (CookoutCup.GrillsOn.rack.from + CookoutCup.GrillsOn.rack.to) / 2 * lap
        XCTAssertEqual(rules.edge(atDistance: rack, lateral: -1), .open)
        XCTAssertEqual(rules.edge(atDistance: rack, lateral: 1), .open)
        // The back of the grate is walled both sides.
        XCTAssertEqual(rules.edge(atDistance: 0.1 * lap, lateral: -1), .wall)
        XCTAssertEqual(rules.edge(atDistance: 0.1 * lap, lateral: 1), .wall)
    }

    /// Every spatula shoves toward the open edge.
    func testTheSpatulaShovesTowardTheOpenEdge() {
        let spatulas = CookoutCup.grillsOn.hazards.filter { $0.look == CookoutCup.Look.spatula }
        XCTAssertFalse(spatulas.isEmpty)
        for h in spatulas {
            XCTAssertTrue(h.at > CookoutCup.GrillsOn.front.from && h.at < CookoutCup.GrillsOn.front.to)
            guard case .knock(let side) = h.effect else { return XCTFail("a spatula knocks") }
            XCTAssertLessThan(side, 0, "toward the left, where the edge is open")
        }
    }

    /// The heat only adds flare-ups once it's turned up: some hazards wait on the event, and none on lap 1.
    func testTheHeatAddsFlareUps() {
        let heated = CookoutCup.grillsOn.hazards.filter { $0.event == CookoutCup.GrillsOn.heat }
        XCTAssertEqual(heated.count, 3)
        XCTAssertTrue(heated.allSatisfy { $0.look == CookoutCup.Look.flare })
    }

    func testGrillHeightsClimbAndDropWhereTheStorySays() {
        let lap = grill.track.length
        func height(_ f: Double) -> Double { grill.roadHeight(atDistance: f * lap) }
        XCTAssertEqual(height(0.1), 90, accuracy: 0.5, "on the grate")
        XCTAssertEqual(height(CookoutCup.GrillsOn.gap.from - 0.002), 112, accuracy: 1, "on the hot dog pack")
        XCTAssertEqual(height(0.48), 80, accuracy: 0.5, "the side shelf")
        XCTAssertEqual(height(0.8), 150, accuracy: 0.5, "the warming rack")
        XCTAssertEqual(height(0.9), 90, accuracy: 0.5, "back on the grate")
    }
}

extension CookoutCupTests {
    // MARK: Garden Games

    /// Off the end of the herb bed at full tilt, across any of the road's width, you clear the paddling pool.
    func testTheHerbBedJumpClearsThePaddlingPool() {
        assertJumpClears(CookoutCup.gardenGames, course: garden, ramp: CookoutCup.GardenGames.ramp,
                         gapTo: CookoutCup.GardenGames.pool.to)
    }

    /// Along the bed the drop to the lawn is on the left; round its corner it's walled; the lawn is walled.
    func testTheHerbBedIsOpenOnTheLeft() throws {
        let rules = try XCTUnwrap(garden.scene)
        let lap = garden.track.length
        let edge = 0.24 * lap
        XCTAssertEqual(rules.edge(atDistance: edge, lateral: -1), .open)
        XCTAssertEqual(rules.edge(atDistance: edge, lateral: 1), .wall)
        XCTAssertEqual(rules.edge(atDistance: 0.3 * lap, lateral: 1), .wall)
        XCTAssertEqual(rules.edge(atDistance: 0.55 * lap, lateral: -1), .wall)
        XCTAssertEqual(rules.edge(atDistance: 0.55 * lap, lateral: 1), .wall)
    }

    /// The hose's puddle drags from the start; once the tap's on the mud spreads back along the road.
    func testTheMudSpreadsOnceTheTapIsOn() throws {
        let rules = try XCTUnwrap(garden.scene)
        let lap = garden.track.length
        let g = CookoutCup.GardenGames.self
        let puddle = (g.puddle.from + g.puddle.to) / 2 * lap
        let spread = (g.spread.from + g.spread.to) / 2 * lap
        XCTAssertLessThan(rules.surface(atDistance: puddle, events: RaceSceneMoment(on: [nil], step: 10)).speed, 0.9)
        XCTAssertEqual(rules.surface(atDistance: spread, events: RaceSceneMoment(on: [nil], step: 500)).speed, 1)
        XCTAssertLessThan(rules.surface(atDistance: spread, events: RaceSceneMoment(on: [600], step: 650)).speed, 0.9)
    }

    func testGardenHeightsClimbAndDropWhereTheStorySays() {
        let lap = garden.track.length
        func height(_ f: Double) -> Double { garden.roadHeight(atDistance: f * lap) }
        XCTAssertEqual(height(0.05), 0, accuracy: 0.5, "on the lawn")
        XCTAssertEqual(height(0.3), 55, accuracy: 0.5, "on the herb bed")
        XCTAssertEqual(height(0.5), 0, accuracy: 0.5, "back on the lawn")
    }
}

extension CookoutCupTests {
    // MARK: Dessert

    private var dessert: RaceCourse { RaceCourse(scene: CookoutCup.dessert) }

    /// Up the watermelon slices at full tilt, across any of the road's width, you land on the log.
    func testTheWatermelonJumpLandsOnTheLog() {
        assertJumpClears(CookoutCup.dessert, course: dessert, ramp: CookoutCup.Dessert.ramp,
                         gapTo: CookoutCup.Dessert.gap.to)
    }

    /// The table drops away on the right; the log has no sides; the fire pit's stones wall the bend.
    func testTheTableAndTheLogAreOpen() throws {
        let course = dessert
        let rules = try XCTUnwrap(course.scene)
        let lap = course.track.length
        XCTAssertEqual(rules.edge(atDistance: 0.05 * lap, lateral: -1), .wall)
        XCTAssertEqual(rules.edge(atDistance: 0.05 * lap, lateral: 1), .open)
        let log = (CookoutCup.Dessert.log.from + CookoutCup.Dessert.log.to) / 2 * lap
        XCTAssertEqual(rules.edge(atDistance: log, lateral: -1), .open)
        XCTAssertEqual(rules.edge(atDistance: log, lateral: 1), .open)
        XCTAssertEqual(rules.edge(atDistance: 0.3 * lap, lateral: 1), .wall)
    }

    /// The fire pit is inside the bend (on the right), and every marshmallow stick knocks you toward it.
    func testTheMarshmallowSticksKnockTowardTheFire() {
        let course = dessert
        let sticks = CookoutCup.dessert.hazards.filter { $0.look == CookoutCup.Look.marshmallow }
        XCTAssertEqual(sticks.count, 3)
        for h in sticks {
            XCTAssertTrue(h.at > CookoutCup.Dessert.firePit.from && h.at < CookoutCup.Dessert.firePit.to)
            guard case .knock(let side) = h.effect else { return XCTFail("a stick knocks") }
            XCTAssertGreaterThan(side, 0, "toward the right, where the fire is")
            let pose = course.track.pose(atDistance: h.at * course.track.length, lateralOffset: 100)
            let road = course.track.pose(atDistance: h.at * course.track.length, lateralOffset: 0)
            XCTAssertLessThan((pose.position - CookoutCup.Dessert.pit).length,
                              (road.position - CookoutCup.Dessert.pit).length, "the right is toward the fire")
        }
    }

    /// The melted ice cream through the S gets slipperier every lap.
    func testTheIceCreamGetsSlipperierEveryLap() throws {
        let course = dessert
        let rules = try XCTUnwrap(course.scene)
        let d = (CookoutCup.Dessert.melt.from + CookoutCup.Dessert.melt.to) / 2 * course.track.length
        let melt = rules.surface(atDistance: d, events: RaceSceneMoment(on: [nil], step: 0))
        XCTAssertLessThan(melt.grip(lap: 0), 1)
        XCTAssertLessThan(melt.grip(lap: 2), melt.grip(lap: 1))
    }

    /// Once the scoop falls, that stretch of the table is slick; not before.
    func testTheScoopMakesTheTableSlickOnceItFalls() throws {
        let course = dessert
        let rules = try XCTUnwrap(course.scene)
        let d = (CookoutCup.Dessert.scoop.from + CookoutCup.Dessert.scoop.to) / 2 * course.track.length
        let before = rules.surface(atDistance: d, events: RaceSceneMoment(on: [nil], step: 500))
        let after = rules.surface(atDistance: d, events: RaceSceneMoment(on: [600], step: 650))
        XCTAssertEqual(before.grip(lap: 1), 1)
        XCTAssertLessThan(after.grip(lap: 1), 1)
        XCTAssertEqual(rules.edge(atDistance: d, lateral: 1), .open, "still the table's edge")
    }

    func testDessertHeightsClimbAndDropWhereTheStorySays() {
        let course = dessert
        let lap = course.track.length
        func height(_ f: Double) -> Double { course.roadHeight(atDistance: f * lap) }
        XCTAssertEqual(height(0.05), 90, accuracy: 0.5, "on the table")
        XCTAssertEqual(height(CookoutCup.Dessert.gap.from - 0.002), 90, accuracy: 1, "the watermelon slices' tops")
        XCTAssertEqual(height(0.145), 50, accuracy: 0.5, "the log")
        XCTAssertEqual(height(0.3), 0, accuracy: 0.5, "round the fire pit")
        XCTAssertEqual(height(0.9), 90, accuracy: 0.5, "back on the table")
    }
}
