import XCTest
@testable import RealtimeKit

final class CircleCollisionTests: XCTestCase {
    func testSeparatedTouchingOverlapping() {
        XCTAssertNil(Collision.circleCircle(Vec2(0, 0), 1, Vec2(2.01, 0), 1), "separated")

        let touching = Collision.circleCircle(Vec2(0, 0), 1, Vec2(2, 0), 1)
        XCTAssertNotNil(touching, "touching counts")
        XCTAssertEqual(touching?.depth, 0)
        XCTAssertEqual(touching?.normal, .unitX)
        XCTAssertEqual(touching?.point, Vec2(1, 0))

        let overlap = Collision.circleCircle(Vec2(0, 0), 2, Vec2(0, 3), 1.5)!
        XCTAssertEqual(overlap.depth, 0.5, accuracy: 1e-12)
        assertVec(overlap.normal, .unitY, "normal points from A to B")
        assertVec(overlap.point, Vec2(0, 1.75))

        let diagonal = Collision.circleCircle(Vec2(1, 1), 1, Vec2(2, 2), 1)!
        XCTAssertEqual(diagonal.normal.length, 1, accuracy: 1e-12)
        XCTAssertEqual(diagonal.depth, 2 - 2.0.squareRoot(), accuracy: 1e-12)
    }

    func testCoincidentCentresUseDeterministicNormal() {
        let c = Collision.circleCircle(Vec2(5, 5), 1, Vec2(5, 5), 2)!
        XCTAssertEqual(c.normal, .unitX)
        XCTAssertEqual(c.depth, 3)
    }

    func testResolveCirclesEqualMasses() {
        var a = Vec2(0, 0), b = Vec2(1, 0)
        let contact = Collision.resolveCircles(&a, radiusA: 1, &b, radiusB: 1)
        XCTAssertEqual(contact?.depth ?? 0, 1, accuracy: 1e-12)
        assertVec(a, Vec2(-0.5, 0))
        assertVec(b, Vec2(1.5, 0))
        XCTAssertEqual(a.distance(to: b), 2, accuracy: 1e-12, "exactly touching afterwards")
        XCTAssertEqual(Collision.circleCircle(a, 1, b, 1)?.depth ?? 0, 0, accuracy: 1e-12)
    }

    func testResolveCirclesMassWeighting() {
        var light = Vec2(0, 0), heavy = Vec2(0, 1)
        Collision.resolveCircles(&light, radiusA: 1, massA: 1, &heavy, radiusB: 1, massB: 3)
        // Depth 1 split by inverse mass: light moves 3/4, heavy 1/4.
        assertVec(light, Vec2(0, -0.75))
        assertVec(heavy, Vec2(0, 1.25))

        var mover = Vec2(0, 0), wall = Vec2(1, 0)
        Collision.resolveCircles(&mover, radiusA: 1, &wall, radiusB: 1, massB: .infinity)
        assertVec(mover, Vec2(-1, 0), "all correction goes to the movable body")
        XCTAssertEqual(wall, Vec2(1, 0))

        var s1 = Vec2(0, 0), s2 = Vec2(1, 0)
        let c = Collision.resolveCircles(&s1, radiusA: 1, massA: .infinity, &s2, radiusB: 1, massB: 0)
        XCTAssertNotNil(c, "still reports the contact")
        XCTAssertEqual([s1, s2], [Vec2(0, 0), Vec2(1, 0)], "two immovable bodies stay put")

        var far1 = Vec2(0, 0), far2 = Vec2(10, 0)
        XCTAssertNil(Collision.resolveCircles(&far1, radiusA: 1, &far2, radiusB: 1))
        XCTAssertEqual([far1, far2], [Vec2(0, 0), Vec2(10, 0)])
    }

    func testBounce() {
        let n = Vec2.unitY // surface normal pointing toward the mover
        assertVec(Collision.bounce(velocity: Vec2(3, -4), normal: n, restitution: 1), Vec2(3, 4))
        assertVec(Collision.bounce(velocity: Vec2(3, -4), normal: n, restitution: 0), Vec2(3, 0), "slides along the wall")
        assertVec(Collision.bounce(velocity: Vec2(3, -4), normal: n, restitution: 0.5), Vec2(3, 2))
        XCTAssertEqual(Collision.bounce(velocity: Vec2(3, 4), normal: n), Vec2(3, 4), "already leaving")
    }
}

final class SegmentCollisionTests: XCTestCase {
    let a = Vec2(0, 0), b = Vec2(10, 0)

