import XCTest
@testable import RealtimeKit

final class PolylineTests: XCTestCase {
    let square = [Vec2(0, 0), Vec2(100, 0), Vec2(100, 100), Vec2(0, 100)]

    func testLengthsAndSegments() {
        let closed = Polyline(square, closed: true)
        XCTAssertEqual(closed.length, 400)
        XCTAssertEqual(closed.segmentCount, 4)
        XCTAssertEqual(closed.segment(3).a, Vec2(0, 100))
        XCTAssertEqual(closed.segment(3).b, Vec2(0, 0), "closing segment")
        XCTAssertEqual(closed.segment(5).a, Vec2(100, 0), "wraps")
        XCTAssertEqual(closed.distanceAlong(atSegmentStart: 2), 200)

        let open = Polyline(square)
        XCTAssertEqual(open.length, 300)
        XCTAssertEqual(open.segmentCount, 3)
        XCTAssertEqual(open.segment(99).b, Vec2(0, 100), "clamps")

        let repeated = Polyline(square + [square[0]], closed: true)
        XCTAssertEqual(repeated.points.count, 4, "duplicate closing point dropped")
        XCTAssertEqual(repeated, closed)
        XCTAssertEqual(closed.bounds, AABB(min: .zero, max: Vec2(100, 100)))
    }

    func testDegeneratePolylines() {
        let empty = Polyline([])
        XCTAssertEqual(empty.length, 0)
        XCTAssertEqual(empty.segmentCount, 0)
        XCTAssertEqual(empty.closestPoint(to: Vec2(3, 4)).distance, 5)
        XCTAssertEqual(empty.point(atDistance: 10), .zero)
        XCTAssertNil(empty.bounds)
        XCTAssertEqual(empty.sample(count: 2), [.zero, .zero])

        let one = Polyline([Vec2(1, 1)], closed: true)
        XCTAssertEqual(one.point(atDistance: 5), Vec2(1, 1))
        XCTAssertEqual(one.closestPoint(to: Vec2(1, 2)).point, Vec2(1, 1))
        XCTAssertEqual(one.tangent(atDistance: 0), .unitX)

        // Repeated consecutive points (zero-length segments) are skipped when locating distances.
        let dup = Polyline([Vec2(0, 0), Vec2(10, 0), Vec2(10, 0), Vec2(10, 10)])
        XCTAssertEqual(dup.length, 20)
        XCTAssertEqual(dup.point(atDistance: 10), Vec2(10, 0))
        XCTAssertEqual(dup.tangent(atDistance: 10), .unitY)
        XCTAssertEqual(dup.point(atDistance: 15), Vec2(10, 5))
        XCTAssertEqual(dup.tangent(atDistance: 20), .unitY)
    }

    func testClosestPoint() {
        let path = Polyline(square, closed: true)
        var p = path.closestPoint(to: Vec2(50, -5))
        XCTAssertEqual(p.point, Vec2(50, 0))
        XCTAssertEqual(p.segmentIndex, 0)
        XCTAssertEqual(p.t, 0.5)
        XCTAssertEqual(p.distanceAlong, 50)
        XCTAssertEqual(p.distance, 5)

        p = path.closestPoint(to: Vec2(105, 30))
        XCTAssertEqual(p.point, Vec2(100, 30))
        XCTAssertEqual(p.segmentIndex, 1)
        XCTAssertEqual(p.distanceAlong, 130)

        p = path.closestPoint(to: Vec2(-3, 20))
        XCTAssertEqual(p.point, Vec2(0, 20))
        XCTAssertEqual(p.segmentIndex, 3)
        XCTAssertEqual(p.distanceAlong, 380)

        p = path.closestPoint(to: Vec2(-5, -5))
        XCTAssertEqual(p.point, .zero)
        XCTAssertEqual(p.distanceAlong, 0, "the start, never `length`, on a closed path")

        p = path.closestPoint(to: Vec2(110, -10))
        XCTAssertEqual(p.point, Vec2(100, 0), "outside a corner: the corner itself")
        XCTAssertEqual(p.distanceAlong, 100)

        // Brute-force check against dense sampling.
        for q in [Vec2(37, 61), Vec2(-20, 140), Vec2(99, 2), Vec2(51, 49)] {
            let best = path.sample(spacing: 0.5).map { $0.distance(to: q) }.min()!
            XCTAssertEqual(path.closestPoint(to: q).distance, best, accuracy: 0.5)
        }
    }

