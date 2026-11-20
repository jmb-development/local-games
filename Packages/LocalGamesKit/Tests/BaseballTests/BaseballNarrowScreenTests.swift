import XCTest
@testable import Baseball
import GameCore
import RealtimeKit
#if canImport(simd)
import simd
#endif

/// The cameras on a screen squarer than a phone's (an iPad): `SpoonBallNarrowScreen`.
final class BaseballNarrowScreenTests: XCTestCase {
    typealias F = SpoonBallFraming
    typealias N = SpoonBallNarrowScreen

    /// Landscape phones the shots were framed on, from the SE to the widest.
    let phones: [SIMD2<Float>] = [[667, 375], [736, 414], [852, 393], [932, 430], [956, 440]]
    /// iPad game frames held sideways, and a landscape game letterboxed in an upright iPad.
    let pads: [SIMD2<Float>] = [[1376, 1032], [1210, 834], [1180, 820], [1133, 744], [1032, 774], [744, 558]]

    func testPhonesAreUnchanged() {
        for size in phones {
            XCTAssertEqual(N.tangentScale(width: size.x, height: size.y), 1, "\(size)")
            for fov: Float in [37, 38, 40, 41, 42] {
                XCTAssertEqual(N.fieldOfView(fov, width: size.x, height: size.y), fov, "\(size)")
            }
        }
        // Not laid out yet: unchanged.
        XCTAssertEqual(N.tangentScale(width: 0, height: 0), 1)
        XCTAssertEqual(N.fieldOfView(38, width: 0, height: 0), 38)
    }

    func testAPadIsAtLeastAsWideAsThePhoneShape() {
        for size in pads {
            let aspect = size.x / size.y
            let fov = N.fieldOfView(F.field.fieldOfView, width: size.x, height: size.y)
            XCTAssertGreaterThan(fov, F.field.fieldOfView, "\(size)")
            // Horizontal half-tangent equals a `phoneAspect` screen's.
            let across = tan(fov / 2 * .pi / 180) * aspect
            let phone = tan(F.field.fieldOfView / 2 * .pi / 180) * N.phoneAspect
            XCTAssertEqual(across, phone, accuracy: 1e-4, "\(size)")
        }
    }

    /// The field shot's edges: a point at the left and right edge of the SE's picture stays on a 4:3 screen.
    func testTheFieldShotKeepsItsSidesAt4By3() throws {
        let se = SIMD2<Float>(667, 375), pad = SIMD2<Float>(1376, 1032)
        // The ground under the SE's far left and right at mid-height.
        for x in [Float(16), se.x - 16] {
            let ground = try XCTUnwrap(BaseballClient.groundPoint([x, se.y / 2], size: se, shot: F.field))
            let p = SIMD3<Float>(Float(ground.x), F.placematTop, Float(-ground.y))
            let s = try XCTUnwrap(F.field.project(p, width: pad.x, height: pad.y))
            XCTAssertGreaterThanOrEqual(s.x, 0)
            XCTAssertLessThanOrEqual(s.x, pad.x)
        }
    }

    /// Touch steering and the drawn picture agree on a squarer screen: the ground under a thumb projects back to it.
    func testGroundPointInvertsProjectionOnAPad() throws {
        for size in pads + phones {
            for shot in [F.field, F.infield, F.chase(at: Vec2(10, 60))] {
                for point: SIMD2<Float> in [[size.x * 0.2, size.y * 0.7], [size.x * 0.5, size.y * 0.8],
                                            [size.x * 0.85, size.y * 0.6]] {
                    guard let ground = BaseballClient.groundPoint(point, size: size, shot: shot) else { continue }
                    let p = SIMD3<Float>(Float(ground.x), F.placematTop, Float(-ground.y))
                    let back = try XCTUnwrap(shot.project(p, width: size.x, height: size.y))
                    XCTAssertEqual(back.x, point.x, accuracy: 0.05, "\(size) \(point)")
                    XCTAssertEqual(back.y, point.y, accuracy: 0.05, "\(size) \(point)")
                }
            }
        }
    }
}
