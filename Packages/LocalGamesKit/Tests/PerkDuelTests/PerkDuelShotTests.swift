import XCTest
import RealtimeKit
@testable import PerkDuel

/// Pea flight: range, bounces, free reflections, the contact cap, the arc solver and the trace.
final class PerkDuelShotTests: XCTestCase {
    private let empty = room([])

    /// Flies a pea in open air from the origin until it comes back down to its launch height.
    private func range(angleUp degrees: Double, power: Double = 1) -> (distance: Double, time: Double) {
        var pos = Vec2.zero
        var vel = Vec2(angle: -degrees * .pi / 180, length: T.shotSpeed * power)
        var steps = 0
        while true {
            let before = pos
            Ballistics.step(&pos, &vel, gravity: T.shotGravity, dt: dt)
            steps += 1
            if pos.y >= 0 {
                let share = before.y / (before.y - pos.y)
                return (before.x + (pos.x - before.x) * share, (Double(steps - 1) + share) * dt)
            }
        }
    }

    func testAFortyFiveDegreeFlickLandsThreeEightySixAway() throws {
        let flight = range(angleUp: 45)
        XCTAssertEqual(flight.distance, 386, accuracy: 6)
        XCTAssertEqual(flight.time, 1.05, accuracy: 0.04)
        XCTAssertEqual(range(angleUp: 15).distance, 200, accuracy: 10)
    }

    func testPowerScalesTheRange() throws {
        let full = range(angleUp: 45).distance
        let weak = range(angleUp: 45, power: T.minPower).distance
        XCTAssertEqual(weak / full, T.minPower * T.minPower, accuracy: 0.02)
        XCTAssertLessThan(range(angleUp: 45, power: 0.75).distance, full)
        XCTAssertGreaterThan(range(angleUp: 45, power: 0.75).distance, weak)
    }

    func testALevelFlickFromAStandingFigureHitsTheFloorAboutOneHundredAway() throws {
        let world = flatRoom()
        let muzzle = Ballistics.muzzle(pos: Vec2(300, floorY - T.bodyHalf.y), aim: Vec2(1, 0))
        XCTAssertEqual(muzzle, Vec2(316, floorY - 18))
        let trace = Ballistics.trace(from: muzzle, velocity: Vec2(T.shotSpeed, 0), gravity: T.shotGravity, radius: T.shotRadius,
                                     world: world, bounces: 0, restitution: T.restitution, maxTime: 2)
        let hit = try XCTUnwrap(trace.hit)
        XCTAssertEqual(hit.surface, .box(0))
        XCTAssertEqual(hit.point.x - 300, 100, accuracy: 25)
    }

    func testOneBounceThenSplat() throws {
        let world = flatRoom()
        var pos = Vec2(300, floorY - 60), vel = Vec2(200, 0)
        var bouncesLeft = T.baseBounces
        var contacts: [Touch] = []
        var flying = true
        var steps = 0
        while flying, steps < 200 {
            flying = Ballistics.fly(&pos, &vel, gravity: T.shotGravity, radius: T.shotRadius, world: world, dt: dt) { _, v, touch in
                contacts.append(touch)
                guard bouncesLeft > 0 else { return false }
                bouncesLeft -= 1
                v = Ballistics.reflect(v, normal: touch.normal, restitution: T.restitution, tangentKeep: T.bounceTangentKeep)
                return true
            }
            steps += 1
        }
        XCTAssertFalse(flying)
        XCTAssertEqual(contacts.count, 2)
        XCTAssertEqual(contacts[0].surface, .box(0))
        XCTAssertEqual(contacts[0].normal, Vec2(0, -1))
        XCTAssertGreaterThan(contacts[1].point.x, contacts[0].point.x + 20)
        // The pea rests on the surface where it stopped, not inside it.
        XCTAssertEqual(pos.y, floorY - T.shotRadius, accuracy: 1e-6)
        // The same flight through `trace`.
        let trace = Ballistics.trace(from: Vec2(300, floorY - 60), velocity: Vec2(200, 0), gravity: T.shotGravity,
                                     radius: T.shotRadius, world: world, bounces: 1, restitution: T.restitution, maxTime: 5)
        XCTAssertEqual(trace.points.last!.x, pos.x, accuracy: 1e-9)
        XCTAssertEqual(trace.hit?.surface, .box(0))
        XCTAssertEqual(trace.time, Double(steps) * dt, accuracy: 1e-9)
    }

