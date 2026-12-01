import XCTest
import RealtimeKit
@testable import PerkDuel

/// The room: map building, tippables, loose pieces, crumbly pieces, hazards, patches, crumbs and jolts.
final class PerkDuelWorldTests: XCTestCase {
    private let degree = Double.pi / 180

    private func rider(_ seat: Int, x: Double, on support: SurfaceRef, weight: Double = 1, y: Double = floorY - 40, drive: Double = 0) -> Rider {
        Rider(seat: seat, pos: Vec2(x, y), weight: weight, support: support, drive: drive)
    }

    // MARK: Map building

    func testTableEdgeBuildsTheColliderForEveryPiece() throws {
        let map = MapBuild.cached(.tableEdge, mirror: false)
        XCTAssertEqual(map.size, Vec2(760, 430))
        XCTAssertEqual(map.killY, 500)
        XCTAssertEqual(map.killX, -60...820)
        // The table, butter, salt shaker, egg cup, mug, jar, tin.
        XCTAssertEqual(map.boxes.count, 7)
        XCTAssertEqual(map.boxes[0], Box(min: Vec2(110, 330), max: Vec2(650, 430)))
        XCTAssertEqual(map.boxes[map.boxKinds.firstIndex(of: .saltShaker)!], Box(min: Vec2(216, 294), max: Vec2(234, 330)))
        XCTAssertEqual(map.boxes[map.boxKinds.firstIndex(of: .jar)!], Box(min: Vec2(454, 282), max: Vec2(486, 330)))
        XCTAssertEqual(map.boxes[map.boxKinds.firstIndex(of: .tin)!], Box(min: Vec2(520, 176), max: Vec2(550, 214)))
        XCTAssertTrue(map.boxClasses[map.boxKinds.firstIndex(of: .butter)!].contains(.slippery))
        // Chair rail, spatula, wall shelf.
        XCTAssertEqual(map.planks.map(\.a), [Vec2(24, 292), Vec2(650, 330), Vec2(420, 214)])
        XCTAssertEqual(map.plankKinds, [.shelf, .spatula, .shelf])
        // Plate, cracker, spoon, apple.
        XCTAssertEqual(map.dynamic.map(\.kind), [.plateOnCup, .cracker, .spoonSeesaw, .apple])
        XCTAssertEqual(map.dynamic[0].home, Vec2(290, 304))
        XCTAssertEqual(map.dynamic[0].halfLength, 40)
        XCTAssertEqual(map.dynamic[0].maxTilt, 20 * degree, accuracy: 1e-12)
        XCTAssertEqual(map.dynamic[2].home, Vec2(570, 318))
        XCTAssertEqual(map.dynamic[2].halfLength, 52)
        XCTAssertEqual(map.dynamic[3].home, Vec2(450, 214 - 17))
        XCTAssertEqual(map.dynamic[1].hitPoints, 3)
        XCTAssertTrue(map.hazards.isEmpty)
        XCTAssertEqual(map.spawns.count, 4)

        let rest = DynState(map: map)
        XCTAssertTrue(rest.fits(map))
        XCTAssertEqual(rest.hitPoints, [0, 3, 0, 0])
        XCTAssertEqual(rest.loosePos[3], Vec2(450, 197))
        let data = try JSONEncoder().encode(rest)
        XCTAssertEqual(try JSONDecoder().decode(DynState.self, from: data), rest)
        // A state for another map is replaced by that map at rest instead of crashing.
        let other = World(map: MapBuild.cached(.practice, mirror: false), dyn: rest, patches: [], objects: [], roundSteps: 0)
        XCTAssertTrue(other.dyn.fits(other.map))
    }

    func testMirroringFlipsEveryPieceAndSpawn() throws {
        let plain = MapBuild.cached(.tableEdge, mirror: false), flipped = MapBuild.cached(.tableEdge, mirror: true)
        XCTAssertTrue(flipped.mirror)
        XCTAssertEqual(flipped.boxes[0], Box(min: Vec2(110, 330), max: Vec2(650, 430)))
        XCTAssertEqual(flipped.planks[0], Plank(a: Vec2(760 - 88, 292), b: Vec2(760 - 24, 292), canDrop: false))
        for (a, b) in zip(plain.boxes, flipped.boxes) {
            XCTAssertEqual(b.min.x, 760 - a.max.x, accuracy: 1e-9)
            XCTAssertEqual(b.max.x, 760 - a.min.x, accuracy: 1e-9)
            XCTAssertEqual(b.min.y, a.min.y)
        }
        for (a, b) in zip(plain.dynamic, flipped.dynamic) where a.role != .crumblyPlank {
            XCTAssertEqual(b.home, Vec2(760 - a.home.x, a.home.y))
        }
        XCTAssertEqual(flipped.dynamic[1].home, Vec2(760 - 454, 290))
        XCTAssertEqual(flipped.dynamic[1].end, Vec2(760 - 398, 290))
        XCTAssertEqual(flipped.spawns, plain.spawns.map { Vec2(760 - $0.x, $0.y) })
        XCTAssertEqual(flipped.classCounts, plain.classCounts)
        XCTAssertEqual(flipped.gripFaces.count, plain.gripFaces.count)
    }

    func testTableEdgeMeetsTheCoverageMinimumsAndItsTable() throws {
        for mirror in [false, true] {
            let map = MapBuild.cached(.tableEdge, mirror: mirror)
            for (terrain, least) in TerrainCoverage.minimum {
                XCTAssertGreaterThanOrEqual(map.classCounts[terrain, default: 0], least, "\(terrain)")
            }
            // Spec 6.6: chair rail, shelf, cracker, plate, spatula; plate and spoon; apple; spatula and spoon;
            // butter; cracker; tin and spoon.
            XCTAssertEqual(map.classCounts[.ledge], 5)
            XCTAssertEqual(map.classCounts[.tippable], 2)
            XCTAssertEqual(map.classCounts[.loose], 1)
            XCTAssertEqual(map.classCounts[.springy], 2)
            XCTAssertEqual(map.classCounts[.slippery], 1)
            XCTAssertEqual(map.classCounts[.crumbly], 1)
            XCTAssertEqual(map.classCounts[.steel], 2)
            XCTAssertGreaterThanOrEqual(map.classCounts[.grip, default: 0], 8)
            XCTAssertNil(map.classCounts[.hot])
        }
        XCTAssertEqual(TerrainClass.all.count, 9)
        XCTAssertEqual(Set(TerrainClass.all.map(\.value.rawValue)).count, 9)
    }

    func testSpawnsStandOnSomethingWithHeadroom() throws {
        for id in [MapID.tableEdge, .practice] {
            for mirror in [false, true] {
                let map = MapBuild.cached(id, mirror: mirror)
                let world = World(map: map)
                for (seat, feet) in map.spawns.enumerated() {
                    let ground = world.groundUnder(feet: feet, halfWidth: T.bodyHalf.x, up: 0.5, down: 0.5, current: nil)
                    XCTAssertNotNil(ground, "\(id) seat \(seat)")
                    XCTAssertNil(world.solidTouch(center: Vec2(feet.x, feet.y - T.bodyHalf.y), half: T.bodyHalf), "\(id) seat \(seat)")
                    XCTAssertNil(world.ballTouch(center: Vec2(feet.x, feet.y - T.bodyHalf.y), radius: T.ballContactRadius), "\(id) seat \(seat)")
                    // A body put there settles and stays.
                    var body = Body(feet: Vec2(feet.x, feet.y - 2))
                    drive(&body, in: world, steps: 20)
                    XCTAssertTrue(body.grounded, "\(id) seat \(seat)")
                    XCTAssertEqual(body.pos.x, feet.x, accuracy: 0.5, "\(id) seat \(seat)")
                    XCTAssertEqual(body.feetY, feet.y, accuracy: 0.5, "\(id) seat \(seat)")
                }
            }
        }
    }