    func testClosestPointOnSegment() {
        let mid = Collision.closestPointOnSegment(Vec2(4, 3), a, b)
        XCTAssertEqual(mid.point, Vec2(4, 0))
        XCTAssertEqual(mid.t, 0.4, accuracy: 1e-12)
        let before = Collision.closestPointOnSegment(Vec2(-5, 2), a, b)
        XCTAssertEqual(before.point, a)
        XCTAssertEqual(before.t, 0)
        let after = Collision.closestPointOnSegment(Vec2(15, -2), a, b)
        XCTAssertEqual(after.point, b)
        XCTAssertEqual(after.t, 1)
        let degenerate = Collision.closestPointOnSegment(Vec2(3, 4), a, a)
        XCTAssertEqual(degenerate.point, a)
        XCTAssertEqual(Collision.distanceToSegment(Vec2(13, 4), a, b), 5, accuracy: 1e-12)
    }

    func testCircleSegmentMiddle() {
        XCTAssertNil(Collision.circleSegment(center: Vec2(5, 2.5), radius: 2, a, b), "separated")
        let touching = Collision.circleSegment(center: Vec2(5, 2), radius: 2, a, b)!
        XCTAssertEqual(touching.depth, 0)
        let c = Collision.circleSegment(center: Vec2(5, -1.5), radius: 2, a, b)!
        XCTAssertEqual(c.depth, 0.5, accuracy: 1e-12)
        assertVec(c.normal, Vec2(0, -1), "pushes the circle away from the wall, toward its own side")
        XCTAssertEqual(c.point, Vec2(5, 0))
    }

    func testCircleSegmentEndpoints() {
        // Beyond the end: nearest point is the endpoint and the normal is radial from it.
        let c = Collision.circleSegment(center: Vec2(11, 1), radius: 2, a, b)!
        XCTAssertEqual(c.point, b)
        assertVec(c.normal, Vec2(1, 1).normalized)
        XCTAssertEqual(c.depth, 2 - 2.0.squareRoot(), accuracy: 1e-12)
        XCTAssertNil(Collision.circleSegment(center: Vec2(12.1, 0), radius: 2, a, b), "just past the end cap")
        XCTAssertNotNil(Collision.circleSegment(center: Vec2(-2, 0), radius: 2, a, b), "touching the start cap")
    }

    func testCircleCentredOnSegmentGetsPerpendicularNormal() {
        let c = Collision.circleSegment(center: Vec2(5, 0), radius: 1, a, b)!
        XCTAssertEqual(c.depth, 1)
        assertVec(c.normal, .unitY)
        let point = Collision.circleSegment(center: Vec2(1, 1), radius: 1, Vec2(1, 1), Vec2(1, 1))!
        XCTAssertEqual(point.normal, .unitX, "degenerate segment and centre on it")
    }

    func testSegmentIntersection() {
        assertVec(Collision.segmentIntersection(Vec2(0, 0), Vec2(10, 10), Vec2(0, 10), Vec2(10, 0))!, Vec2(5, 5))
        XCTAssertNil(Collision.segmentIntersection(Vec2(0, 0), Vec2(1, 1), Vec2(0, 10), Vec2(10, 0)), "would cross if longer")
        XCTAssertNil(Collision.segmentIntersection(Vec2(0, 0), Vec2(10, 0), Vec2(0, 1), Vec2(10, 1)), "parallel")
        assertVec(Collision.segmentIntersection(Vec2(0, 0), Vec2(10, 0), Vec2(10, -5), Vec2(10, 5))!, Vec2(10, 0),
                  "endpoint touches count")
    }
}

final class PolygonAndAABBTests: XCTestCase {
    func testPointInConvexAndConcavePolygons() {
        let square = [Vec2(0, 0), Vec2(10, 0), Vec2(10, 10), Vec2(0, 10)]
        XCTAssertTrue(Collision.pointInPolygon(Vec2(5, 5), square))
        XCTAssertFalse(Collision.pointInPolygon(Vec2(15, 5), square))
        XCTAssertFalse(Collision.pointInPolygon(Vec2(-0.01, 5), square))
        XCTAssertTrue(Collision.pointInPolygon(Vec2(5, 5), square.reversed()), "winding does not matter")

        // A "U": the notch between the arms is outside.
        let u = [Vec2(0, 0), Vec2(3, 0), Vec2(3, 7), Vec2(7, 7), Vec2(7, 0), Vec2(10, 0),
                 Vec2(10, 10), Vec2(0, 10)]
        XCTAssertTrue(Collision.pointInPolygon(Vec2(1.5, 2), u))
        XCTAssertTrue(Collision.pointInPolygon(Vec2(8.5, 2), u))
        XCTAssertTrue(Collision.pointInPolygon(Vec2(5, 9), u))
        XCTAssertFalse(Collision.pointInPolygon(Vec2(5, 2), u))
        // Ray from a point level with vertices must not double-count them.
        XCTAssertTrue(Collision.pointInPolygon(Vec2(1, 7), u))
        XCTAssertFalse(Collision.pointInPolygon(Vec2(5, 7 - 1e-9), u))

        XCTAssertFalse(Collision.pointInPolygon(Vec2(0, 0), [Vec2(0, 0), Vec2(1, 1)]), "not a polygon")
    }