    func testRestitutionKeepsSixtyPercentAcrossAndNinetyAlong() throws {
        let v = Ballistics.reflect(Vec2(100, 300), normal: Vec2(0, -1), restitution: T.restitution, tangentKeep: T.bounceTangentKeep)
        XCTAssertEqual(v.x, 90, accuracy: 1e-9)
        XCTAssertEqual(v.y, -180, accuracy: 1e-9)
        // Off a wall.
        let w = Ballistics.reflect(Vec2(-200, 50), normal: Vec2(1, 0), restitution: 0.9, tangentKeep: 1)
        XCTAssertEqual(w.x, 180, accuracy: 1e-9)
        XCTAssertEqual(w.y, 50, accuracy: 1e-9)
        // In flight: the speed just after the first floor contact.
        let world = flatRoom()
        var pos = Vec2(300, floorY - 40), vel = Vec2(0, 200)
        var before = 0.0, after = 0.0
        for _ in 0..<30 where after == 0 {
            Ballistics.fly(&pos, &vel, gravity: T.shotGravity, radius: T.shotRadius, world: world, dt: dt) { _, v, touch in
                before = v.y
                v = Ballistics.reflect(v, normal: touch.normal, restitution: T.restitution, tangentKeep: T.bounceTangentKeep)
                after = v.y
                return true
            }
        }
        XCTAssertGreaterThan(before, 200)
        XCTAssertEqual(after, -before * T.restitution, accuracy: 1e-9)
    }

    func testSteelAndSpringyReflectForFree() throws {
        XCTAssertEqual(Ballistics.freeRestitution(.steel), 0.9)
        XCTAssertEqual(Ballistics.freeRestitution([.springy, .ledge]), 1.0)
        XCTAssertEqual(Ballistics.freeRestitution([.springy, .steel]), 1.0)
        XCTAssertNil(Ballistics.freeRestitution([.ledge, .crumbly, .slippery]))

        // No bounces to spend: on a plain floor the pea stops at once, on a pan or a sponge it comes back up.
        func drop(on pieces: [Placement]) -> ArcTrace {
            Ballistics.trace(from: Vec2(400, floorY - 80), velocity: Vec2(0, 100), gravity: T.shotGravity, radius: T.shotRadius,
                             world: flatRoom(pieces), bounces: 0, restitution: T.restitution, maxTime: 0.8, sample: dt)
        }
        let plain = drop(on: [])
        XCTAssertEqual(plain.hit?.surface, .box(0))
        XCTAssertLessThan(plain.time, 0.5)
        for piece in [Placement.put(.pan, 400, on: floorY), .put(.sponge, 400, on: floorY)] {
            let trace = drop(on: [piece])
            XCTAssertNil(trace.hit, "\(piece.kind)")
            XCTAssertEqual(trace.time, 0.8, accuracy: dt)
            let lowest = trace.points.map(\.y).max()!
            XCTAssertEqual(lowest, floorY - 18 - T.shotRadius, accuracy: 4, "\(piece.kind)")
            XCTAssertLessThan(trace.points.last!.y, lowest - 10, "\(piece.kind) sent it back up")
        }
    }

    func testABouncyPatchReflectsForFreeToo() throws {
        var world = flatRoom()
        XCTAssertNotNil(world.addPatch(on: .box(0), x: 400, traits: [.slick, .bouncy], owner: 0, life: 5))
        let on = try XCTUnwrap(world.circleTouch(center: Vec2(405, floorY - 3), radius: T.shotRadius))
        XCTAssertTrue(on.classes.contains(.springy))
        let off = try XCTUnwrap(world.circleTouch(center: Vec2(440, floorY - 3), radius: T.shotRadius))
        XCTAssertFalse(off.classes.contains(.springy))
    }

    func testEightContactsEndAPeaBetweenTwoSteelWalls() throws {
        // Two pots facing each other, no gravity, no bounces to spend.
        let world = room([.slab(0, floorY, 1200, 360), .put(.pot, 300, on: floorY), .put(.pot, 500, on: floorY)])
        let trace = Ballistics.trace(from: Vec2(400, floorY - 28), velocity: Vec2(500, 0), gravity: 0, radius: T.shotRadius,
                                     world: world, bounces: 0, restitution: T.restitution, maxTime: 60)
        XCTAssertNotNil(trace.hit)
        XCTAssertLessThan(trace.time, 5)
        // Count them with the host's primitive.
        var pos = Vec2(400, floorY - 28), vel = Vec2(500, 0)
        var contacts = 0
        for _ in 0..<200 where contacts < T.maxContacts {
            Ballistics.fly(&pos, &vel, gravity: 0, radius: T.shotRadius, world: world, dt: dt) { _, v, touch in
                XCTAssertTrue(touch.classes.contains(.steel))
                contacts += 1
                v = Ballistics.reflect(v, normal: touch.normal, restitution: T.steelRestitution, tangentKeep: 1)
                return contacts < T.maxContacts
            }
        }
        XCTAssertEqual(contacts, T.maxContacts)
        XCTAssertEqual(abs(vel.x), 500 * pow(T.steelRestitution, Double(T.maxContacts)), accuracy: 1e-6)
    }

