import XCTest
import GameCore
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
        XCTAssertGreaterThan(elevation, 8)
        XCTAssertLessThan(elevation, 20)
        XCTAssertGreaterThanOrEqual(F.pitchFieldOfView, 38)
        XCTAssertLessThanOrEqual(F.pitchFieldOfView, 45)
    }

    func testBallBoostGrowsWithDistanceAndIsCapped() {
        XCTAssertEqual(F.ballBoost(distance: 5), 1)
        XCTAssertEqual(F.ballBoost(distance: 26), 2, accuracy: 1e-5)
        XCTAssertEqual(F.ballBoost(distance: 500), 2.6)
    }
}
