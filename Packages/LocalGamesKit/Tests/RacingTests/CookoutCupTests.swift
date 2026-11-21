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

    // MARK: Patio Picnic

    private let picnic = RaceCourse(scene: CookoutCup.patioPicnic)

    private func state() -> Racing.State {
        let players = [PlayerInfo(id: PlayerID("p0"), name: "P0", colorIndex: 0)]
        var s = Racing.initialState(players: players, seed: 5)
        Racing.startRace(&s, on: .classic(CookoutCup.patioPicnic.slot))
        s.phase = .racing
        s.laps = 4
        s.sceneOn = [nil]
        s.sceneLaps = [2]
        return s
    }

    private func put(_ s: inout Racing.State, at f: Double, lateral: Double = 0, speed: Double) {
        let pose = picnic.track.pose(atDistance: f * picnic.track.length, lateralOffset: lateral)
        s.racers[0].car = CarState(position: pose.position, heading: pose.heading, speed: speed)
        s.racers[0].segment = picnic.track.closestPoint(to: pose.position).segmentIndex
        s.racers[0].kart = KartState()
    }

    private func step(_ s: inout Racing.State) {
        var effects: [GameEffect] = []
        s.raceSteps += 1
        if s.racers[0].hazardCooldown > 0 { s.racers[0].hazardCooldown -= 1 }
        s.racers[0].input = CarInput(steer: 0, throttle: 1)
        s.racers[0].inputAge = 0
        RaceSimulation.drive(&s, course: picnic, effects: &effects)
        RaceSceneRules.step(&s, course: picnic, effects: &effects)
    }

    /// Up the cooler lid at full tilt, across any of the road's width, you land on the bench.
    func testTheCoolerLidJumpLandsOnTheBench() {
        let lap = picnic.track.length
        for lateral in [-50.0, 0, 50] {
            var s = state()
            put(&s, at: CookoutCup.PatioPicnic.ramp - 0.012, lateral: lateral, speed: RacePhysics.params.maxSpeed)
            var flew = false, fell = false
            for _ in 0..<70 {
                step(&s)
                flew = flew || s.racers[0].kart.air > 0
                fell = fell || s.racers[0].kart.fall > 0
            }
            XCTAssertTrue(flew, "lateral \(lateral)")
            XCTAssertFalse(fell, "lateral \(lateral): the jump clears the gap")
            XCTAssertGreaterThan(picnic.track.closestPoint(to: s.racers[0].car.position).distanceAlong,
                                 CookoutCup.PatioPicnic.gap.to * lap, "lateral \(lateral)")
        }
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