    func testATraceInOpenAirEndsAtItsTimeLimit() throws {
        let trace = Ballistics.trace(from: Vec2(100, 100), velocity: Vec2(100, -300), gravity: T.shotGravity, radius: T.shotRadius,
                                     world: empty, bounces: 1, restitution: T.restitution, maxTime: T.shotLife)
        XCTAssertNil(trace.hit)
        XCTAssertNil(trace.hitsSeat)
        XCTAssertEqual(trace.time, T.shotLife, accuracy: 1e-9)
        // One point at the start, then one every 0.05 s.
        XCTAssertEqual(trace.points.count, 1 + Int((T.shotLife / 0.05).rounded()))
        XCTAssertEqual(trace.points[0], Vec2(100, 100))
        XCTAssertEqual(trace.points[1].x, 105, accuracy: 1e-6)
    }

    func testAPeaHitsAPlankFromBelowAndFromAbove() throws {
        let world = flatRoom([.span(.shelf, 350, 450, floorY - 100)])
        let up = Ballistics.trace(from: Vec2(400, floorY - 30), velocity: Vec2(0, -400), gravity: T.shotGravity, radius: T.shotRadius,
                                  world: world, bounces: 0, restitution: T.restitution, maxTime: 1)
        let below = try XCTUnwrap(up.hit)
        XCTAssertEqual(below.surface, .plank(0))
        XCTAssertGreaterThan(below.normal.y, 0.9)
        XCTAssertTrue(below.classes.contains(.ledge))
        let downward = Ballistics.trace(from: Vec2(400, floorY - 160), velocity: Vec2(0, 100), gravity: T.shotGravity,
                                        radius: T.shotRadius, world: world, bounces: 0, restitution: T.restitution, maxTime: 1)
        let above = try XCTUnwrap(downward.hit)
        XCTAssertEqual(above.surface, .plank(0))
        XCTAssertLessThan(above.normal.y, -0.9)
        XCTAssertEqual(above.along, 50, accuracy: 1e-6)
    }

    func testAFastPeaDoesNotPassThroughAThinWallOrAPlank() throws {
        let world = flatRoom([.put(.uprightPlate, 500, on: floorY), .span(.shelf, 600, 700, floorY - 60)])
        for offset in stride(from: 0.0, to: 30, by: 3.1) {
            let side = Ballistics.trace(from: Vec2(300 + offset, floorY - 30), velocity: Vec2(T.maxShotSpeed, 0), gravity: 0,
                                        radius: 3, world: world, bounces: 0, restitution: 0.6, maxTime: 1)
            XCTAssertEqual(side.hit?.surface, .box(1), "offset \(offset)")
            let up = Ballistics.trace(from: Vec2(650, floorY - 10 - offset), velocity: Vec2(0, -T.maxShotSpeed), gravity: 0,
                                      radius: 3, world: world, bounces: 0, restitution: 0.6, maxTime: 1)
            XCTAssertEqual(up.hit?.surface, .plank(0), "offset \(offset)")
        }
    }

    func testSolveAnglesPassThroughTheTarget() throws {
        let from = Vec2(200, 300)
        let far = [Vec2(450, 300), Vec2(470, 250), Vec2(330, 380), Vec2(60, 250), Vec2(-50, 330), Vec2(260, 180), Vec2(200, 200)]
        let near = [Vec2(380, 300), Vec2(330, 240), Vec2(300, 380), Vec2(60, 290), Vec2(240, 220)]
        for power in [1.0, 0.75] {
            let speed = T.shotSpeed * power
            for target in power == 1 ? far : near {
                guard let angles = Ballistics.solve(from: from, to: target, speed: speed, gravity: T.shotGravity) else {
                    XCTFail("no arc to \(target) at power \(power)")
                    continue
                }
                XCTAssertLessThanOrEqual(sin(angles.high), sin(angles.low) + 1e-9, "the high arc points further up")
                for angle in [angles.low, angles.high] {
                    var pos = from, vel = Vec2(angle: angle, length: speed)
                    var nearest = Double.infinity
                    for _ in 0..<150 {
                        let before = pos
                        Ballistics.step(&pos, &vel, gravity: T.shotGravity, dt: dt)
                        nearest = min(nearest, Collision.distanceToSegment(target, before, pos))
                    }
                    XCTAssertLessThanOrEqual(nearest, 4, "to \(target) at \(angle) rad, power \(power)")
                }
            }
        }
    }

