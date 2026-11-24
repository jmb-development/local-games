import XCTest
import GameCore
import RealtimeKit
@testable import Racing

/// The Bake Sale Cup's scene tracks (`BakeSaleCup`): each is in its story order and its own slot after the
/// classics, passes the circuit rules, warns before every hazard, its jumps can be made, and every new surface
/// drives like what it is. How they race against bots is in `RaceSceneTests.testEveryScenePlaysThrough` and the
/// slow tier (`RacingBotTests` drives every track in `RaceTracks.all`).
final class BakeSaleCupTests: XCTestCase {
    private func lapLength(_ scene: RaceScene) -> Double { scene.track.length }

    func testScenesAreInStoryOrderInTheirOwnSlots() throws {
        let slots = RaceScenes.slots(for: .bakeSale)
        XCTAssertEqual(slots, [12, 13, 14, 15])
        for (i, scene) in BakeSaleCup.scenes.enumerated() {
            XCTAssertEqual(scene.cup, .bakeSale, scene.name)
            XCTAssertEqual(scene.order, i, "\(scene.name) is race \(i + 1) of the story")
            XCTAssertEqual(scene.slot, slots[i], scene.name)
            XCTAssertEqual(RaceTracks.all[scene.slot].name, scene.name)
            XCTAssertEqual(RaceTracks.all[scene.slot].id, .classic(scene.slot))
            XCTAssertEqual(RaceTracks.violations(of: RaceTracks.all[scene.slot]), [], scene.name)
            XCTAssertTrue(scene.art.hasPrefix("bakeSale."), scene.name)
            XCTAssertNotNil(RaceCourse.course(.classic(scene.slot)).scene, "\(scene.name) races as a scene")
        }
        XCTAssertEqual(BakeSaleCup.scenes.map(\.name), ["Mixing Bowl", "Rolling Out", "Into the Oven", "Sale Table"])
        let cup = try XCTUnwrap(RaceCups.cup(RaceCups.bakeSaleCupID))
        XCTAssertEqual(cup.name, "Bake Sale Cup")
        XCTAssertEqual(cup.tracks, slots.map { .classic($0) })
        XCTAssertTrue(RaceCups.isPickable(.classic(15)))
        // The other cups keep their ids; the Bake Sale Cup is offered last, the Mystery Pantry (id 3) not at all.
        XCTAssertEqual(RaceCups.cup(3)?.tracks.allSatisfy(\.isGenerated), true)
        XCTAssertEqual(RaceCups.all.last?.id, RaceCups.bakeSaleCupID)
    }

    /// A track id goes on the wire as itself, and a phone builds the same course for it (no version bump: the road
    /// itself is sent, so a phone on an older build races it as a plain circuit).
    func testTheNewSlotsGoOnTheWireAsThemselves() {
        for slot in RaceScenes.slots(for: .bakeSale) {
            let id = RaceTrackID.classic(slot)
            XCTAssertEqual(id.wireValue, slot)
            XCTAssertEqual(RaceTrackID(wireValue: slot), id)
            let circuit = RaceCircuit.local(id)
            XCTAssertNotNil(RaceScenes.scene(for: circuit))
            XCTAssertEqual(RaceCircuit.local(id).key, circuit.key)
        }
    }

    func testDebugLaunchArgumentFindsEachCircuit() {
        #if DEBUG
        XCTAssertEqual(RaceTracks.debugTrack(named: "MixingBowl"), .classic(12))
        XCTAssertEqual(RaceTracks.debugTrack(named: "rolling-out"), .classic(13))
        XCTAssertEqual(RaceTracks.debugTrack(named: "Into the Oven"), .classic(14))
        XCTAssertEqual(RaceTracks.debugTrack(named: "15"), .classic(15))
        #endif
    }

    func testRacesRunAboutNinetySeconds() {
        for scene in BakeSaleCup.scenes {
            let lap = lapLength(scene)
            XCTAssertTrue((4200...6200).contains(lap), "\(scene.name): \(Int(lap))")
            let laps = Racing.laps(lapLength: lap)
            let atPace = Double(laps) * lap / 255
            XCTAssertGreaterThan(atPace, 70, scene.name)
            XCTAssertLessThan(atPace, 110, scene.name)
        }
    }