    func testThePracticeMapHasABareFloorAndOnePieceOfEachClass() throws {
        let map = MapBuild.cached(.practice, mirror: false)
        XCTAssertEqual(DuelMaps.def(.practice).id, .practice)
        XCTAssertFalse(DuelMaps.all.contains { $0.id == .practice })
        for terrain in [TerrainClass.ledge, .tippable, .loose, .springy, .slippery, .crumbly, .steel] {
            XCTAssertGreaterThanOrEqual(map.classCounts[terrain, default: 0], 1, "\(terrain)")
        }
        // Nothing but floor between x 0 and 440.
        let world = World(map: map)
        XCTAssertTrue(world.clearSegment(Vec2(30, 320), Vec2(440, 320), radius: 10))
        XCTAssertTrue(world.clearSegment(Vec2(30, 200), Vec2(440, 200), radius: 10))
        XCTAssertFalse(world.clearSegment(Vec2(10, 320), Vec2(700, 320), radius: 5))
        // Every map id builds.
        for id in MapID.allCases { XCTAssertFalse(MapBuild.cached(id, mirror: false).boxes.isEmpty) }
    }

    func testEveryPieceKindHasASensibleSpec() throws {
        for kind in PieceKind.allCases {
            let spec = kind.spec
            switch spec.shape {
            case .box, .crumblyBox, .looseBox: XCTAssertTrue(spec.size.x > 0 && spec.size.y > 0, "\(kind)")
            case .ball, .dome, .looseBall: XCTAssertGreaterThan(spec.radius, 0, "\(kind)")
            case .tippable: XCTAssertTrue(spec.length > 0 && spec.maxTilt > 0 && spec.classes.contains(.tippable), "\(kind)")
            case .hobRing, .steamVent: XCTAssertTrue(spec.cycle > spec.lead + spec.on && spec.on > 0, "\(kind)")
            case .ladder: XCTAssertTrue(spec.length > 0 && spec.lift > 0, "\(kind)")
            case .slab, .plank, .crumblyPlank: break
            }
            if spec.classes.contains(.crumbly) { XCTAssertTrue(spec.hitPoints > 0 && spec.crumbs > 0, "\(kind)") }
            if spec.classes.contains(.loose) { XCTAssertTrue(spec.mass > 0 && spec.friction > 0, "\(kind)") }
        }
        XCTAssertEqual(PieceKind.sponge.spec.launch, 640)
        XCTAssertEqual(PieceKind.spatula.spec.launch, 600)
        XCTAssertEqual(PieceKind.spatula.spec.launchOut, 140)
        XCTAssertEqual(PieceKind.toast.spec.hitPoints, 3)
        XCTAssertEqual(PieceKind.sugarCubes.spec.hitPoints, 2)
        XCTAssertEqual(PieceKind.apple.spec.mass, 2)
        XCTAssertEqual(PieceKind.soap.spec.friction, T.soapFriction)
    }

    func testAForkLadderIsFourRungsAndAPlateSitsOnACup() throws {
        let world = flatRoom([.put(.forkLadder, 400, on: floorY), .put(.plateOnCup, 600, on: floorY)])
        XCTAssertEqual(world.map.planks.map(\.a.y), [floorY - 26, floorY - 52, floorY - 78, floorY - 104])
        XCTAssertEqual(world.map.planks[0].a.x, 386)
        XCTAssertEqual(world.map.planks[0].b.x, 414)
        XCTAssertTrue(world.map.plankClasses[0].contains(.steel))
        XCTAssertEqual(world.map.classCounts[.ledge], 2)                 // counted per piece, not per rung
        XCTAssertEqual(world.map.boxes[1], Box(min: Vec2(593, floorY - 24), max: Vec2(607, floorY)))
        XCTAssertEqual(world.plank(.dynamic(0)), Plank(a: Vec2(560, floorY - 26), b: Vec2(640, floorY - 26), canDrop: true))
    }

    func testGripFacesAreTallSidesAndOpenUndersides() throws {
        let world = flatRoom([.put(.jar, 300, on: floorY), .put(.butter, 500, on: floorY), .span(.shelf, 700, 800, floorY - 60),
                              .span(.shelf, 900, 1000, floorY - 20)])
        let faces = world.map.gripFaces
        XCTAssertEqual(faces.filter { $0.surface == .box(1) }.map(\.side), [.left, .right])     // jar, 48 tall
        XCTAssertTrue(faces.filter { $0.surface == .box(2) }.isEmpty)                            // butter, 14 tall
        XCTAssertEqual(faces.filter { $0.surface == .plank(0) }.map(\.side), [.under])
        XCTAssertTrue(faces.filter { $0.surface == .plank(1) }.isEmpty)                          // only 20 u of air below
        XCTAssertEqual(world.map.classCounts[.grip], faces.count)
    }

    // MARK: Collision queries

    func testSolidTouchAndResolve() throws {
        let world = flatRoom([.put(.jar, 400, on: floorY)])            // 384...416, top floorY - 48
        XCTAssertNil(world.solidTouch(center: Vec2(200, floorY - 14), half: T.bodyHalf))      // standing on the floor
        let inside = try XCTUnwrap(world.solidTouch(center: Vec2(380, floorY - 14), half: T.bodyHalf))
        XCTAssertEqual(inside.surface, .box(1))
        XCTAssertEqual(inside.normal, Vec2(-1, 0))
        XCTAssertEqual(inside.depth, 6, accuracy: 1e-9)
        var p = Vec2(380, floorY - 10)
        world.resolve(&p, half: T.bodyHalf)
        XCTAssertNil(world.solidTouch(center: p, half: T.bodyHalf))
        XCTAssertEqual(world.classes(of: .box(1)), [])
        XCTAssertEqual(world.box(.box(1))?.height, 48)
        XCTAssertFalse(world.exists(.dynamic(4)))
    }

    func testClearSegmentSeesBoxesPlanksAndBalls() throws {
        let world = flatRoom([.put(.jar, 400, on: floorY), .span(.shelf, 500, 600, floorY - 60), .put(.ladle, 700, on: floorY - 60)])
        XCTAssertFalse(world.clearSegment(Vec2(300, floorY - 20), Vec2(450, floorY - 20), radius: 5))
        XCTAssertTrue(world.clearSegment(Vec2(300, floorY - 70), Vec2(450, floorY - 70), radius: 5))
        XCTAssertFalse(world.clearSegment(Vec2(300, floorY - 51), Vec2(450, floorY - 51), radius: 5))     // grazes the jar's top
        XCTAssertFalse(world.clearSegment(Vec2(550, floorY - 20), Vec2(550, floorY - 100), radius: 5))    // up through the shelf
        XCTAssertTrue(world.clearSegment(Vec2(620, floorY - 20), Vec2(620, floorY - 100), radius: 5))
        XCTAssertFalse(world.clearSegment(Vec2(650, floorY - 60), Vec2(760, floorY - 60), radius: 5))     // the ladle
        XCTAssertTrue(world.clearSegment(Vec2(650, floorY - 90), Vec2(760, floorY - 90), radius: 5))
    }

    func testSurfacePointsRoundTrip() throws {
        let world = flatRoom([.put(.jar, 400, on: floorY), .put(.colander, 700, on: floorY)])
        let top = try XCTUnwrap(world.circleTouch(center: Vec2(410, floorY - 50), radius: 5))
        XCTAssertEqual(top.surface, .box(1))
        XCTAssertEqual(top.along, 26, accuracy: 1e-9)
        XCTAssertEqual(world.point(on: .box(1), along: top.along)?.point, Vec2(410, floorY - 48))
        XCTAssertEqual(world.point(on: .box(1), along: top.along)?.normal, Vec2(0, -1))
        let side = try XCTUnwrap(world.circleTouch(center: Vec2(419, floorY - 20), radius: 5))
        XCTAssertEqual(side.normal, Vec2(1, 0))
        XCTAssertEqual(world.point(on: .box(1), along: side.along)?.point, Vec2(416, floorY - 20))
        XCTAssertEqual(world.along(on: .box(1), x: 410), 26)
        let dome = try XCTUnwrap(world.circleTouch(center: Vec2(700, floorY - 31), radius: 5))
        XCTAssertEqual(dome.surface, .ball(0))
        XCTAssertEqual(dome.along, 0, accuracy: 1e-9)
        XCTAssertTrue(dome.classes.contains(.steel))
        let onDome = try XCTUnwrap(world.point(on: .ball(0), along: 28 * .pi / 2))
        XCTAssertTrue(onDome.point.isApproximatelyEqual(to: Vec2(728, floorY), tolerance: 1e-9))
    }