    func testSolveKnowsWhatIsOutOfRange() throws {
        XCTAssertNil(Ballistics.solve(from: .zero, to: Vec2(500, 0), speed: T.shotSpeed, gravity: T.shotGravity))
        XCTAssertNil(Ballistics.solve(from: .zero, to: Vec2(0, -250), speed: T.shotSpeed, gravity: T.shotGravity))
        XCTAssertNotNil(Ballistics.solve(from: .zero, to: Vec2(380, 0), speed: T.shotSpeed, gravity: T.shotGravity))
        XCTAssertNil(Ballistics.solve(from: .zero, to: Vec2(.nan, 0), speed: T.shotSpeed, gravity: T.shotGravity))
        // Level shot to the right: the low arc points right and a little up, the high arc steeply up.
        let angles = try XCTUnwrap(Ballistics.solve(from: .zero, to: Vec2(200, 0), speed: T.shotSpeed, gravity: T.shotGravity))
        XCTAssertLessThan(angles.low, 0)
        XCTAssertGreaterThan(angles.low, -.pi / 4)
        XCTAssertLessThan(angles.high, -.pi / 4)
        // To the left the angles point left.
        let left = try XCTUnwrap(Ballistics.solve(from: .zero, to: Vec2(-200, 0), speed: T.shotSpeed, gravity: T.shotGravity))
        XCTAssertLessThan(cos(left.low), 0)
    }

    func testTraceEqualsTheSimulatedFlightStepForStep() throws {
        let world = World(map: MapBuild.cached(.tableEdge, mirror: false))
        let starts: [(Vec2, Vec2)] = [
            (Vec2(200, 300), Vec2(360, -360)), (Vec2(600, 300), Vec2(-420, -250)), (Vec2(380, 270), Vec2(150, -480)),
            (Vec2(480, 190), Vec2(300, 60)), (Vec2(130, 310), Vec2(500, -20)),
        ]
        for (from, velocity) in starts {
            let bounces = 2
            let trace = Ballistics.trace(from: from, velocity: velocity, gravity: T.shotGravity, radius: T.shotRadius, world: world,
                                         bounces: bounces, restitution: T.restitution, maxTime: T.shotLife, sample: dt)
            var pos = from, vel = velocity
            var left = bounces, contacts = 0
            var expected = [from]
            var flying = true
            var steps = 0
            while flying, steps < Int((T.shotLife / dt).rounded(.up)) {
                flying = Ballistics.fly(&pos, &vel, gravity: T.shotGravity, radius: T.shotRadius, world: world, dt: dt) { _, v, touch in
                    contacts += 1
                    if let free = Ballistics.freeRestitution(touch.classes) {
                        v = Ballistics.reflect(v, normal: touch.normal, restitution: free, tangentKeep: 1)
                    } else if left > 0 {
                        left -= 1
                        v = Ballistics.reflect(v, normal: touch.normal, restitution: T.restitution, tangentKeep: T.bounceTangentKeep)
                    } else {
                        return false
                    }
                    return contacts < T.maxContacts
                }
                steps += 1
                expected.append(pos)
            }
            XCTAssertEqual(trace.points.count, expected.count, "from \(from)")
            for (a, b) in zip(trace.points, expected) {
                XCTAssertTrue(a.isApproximatelyEqual(to: b, tolerance: 1e-9), "from \(from): \(a) vs \(b)")
            }
            XCTAssertEqual(trace.time, Double(steps) * dt, accuracy: 1e-9)
        }
    }