    func testEveryHazardWarnsAndSitsOnTheRoad() throws {
        for scene in BakeSaleCup.scenes {
            let course = RaceCourse(scene: scene)
            let rules = try XCTUnwrap(course.scene)
            for h in scene.hazards {
                XCTAssertGreaterThanOrEqual(h.warn, RaceSceneCourse.minWarnSteps, scene.name)
                XCTAssertGreaterThanOrEqual(h.active, 20, "\(scene.name): long enough to matter")
                XCTAssertGreaterThanOrEqual(h.period, h.warn + h.active, scene.name)
                XCTAssertFalse(rules.isGap(atDistance: h.at * lapLength(scene)), "\(scene.name): not over a gap")
                XCTAssertLessThanOrEqual(abs(h.lateral) - h.halfWidth, scene.track.halfWidth, scene.name)
                // Nothing on a stretch with a drop beside it shoves you over it.
                if case .knock = h.effect {
                    let section = rules.stretch(atDistance: h.at * lapLength(scene))?.section
                    XCTAssertNotEqual(section?.left, .open, "\(scene.name): a shove beside a drop")
                    XCTAssertNotEqual(section?.right, .open, "\(scene.name): a shove beside a drop")
                }
            }
            XCTAssertEqual(scene.events.count, 1, scene.name)
            for e in scene.events {
                XCTAssertGreaterThanOrEqual(e.laps.lowerBound, 2, "\(scene.name): never on the first lap")
                XCTAssertGreaterThanOrEqual(e.warn, RaceSceneCourse.minWarnSteps, scene.name)
            }
            XCTAssertTrue(scene.hazards.contains { $0.event == 0 }, "\(scene.name): the event changes the race")
        }
    }

    /// The cup gets harder race by race: more open road and more of it slippery.
    func testDifficultyRisesThroughTheStory() throws {
        func openShare(_ scene: RaceScene) -> Double {
            let course = RaceCourse(scene: scene)
            let rules = course.scene!
            let n = 400
            return Double((0..<n).filter { k in
                let d = Double(k) / Double(n) * course.track.length
                return rules.edge(atDistance: d, lateral: -1) == .open || rules.edge(atDistance: d, lateral: 1) == .open
            }.count) / Double(n)
        }
        let shares = BakeSaleCup.scenes.map(openShare)
        XCTAssertEqual(shares.min(), shares[0], "the warm-up has the least open road: \(shares)")
        XCTAssertGreaterThan(shares[2], 0.2, "\(shares)")
        XCTAssertGreaterThan(shares[3], 0.2, "\(shares)")
        XCTAssertTrue(BakeSaleCup.scenes[0].sections.allSatisfy { !$0.isGap }, "no jump in the warm-up")
        XCTAssertTrue(BakeSaleCup.scenes[2].sections.contains { $0.isGap })
        XCTAssertTrue(BakeSaleCup.scenes[3].sections.contains { $0.isGap })
    }

    /// Every new surface is raced somewhere in the cup.
    func testTheCupRacesOnEveryNewSurface() {
        let looks = Set(BakeSaleCup.scenes.flatMap { scene in
            scene.sections.flatMap { [$0.surface.look] + ($0.after.map { [$0.surface.look] } ?? []) }
        })
        for look in [RaceScene.Surface.Look.flour, .dough, .icing, .sprinkles, .rack] {
            XCTAssertTrue(looks.contains(look), "\(look)")
        }
    }

