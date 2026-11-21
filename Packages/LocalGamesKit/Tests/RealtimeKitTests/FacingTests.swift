import XCTest
#if canImport(simd)
import simd
#endif
@testable import RealtimeKit

/// `Facing`: the camera-facing turn used for badges, puffs and the ball's halo points the face (+Z) at the camera
/// and keeps it upright on screen.
final class FacingTests: XCTestCase {
    private func assertClose(_ a: SIMD3<Float>, _ b: SIMD3<Float>, accuracy: Float = 1e-4,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThan(simd_length(a - b), accuracy, "\(a) vs \(b)", file: file, line: line)
    }

    func testFacesTheEyeAndStaysUpright() throws {
        let cases: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = [
            ([0, 0, 0], [0, 0, 10], [0, 1, 0]),
            ([3, 1, -2], [-40, 25, 60], [0, 1, 0]),
            ([0, 0, 0], [5, 30, 2], simd_normalize(SIMD3<Float>(0, 0.3, -1))),   // steep overhead camera
            ([10, 0, 10], [-10, 0, -10], [0, 1, 0]),                               // behind: half a turn
        ]
        for (position, eye, up) in cases {
            let q = try XCTUnwrap(Facing.rotation(at: position, eye: eye, up: up))
            let z = q.act([0, 0, 1]), y = q.act([0, 1, 0]), x = q.act([1, 0, 0])
            assertClose(z, simd_normalize(eye - position))
            XCTAssertEqual(simd_dot(y, z), 0, accuracy: 1e-4)
            XCTAssertEqual(simd_dot(x, up), 0, accuracy: 1e-4, "the side axis stays level with the camera's up")
            XCTAssertGreaterThan(simd_dot(y, up), 0, "upright, not upside down")
            XCTAssertEqual(simd_length(SIMD4(q.x, q.y, q.z, q.w)), 1, accuracy: 1e-4)
        }
    }

    func testCameraStraightAlongUpFallsBack() throws {
        let q = try XCTUnwrap(Facing.rotation(at: [0, 0, 0], eye: [0, 20, 0], up: [0, 1, 0]))
        assertClose(q.act([0, 0, 1]), [0, 1, 0])
        let both = try XCTUnwrap(Facing.rotation(at: [0, 0, 0], eye: [0, 20, 0], up: [0, 1, 0], fallbackUp: [0, 1, 0]))
        assertClose(both.act([0, 0, 1]), [0, 1, 0])
    }

    func testNoLineOfSightIsNil() {
        XCTAssertNil(Facing.rotation(at: [1, 2, 3], eye: [1, 2, 3], up: [0, 1, 0]))
        XCTAssertNil(Facing.rotation(at: [0, 0, 0], eye: [.nan, 0, 0], up: [0, 1, 0]))
    }

    func testIdentityWhenAlreadyFacing() throws {
        let q = try XCTUnwrap(Facing.rotation(at: [0, 0, 0], eye: [0, 0, 5], up: [0, 1, 0]))
        XCTAssertEqual(abs(q.w), 1, accuracy: 1e-5)
    }
}