    func testTraceStopsAtATarget() throws {
        let trace = Ballistics.trace(from: Vec2(100, 100), velocity: Vec2(400, 0), gravity: 0, radius: T.shotRadius, world: empty,
                                     bounces: 1, restitution: 0.6, maxTime: 2,
                                     targets: [(seat: 2, center: Vec2(600, 104), radius: T.hurtRadius), (seat: 1, center: Vec2(300, 110), radius: T.hurtRadius)])
        XCTAssertEqual(trace.hitsSeat, 1)
        XCTAssertNil(trace.hit)
        XCTAssertEqual(trace.points.last!.x, 300, accuracy: T.hurtRadius + T.shotRadius + T.shotSubStep)
        // A graze outside the hurt circle misses.
        let miss = Ballistics.trace(from: Vec2(100, 100), velocity: Vec2(400, 0), gravity: 0, radius: T.shotRadius, world: empty,
                                    bounces: 1, restitution: 0.6, maxTime: 2, targets: [(seat: 1, center: Vec2(300, 117), radius: T.hurtRadius)])
        XCTAssertNil(miss.hitsSeat)
    }

    func testAdvanceFliesAPeaForwardAsTheHostWould() throws {
        let world = flatRoom()
        let start = Vec2(300, floorY - 80), velocity = Vec2(240, -60)
        var pos = start, vel = velocity
        for _ in 0..<6 { Ballistics.step(&pos, &vel, gravity: T.shotGravity, dt: dt) }
        let ahead = Ballistics.advance(pos: start, vel: velocity, gravity: T.shotGravity, radius: T.shotRadius, world: world, by: 0.2)
        XCTAssertTrue(ahead.pos.isApproximatelyEqual(to: pos, tolerance: 1e-9))
        XCTAssertTrue(ahead.vel.isApproximatelyEqual(to: vel, tolerance: 1e-9))
        // Part steps land between whole ones, and nothing moves for no lead.
        let part = Ballistics.advance(pos: start, vel: velocity, gravity: T.shotGravity, radius: T.shotRadius, world: world, by: 0.215)
        XCTAssertGreaterThan(part.pos.x, ahead.pos.x)
        XCTAssertLessThan(part.pos.x, ahead.pos.x + 240 * dt)
        XCTAssertEqual(Ballistics.advance(pos: start, vel: velocity, gravity: T.shotGravity, radius: T.shotRadius, world: world, by: 0).pos, start)
        // Across a bounce it stays above the floor.
        let later = Ballistics.advance(pos: start, vel: velocity, gravity: T.shotGravity, radius: T.shotRadius, world: world, by: 0.3 + 0.4)
        XCTAssertLessThanOrEqual(later.pos.y, floorY - T.shotRadius + 1e-6)
    }

    func testSubStepsAreAtMostSixUnits() throws {
        XCTAssertEqual(Ballistics.parts(for: Vec2(100, 0), dt: dt), 1)
        XCTAssertEqual(Ballistics.parts(for: Vec2(T.shotSpeed, 0), dt: dt), 3)
        XCTAssertEqual(Ballistics.parts(for: Vec2(0, T.maxShotSpeed), dt: dt), 5)
    }

    func testShotAndSurfaceCodableRoundTrip() throws {
        var shot = Shot(id: 7, owner: 2, pos: Vec2(10, 20), vel: Vec2(300, -40))
        XCTAssertEqual(shot.damage, 18)
        XCTAssertEqual(shot.bouncesLeft, 1)
        XCTAssertEqual(shot.gravity, T.shotGravity)
        XCTAssertEqual(shot.patchTraits, [.slick])
        shot.stuckTo = .dynamic(3)
        shot.patchTraits = [.slick, .hot]
        shot.hit = [1]
        let data = try JSONEncoder().encode(shot)
        XCTAssertEqual(try JSONDecoder().decode(Shot.self, from: data), shot)

        let refs: [SurfaceRef] = [.box(0), .box(12), .plank(3), .dynamic(5), .object(999), .loose(41), .ball(2)]
        XCTAssertEqual(refs.map(\.code), [0, 12, 1003, 2005, 3999, 4041, 5002])
        for ref in refs {
            XCTAssertEqual(SurfaceRef(code: ref.code), ref)
            let encoded = try JSONEncoder().encode([ref])
            XCTAssertEqual(String(data: encoded, encoding: .utf8), "[\(ref.code)]")
            XCTAssertEqual(try JSONDecoder().decode([SurfaceRef].self, from: encoded), [ref])
        }
        XCTAssertNil(SurfaceRef(code: 9000))
        XCTAssertThrowsError(try JSONDecoder().decode([SurfaceRef].self, from: Data("[-4]".utf8)))
    }
}
