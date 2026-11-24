import XCTest
import GameCore
import RealtimeKit
@testable import Racing

final class TrackTests: XCTestCase {
    func testEveryTrackIsSane() {
        // The twelve classic slots, and the Bake Sale Cup's four of its own after them.
        XCTAssertEqual(RaceTracks.count, 16)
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
        XCTAssertEqual(RaceTracks.info(-1).id, .classic(RaceTracks.count - 1))
        XCTAssertEqual(RaceTracks.info(RaceTracks.count + 1).id, 1)
    }

    /// Every classic passes the same geometry rules as a generated circuit (`RaceTracks.violations(of:)`), has
    /// its own name, symbol and look, and the set covers easy, medium and tricky circuits.
    func testEveryClassicValidatesAndIsDistinct() {
        XCTAssertGreaterThanOrEqual(RaceTracks.count, 12)
        for (i, info) in RaceTracks.all.enumerated() {
            XCTAssertEqual(info.id, .classic(i))
            XCTAssertEqual(RaceTracks.violations(of: info), [], info.name)
            print(TrackGeneratorTests.describe(info))
        }
        XCTAssertEqual(Set(RaceTracks.all.map(\.name)).count, RaceTracks.count, "unique names")
        XCTAssertEqual(Set(RaceTracks.all.map(\.symbol)).count, RaceTracks.count, "unique symbols")
        XCTAssertEqual(Set(RaceTracks.all.map(\.theme)).count, RaceTracks.count, "unique looks")
        let labels = Set(RaceTracks.all.map(\.stats.difficultyLabel))
        XCTAssertEqual(labels, ["Easy", "Medium", "Tricky"], "a spread of difficulty")
        // Fast sweepers, technical hairpins and long straights are all represented.
        XCTAssertTrue(RaceTracks.all.contains { $0.stats.hairpins >= 2 })
        XCTAssertTrue(RaceTracks.all.contains { $0.stats.longestStraight >= 1200 })
        XCTAssertTrue(RaceTracks.all.contains { $0.stats.sweepers >= 4 })
        // The filleted builder is deterministic and starts on the first edge.
        let layout = RaceTracks.Layouts.toyBox
        XCTAssertEqual(RaceTracks.filleted(layout.corners, radii: layout.radii, start: layout.start),
                       RaceTracks.filleted(layout.corners, radii: layout.radii, start: layout.start))
        XCTAssertEqual(RaceTracks.filleted(layout.corners, radii: layout.radii, start: layout.start)[0],
                       Vec2(-800 + 1300 * 0.4, -800))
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