    func testWindowedClosestPointFollowsHint() {
        // A thin loop: the two long sides are only 20 apart.
        let loop = Polyline([Vec2(0, 0), Vec2(100, 0), Vec2(100, 20), Vec2(0, 20)], closed: true)
        let q = Vec2(50, 9)
        XCTAssertEqual(loop.closestPoint(to: q).segmentIndex, 0)
        XCTAssertEqual(loop.closestPoint(to: q, nearSegment: 2, window: 0).segmentIndex, 2)
        XCTAssertEqual(loop.closestPoint(to: q, nearSegment: 2, window: 1).segmentIndex, 2)
        XCTAssertEqual(loop.closestPoint(to: q, nearSegment: 6, window: 0).segmentIndex, 2, "hint wraps")
        XCTAssertEqual(loop.closestPoint(to: q, nearSegment: 2, window: 2).segmentIndex, 0, "window covers everything")
        let open = Polyline([Vec2(0, 0), Vec2(100, 0), Vec2(100, 20), Vec2(0, 20)])
        XCTAssertEqual(open.closestPoint(to: q, nearSegment: 2, window: 0).segmentIndex, 2)
        XCTAssertEqual(open.closestPoint(to: q, nearSegment: 0, window: 0).segmentIndex, 0)
    }

    func testPointTangentAndSampling() {
        let path = Polyline(square, closed: true)
        XCTAssertEqual(path.point(atDistance: 150), Vec2(100, 50))
        XCTAssertEqual(path.point(atDistance: 450), Vec2(50, 0), "wraps")
        XCTAssertEqual(path.point(atDistance: -50), Vec2(0, 50), "wraps backwards")
        XCTAssertEqual(path.tangent(atDistance: 150), .unitY)
        XCTAssertEqual(path.tangent(atDistance: 399), Vec2(0, -1))
        XCTAssertEqual(path.sample(spacing: 100), square)
        XCTAssertEqual(path.sample(count: 8).count, 8)
        XCTAssertEqual(path.sample(count: 8)[1], Vec2(50, 0))

        let line = Polyline([Vec2(0, 0), Vec2(100, 0)])
        XCTAssertEqual(line.point(atDistance: 500), Vec2(100, 0), "open paths clamp")
        XCTAssertEqual(line.point(atDistance: -5), .zero)
        XCTAssertEqual(line.sample(spacing: 40), [Vec2(0, 0), Vec2(40, 0), Vec2(80, 0), Vec2(100, 0)])
        XCTAssertEqual(line.sample(count: 3), [Vec2(0, 0), Vec2(50, 0), Vec2(100, 0)])
        XCTAssertEqual(line.sample(spacing: 0), [.zero])
    }

    func testCodable() throws {
        let path = Polyline(square, closed: true)
        let json = String(decoding: try TestJSON.encode(path), as: UTF8.self)
        XCTAssertEqual(json, "{\"closed\":true,\"points\":[[0,0],[100,0],[100,100],[0,100]]}")
        let back = try TestJSON.roundTrip(path)
        XCTAssertEqual(back, path)
        XCTAssertEqual(back.length, 400)
        let open = try TestJSON.decode(Polyline.self, from: Data("{\"points\":[[0,0],[3,4]]}".utf8))
        XCTAssertFalse(open.isClosed)
        XCTAssertEqual(open.length, 5)
    }
}

final class TrackTests: XCTestCase {
    let track = Track([Vec2(0, 0), Vec2(100, 0), Vec2(100, 100), Vec2(0, 100)], halfWidth: 10)

    func testProgressOnCentrelineMatchesDistance() {
        for d in stride(from: 0.0, to: 400, by: 7) {
            XCTAssertEqual(track.progress(of: track.point(atDistance: d)), d / 400, accuracy: 1e-12)
        }
        XCTAssertEqual(track.progress(atDistance: 400), 0)
        XCTAssertEqual(track.progress(atDistance: 800), 0)
        XCTAssertEqual(track.progress(atDistance: -100), 0.75)
        XCTAssertEqual(track.point(atProgress: 0.375), Vec2(100, 50))
    }

    func testProgressIsMonotonicAroundTheSquare() {
        // Walk a full lap on the centreline and along the outside edge; progress never goes backwards.
        for lateral in [0.0, -8.0] {
            var previous = -1.0
            var total = 0.0
            for i in 0..<400 {
                let pose = track.pose(atDistance: Double(i), lateralOffset: lateral)
                let p = track.progress(of: pose.position)
                XCTAssertTrue(p >= 0 && p < 1)
                if previous >= 0 {
                    let delta = Track.progressDelta(from: previous, to: p)
                    XCTAssertGreaterThanOrEqual(delta, 0, "lateral \(lateral) at \(i)")
                    total += delta
                }
                previous = p
            }
            total += Track.progressDelta(from: previous, to: track.progress(of: track.pose(atDistance: 400).position))
            XCTAssertEqual(total, 1, accuracy: 1e-9, "one lap")
        }
    }