    // MARK: Tippables

    func testAPlateTurnsUnderOneBodyAndTwo() throws {
        var world = flatRoom([.put(.plateOnCup, 400, on: floorY)])
        let plate = SurfaceRef.dynamic(0)
        // One body half way out: half the full tilt, reached at 80 degrees a second.
        _ = world.advance(riders: [rider(0, x: 420, on: plate)], dt: dt)
        XCTAssertEqual(world.dyn.angle[0], 80 * degree * dt, accuracy: 1e-12)
        for _ in 0..<10 { _ = world.advance(riders: [rider(0, x: 420, on: plate)], dt: dt) }
        XCTAssertEqual(world.dyn.angle[0], 10 * degree, accuracy: 1e-9)
        let tipped = try XCTUnwrap(world.plank(plate))
        XCTAssertGreaterThan(tipped.b.y, tipped.a.y)                      // the loaded right end is lower
        XCTAssertEqual(tipped.angle, 10 * degree, accuracy: 1e-9)
        // A second body on the same side: full tilt, and no further.
        for _ in 0..<20 { _ = world.advance(riders: [rider(0, x: 420, on: plate), rider(1, x: 430, on: plate)], dt: dt) }
        XCTAssertEqual(world.dyn.angle[0], 20 * degree, accuracy: 1e-9)
        // Balanced: level again.
        for _ in 0..<30 { _ = world.advance(riders: [rider(0, x: 420, on: plate), rider(1, x: 380, on: plate)], dt: dt) }
        XCTAssertEqual(world.dyn.angle[0], 0, accuracy: 1e-9)
        // Weight counts, and the left side tilts the other way.
        for _ in 0..<30 { _ = world.advance(riders: [rider(0, x: 390, on: plate, weight: 2)], dt: dt) }
        XCTAssertEqual(world.dyn.angle[0], -10 * degree, accuracy: 1e-9)
        // Someone standing on the floor does not count.
        for _ in 0..<30 { _ = world.advance(riders: [rider(0, x: 420, on: .box(0))], dt: dt) }
        XCTAssertEqual(world.dyn.angle[0], 0, accuracy: 1e-9)
    }

    func testAPlateGoesBackToLevelAtFiftyDegreesASecond() throws {
        var world = flatRoom([.put(.plateOnCup, 400, on: floorY)])
        var d = world.dyn
        d.angle[0] = 10 * degree
        world.dyn = d
        for _ in 0..<3 { _ = world.advance(riders: [], dt: dt) }
        XCTAssertEqual(world.dyn.angle[0], 5 * degree, accuracy: 1e-9)
        for _ in 0..<10 { _ = world.advance(riders: [], dt: dt) }
        XCTAssertEqual(world.dyn.angle[0], 0, accuracy: 1e-12)
    }

    func testTheSpoonCatapultFormula() throws {
        XCTAssertEqual(World.catapultSpeed(landingSpeed: 250, landerWeight: 1, theirWeight: 1), 150 + 1.25 * 250)
        XCTAssertEqual(World.catapultSpeed(landingSpeed: 400, landerWeight: 2, theirWeight: 1), 760)       // capped
        XCTAssertEqual(World.catapultSpeed(landingSpeed: 400, landerWeight: 1, theirWeight: 2), 150 + 1.25 * 200)

        var world = flatRoom([.put(.spoonSeesaw, 400, on: floorY)])
        let spoon = SurfaceRef.dynamic(0)
        let riders = [rider(0, x: 430, on: spoon), rider(1, x: 370, on: spoon), rider(2, x: 440, on: spoon), rider(3, x: 380, on: spoon, weight: 2)]
        // Too soft a landing: nothing.
        XCTAssertTrue(world.landed(on: spoon, at: 430, speed: 240, weight: 1, seat: 0, riders: riders).launches.isEmpty)
        XCTAssertEqual(world.dyn.angle[0], 0)
        let events = world.landed(on: spoon, at: 430, speed: 400, weight: 1, seat: 0, riders: riders)
        // Only the far half is thrown: not the lander, not the body beside it.
        XCTAssertEqual(events.launches.map(\.seat), [1, 3])
        XCTAssertEqual(events.launches[0].velocity, Vec2(0, -(150 + 1.25 * 400)))
        XCTAssertEqual(events.launches[1].velocity, Vec2(0, -(150 + 1.25 * 400 / 2)))
        XCTAssertTrue(events.launches.allSatisfy { $0.catapult && $0.from == spoon })
        XCTAssertEqual(world.dyn.angle[0], 14 * degree, accuracy: 1e-12)                                   // slammed down on the landing side
        XCTAssertEqual(world.dyn.angularHold[0], T.joltHold)
        // Landing on a plate or the floor throws nobody.
        var plate = flatRoom([.put(.plateOnCup, 400, on: floorY)])
        XCTAssertTrue(plate.landed(on: .dynamic(0), at: 430, speed: 600, weight: 1, seat: 0, riders: [rider(1, x: 370, on: .dynamic(0))]).launches.isEmpty)
        XCTAssertTrue(plate.landed(on: .box(0), at: 430, speed: 600, weight: 1, seat: 0, riders: []).launches.isEmpty)
    }

    func testTheSpoonThrowsALooseBallOnItsFarHalf() throws {
        var world = flatRoom([.put(.spoonSeesaw, 400, on: floorY), .put(.tomato, 370, on: floorY - 12)])
        for _ in 0..<5 { _ = world.advance(riders: [], dt: dt) }
        XCTAssertGreaterThan(world.dyn.loosePos[1].y, floorY - 30)       // resting on the spoon
        XCTAssertLessThan(world.dyn.angle[0], 0)                          // and weighing its side down
        _ = world.landed(on: .dynamic(0), at: 440, speed: 400, weight: 1, seat: 0, riders: [])
        XCTAssertEqual(world.dyn.looseVel[1].y, -(150 + 1.25 * 400), accuracy: 1e-9)
    }

    func testAPotLidRattlesWhileItsSteamIsOn() throws {
        var world = room([.slab(0, floorY, 1200, 360), .put(.pot, 400, on: floorY), .put(.potLid, 400, on: floorY - 56),
                          .put(.steamVent, 400, on: floorY - 62)])
        XCTAssertEqual(world.map.dynamic[0].vent, 0)
        var seen: Set<Int> = []
        for step in 0..<180 {
            world.roundSteps = step
            _ = world.advance(riders: [], dt: dt)
            let angle = world.dyn.angle[0]
            XCTAssertLessThanOrEqual(abs(angle), 8 * degree + 1e-9)
            if world.hazardState(0) == .on, abs(angle) > 4 * degree { seen.insert(angle > 0 ? 1 : -1) }
        }
        XCTAssertEqual(seen, [1, -1])
        XCTAssertEqual(world.dyn.angle[0], 0, accuracy: 1e-9)             // settled once the steam stopped
    }

    // MARK: Loose pieces

