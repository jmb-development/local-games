import XCTest
import GameCore
import RealtimeKit
@testable import Racing

final class TrackTests: XCTestCase {
    func testEveryTrackIsSane() {
        XCTAssertEqual(RaceTracks.count, 3)
        for info in RaceTracks.all {
            let track = info.track
            let pts = track.centerline.points
            XCTAssertGreaterThan(pts.count, 20, info.name)
            XCTAssertTrue(track.centerline.isClosed, info.name)
            XCTAssertGreaterThan(track.length, 3000, info.name)
            XCTAssertLessThan(track.length, 8000, info.name)
            XCTAssertEqual(track.halfWidth, RaceTracks.halfWidth)
            for p in pts { XCTAssertTrue(p.isFinite, info.name) }
            for i in 0..<track.centerline.segmentCount {
                let (a, b) = track.centerline.segment(i)
                XCTAssertGreaterThan(a.distance(to: b), 5, "\(info.name) segment \(i) is degenerate")
            }
            XCTAssertNotNil(track.bounds)
        }
        // Out-of-range ids wrap rather than crash.
        XCTAssertEqual(RaceTracks.info(-1).id, 2)
        XCTAssertEqual(RaceTracks.info(4).id, 1)
    }

    /// Parts of the lap that are far apart along the road must also be far apart in space, so the invisible wall
    /// at the edge of the grass never reaches another section of road and checkpoints can't be short-cut.
    func testSectionsAreWellSeparated() {
        let reach = RaceTracks.halfWidth + RacePhysics.grassWidth
        for info in RaceTracks.all {
            let track = info.track
            let samples = track.centerline.sample(spacing: 20)
            let spacing = track.length / Double(samples.count)
            var minDistance = Double.infinity
            for i in samples.indices {
                for j in samples.indices where j > i {
                    var along = Double(j - i) * spacing
                    along = min(along, track.length - along)
                    guard along > reach * 4 else { continue }
                    minDistance = min(minDistance, samples[i].distance(to: samples[j]))
                }
            }
            XCTAssertGreaterThan(minDistance, reach * 2 + 20, info.name)
        }
    }

    func testProgressIsMonotonicAroundEveryTrack() {
        for info in RaceTracks.all {
            let track = info.track
            var segment: Int? = nil
            var last = -1.0
            var total = 0.0
            var d = 1.0
            while d < track.length - 1 {
                let proj = RacePhysics.project(track.point(atDistance: d), track: track, segment: segment)
                segment = proj.segmentIndex
                let p = track.progress(atDistance: proj.distanceAlong)
                XCTAssertGreaterThan(p, last, "\(info.name) at \(d)")
                if last >= 0 { total += Track.progressDelta(from: last, to: p) }
                last = p
                // Offset sideways too: progress must not depend on where across the road you are.
                let side = track.pose(atDistance: d, lateralOffset: 50).position
                XCTAssertEqual(Track.progressDelta(from: p, to: track.progress(of: side)), 0, accuracy: 0.02, info.name)
                d += 13
            }
            XCTAssertEqual(total, 1, accuracy: 0.01, info.name)
        }
    }

    func testCatmullRomStartsAtFirstControlPoint() {
        let pts = RaceTracks.catmullRom(RaceTracks.chicaneParkControl, samplesPerSegment: 8)
        XCTAssertEqual(pts.first, RaceTracks.chicaneParkControl.first)
        XCTAssertEqual(pts.count, RaceTracks.chicaneParkControl.count * 8)
    }

    func testGridIsBehindTheLineOnTheRoadAndSpacedOut() {
        for info in RaceTracks.all {
            let track = info.track
            let poses = (0..<6).map { RaceGrid.pose(slot: $0, track: track) }
            for (i, pose) in poses.enumerated() {
                XCTAssertTrue(track.isInside(pose.position, halfWidth: track.halfWidth - RacePhysics.carRadius),
                              "\(info.name) slot \(i) off the road")
                XCTAssertGreaterThan(track.progress(of: pose.position), 0.9, "\(info.name) slot \(i) not behind the line")
                for j in 0..<i {
                    XCTAssertGreaterThan(pose.position.distance(to: poses[j].position), RacePhysics.carRadius * 2 + 4)
                }
            }
            // Pole position is closest to the line.
            XCTAssertGreaterThan(track.progress(of: poses[0].position), track.progress(of: poses[5].position))
        }
    }
}
