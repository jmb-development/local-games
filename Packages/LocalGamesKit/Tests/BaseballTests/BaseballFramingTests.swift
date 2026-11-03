import XCTest
import GameCore
import simd
@testable import Baseball

/// The pitch camera must see the whole flight: no figure that stays on the table during a pitch may stand between
/// the camera and the ball, for any pitch kind, aimed anywhere a pitch can go.
final class BaseballFramingTests: XCTestCase {
    typealias B = Baseball
    typealias F = SpoonBallFraming

    /// Every figure on the table while the pitch camera is up (the catcher is hidden then), plus runners on base.
    private var standing: [(String, SIMD3<Float>)] {
        let mound = B.fielderHomes[0]
        var all: [(String, SIMD3<Float>)] = [
            ("batter", F.batterSpot),
            ("pitcher", SIMD3(F.pitcherSpot.x, F.boardTop + 0.9, F.pitcherSpot.y)),
        ]
        for (i, home) in B.fielderHomes.enumerated() where i >= 2 {
            all.append(("fielder \(i)", SIMD3(Float(home.x), 0.2, -Float(home.y))))
        }
        for base in 1...3 {
            let p = B.basePath(Double(base) + 0.08)
            all.append(("runner \(base)", SIMD3(Float(p.x), F.boardTop, -Float(p.y))))
        }
        XCTAssertLessThan(abs(F.pitcherSpot.x - Float(mound.x)) + abs(-F.pitcherSpot.y - Float(mound.y)), 3,
                          "the pitcher still stands on the mound")
        return all
    }

    func testNoFigureHidesAnyPartOfAnyPitch() {
        let spots = stride(from: -B.pitchLimit, through: B.pitchLimit, by: B.pitchLimit / 2)
        for kind in B.PitchKind.allCases {
            for x in spots {
                for y in spots {
                    let pitch = B.PitchRecord(number: 1, kind: kind, x: x, y: y, aimX: x, aimY: y)
                    var time = B.windup
                    while time <= pitch.plateTime {
                        let ball = F.pitchWorld(B.pitchPoint(pitch, at: time))
                        for (name, feet) in standing {
                            XCTAssertFalse(F.blocks(feet: feet, eye: F.pitchEye, target: ball),
                                           "\(name) hides a \(kind) to (\(x), \(y)) at \(time)s")
                        }
                        time += 0.05
                    }
                }
            }
        }
    }

    /// The spoon, cocked over the batter's shoulder (and further back while a swing loads), never sits on the sight
    /// line to the pitcher's hand or the ball.
    func testRestingSpoonStaysOutOfTheSightLine() {
        let release = F.pitchWorld(B.PitchPoint(x: B.releasePoint.x, y: B.releasePoint.y, depth: 0, released: false))
        for height in stride(from: -B.batLimit, through: B.batLimit, by: 0.4) {
            for load in [0, 0.5, 1] as [Float] {
                let tip = F.spoonTip(height: Float(height), yaw: F.spoonRestYaw - 0.35 * load,
                                     tilt: F.spoonRestTilt + 0.25 * load)
                XCTAssertGreaterThan(F.distance(from: tip, toSegment: F.pitchEye, release), 1.2, "height \(height)")
                for x in [-1.0, 0, 1.0] {
                    for y in [-1.0, 0, 1.0] {
                        let plate = F.pitchWorld(B.PitchPoint(x: x, y: y, depth: 1, released: true))
                        XCTAssertGreaterThan(F.distance(from: tip, toSegment: F.pitchEye, plate), 1.0,
                                             "height \(height) to (\(x), \(y))")
                    }
                }
            }
        }
    }

    /// The strike zone and the mound both sit inside the batter's-eye frame (landscape).
    func testZoneAndMoundAreInFrame() {
        let forward = simd_normalize(F.pitchLook - F.pitchEye)
        let halfVertical = F.pitchFieldOfView / 2 * .pi / 180
        let halfHorizontal = atan(tan(halfVertical) * 667 / 375)
        let right = simd_normalize(simd_cross(forward, [0, 1, 0]))
        let up = simd_cross(right, forward)
        func inFrame(_ p: SIMD3<Float>, margin: Float = 0.85) -> Bool {
            let d = p - F.pitchEye
            let z = simd_dot(d, forward)
            guard z > 0 else { return false }
            return abs(atan(simd_dot(d, right) / z)) < halfHorizontal * margin
                && abs(atan(simd_dot(d, up) / z)) < halfVertical * margin
        }
        for corner in [SIMD3<Float>(-1, -1, 0), [1, -1, 0], [-1, 1, 0], [1, 1, 0]] {
            let p = SIMD3<Float>(corner.x * F.zoneScale * 1.6, F.zoneY + corner.y * F.zoneScale * 1.6, 0)
            XCTAssertTrue(inFrame(p), "zone corner \(corner)")
        }
        XCTAssertTrue(inFrame(SIMD3(F.pitcherSpot.x, F.boardTop + 3, F.pitcherSpot.y)), "pitcher")
    }

    func testTheOldCatcherSpotWouldBlockSoItIsHidden() {
        let catcher = B.fielderHomes[1]
        let feet = SIMD3<Float>(Float(catcher.x), F.boardTop, -Float(catcher.y))
        XCTAssertTrue(F.blocks(feet: feet, eye: F.pitchEye, target: SIMD3(0, F.zoneY, 0)))
    }

    func testBlocksOnlyCountsWhatIsInFront() {
        let eye = SIMD3<Float>(0, 3, 10)
        let target = SIMD3<Float>(0, 3, 0)
        XCTAssertTrue(F.blocks(feet: [0, 0, 5], eye: eye, target: target))
        XCTAssertFalse(F.blocks(feet: [0, 0, -3], eye: eye, target: target), "behind the ball")
        XCTAssertFalse(F.blocks(feet: [4, 0, 5], eye: eye, target: target), "beside the line")
        XCTAssertFalse(F.blocks(feet: [0, 0, 5], height: 2, eye: eye, target: target), "too short to reach it")
    }

    func testCameraLooksDownGentlyAndFramesTheZone() {
        let d = F.pitchLook - F.pitchEye
        let length = (d.x * d.x + d.y * d.y + d.z * d.z).squareRoot()
        let elevation = asin(-d.y / length) * 180 / .pi
        // A batter's-eye view: looking out at the pitcher, a little down.
        XCTAssertGreaterThan(elevation, 4)
        XCTAssertLessThan(elevation, 14)
        XCTAssertGreaterThan(F.pitchEye.z, 4, "behind the plate")
        XCTAssertLessThan(F.pitchEye.x, 0, "on the batter's side")
        XCTAssertGreaterThan(F.pitchEye.y, F.batterSpot.y + 4.5, "above the batter's shoulder")
        XCTAssertGreaterThanOrEqual(F.pitchFieldOfView, 38)
        XCTAssertLessThanOrEqual(F.pitchFieldOfView, 45)
    }

    func testBallBoostGrowsWithDistanceAndIsCapped() {
        XCTAssertEqual(F.ballBoost(distance: 5), 1)
        XCTAssertEqual(F.ballBoost(distance: 26), 2, accuracy: 1e-5)
        XCTAssertEqual(F.ballBoost(distance: 500), 2.6)
    }
}