    func testALooseBallRestsUntilAFighterWalksIntoIt() throws {
        var world = flatRoom([.put(.apple, 400, on: floorY)])
        for _ in 0..<10 { _ = world.advance(riders: [], dt: dt) }
        XCTAssertEqual(world.dyn.loosePos[0], Vec2(400, floorY - 17))
        XCTAssertEqual(world.dyn.looseVel[0], .zero)
        XCTAssertEqual(world.dyn.lastPushedBy[0], -1)
        // A fighter beside it walking toward it: it speeds up at 600 / mass toward 0.8 of their speed.
        let pusher = Rider(seat: 2, pos: Vec2(373, floorY - 14), support: .box(0), drive: 150)
        _ = world.advance(riders: [pusher], dt: dt)
        XCTAssertEqual(world.dyn.looseVel[0].x, 600 / 2 * dt - T.rollFriction * dt, accuracy: 1e-9)
        XCTAssertEqual(world.dyn.lastPushedBy[0], 2)
        var d = world.dyn
        d.looseVel[0].x = 119
        world.dyn = d
        _ = world.advance(riders: [Rider(seat: 2, pos: Vec2(world.dyn.loosePos[0].x - 27, floorY - 14), support: .box(0), drive: 150)], dt: dt)
        XCTAssertEqual(world.dyn.looseVel[0].x, 0.8 * 150 - T.rollFriction * dt, accuracy: 1e-9)
        // Walking away from it, or standing across the room, does nothing.
        var still = flatRoom([.put(.apple, 400, on: floorY)])
        _ = still.advance(riders: [Rider(seat: 0, pos: Vec2(373, floorY - 14), support: .box(0), drive: -150),
                                   Rider(seat: 1, pos: Vec2(200, floorY - 14), support: .box(0), drive: 150)], dt: dt)
        XCTAssertEqual(still.dyn.looseVel[0], .zero)
        XCTAssertEqual(still.dyn.lastPushedBy[0], -1)
    }

    func testARollingBallSlowsAtNinetyAndBouncesOffAWall() throws {
        var world = flatRoom([.put(.apple, 400, on: floorY), .put(.jar, 500, on: floorY)])
        var d = world.dyn
        d.looseVel[0] = Vec2(60, 0)
        world.dyn = d
        _ = world.advance(riders: [], dt: dt)
        XCTAssertEqual(world.dyn.looseVel[0].x, 60 - 90 * dt, accuracy: 1e-9)
        XCTAssertEqual(world.dyn.loosePos[0].y, floorY - 17, accuracy: 1e-9)
        d = world.dyn
        d.looseVel[0] = Vec2(400, 0)
        world.dyn = d
        for _ in 0..<12 { _ = world.advance(riders: [], dt: dt) }
        XCTAssertLessThan(world.dyn.looseVel[0].x, 0)                     // it came back off the jar
        XCTAssertLessThanOrEqual(world.dyn.loosePos[0].x, 484 - 17 + 1e-6)
        for _ in 0..<200 { _ = world.advance(riders: [], dt: dt) }
        XCTAssertEqual(world.dyn.looseVel[0], .zero)
    }

    func testAPeaPushesALoosePieceAndMarksWhoDidIt() throws {
        var world = flatRoom([.put(.apple, 400, on: floorY), .put(.soap, 600, on: floorY)])
        let touch = try XCTUnwrap(world.circleTouch(center: Vec2(380, floorY - 17), radius: T.shotRadius))
        XCTAssertEqual(touch.surface, .dynamic(0))
        XCTAssertTrue(touch.classes.contains(.loose))
        _ = world.peaJolt(touch, velocity: Vec2(400, -100), radius: 5, joltMul: 1, owner: 3)
        XCTAssertEqual(world.dyn.looseVel[0], Vec2(400, -100) * (0.3 / 2))
        XCTAssertEqual(world.dyn.lastPushedBy[0], 3)
        // A bigger, heavier-hitting pea from a Fruit Bowl owner on the soap (mass 1.5).
        let soap = try XCTUnwrap(world.circleTouch(center: Vec2(578, floorY - 8), radius: 7))
        XCTAssertEqual(soap.surface, .dynamic(1))
        XCTAssertTrue(soap.classes.contains(.slippery))
        _ = world.peaJolt(soap, velocity: Vec2(300, 0), radius: 7, joltMul: 1.5, owner: 1, pushMul: 2)
        XCTAssertEqual(world.dyn.looseVel[1].x, 300 * 0.3 * (7.0 / 5) * 1.5 * 2 / 1.5, accuracy: 1e-9)
        // The soap slides a long way: friction 60.
        _ = world.advance(riders: [], dt: dt)
        XCTAssertEqual(world.dyn.looseVel[1].x, 252 - T.soapFriction * dt, accuracy: 1e-9)
    }

    func testALoosePieceFallsOffAndComesBackAfterFourSeconds() throws {
        var world = room([.slab(0, floorY, 300, 360), .put(.apple, 260, on: floorY)])
        var d = world.dyn
        d.looseVel[0] = Vec2(300, 0)
        d.lastPushedBy[0] = 1
        world.dyn = d
        var fellAt: Int?
        for step in 0..<200 where fellAt == nil {
            if world.advance(riders: [], dt: dt).fell == [0] { fellAt = step }
        }
        XCTAssertNotNil(fellAt)
        XCTAssertEqual(world.dyn.looseGone[0], T.looseReturn)
        XCTAssertNil(world.ball(.dynamic(0)))                             // gone: nothing to hit or stand on
        XCTAssertFalse(world.exists(.dynamic(0)))
        var returned = 0
        for step in 1...125 where returned == 0 {
            if world.advance(riders: [], dt: dt).returned == [0] { returned = step }
        }
        XCTAssertEqual(returned, 120)
        XCTAssertEqual(world.dyn.loosePos[0], world.map.dynamic[0].home)
        XCTAssertEqual(world.dyn.looseVel[0], .zero)
        XCTAssertEqual(world.dyn.lastPushedBy[0], -1)
        XCTAssertNotNil(world.ball(.dynamic(0)))
    }

    func testAnAppleRollsOffItsShelfWhenHit() throws {
        var world = World(map: MapBuild.cached(.tableEdge, mirror: false))
        for _ in 0..<30 { _ = world.advance(riders: [], dt: dt) }
        XCTAssertEqual(world.dyn.loosePos[3], Vec2(450, 197))            // it sits on the wall shelf
        let touch = try XCTUnwrap(world.circleTouch(center: Vec2(470, 197), radius: 5))
        _ = world.peaJolt(touch, velocity: Vec2(-500, 0), radius: 5, joltMul: 1, owner: 0)
        for _ in 0..<60 { _ = world.advance(riders: [], dt: dt) }
        XCTAssertLessThan(world.dyn.loosePos[3].x, 420)                  // past the end of the shelf
        XCTAssertGreaterThan(world.dyn.loosePos[3].y, 250)               // and down onto the table or the bridge
    }

    func testStandingOnABallRollsItOutFromUnderYou() throws {
        var world = flatRoom([.put(.apple, 400, on: floorY)])
        // ax = -30 x offset / mass, less the rolling friction. Within 6 u of the middle of an apple it stays put.
        _ = world.advance(riders: [rider(0, x: 410, on: .dynamic(0))], dt: dt)
        XCTAssertEqual(world.dyn.looseVel[0].x, -30 * 10 / 2 * dt + T.rollFriction * dt, accuracy: 1e-9)
        XCTAssertLessThan(world.dyn.looseVel[0].x, 0)
        var steady = flatRoom([.put(.apple, 400, on: floorY)])
        for _ in 0..<30 { _ = steady.advance(riders: [rider(0, x: 395, on: .dynamic(0))], dt: dt) }
        XCTAssertEqual(steady.dyn.loosePos[0].x, 400)
    }