    func testProgressDeltaWrapsAtFinishLine() {
        XCTAssertEqual(Track.progressDelta(from: 0.98, to: 0.02), 0.04, accuracy: 1e-12)
        XCTAssertEqual(Track.progressDelta(from: 0.02, to: 0.98), -0.04, accuracy: 1e-12)
        XCTAssertEqual(Track.progressDelta(from: 0.2, to: 0.3), 0.1, accuracy: 1e-12)
        XCTAssertEqual(Track.progressDelta(from: 0.3, to: 0.3), 0)
        XCTAssertEqual(Track.progressDelta(from: .nan, to: 0.3), 0)
    }

    func testInsideAndEdges() {
        XCTAssertTrue(track.isInside(Vec2(50, 5)))
        XCTAssertTrue(track.isInside(Vec2(50, 10)), "edge counts as inside")
        XCTAssertFalse(track.isInside(Vec2(50, 15)))
        XCTAssertFalse(track.isInside(Vec2(50, 50)), "infield")
        XCTAssertTrue(track.isInside(Vec2(50, 50), halfWidth: 60))
        XCTAssertTrue(track.isInside(Vec2(105, 105)), "outside corner within reach")
        XCTAssertFalse(track.isInside(Vec2(108, 108)), "rounded outer corner: 11.3 > 10")
        XCTAssertEqual(track.bounds, AABB(min: Vec2(-10, -10), max: Vec2(110, 110)))
    }

    func testPoseHeadingAndLateralOffset() {
        let start = track.pose(atDistance: 0, lateralOffset: 5)
        XCTAssertEqual(start.position, Vec2(0, 5), "positive offset is to the right of travel (y-down)")
        XCTAssertEqual(start.heading, 0)
        XCTAssertEqual(track.heading(atDistance: 150), .pi / 2, accuracy: 1e-12)
        XCTAssertEqual(track.direction(atDistance: 250), Vec2(-1, 0))
        let grid = track.pose(atDistance: -20, lateralOffset: -3)
        assertVec(grid.position, Vec2(-3, 20), "behind the line on the last straight, left of travel (screen left)")
        XCTAssertEqual(grid.heading, -.pi / 2, accuracy: 1e-12)
        XCTAssertEqual(track.lateralOffset(of: Vec2(50, 5)), 5, accuracy: 1e-12)
        XCTAssertEqual(track.lateralOffset(of: Vec2(50, -4)), -4, accuracy: 1e-12)
        XCTAssertEqual(track.lateralOffset(of: Vec2(104, 50)), -4, accuracy: 1e-12)
    }

    func testEdgeContactPushesBackOntoTheRoad() {
        XCTAssertNil(track.edgeContact(center: Vec2(50, 0), radius: 4))
        XCTAssertNil(track.edgeContact(center: Vec2(50, 6), radius: 4), "touching the edge from inside")
        let c = track.edgeContact(center: Vec2(50, 8), radius: 4)!
        XCTAssertEqual(c.depth, 2, accuracy: 1e-12)
        assertVec(c.normal, Vec2(0, -1))
        assertVec(c.point, Vec2(50, 10))
        let outside = track.edgeContact(center: Vec2(50, -20), radius: 3)!
        assertVec(outside.normal, .unitY)
        XCTAssertEqual(outside.depth, 13, accuracy: 1e-12)
        let narrow = Track([Vec2(0, 0), Vec2(100, 0), Vec2(100, 100), Vec2(0, 100)], halfWidth: 1)
        let centred = narrow.edgeContact(center: Vec2(50, 0), radius: 2)!
        XCTAssertEqual(centred.normal.length, 1, accuracy: 1e-12)
    }

    func testOval() {
        let oval = Track.oval(center: Vec2(10, 20), radiusX: 100, radiusY: 50, segments: 256, halfWidth: 8)
        XCTAssertEqual(oval.centerline.points.count, 256)
        assertVec(oval.centerline.points[0], Vec2(110, 20))
        XCTAssertEqual(oval.direction(atDistance: 0).y, 1, accuracy: 0.01, "clockwise on screen: heads down first")
        // Ramanujan's ellipse perimeter approximation.
        let a = 100.0, b = 50.0
        let h = (a - b) * (a - b) / ((a + b) * (a + b))
        let perimeter = Double.pi * (a + b) * (1 + 3 * h / (10 + (4 - 3 * h).squareRoot()))
        XCTAssertEqual(oval.length, perimeter, accuracy: perimeter * 0.001)
        XCTAssertTrue(oval.isInside(Vec2(10, 75)))
        XCTAssertFalse(oval.isInside(Vec2(10, 20)))
    }

    func testCodable() throws {
        let back = try TestJSON.roundTrip(track)
        XCTAssertEqual(back, track)
        XCTAssertEqual(back.length, 400)
    }
}
