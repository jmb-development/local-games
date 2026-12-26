import XCTest
@testable import PartyBoard

/// The board's shots keep what they are about on screen, and walks keep the host's time.
final class StageCameraTests: XCTestCase {
    /// Phones small and large, with and without a keyboard-sized bar, and iPads.
    let frames = [StageFrame(width: 375, height: 667, top: 150, bottom: 190), StageFrame(width: 393, height: 852, top: 200, bottom: 210),
                  StageFrame(width: 440, height: 956, top: 200, bottom: 330), StageFrame(width: 820, height: 1180, top: 170, bottom: 210),
                  StageFrame(width: 1376, height: 1032, top: 170, bottom: 200)]

    func check(_ pose: StagePose, holds points: [SIMD3<Double>], in frame: StageFrame, _ what: String) {
        for p in points {
            let s = pose.project(p, in: frame).point
            XCTAssertTrue(s.x > 0 && s.x < frame.width, "\(what): \(s) off the side of \(frame)")
            XCTAssertTrue(s.y > frame.top && s.y < frame.height - frame.bottom, "\(what): \(s) under the HUD of \(frame)")
        }
    }

    func testEveryShotHoldsItsSubject() {
        for map in BoardMap.all {
            for frame in frames {
                check(StageCamera.overview(map, in: frame), holds: map.spaces.map(\.position), in: frame, "overview")
                for space in map.spaces {
                    let feet = StageCamera.person(at: space.position)
                    check(StageCamera.roll(space.id, on: map, in: frame), holds: feet + StageCamera.road(from: space.id, on: map),
                          in: frame, "roll at \(space.id)")
                    if space.isFork {
                        check(StageCamera.fork(space.id, on: map, in: frame), holds: feet + space.exits.map { map[$0.to].position },
                              in: frame, "fork at \(space.id)")
                    }
                }
                for stop in map.spoonStops + map.shops + map.thieves {
                    check(StageCamera.meeting(map[stop.space].position, [stop.position], on: map, in: frame),
                          holds: StageCamera.person(at: map[stop.space].position) + [stop.position], in: frame, "meeting at \(stop.space)")
                }
            }
        }
    }

    /// People stay big enough to know: at least a seventh of the free height while they walk, on a phone.
    func testPeopleReadOnAPhone() {
        for frame in frames.prefix(3) {
            for (map, space) in BoardMap.all.flatMap({ map in map.spaces.map { (map, $0) } }) {
                let feet = space.position
                let roll = StageCamera.roll(space.id, on: map, in: frame)
                let walk = StageCamera.walk(feet, toward: map[space.exits[0].to].position, on: map, in: frame)
                for (pose, least, what) in [(roll, 40.0, "roll"), (walk, 60.0, "walk")] {
                    let tall = pose.project(feet, in: frame).point.y - pose.project(feet + [0, 11, 0], in: frame).point.y
                    XCTAssertGreaterThan(tall, least, "\(what) at \(space.id) on \(frame.width)x\(frame.height)")
                }
            }
        }
    }

    func testTheCameraStaysInFrontOfTheWall() {
        for map in BoardMap.all {
            for space in map.spaces {
                for frame in frames {
                    XCTAssertGreaterThan(StageCamera.roll(space.id, on: map, in: frame).eye.z, -30)
                    XCTAssertGreaterThan(StageCamera.meeting(space.position, [], on: map, in: frame).eye.z, -50)
                }
            }
        }
    }

    func testTheSpringSettlesTheSameAtAnyFrameRate() {
        let a = StagePose(target: .zero, distance: 100, azimuth: 0, elevation: 0.7)
        let b = StagePose(target: [30, 0, -20], distance: 60, azimuth: 0.6, elevation: 0.5)
        var fast = StageCameraSpring(), slow = StageCameraSpring()
        fast.jump(to: a)
        slow.jump(to: a)
        for _ in 0..<120 { fast.step(to: b, dt: 1 / 120, pace: 4) }
        for _ in 0..<20 { slow.step(to: b, dt: 1 / 20, pace: 4) }
        XCTAssertEqual(fast.pose!.target.x, slow.pose!.target.x, accuracy: 0.01)
        XCTAssertEqual(fast.pose!.azimuth, slow.pose!.azimuth, accuracy: 0.001)
        for _ in 0..<240 { fast.step(to: b, dt: 1 / 60, pace: 4) }
        XCTAssertEqual(fast.pose!.distance, 60, accuracy: 0.01)
    }

    func testWalksKeepTheHostsTimeAndLandOnTheSpaces() {
        let map = BoardMap.counter
        let path = [10, 11, 30, 31]
        let walk = StageWalk(path: path, on: map, start: 5) { map[$0].position }
        XCTAssertEqual(walk.end - walk.start, map.seconds(along: path), accuracy: 1e-9)
        XCTAssertEqual(walk.sample(at: 4).position, map[10].position)
        XCTAssertEqual(walk.sample(at: 99).position, map[31].position)
        XCTAssertTrue(walk.sample(at: 99).isDone)
        // No jumps anywhere along the way.
        var last = walk.sample(at: 5).position
        var highest = 0.0
        for k in 1...Int((walk.end - 5) * 240) {
            let p = walk.sample(at: 5 + Double(k) / 240).position, d = p - last
            XCTAssertLessThan((d.x * d.x + d.y * d.y + d.z * d.z).squareRoot(), 2.2, "a jump \(k)")
            highest = max(highest, p.y)
            last = p
        }
        XCTAssertGreaterThan(highest, BoardMap.shelfTop + 6, "over the shelf's edge")
    }

    func testPeopleSharingASpaceStandApart() {
        for count in 2...6 {
            let spots = (0..<count).map { BoardMap.spread($0, of: count) }
            for i in 0..<count { for j in 0..<i {
                let d = spots[i] - spots[j]
                XCTAssertGreaterThan((d.x * d.x + d.y * d.y).squareRoot(), 3.4)
            } }
        }
    }
}