    func testAPerkTomatoIsALooseBallAndABoardIsALedge() throws {
        var world = flatRoom()
        world.objects = [WorldObject(kind: .perkTomato, owner: 1, pos: Vec2(400, floorY - 40), life: 10, data: 1, serial: 7),
                         WorldObject(kind: .board, owner: 0, pos: Vec2(700, floorY - 50), life: 6, serial: 8),
                         WorldObject(kind: .whirlpool, owner: 0, pos: Vec2(900, floorY - 50), life: 3, serial: 9)]
        XCTAssertEqual(world.ball(.loose(7))?.radius, 12)
        XCTAssertEqual(world.plank(.object(8)), Plank(a: Vec2(670, floorY - 50), b: Vec2(730, floorY - 50), canDrop: true))
        XCTAssertEqual(world.classes(of: .object(8)), .ledge)
        XCTAssertFalse(world.exists(.object(9)))
        for _ in 0..<30 { _ = world.advance(riders: [], dt: dt) }
        XCTAssertEqual(world.objects[0].pos.y, floorY - 12, accuracy: 1e-6)          // it fell and rests on the floor
        // A fighter lands on the board; a pea hits the tomato.
        var body = Body(feet: Vec2(700, floorY - 90))
        let results = drive(&body, in: world, steps: 20)
        XCTAssertEqual(results[try XCTUnwrap(results.first(.landed))].landedOn, .object(8))
        let touch = try XCTUnwrap(world.circleTouch(center: Vec2(385, floorY - 12), radius: 5))
        XCTAssertEqual(touch.surface, .loose(7))
        _ = world.peaJolt(touch, velocity: Vec2(200, 0), radius: 5, joltMul: 1, owner: 3)
        XCTAssertEqual(world.objects[0].vel.x, 60, accuracy: 1e-9)
        XCTAssertEqual(world.objects[0].data, 3)
        // An object whose life has run out is not there.
        world.objects[1].life = 0
        XCTAssertNil(world.plank(.object(8)))
    }

    // MARK: Crumbly pieces

    func testACrackerTakesThreePeasAndDropsThreeCrumbs() throws {
        var world = flatRoom([.span(.cracker, 400, 456, floorY - 40)])
        let touch = try XCTUnwrap(world.circleTouch(center: Vec2(430, floorY - 44), radius: 5))
        XCTAssertEqual(touch.surface, .dynamic(0))
        XCTAssertTrue(touch.classes.contains(.crumbly))
        world.addPatch(on: .dynamic(0), x: 20, traits: .slick, owner: 0, life: 5)
        XCTAssertTrue(world.peaJolt(touch, velocity: Vec2(0, 200), radius: 5, joltMul: 1, owner: 0).broken.isEmpty)
        XCTAssertEqual(world.dyn.hitPoints[0], 2)
        XCTAssertTrue(world.peaJolt(touch, velocity: Vec2(0, 200), radius: 5, joltMul: 1, owner: 0).crumbs.isEmpty)
        let last = world.peaJolt(touch, velocity: Vec2(0, 200), radius: 5, joltMul: 1, owner: 0)
        XCTAssertEqual(last.broken, [0])
        XCTAssertEqual(last.crumbs.count, 3)
        XCTAssertTrue(last.crumbs.allSatisfy { $0.x > 400 && $0.x < 456 })
        XCTAssertEqual(Set(last.crumbs.map(\.x)).count, 3)
        // Gone for the round: nothing to touch, and its splats went with it.
        XCTAssertNil(world.circleTouch(center: Vec2(430, floorY - 44), radius: 5))
        XCTAssertFalse(world.exists(.dynamic(0)))
        XCTAssertTrue(world.patches.isEmpty)
        XCTAssertTrue(world.peaJolt(touch, velocity: Vec2(0, 200), radius: 5, joltMul: 1, owner: 0).broken.isEmpty)
    }

    func testCrumbCatcherShattersCrumblyTerrainInOneHitWithTwoExtraCrumbs() throws {
        var world = flatRoom([.put(.toast, 400, on: floorY)])
        let touch = try XCTUnwrap(world.circleTouch(center: Vec2(400, floorY - 43), radius: 5))
        let events = world.peaJolt(touch, velocity: Vec2(0, 200), radius: 5, joltMul: 1, owner: 0, shatter: true, extraCrumbs: 2)
        XCTAssertEqual(events.broken, [0])
        XCTAssertEqual(events.crumbs.count, 5)
        XCTAssertNil(world.box(.dynamic(0)))
    }

    func testStandingOnACrackerWearsItOutAndSugarCubesDoNotMind() throws {
        var world = flatRoom([.span(.cracker, 400, 456, floorY - 40), .put(.sugarCubes, 600, on: floorY)])
        let onCracker = [rider(0, x: 430, on: .dynamic(0))]
        for _ in 0..<14 { _ = world.advance(riders: onCracker, dt: dt) }
        XCTAssertEqual(world.dyn.hitPoints[0], 3)
        _ = world.advance(riders: onCracker, dt: dt)                      // 0.5 s
        XCTAssertEqual(world.dyn.hitPoints[0], 2)
        var broke: Int?
        for step in 16...60 where broke == nil {
            if world.advance(riders: onCracker, dt: dt).broken == [0] { broke = step }
        }
        XCTAssertEqual(broke, 45)                                         // 1.5 s of standing
        // Time off it does not count.
        var rested = flatRoom([.span(.cracker, 400, 456, floorY - 40)])
        for _ in 0..<10 { _ = rested.advance(riders: onCracker, dt: dt) }
        for _ in 0..<100 { _ = rested.advance(riders: [], dt: dt) }
        XCTAssertEqual(rested.dyn.hitPoints[0], 3)
        for _ in 0..<5 { _ = rested.advance(riders: onCracker, dt: dt) }
        XCTAssertEqual(rested.dyn.hitPoints[0], 2)
        // A crumbly Box is only broken by peas and jolts.
        for _ in 0..<120 { _ = world.advance(riders: [rider(0, x: 600, on: .dynamic(1))], dt: dt) }
        XCTAssertEqual(world.dyn.hitPoints[1], 2)
    }

    // MARK: Hazards

    func testHobRingsCycleFromTheirPhase() throws {
        let world = room([.slab(0, floorY, 1200, 360), .span(.hobRing, 100, 200, floorY, phase: 0),
                          .span(.hobRing, 500, 600, floorY, phase: 6)])
        let first = world.map.hazards[0], second = world.map.hazards[1]
        // 12 s: 2 s warming, 4 s hot, 6 s off.
        XCTAssertEqual(first.state(roundSteps: 0), .warming)
        XCTAssertEqual(first.state(roundSteps: 59), .warming)
        XCTAssertEqual(first.state(roundSteps: 60), .on)
        XCTAssertEqual(first.state(roundSteps: 179), .on)
        XCTAssertEqual(first.state(roundSteps: 180), .off)
        XCTAssertEqual(first.state(roundSteps: 359), .off)
        XCTAssertEqual(first.state(roundSteps: 360), .warming)
        XCTAssertEqual(first.state(roundSteps: 360 * 7 + 100), .on)
        // The second ring is half a cycle on: the two take turns and are never hot together.
        XCTAssertEqual(second.state(roundSteps: 0), .off)
        XCTAssertEqual(second.state(roundSteps: 180), .warming)
        XCTAssertEqual(second.state(roundSteps: 240), .on)
        for step in 0..<720 {
            XCTAssertFalse(first.state(roundSteps: step) == .on && second.state(roundSteps: step) == .on)
        }
        XCTAssertEqual(world.map.classCounts[.hot], 2)
    }