    func testEvenOddRuleOnSelfIntersectingStar() {
        // Pentagram drawn by joining every second vertex of a regular pentagon.
        let outer = (0..<5).map { Vec2(angle: -Double.pi / 2 + Double($0) * 2 * .pi / 5, length: 10) }
        let star = [outer[0], outer[2], outer[4], outer[1], outer[3]]
        XCTAssertFalse(Collision.pointInPolygon(.zero, star), "the pentagon in the middle is crossed twice: outside")
        let tip = outer[0] * 0.8
        XCTAssertTrue(Collision.pointInPolygon(tip, star), "the star's points are inside")
        XCTAssertFalse(Collision.pointInPolygon(Vec2(20, 0), star))
    }

    func testAABBBasics() {
        let box = AABB(min: Vec2(10, 10), max: Vec2(0, 0))
        XCTAssertEqual(box.min, Vec2(0, 0), "corners are sorted")
        XCTAssertEqual(box.max, Vec2(10, 10))
        XCTAssertEqual(box.width, 10)
        XCTAssertEqual(box.height, 10)
        XCTAssertEqual(box.size, Vec2(10, 10))
        XCTAssertEqual(box.center, Vec2(5, 5))
        XCTAssertEqual(AABB(center: Vec2(5, 5), halfSize: Vec2(-5, 5)), box)
        XCTAssertEqual(AABB(containing: [Vec2(3, 9), Vec2(-1, 2), Vec2(4, 4)]), AABB(min: Vec2(-1, 2), max: Vec2(4, 9)))
        XCTAssertNil(AABB(containing: []))
        XCTAssertEqual(try TestJSON.roundTrip(box), box)
    }

    func testAABBContainsAndIntersects() {
        let box = AABB(min: .zero, max: Vec2(10, 10))
        XCTAssertTrue(box.contains(Vec2(5, 5)))
        XCTAssertTrue(box.contains(Vec2(10, 0)), "edges are inside")
        XCTAssertFalse(box.contains(Vec2(10.001, 5)))
        XCTAssertTrue(box.contains(AABB(min: Vec2(1, 1), max: Vec2(10, 9))))
        XCTAssertFalse(box.contains(AABB(min: Vec2(1, 1), max: Vec2(11, 9))))

        XCTAssertTrue(box.intersects(AABB(min: Vec2(5, 5), max: Vec2(15, 15))), "overlapping")
        XCTAssertTrue(box.intersects(AABB(min: Vec2(10, 0), max: Vec2(20, 10))), "touching edges")
        XCTAssertTrue(box.intersects(AABB(min: Vec2(2, 2), max: Vec2(3, 3))), "contained")
        XCTAssertFalse(box.intersects(AABB(min: Vec2(10.5, 0), max: Vec2(20, 10))), "separated on x")
        XCTAssertFalse(box.intersects(AABB(min: Vec2(0, -5), max: Vec2(10, -0.1))), "separated on y")

        XCTAssertTrue(box.intersects(circleCenter: Vec2(12, 5), radius: 2), "touching circle")
        XCTAssertFalse(box.intersects(circleCenter: Vec2(12, 12), radius: 2.8), "corner gap: 2.83 > 2.8")
        XCTAssertTrue(box.intersects(circleCenter: Vec2(12, 12), radius: 2.9))
        XCTAssertEqual(box.clamp(Vec2(-3, 4)), Vec2(0, 4))
        XCTAssertEqual(box.clamp(Vec2(5, 5)), Vec2(5, 5))
    }

    func testAABBExpandAndUnion() {
        let box = AABB(min: .zero, max: Vec2(10, 4))
        XCTAssertEqual(box.expanded(by: 1), AABB(min: Vec2(-1, -1), max: Vec2(11, 5)))
        XCTAssertEqual(box.expanded(by: -3), AABB(min: Vec2(3, 2), max: Vec2(7, 2)), "never inverts")
        XCTAssertEqual(box.union(AABB(min: Vec2(-5, 1), max: Vec2(2, 8))), AABB(min: Vec2(-5, 0), max: Vec2(10, 8)))
    }

    func testContactCodable() throws {
        let c = Contact(normal: .unitY, depth: 0.5, point: Vec2(1, 2))
        XCTAssertEqual(try TestJSON.roundTrip(c), c)
    }
}
