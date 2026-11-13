import XCTest
import GameCore
import RealtimeKit
@testable import Racing

/// The kitchen round the circuit (`RaceScenery`): the room, haze, landmarks and bridges never touch the road and
/// always enclose it, on every classic circuit and a spread of generated ones.
final class RaceSceneryTests: XCTestCase {
    /// Every classic circuit plus some generated ones.
    private var courses: [RaceCourse] {
        let classic = (0..<RaceTracks.count).map { RaceCourse.course(.classic($0)) }
        let generated = (1...12).map { RaceCourse.course(.generated(seed: UInt32($0) * 7919)) }
        return classic + generated
    }

    func testTheRoomEnclosesTheCircuitAndAllItsScenery() {
        for course in courses {
            let track = course.track
            let plan = RaceScenery.roomPlan(for: track)
            for p in track.centerline.points {
                let d = p - plan.centre
                // The cloth covers the road and everything scattered beside it.
                XCTAssertLessThanOrEqual(abs(d.x) + RaceScenery.clothReach, plan.clothHalf.x + 1e-6)
                XCTAssertLessThanOrEqual(abs(d.y) + RaceScenery.clothReach, plan.clothHalf.y + 1e-6)
                // The haze ring stays clear of the road, the grass and its barriers.
                XCTAssertLessThan(d.length + track.halfWidth + RacePhysics.grassWidth, plan.hazeRadius)
            }
            XCTAssertGreaterThan(plan.roomHalf.x, plan.clothHalf.x)
            XCTAssertGreaterThan(plan.roomHalf.y, plan.clothHalf.y)
            XCTAssertGreaterThanOrEqual(plan.wallGap, Double(46 * RaceScenery.roomUnit) - 1e-6)
            // The backdrop dome encloses the room, and from anywhere on the circuit its far side stays inside the
            // camera's far plane (9000), so the backdrop never shows holes.
            XCTAssertGreaterThan(plan.domeRadius, plan.cornerDistance)
            XCTAssertLessThan(plan.domeRadius + plan.trackRadius + 100, 9000)
        }
    }

    func testTheHazeSitsInsideTheNearestWallsWhereTheCircuitLeavesRoom() {
        let plan = RaceScenery.roomPlan(for: RaceTracks.track(0))
        XCTAssertLessThan(plan.hazeRadius, plan.nearestWall, "the oval leaves room: the walls are softened")
    }

    func testLandmarksStandBesideTheRoadNeverOnIt() {
        var total = 0
        for course in courses {
            let track = course.track
            let bridges = RaceScenery.bridgeDistances(course)
            let marks = RaceScenery.landmarks(course, bridges: bridges, seed: 5)
            total += marks.count
            for mark in marks {
                let near = track.closestPoint(to: mark.position)
                // Clear of the road, the grass and the invisible wall, with the prop's footprint.
                XCTAssertGreaterThanOrEqual(near.distance, track.halfWidth + RacePhysics.grassWidth + RaceScenery.landmarkRadius)
                // Close enough to whoosh past (just beyond the barrier).
                XCTAssertLessThan(abs(mark.position.distance(to: track.point(atDistance: mark.distance))),
                                  RaceScenery.landmarkClearance(track) + 10)
                XCTAssertTrue(bridges.allSatisfy { abs($0 - mark.distance) > 200 }, "not under a bridge")
                XCTAssertTrue(course.features.allSatisfy { $0.kind != .hill || abs($0.distance - mark.distance) > $0.halfSize.length + 150 },
                              "not against a hill's raised loaf")
                XCTAssertTrue((0..<RaceScenery.landmarkKinds).contains(mark.pick))
                // Facing the road: its front (+Z after turning by `facing`) points at the nearest road point.
                let front = Vec2(sin(mark.facing), cos(mark.facing))
                XCTAssertGreaterThan(front.dot((near.point - mark.position).normalized), 0.99)
            }
            // Spread round the lap.
            if track.length > 3000 { XCTAssertGreaterThanOrEqual(marks.count, 2, "\(track.length)") }
        }
        XCTAssertGreaterThan(total, 40)
    }

    func testSceneryIsTheSameOnEveryPhone() {
        let course = RaceCourse.course(3)
        let bridges = RaceScenery.bridgeDistances(course)
        XCTAssertEqual(RaceScenery.landmarks(course, bridges: bridges, seed: 9),
                       RaceScenery.landmarks(course, bridges: bridges, seed: 9))
        XCTAssertEqual(RaceScenery.roomPlan(for: course.track), RaceScenery.roomPlan(for: course.track))
        XCTAssertNotEqual(RaceScenery.landmarks(course, bridges: bridges, seed: 9).map(\.pick),
                          RaceScenery.landmarks(course, bridges: bridges, seed: 10).map(\.pick))
    }

    func testBridgesStandOnStraightRoadClearOfRampsAndHills() {
        for course in courses {
            let bridges = RaceScenery.bridgeDistances(course)
            XCTAssertLessThanOrEqual(bridges.count, 2)
            for d in bridges {
                XCTAssertTrue(course.features.allSatisfy { abs($0.distance - d) > ($0.kind == .hill ? 520 : 420) })
            }
            if bridges.count == 2 { XCTAssertGreaterThan(abs(bridges[0] - bridges[1]), 900) }
        }
    }

    func testTrackPiecesDivideTheLapEvenly() {
        for course in courses {
            let lap = course.track.length
            let piece = RaceScenery.pieceLength(lapLength: lap)
            let count = lap / piece
            XCTAssertEqual(count, count.rounded(), accuracy: 1e-6)
            XCTAssertEqual(piece, RaceScenery.trackPiece, accuracy: 30)
        }
    }
}