    func testAHotRingBurnsWhoeverStandsOnItOrOnThePanOverIt() throws {
        var world = room([.slab(0, floorY, 1200, 360), .span(.hobRing, 150, 250, floorY), .put(.pan, 200, on: floorY),
                          .put(.jar, 400, on: floorY)])
        XCTAssertEqual(Set(world.map.hazards[0].surfaces), [.box(0), .box(1)])
        world.roundSteps = 30                                             // warming: a glow, harmless
        XCTAssertFalse(world.isHot(.box(1), at: 200))
        world.roundSteps = 90
        XCTAssertEqual(world.hazardState(0), .on)
        XCTAssertTrue(world.isHot(.box(1), at: 200))                      // on the pan
        XCTAssertTrue(world.isHot(.box(0), at: 152))                      // on the cooker top inside the ring
        XCTAssertFalse(world.isHot(.box(0), at: 300))                     // outside the ring
        XCTAssertFalse(world.isHot(.box(2), at: 200))                     // some other piece
        XCTAssertFalse(world.isHot(nil, at: 200))
        world.roundSteps = 200
        XCTAssertFalse(world.isHot(.box(1), at: 200))
        // The numbers the simulation applies while it is hot.
        XCTAssertEqual(T.hobDamage, 12)
        XCTAssertEqual(T.hobHopSpeed, 260)
        XCTAssertEqual(T.hobHopEvery, 0.5)
    }

    func testSteamLiftsAndBurnsInsideItsColumnWhileItIsOn() throws {
        var world = room([.slab(0, floorY, 1200, 360), .put(.steamVent, 400, on: floorY, phase: 2)])
        let vent = world.map.hazards[0]
        XCTAssertEqual(vent.x0, 386)
        XCTAssertEqual(vent.x1, 414)
        XCTAssertEqual(vent.y0, floorY - 150)
        // 6 s: 0.6 s wisps, 2 s on, 3.4 s off; phase 2 puts round start inside the on time.
        XCTAssertEqual(vent.state(roundSteps: 0), .on)
        XCTAssertEqual(vent.state(roundSteps: 17), .on)
        XCTAssertEqual(vent.state(roundSteps: 18), .off)
        XCTAssertEqual(vent.state(roundSteps: 120), .warming)
        XCTAssertEqual(vent.state(roundSteps: 138), .on)
        XCTAssertEqual(world.hazardLift(at: Vec2(400, floorY - 14)), 2600)
        XCTAssertEqual(world.hazardBurn(at: Vec2(400, floorY - 14)), 8)
        XCTAssertEqual(world.hazardLift(at: Vec2(400, floorY - 149)), 2600)
        XCTAssertEqual(world.hazardLift(at: Vec2(400, floorY - 151)), 0)
        XCTAssertEqual(world.hazardLift(at: Vec2(416, floorY - 14)), 0)
        world.roundSteps = 60
        XCTAssertEqual(world.hazardLift(at: Vec2(400, floorY - 14)), 0)
        XCTAssertEqual(world.hazardBurn(at: Vec2(400, floorY - 14)), 0)
        world.roundSteps = 125                                            // wisps warn but do nothing
        XCTAssertEqual(world.hazardLift(at: Vec2(400, floorY - 14)), 0)
    }

    // MARK: Patches

    func testPatchCapsAndRefresh() throws {
        var world = flatRoom()
        // Six per owner: the owner's oldest goes first.
        for k in 0..<7 { XCTAssertNotNil(world.addPatch(on: .box(0), x: 100 + Double(k) * 30, traits: .slick, owner: 0, life: 7)) }
        XCTAssertEqual(world.patches.count, 6)
        XCTAssertEqual(world.patches.map(\.x).min(), 130)
        // Within 10 u of one of the same owner's on the same surface: that one is refreshed, traits added.
        world.patches[2].life = 1
        let index = world.addPatch(on: .box(0), x: 198, traits: [.slick, .hot], owner: 0, life: 7)
        XCTAssertEqual(world.patches.count, 6)
        XCTAssertEqual(index, 2)
        XCTAssertEqual(world.patches[2].x, 190)
        XCTAssertEqual(world.patches[2].life, 7)
        XCTAssertEqual(world.patches[2].traits, [.slick, .hot])
        // 11 u away is a new one; so is the same spot for another owner, or on another surface.
        world.addPatch(on: .box(0), x: 291, traits: .slick, owner: 0, life: 7)
        XCTAssertEqual(world.patches.count, 6)
        XCTAssertFalse(world.patches.contains { $0.x == 130 })
        world.addPatch(on: .box(0), x: 291, traits: .slick, owner: 1, life: 7)
        XCTAssertEqual(world.patches.count, 7)
        // Sixteen in the world: with four busy owners the newcomer's own oldest goes, or the world's oldest.
        for k in 1..<6 { world.addPatch(on: .box(0), x: 291 + Double(k) * 30, traits: .slick, owner: 1, life: 7) }
        for k in 0..<4 { world.addPatch(on: .box(0), x: 600 + Double(k) * 30, traits: .slick, owner: 2, life: 7) }
        XCTAssertEqual(world.patches.count, 16)
        let oldest = world.patches[0]
        world.addPatch(on: .box(0), x: 900, traits: .slick, owner: 3, life: 7)
        XCTAssertEqual(world.patches.count, 16)
        XCTAssertFalse(world.patches.contains(oldest))
        XCTAssertEqual(world.patches.last?.owner, 3)
        world.addPatch(on: .box(0), x: 950, traits: .slick, owner: 3, life: 7)
        XCTAssertEqual(world.patches.count, 16)
        XCTAssertEqual(world.patches.filter { $0.owner == 3 }.count, 1)   // at the world cap its own older one goes
        XCTAssertNil(world.addPatch(on: .box(0), x: .nan, traits: .slick, owner: 0, life: 7))
        XCTAssertNil(world.addPatch(on: .box(0), x: 10, traits: .slick, owner: 0, life: 0))
        XCTAssertEqual(world.patches[0].halfWidth, 14)
    }

    func testPatchesDryOutAndRideMovingPieces() throws {
        var world = flatRoom([.put(.plateOnCup, 400, on: floorY)])
        world.addPatch(on: .box(0), x: 100, traits: .slick, owner: 0, life: 0.1)
        world.addPatch(on: .dynamic(0), x: 70, traits: .slick, owner: 0, life: 7)
        for _ in 0..<3 { world.agePatches(dt: dt) }
        XCTAssertEqual(world.patches.count, 1)
        XCTAssertEqual(world.patches[0].life, 7 - 3 * dt, accuracy: 1e-9)
        let level = try XCTUnwrap(world.point(on: .dynamic(0), along: 70))
        XCTAssertEqual(level.point, Vec2(430, floorY - 26))
        var d = world.dyn
        d.angle[0] = 20 * degree
        world.dyn = d
        let tipped = try XCTUnwrap(world.point(on: .dynamic(0), along: 70))
        XCTAssertGreaterThan(tipped.point.y, level.point.y + 8)
        XCTAssertEqual(world.patches(under: .dynamic(0), at: tipped.point.x), [0])
        XCTAssertEqual(world.patches(under: .dynamic(0), at: 365), [])
        let data = try JSONEncoder().encode(world.patches)
        XCTAssertEqual(try JSONDecoder().decode([Patch].self, from: data), world.patches)
    }