    /// Every gap is jumped from three ramps side by side, their lips at the gap's start, and is short enough to clear.
    func testEveryGapHasRampsAcrossTheRoadAtItsLip() {
        for scene in BakeSaleCup.scenes {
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
    private func assertJumpClears(_ scene: RaceScene, ramp: Double, gapTo: Double,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let course = RaceCourse(scene: scene)
        let lap = course.track.length
        for lateral in [-50.0, 0, 50] {
            var s = state(on: scene)
            put(&s, on: course, at: ramp - 64 / lap, lateral: lateral, speed: RacePhysics.params.maxSpeed)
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

    func testTheCupcakeTinJumpLandsOnTheCakeBoard() {
        assertJumpClears(BakeSaleCup.intoTheOven, ramp: BakeSaleCup.IntoTheOven.ramp,
                         gapTo: BakeSaleCup.IntoTheOven.gap.to)
    }

    func testTheCakeStandJumpLandsOnTheTray() {
        assertJumpClears(BakeSaleCup.saleTable, ramp: BakeSaleCup.SaleTable.ramp, gapTo: BakeSaleCup.SaleTable.gap.to)
    }

    // MARK: Set pieces

    /// The Mixing Bowl's lap runs right round inside the bowl: the road inside it stays inside its rim, and its
    /// way in and out crosses the rim where the road is held level over it.
    func testTheRoadRunsRoundInsideTheBowl() throws {
        let scene = BakeSaleCup.mixingBowl
        let m = BakeSaleCup.MixingBowl.self
        let course = RaceCourse(scene: scene)
        let lap = course.track.length
        func out(_ f: Double, lateral: Double = 0) -> Double {
            (scene.track.pose(atDistance: f * lap, lateralOffset: lateral).position - m.middle).length
        }
        for f in stride(from: m.inside.from + 0.03, through: m.inside.to - 0.03, by: 0.01) {
            XCTAssertLessThan(out(f, lateral: -70), m.rimRadius - 20, "the road inside the bowl at \(f)")
            XCTAssertEqual(course.roadHeight(atDistance: f * lap), m.floor, accuracy: 0.5)
        }
        // Wholly outside the bowl before the climb, wholly inside once it's level on the rim.
        XCTAssertGreaterThan(out(m.climb.from, lateral: 70), m.rimRadius + 60)
        XCTAssertLessThan(out(m.inside.from, lateral: -70), m.rimRadius)
        XCTAssertEqual(course.roadHeight(atDistance: (m.inside.from - 0.002) * lap), m.rim, accuracy: 1)
        let rules = try XCTUnwrap(course.scene)
        let climb = (m.climb.from + m.climb.to) / 2 * lap
        XCTAssertEqual(rules.edge(atDistance: climb, lateral: -1), .open)
        XCTAssertEqual(rules.edge(atDistance: (m.inside.from + 0.1) * lap, lateral: -1), .wall)
    }

    /// Once the mixer's been turned up, the way up the bowl skids with flour; not before.
    func testTheMixerTurnedUpPuffsFlourOverTheRim() throws {
        let course = RaceCourse(scene: BakeSaleCup.mixingBowl)
        let rules = try XCTUnwrap(course.scene)
        let m = BakeSaleCup.MixingBowl.self
        let d = (m.climb.from + m.climb.to) / 2 * course.track.length
        XCTAssertEqual(rules.surface(atDistance: d, events: RaceSceneMoment(on: [nil], step: 500)).look, .wood)
        XCTAssertEqual(rules.surface(atDistance: d, events: RaceSceneMoment(on: [600], step: 650)).look, .flour)
    }

    /// The giant rolling pin is a bridge with no sides, high over the worktop.
    func testTheRollingPinBridgeHasNoSides() throws {
        let course = RaceCourse(scene: BakeSaleCup.rollingOut)
        let rules = try XCTUnwrap(course.scene)
        let r = BakeSaleCup.RollingOut.self
        let lap = course.track.length
        let d = (r.bridge.from + r.bridge.to) / 2 * lap
        XCTAssertEqual(rules.edge(atDistance: d, lateral: -1), .open)
        XCTAssertEqual(rules.edge(atDistance: d, lateral: 1), .open)
        XCTAssertEqual(course.roadHeight(atDistance: d), r.pin, accuracy: 0.5)
        XCTAssertEqual(course.roadHeight(atDistance: 0.05 * lap), r.board, accuracy: 0.5, "the pastry board")
    }

    /// The dough is sticky until the baker dusts it, and then it skids instead.
    func testDustingTheDoughMakesItSkidInsteadOfStick() throws {
        let course = RaceCourse(scene: BakeSaleCup.rollingOut)
        let rules = try XCTUnwrap(course.scene)
        let r = BakeSaleCup.RollingOut.self
        let d = (r.dough.from + r.dough.to) / 2 * course.track.length
        let before = rules.surface(atDistance: d, events: RaceSceneMoment(on: [nil], step: 500))
        let after = rules.surface(atDistance: d, events: RaceSceneMoment(on: [600], step: 650))
        XCTAssertEqual(before.look, .dough)
        XCTAssertLessThan(before.speed, 0.8)
        XCTAssertEqual(before.slide, 0)
        XCTAssertGreaterThan(after.slide, 0)
        XCTAssertGreaterThan(after.speed, before.speed)
    }

    /// The tin's top bumps over every cupcake, and the oven's door and rack have no sides.
    func testTheTinBumpsAndTheOvenRackIsOpen() throws {
        let course = RaceCourse(scene: BakeSaleCup.intoTheOven)
        let rules = try XCTUnwrap(course.scene)
        let o = BakeSaleCup.IntoTheOven.self
        let lap = course.track.length
        let heights = stride(from: o.tin.from + 0.008, to: o.gap.from - 0.006, by: 0.002)
            .map { course.roadHeight(atDistance: $0 * lap) }
        XCTAssertEqual(heights.max() ?? 0, o.tinTop + o.dome, accuracy: 0.5)
        XCTAssertEqual(heights.min() ?? 0, o.tinTop, accuracy: 0.5)
        let rack = (o.rack.from + o.rack.to) / 2 * lap
        XCTAssertEqual(course.roadHeight(atDistance: rack), o.rackTop, accuracy: 0.5)
        XCTAssertEqual(rules.surface(atDistance: rack, events: .none).look, .rack)
        XCTAssertEqual(rules.edge(atDistance: rack, lateral: -1), .open)
        XCTAssertEqual(rules.edge(atDistance: rack, lateral: 1), .open)
        // The hot air only comes once the timer's gone.
        let heat = BakeSaleCup.intoTheOven.hazards.filter { $0.look == BakeSaleCup.Look.heat }
        XCTAssertEqual(heat.count, 1)
        XCTAssertEqual(heat.first?.event, o.timer)
    }

    /// The rush spreads the sprinkles down the home straight.
    func testTheRushSpreadsTheSprinkles() throws {
        let course = RaceCourse(scene: BakeSaleCup.saleTable)
        let rules = try XCTUnwrap(course.scene)
        let t = BakeSaleCup.SaleTable.self
        let lap = course.track.length
        let home = (t.home.from + t.home.to) / 2 * lap
        XCTAssertEqual(rules.surface(atDistance: home, events: RaceSceneMoment(on: [nil], step: 500)).look, .board)
        XCTAssertEqual(rules.edge(atDistance: home, lateral: -1), .open)
        XCTAssertEqual(course.roadHeight(atDistance: home), t.boardTop, accuracy: 0.5)
        XCTAssertEqual(rules.surface(atDistance: home, events: RaceSceneMoment(on: [600], step: 650)).look,
                       .sprinkles)
        let racks = (t.racks.from + t.racks.to) / 2 * lap
        XCTAssertEqual(rules.surface(atDistance: racks, events: .none).look, .rack)
        XCTAssertEqual(rules.edge(atDistance: racks, lateral: 1), .open)
        XCTAssertEqual(course.roadHeight(atDistance: racks), t.rackTop, accuracy: 0.5)
    }

    func testPadsAndBoxesAreReachable() throws {
        for scene in BakeSaleCup.scenes {
            let course = RaceCourse.course(.classic(scene.slot))
            let rules = try XCTUnwrap(course.scene)
            // Whole rows of boxes (a row half under a hazard would be dropped box by box), at least two pads (at
            // most three, as on every circuit), and at least two set pieces of the classic kind, as every circuit
            // has.
            XCTAssertTrue([6, 9].contains(course.boxes.count), "\(scene.name): \(course.boxes.count) boxes")
            XCTAssertTrue((2...3).contains(course.pads.count), "\(scene.name): \(course.pads.count) pads")
            XCTAssertGreaterThanOrEqual(RaceCircuit.local(.classic(scene.slot)).features.count, 2, scene.name)
            for box in course.boxes {
                XCTAssertTrue(RaceScenes.isReachable(distance: box.distance, lateral: box.lateral, scene: rules))
            }
            for pad in course.pads {
                XCTAssertTrue(RaceScenes.isReachable(distance: pad.distance, lateral: pad.lateral, scene: rules))
            }
        }
    }
}

// MARK: - How the new surfaces drive

/// Each new surface drives like what it is, measured against the same kart doing the same thing on a plain worktop:
/// flour skids (the kart slides wide in a bend), dough drags, icing barely turns, sprinkles and a rack's wires
/// shake the nose about without steering it anywhere.
final class BakeSaleSurfaceTests: XCTestCase {
    /// A course paved all the way round with `surface`.
    private func course(_ surface: RaceScene.Surface) -> RaceCourse {
        let track = RaceScene.filleted([Vec2(-1100, -500), Vec2(1100, -500), Vec2(1100, 500), Vec2(-1100, 500)],
                                       radii: [300, 300, 300, 300], start: 0.3)
        return RaceCourse(scene: RaceScene(
            cup: .bakeSale, order: 0, name: "Surface", symbol: "x", theme: .meadow, track: track, art: "test",
            sections: [RaceScene.Section(from: 0, to: 1, surface: surface)]))
    }

    /// Drives `steps` steps from the start of the top straight at `speed` with `input`; returns the car, the kart
    /// and every heading on the way.
    private func drive(_ surface: RaceScene.Surface, input: CarInput, speed: Double, steps: Int)
        -> (car: CarState, kart: KartState, headings: [Double]) {
        let c = course(surface)
        let pose = c.track.pose(atDistance: 300)
        var car = CarState(position: pose.position, heading: pose.heading, speed: speed)
        var kart = KartState()
        var segment: Int?
        var headings: [Double] = []
        for k in 0..<steps {
            let out = RacePhysics.step(car, kart: kart, input: input, course: c, segment: segment, dt: Racing.dt,
                                       moment: RaceSceneMoment(step: k))
            car = out.car; kart = out.kart; segment = out.segment
            headings.append(car.heading)
        }
        return (car, kart, headings)
    }

    /// How far a kart ends up from where its nose points: the sideways part of its last move.
    func testFlourSkidsWideInABend() {
        let turn = CarInput(steer: 1, throttle: 1)
        let wood = drive(.wood, input: turn, speed: 200, steps: 25)
        let flour = drive(.flour, input: turn, speed: 200, steps: 25)
        XCTAssertEqual(wood.kart.push, .zero, "plain road never slides")
        XCTAssertGreaterThan(flour.kart.push.length, 15, "the tail steps out on flour")
        // The slide is outward: to the left of a kart turning right.
        XCTAssertLessThan(flour.kart.push.dot(Vec2(angle: flour.car.heading).perpendicular), 0)
        // Straight on, flour doesn't push anyone about.
        XCTAssertEqual(drive(.flour, input: CarInput(steer: 0, throttle: 1), speed: 200, steps: 25).kart.push, .zero)
    }

    func testDoughDragsAndHolds() {
        let flat = CarInput(steer: 0, throttle: 1)
        let wood = drive(.wood, input: flat, speed: 0, steps: 120)
        let dough = drive(.dough, input: flat, speed: 0, steps: 120)
        XCTAssertLessThan(dough.car.speed, wood.car.speed * 0.8)
        XCTAssertEqual(dough.car.speed, RacePhysics.params.maxSpeed * RaceScene.Surface.dough.speed, accuracy: 6)
        XCTAssertGreaterThanOrEqual(RaceScene.Surface.dough.grip, 1, "sticky: it holds you in a bend")
    }

    func testIcingIsFastButBarelyTurns() {
        let turn = CarInput(steer: 1, throttle: 1)
        let wood = drive(.wood, input: turn, speed: 200, steps: 10)
        let icing = drive(.icing, input: turn, speed: 200, steps: 10)
        let start = drive(.wood, input: .none, speed: 200, steps: 1).headings[0]
        func turned(_ h: Double) -> Double { abs(AngleMath.shortestDifference(from: start, to: h)) }
        XCTAssertLessThan(turned(icing.car.heading), turned(wood.car.heading) * 0.75)
        let flat = CarInput(steer: 0, throttle: 1)
        XCTAssertEqual(drive(.icing, input: flat, speed: 0, steps: 120).car.speed,
                       drive(.wood, input: flat, speed: 0, steps: 120).car.speed, accuracy: 1, "no drag")
    }

    /// Sprinkles shake the nose either way at speed, but going straight it never wanders off: the shimmy is a
    /// function of where the kart is, so it can't build up into a turn.
    func testSprinklesShimmyWithoutSteering() {
        let flat = CarInput(steer: 0, throttle: 1)
        let run = drive(.sprinkles, input: flat, speed: 220, steps: 90)
        let start = drive(.wood, input: .none, speed: 220, steps: 1).headings[0]
        let offsets = run.headings.map { AngleMath.shortestDifference(from: start, to: $0) }
        XCTAssertGreaterThan(offsets.max()! - offsets.min()!, 0.04, "the nose shimmies")
        XCTAssertLessThan(offsets.map(abs).max()!, RaceScene.Surface.sprinkles.shimmy * 1.2, "but never wanders")
        // Changes of direction: it shakes back and forth, many times over a few seconds.
        let flips = zip(offsets.dropFirst(), offsets.dropFirst(2)).enumerated().filter { k, pair in
            (pair.1 - pair.0) * (pair.0 - offsets[k]) < 0
        }.count
        XCTAssertGreaterThan(flips, 6)
        XCTAssertLessThan(drive(.sprinkles, input: flat, speed: 0, steps: 120).car.speed,
                          drive(.wood, input: flat, speed: 0, steps: 120).car.speed, "a touch slower")
        // A crawl barely shakes at all.
        let slow = drive(.sprinkles, input: CarInput(steer: 0, throttle: 0.1), speed: 20, steps: 30)
        XCTAssertLessThan(slow.headings.map { abs(AngleMath.shortestDifference(from: start, to: $0)) }.max()!, 0.02)
    }

    func testARackRattlesLessThanSprinkles() {
        XCTAssertGreaterThan(RaceScene.Surface.rack.shimmy, 0)
        XCTAssertLessThan(RaceScene.Surface.rack.shimmy, RaceScene.Surface.sprinkles.shimmy)
        XCTAssertLessThan(RaceScene.Surface.rack.bumpSpacing, RaceScene.Surface.sprinkles.bumpSpacing,
                          "wires closer together than the sprinkles")
    }

    /// The surfaces from before the cup drive exactly as they did (nothing slides or shimmies).
    func testTheOlderSurfacesAreUnchanged() {
        for surface in [RaceScene.Surface.deck, .wood, .board, .steel, .ceramic, .cloth, .grate, .paper, .foil,
                        .plastic, .suds, .gravy, .grass, .iceCream] {
            XCTAssertEqual(surface.slide, 0)
            XCTAssertEqual(surface.shimmy, 0)
        }
    }

    /// A bot takes a skiddy bend slower, and drives as before everywhere else.
    func testABotTakesSkiddyRoadCarefully() {
        XCTAssertLessThan(RacingBot.cornerShare(on: .flour), 0.9)
        XCTAssertLessThan(RacingBot.cornerShare(on: .icing), 0.9)
        for surface in [RaceScene.Surface.wood, .dough, .sprinkles, .rack, .iceCream, .suds] {
            XCTAssertEqual(RacingBot.cornerShare(on: surface), 1)
        }
    }

    /// My phone predicts the same skid the host runs: the slide lives in the kart's knockback, which is sent.
    func testTheSkidIsInTheKartStateThatIsSent() throws {
        let turn = CarInput(steer: 1, throttle: 1)
        let flour = drive(.flour, input: turn, speed: 200, steps: 12)
        let decoded = try GameCoding.decode(KartState.self, from: GameCoding.encode(flour.kart))
        XCTAssertEqual(decoded.push.x, flour.kart.push.x, accuracy: 0.01)
        XCTAssertEqual(decoded.push.y, flour.kart.push.y, accuracy: 0.01)
    }
}

// MARK: - The new surfaces' textures

/// The Bake Sale surfaces' textures (`BakeSaleSurfaces`) are plain maths, so they are checked here on any machine:
/// each repeats exactly from one tile to the next (no seam along a straight), and each has real texture to it,
/// not just a colour.
final class BakeSaleSurfacePatternTests: XCTestCase {
    func testEveryPatternRepeatsExactlyAcrossTheTile() {
        var rng = SystemRandomNumberGenerator()
        for look in BakeSaleSurfaces.looks {
            for _ in 0..<200 {
                let u = Double.random(in: 0..<1, using: &rng), v = Double.random(in: 0..<1, using: &rng)
                let c = BakeSaleSurfaces.colour(look, u: u, v: v)!
                for (du, dv) in [(1.0, 0.0), (0, 1), (-1, 0), (0, -1), (3, -2)] {
                    let d = BakeSaleSurfaces.colour(look, u: u + du, v: v + dv)!
                    XCTAssertEqual(c.x, d.x, accuracy: 1e-6, "\(look) at \(u), \(v) moved \(du), \(dv)")
                    XCTAssertEqual(c.y, d.y, accuracy: 1e-6, "\(look)")
                    XCTAssertEqual(c.z, d.z, accuracy: 1e-6, "\(look)")
                }
            }
        }
    }

    /// Laid tile against tile, the step across the join is no bigger than the steps inside the tile.
    func testNoSeamWhereTwoTilesMeet() throws {
        let n = 96
        for look in BakeSaleSurfaces.looks {
            let px = try XCTUnwrap(BakeSaleSurfaces.pixels(look, size: n))
            func at(_ x: Int, _ y: Int) -> [Double] {
                let i = (y * n + x) * 4
                return [Double(px[i]), Double(px[i + 1]), Double(px[i + 2])]
            }
            func step(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).map { abs($0 - $1) }.reduce(0, +) }
            var inside = 0.0, count = 0.0, acrossU = 0.0, acrossV = 0.0
            for y in 0..<n {
                for x in 0..<(n - 1) { inside += step(at(x, y), at(x + 1, y)); count += 1 }
                acrossU += step(at(n - 1, y), at(0, y))
                acrossV += step(at(y, n - 1), at(y, 0))
            }
            let mean = inside / count
            XCTAssertLessThan(acrossU / Double(n), mean * 2 + 3, "\(look): a seam across u")
            XCTAssertLessThan(acrossV / Double(n), mean * 2 + 3, "\(look): a seam across v")
        }
    }

    /// Each reads as a surface, not a flat colour, and each looks unlike the others.
    func testEveryPatternHasTextureAndItsOwnLook() throws {
        let n = 64
        var means: [RaceScene.Surface.Look: SIMD3<Double>] = [:]
        for look in BakeSaleSurfaces.looks {
            let px = try XCTUnwrap(BakeSaleSurfaces.pixels(look, size: n))
            var sum = SIMD3<Double>(repeating: 0)
            var lum: [Double] = []
            for i in stride(from: 0, to: px.count, by: 4) {
                let c = SIMD3(Double(px[i]), Double(px[i + 1]), Double(px[i + 2])) / 255
                sum += c
                lum.append(0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z)
            }
            let mean = lum.reduce(0, +) / Double(lum.count)
            let spread = (lum.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(lum.count)).squareRoot()
            XCTAssertGreaterThan(spread, 0.02, "\(look) has texture")
            means[look] = sum / Double(n * n)
        }
        for a in BakeSaleSurfaces.looks {
            for b in BakeSaleSurfaces.looks where a.rawValue < b.rawValue {
                let d = means[a]! - means[b]!
                XCTAssertGreaterThan((d * d).sum().squareRoot(), 0.02, "\(a) and \(b) look alike")
            }
        }
        XCTAssertNil(BakeSaleSurfaces.pixels(.wood, size: 8), "only its own looks")
    }

    /// The sprinkles come in several colours, all muted (the players own the bright ones).
    func testSprinklesAreManyMutedColours() throws {
        let n = 128
        let px = try XCTUnwrap(BakeSaleSurfaces.pixels(.sprinkles, size: n))
        let base = BakeSaleSurfaces.rgb(BakeSaleSurfaces.base(.sprinkles))
        var seen = Set<Int>()
        for i in stride(from: 0, to: px.count, by: 4) {
            let c = SIMD3(Double(px[i]), Double(px[i + 1]), Double(px[i + 2])) / 255
            guard ((c - base) * (c - base)).sum().squareRoot() > 0.15 else { continue }
            let nearest = BakeSaleSurfaces.sprinkleColours.indices.min {
                let a = BakeSaleSurfaces.rgb(BakeSaleSurfaces.sprinkleColours[$0]) - c
                let b = BakeSaleSurfaces.rgb(BakeSaleSurfaces.sprinkleColours[$1]) - c
                return (a * a).sum() < (b * b).sum()
            }!
            seen.insert(nearest)
        }
        XCTAssertGreaterThanOrEqual(seen.count, 5)
        for c in BakeSaleSurfaces.sprinkleColours {
            let rgb = BakeSaleSurfaces.rgb(c)
            XCTAssertLessThan(rgb.max() - rgb.min(), 0.62, "muted: \(c)")
        }
    }
}