    func testTheTractionTable() throws {
        var world = flatRoom([.put(.butter, 900, on: floorY)])
        let floor = SurfaceRef.box(0)
        func footing(at x: Double, seat: Int = 0, on surface: SurfaceRef? = .box(0), immune: Bool = false) -> Footing {
            world.footing(for: surface, at: x, seat: seat, slipImmune: immune)
        }
        XCTAssertEqual(footing(at: 50), Footing())
        XCTAssertEqual(footing(at: 50, on: nil), Footing())
        // Slippery terrain.
        let butter = footing(at: 900, on: .box(1))
        XCTAssertEqual(butter.accel, 0.25)
        XCTAssertEqual(butter.friction, 0.10)
        XCTAssertTrue(butter.classes.contains(.slippery))
        // A rival's plain splat; your own does nothing to you.
        world.addPatch(on: floor, x: 100, traits: .slick, owner: 1, life: 7)
        XCTAssertEqual(footing(at: 110).accel, 0.60)
        XCTAssertEqual(footing(at: 110).friction, 0.40)
        XCTAssertEqual(footing(at: 110).run, 1)
        XCTAssertEqual(footing(at: 110, seat: 1), Footing())
        XCTAssertEqual(footing(at: 115), Footing())                       // past its 14 u half width
        // A rival's butter patch.
        world.addPatch(on: floor, x: 200, traits: [.slick, .butter], owner: 1, life: 7)
        XCTAssertEqual(footing(at: 200).accel, 0.20)
        XCTAssertEqual(footing(at: 200).friction, 0.08)
        // A rival's syrup; two copies slow more.
        let syrup = try XCTUnwrap(world.addPatch(on: floor, x: 300, traits: .sticky, owner: 1, life: 7))
        XCTAssertEqual(footing(at: 300).run, 0.5)
        XCTAssertEqual(footing(at: 300).jump, 0.7)
        XCTAssertEqual(footing(at: 300).accel, 1)
        world.patches[syrup].stacks = 2
        XCTAssertEqual(footing(at: 300).run, 0.4)
        // Your own jelly; a rival gets nothing from it.
        world.addPatch(on: floor, x: 400, traits: [.slick, .bouncy], owner: 0, life: 7)
        XCTAssertEqual(footing(at: 400).jump, 1.3)
        XCTAssertEqual(footing(at: 400).accel, 1)
        XCTAssertEqual(footing(at: 400, seat: 2).jump, 1)
        XCTAssertEqual(footing(at: 400, seat: 2).accel, 0.60)
        // Several sources multiply: two rivals' splats, and a splat on slippery terrain.
        world.addPatch(on: floor, x: 500, traits: .slick, owner: 1, life: 7)
        world.addPatch(on: floor, x: 505, traits: [.slick, .sticky], owner: 2, life: 7)
        XCTAssertEqual(footing(at: 502).accel, 0.36, accuracy: 1e-12)
        XCTAssertEqual(footing(at: 502).friction, 0.16, accuracy: 1e-12)
        XCTAssertEqual(footing(at: 502).run, 0.5)
        world.addPatch(on: .box(1), x: 23, traits: .slick, owner: 1, life: 7)
        XCTAssertEqual(footing(at: 900, on: .box(1)).accel, 0.15, accuracy: 1e-12)
        // Butter Slide ignores every kind of slipperiness but still sticks in syrup.
        XCTAssertEqual(footing(at: 900, on: .box(1), immune: true).accel, 1)
        XCTAssertEqual(footing(at: 200, immune: true).friction, 1)
        XCTAssertEqual(footing(at: 502, immune: true).accel, 1)
        XCTAssertEqual(footing(at: 502, immune: true).run, 0.5)
    }

    func testARivalsSplatMakesTheFloorSlickToRunOn() throws {
        var world = flatRoom()
        world.addPatch(on: .box(0), x: 300, traits: .slick, owner: 1, life: 7)
        var mine = standing(world, x: 300), theirs = standing(world, x: 300)
        var owner = MoveParams()
        owner.seat = 1
        _ = Movement.step(&mine, input: DuelInput(mx: 1), params: MoveParams(), world: world, dt: dt)
        _ = Movement.step(&theirs, input: DuelInput(mx: 1), params: owner, world: world, dt: dt)
        XCTAssertEqual(mine.vel.x, T.groundAccel * 0.6 * dt, accuracy: 1e-9)
        XCTAssertEqual(theirs.vel.x, T.groundAccel * dt, accuracy: 1e-9)
        // Jelly: the owner jumps 30% faster off it.
        world.addPatch(on: .box(0), x: 600, traits: .bouncy, owner: 1, life: 7)
        var jumper = standing(world, x: 600, params: owner)
        _ = Movement.step(&jumper, input: DuelInput(jumpHeld: true, jumps: 1), params: owner, world: world, dt: dt)
        XCTAssertEqual(jumper.vel.y, -T.jumpSpeed * 1.3 + T.gravity * dt, accuracy: 1e-9)
    }

    // MARK: Crumbs

    func testCrumbsDropUntilTheyRestAndAreEatenOnTouch() throws {
        let world = flatRoom([.span(.shelf, 500, 600, floorY - 60)])
        var crumb = Vec2(300, floorY - 80)
        let next = world.crumbAfterStep(crumb, dt: dt)
        XCTAssertEqual(next.y - crumb.y, T.crumbFallSpeed * dt, accuracy: 1e-9)
        for _ in 0..<30 { crumb = world.crumbAfterStep(crumb, dt: dt) }
        XCTAssertEqual(crumb, Vec2(300, floorY - T.crumbRadius))
        var onShelf = Vec2(550, floorY - 100)
        for _ in 0..<30 { onShelf = world.crumbAfterStep(onShelf, dt: dt) }
        XCTAssertEqual(onShelf.y, floorY - 60 - T.crumbRadius, accuracy: 1e-9)
        // Past the end of everything it keeps falling.
        var lost = Vec2(1300, floorY)
        for _ in 0..<30 { lost = world.crumbAfterStep(lost, dt: dt) }
        XCTAssertGreaterThan(lost.y, floorY + 200)

        let body = Vec2(320, floorY - 14)
        XCTAssertFalse(World.crumbTouches(crumb, body: body))             // 20 u away: 10 + 5 does not reach
        XCTAssertTrue(World.crumbTouches(crumb, body: Vec2(314, floorY - 14)))
        XCTAssertTrue(World.crumbTouches(Vec2(314, floorY - 30), body: Vec2(314, floorY - 14)))
        XCTAssertFalse(World.crumbTouches(Vec2(314, floorY - 40), body: Vec2(314, floorY - 14)))
        XCTAssertEqual(T.crumbPeas, 1)
        XCTAssertEqual(T.crumbHealth, 4)
        XCTAssertEqual(T.maxCrumbs, 8)
        XCTAssertEqual(T.crumbLife, 12)
    }

    // MARK: Jolts

    func testAJoltSnapsATippableTowardItsSideAndThrowsTheFarHalf() throws {
        var world = flatRoom([.put(.plateOnCup, 400, on: floorY)])
        let plate = SurfaceRef.dynamic(0)
        let riders = [rider(0, x: 375, on: plate), rider(1, x: 425, on: plate)]
        // Strength 1 from the right: half tilt toward the right, held 0.3 s, nobody thrown.
        var events = world.jolt(at: Vec2(430, floorY), radius: 60, strength: 1, owner: 0, riders: riders)
        XCTAssertTrue(events.launches.isEmpty)
        XCTAssertEqual(world.dyn.angle[0], 10 * degree, accuracy: 1e-12)
        XCTAssertEqual(world.dyn.angularHold[0], 0.3)
        for _ in 0..<9 { _ = world.advance(riders: [], dt: dt) }
        XCTAssertEqual(world.dyn.angle[0], 10 * degree, accuracy: 1e-12)  // still held
        for _ in 0..<3 { _ = world.advance(riders: [], dt: dt) }
        XCTAssertLessThan(world.dyn.angle[0], 10 * degree)                // then it settles
        // Strength 2 from the left: full tilt that way and the right half is thrown at 300.
        world.roundSteps += 1
        events = world.jolt(at: Vec2(370, floorY), radius: 60, strength: 2, owner: 0, riders: riders)
        XCTAssertEqual(world.dyn.angle[0], -20 * degree, accuracy: 1e-12)
        XCTAssertEqual(events.launches.map(\.seat), [1])
        XCTAssertEqual(events.launches[0].velocity, Vec2(0, -300))
        XCTAssertFalse(events.launches[0].catapult)
        // Strength 4 does not tilt past the limit.
        world.roundSteps += 1
        _ = world.jolt(at: Vec2(370, floorY), radius: 60, strength: 4, owner: 0, riders: [])
        XCTAssertEqual(world.dyn.angle[0], -20 * degree, accuracy: 1e-12)
        // Out of range: nothing.
        var far = flatRoom([.put(.plateOnCup, 400, on: floorY)])
        XCTAssertTrue(far.jolt(at: Vec2(600, floorY), radius: 90, strength: 2, owner: 0, riders: riders).launches.isEmpty)
        XCTAssertEqual(far.dyn.angle[0], 0)
    }

    func testAJoltOnTheSpoonUsesTheCatapultFormula() throws {
        var world = flatRoom([.put(.spoonSeesaw, 400, on: floorY)])
        let riders = [rider(1, x: 430, on: .dynamic(0)), rider(2, x: 440, on: .dynamic(0), weight: 2)]
        let events = world.jolt(at: Vec2(360, floorY - 12), radius: 90, strength: 2, owner: 0, riders: riders)
        // As a landing at 300 * strength / 2 by a body of weight 1.
        XCTAssertEqual(events.launches.map(\.velocity.y), [-(150 + 1.25 * 300), -(150 + 1.25 * 300 / 2)])
        XCTAssertTrue(events.launches.allSatisfy(\.catapult))
        XCTAssertEqual(world.dyn.angle[0], -14 * degree, accuracy: 1e-12)
    }

    func testAJoltPushesLoosePiecesAwayAndCracksCrumblyOnes() throws {
        var world = flatRoom([.put(.apple, 400, on: floorY), .put(.tomato, 470, on: floorY), .put(.toast, 340, on: floorY),
                              .span(.cracker, 500, 556, floorY - 40)])
        world.objects = [WorldObject(kind: .perkTomato, owner: 2, pos: Vec2(380, floorY - 12), life: 10, data: 2, serial: 1)]
        var events = world.jolt(at: Vec2(430, floorY - 17), radius: 90, strength: 2, owner: 3)
        // 200 * strength / mass, straight away from the jolt.
        XCTAssertEqual(world.dyn.looseVel[0].x, -200, accuracy: 1e-9)     // apple, mass 2, to the left
        XCTAssertEqual(world.dyn.looseVel[0].y, 0, accuracy: 1e-9)
        XCTAssertGreaterThan(world.dyn.looseVel[1].x, 380)                // tomato, mass 1, to the right
        XCTAssertEqual(world.dyn.looseVel[1].length, 400, accuracy: 1e-9)
        XCTAssertEqual(world.dyn.lastPushedBy[0], 3)
        XCTAssertEqual(world.dyn.lastPushedBy[1], 3)
        XCTAssertEqual(world.objects[0].vel.length, 400, accuracy: 1e-9)  // the perk tomato too
        XCTAssertEqual(world.objects[0].data, 3)
        // Crumbly pieces lose floor(strength) hit points.
        XCTAssertEqual(world.dyn.hitPoints[2], 1)                         // toast, 3 - 2
        XCTAssertEqual(world.dyn.hitPoints[3], 1)                         // cracker, 3 - 2
        XCTAssertTrue(events.broken.isEmpty)
        // One jolt per piece per step: a second one in the same step does nothing.
        let velocity = world.dyn.looseVel[0]
        events = world.jolt(at: Vec2(430, floorY - 17), radius: 200, strength: 3, owner: 1)
        XCTAssertEqual(world.dyn.looseVel[0], velocity)
        XCTAssertEqual(world.dyn.hitPoints[2], 1)
        XCTAssertTrue(events.broken.isEmpty)
        // The next step: strength below 1 moves fruit but does not crack anything; strength 1 takes one.
        world.roundSteps += 1
        _ = world.jolt(at: Vec2(340, floorY - 20), radius: 30, strength: 0.5, owner: 1)
        XCTAssertEqual(world.dyn.hitPoints[2], 1)
        world.roundSteps += 1
        events = world.jolt(at: Vec2(340, floorY - 20), radius: 30, strength: 1.9, owner: 1)
        XCTAssertEqual(events.broken, [2])
        XCTAssertEqual(events.crumbs.count, 3)
        XCTAssertEqual(world.dyn.hitPoints[2], 0)
        XCTAssertEqual(world.dyn.hitPoints[3], 1)                         // the cracker was out of range
        // Nothing happens at zero strength or to pieces that are gone.
        world.roundSteps += 1
        XCTAssertEqual(world.jolt(at: Vec2(340, floorY - 20), radius: 300, strength: 0, owner: 1), WorldEvents())
        XCTAssertTrue(world.jolt(at: Vec2(340, floorY - 20), radius: 30, strength: 5, owner: 1).broken.isEmpty)
    }

    func testAPeaNudgesATippableTowardTheSideItHit() throws {
        var world = flatRoom([.put(.plateOnCup, 400, on: floorY)])
        let right = try XCTUnwrap(world.circleTouch(center: Vec2(430, floorY - 30), radius: 5))
        XCTAssertEqual(right.surface, .dynamic(0))
        _ = world.peaJolt(right, velocity: Vec2(0, 300), radius: 5, joltMul: 1, owner: 0)
        XCTAssertEqual(world.dyn.angle[0], 2 * degree, accuracy: 1e-12)   // 4 degrees x strength 0.5
        _ = world.peaJolt(right, velocity: Vec2(0, 300), radius: 5, joltMul: 3, owner: 0)
        XCTAssertEqual(world.dyn.angle[0], 8 * degree, accuracy: 1e-12)
        for _ in 0..<10 { _ = world.peaJolt(right, velocity: Vec2(0, 300), radius: 5, joltMul: 3, owner: 0) }
        XCTAssertEqual(world.dyn.angle[0], 20 * degree, accuracy: 1e-12)  // never past the limit
        // A pea on the floor jolts nothing.
        let floor = try XCTUnwrap(world.circleTouch(center: Vec2(100, floorY - 3), radius: 5))
        let before = world.dyn
        XCTAssertEqual(world.peaJolt(floor, velocity: Vec2(0, 300), radius: 5, joltMul: 1, owner: 0), WorldEvents())
        XCTAssertEqual(world.dyn, before)
    }

    // MARK: Tuning

    func testOfferWeightsAddUpAndInputStalenessIsKept() throws {
        XCTAssertEqual(PerkDuel.OfferTuning.base.count, 6)
        for row in PerkDuel.OfferTuning.base {
            XCTAssertEqual(row.count, 4)
            XCTAssertEqual(row.reduce(0, +), 100)
        }
        XCTAssertEqual(PerkDuel.OfferTuning.base[0], [70, 30, 0, 0])
        XCTAssertEqual(T.winsToTake(players: 2), 5)
        XCTAssertEqual(T.winsToTake(players: 4), 4)
        XCTAssertFalse(T.isStale(seq: 0, last: 500))
        XCTAssertTrue(T.isStale(seq: 480, last: 500))
        XCTAssertFalse(T.isStale(seq: 3, last: 500))                      // the phone restarted its numbering
        XCTAssertFalse(T.isStale(seq: 501, last: 500))
        XCTAssertEqual(PerkDuel.info.id, "splat-pack")
        XCTAssertEqual(PerkDuel.info.tickRate, 30)
    }

    func testInputCodableUsesShortKeys() throws {
        let input = DuelInput(mx: 0.5, my: -1, jumpHeld: true, jumps: 3, dodges: 2, aim: Vec2(0.6, -0.8), fire: true, tap: 4,
                              aiming: true, shots: 2, shotAim: Vec2(-0.3, 0.4))
        let data = try JSONEncoder().encode(input)
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys
        XCTAssertEqual(Set(keys), ["x", "y", "j", "J", "d", "u", "v", "f", "t", "a", "s", "p", "q"])
        XCTAssertTrue(keys.allSatisfy { $0.count == 1 }, "inputs go 30 times a second: keys stay one letter")
        XCTAssertEqual(try JSONDecoder().decode(DuelInput.self, from: data), input)
        XCTAssertEqual(DuelInput.idle.aim, .zero)
    }
}
