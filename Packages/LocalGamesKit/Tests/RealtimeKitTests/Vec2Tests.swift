import XCTest
import Foundation
@testable import RealtimeKit

/// JSON round-trip helpers mirroring GameCore's `GameCoding` (sorted keys), without importing GameCore.
enum TestJSON {
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return try e.encode(value)
    }
    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }
    static func roundTrip<T: Codable>(_ value: T) throws -> T {
        try decode(T.self, from: encode(value))
    }
}

/// Asserts two vectors are equal within `accuracy` on each axis.
func assertVec(_ a: Vec2, _ b: Vec2, accuracy: Double = 1e-9, _ message: String = "",
               file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(a.isApproximatelyEqual(to: b, tolerance: accuracy), "\(a) != \(b) \(message)", file: file, line: line)
}

final class Vec2Tests: XCTestCase {
    let a = Vec2(3, -2), b = Vec2(-1.5, 4), c = Vec2(0.25, 7)

    func testArithmeticIdentities() {
        assertVec(a + b, b + a)
        assertVec((a + b) + c, a + (b + c))
        assertVec(a + .zero, a)
        assertVec(a - a, .zero)
        assertVec(a + b - b, a)
        assertVec(-a, Vec2(-3, 2))
        assertVec(a * 2, Vec2(6, -4))
        assertVec(2 * a, a * 2)
        assertVec(a / 2, Vec2(1.5, -1))
        assertVec((a + b) * 3, a * 3 + b * 3)
        var v = a
        v += b; assertVec(v, a + b)
        v -= b; assertVec(v, a)
        v *= 4; assertVec(v, a * 4)
        v /= 4; assertVec(v, a)
        XCTAssertEqual(Vec2(x: 1, y: 2), Vec2(1, 2))
        XCTAssertEqual(Vec2.unitX, Vec2(1, 0))
        XCTAssertEqual(Vec2.unitY, Vec2(0, 1))
        XCTAssertEqual(Vec2.zero, Vec2(0, 0))
        XCTAssertEqual("\(Vec2(1, 2))", "(1.0, 2.0)")
    }

    func testDotAndCross() {
        XCTAssertEqual(a.dot(b), b.dot(a))
        XCTAssertEqual(a.dot(a), a.lengthSquared)
        XCTAssertEqual(Vec2.unitX.dot(.unitY), 0)
        XCTAssertEqual(a.cross(b), -b.cross(a))
        XCTAssertEqual(a.cross(a), 0)
        XCTAssertEqual(Vec2.unitX.cross(.unitY), 1, "unitY is at +90° from unitX")
        XCTAssertEqual(a.dot(b + c), a.dot(b) + a.dot(c), accuracy: 1e-12)
        // |a·b|² + |a×b|² = |a|²|b|²
        XCTAssertEqual(a.dot(b) * a.dot(b) + a.cross(b) * a.cross(b), a.lengthSquared * b.lengthSquared, accuracy: 1e-9)
    }

    func testLengthNormalizeAndClamp() {
        XCTAssertEqual(Vec2(3, 4).length, 5)
        XCTAssertEqual(Vec2(3, 4).lengthSquared, 25)
        XCTAssertEqual(a.normalized.length, 1, accuracy: 1e-12)
        XCTAssertEqual(a.normalized.angle, a.angle, accuracy: 1e-12)
        XCTAssertEqual(Vec2.zero.normalized, .zero, "normalizing zero is safe")
        XCTAssertEqual(Vec2(.infinity, 1).normalized, .zero)
        assertVec(Vec2(30, 40).clamped(length: 5), Vec2(3, 4))
        XCTAssertEqual(Vec2(1, 1).clamped(length: 5), Vec2(1, 1), "shorter vectors are unchanged")
        XCTAssertEqual(Vec2(1, 1).clamped(length: 0), .zero)
        XCTAssertEqual(Vec2(1, 1).clamped(length: -2), .zero)
        XCTAssertEqual(Vec2(0, 0).distance(to: Vec2(3, 4)), 5)
        XCTAssertEqual(a.distance(to: b), b.distance(to: a))
        XCTAssertEqual(a.distanceSquared(to: b), (a - b).lengthSquared)
    }

    func testRotationAngleAndPerpendicular() {
        assertVec(Vec2.unitX.rotated(by: .pi / 2), .unitY, accuracy: 1e-12)
        assertVec(Vec2.unitX.rotated(by: .pi), Vec2(-1, 0), accuracy: 1e-12)
        assertVec(a.rotated(by: 0.7).rotated(by: -0.7), a, accuracy: 1e-12)
        XCTAssertEqual(a.rotated(by: 1.234).length, a.length, accuracy: 1e-12, "rotation preserves length")
        XCTAssertEqual(a.rotated(by: 0.5).angle, AngleMath.wrap(a.angle + 0.5), accuracy: 1e-12)
        XCTAssertEqual(Vec2.unitY.angle, .pi / 2, accuracy: 1e-15)
        XCTAssertEqual(Vec2(-1, 0).angle, .pi, accuracy: 1e-15)
        XCTAssertEqual(Vec2.zero.angle, 0)
        assertVec(Vec2(angle: .pi / 2, length: 2), Vec2(0, 2), accuracy: 1e-12)
        assertVec(Vec2(angle: 0), .unitX)
        // perpendicular == rotated by +90°, orthogonal, same length
        assertVec(a.perpendicular, a.rotated(by: .pi / 2), accuracy: 1e-12)
        XCTAssertEqual(a.perpendicular.dot(a), 0)
        XCTAssertEqual(a.perpendicular.length, a.length, accuracy: 1e-12)
        XCTAssertGreaterThan(a.cross(a.perpendicular), 0)
        // Facing +x on a y-down screen, the right-hand side is +y.
        XCTAssertEqual(Vec2.unitX.perpendicular, .unitY)
    }

    func testLerpProjectReflect() {
        XCTAssertEqual(a.lerp(to: b, 0), a)
        assertVec(a.lerp(to: b, 1), b)
        assertVec(a.lerp(to: b, 0.5), (a + b) / 2)
        assertVec(Vec2.lerp(a, b, 0.25), a + (b - a) * 0.25)
        assertVec(a.lerp(to: b, 2), b + (b - a), accuracy: 1e-12) // unclamped
        assertVec(Vec2(3, 4).projected(onto: Vec2(10, 0)), Vec2(3, 0))
        XCTAssertEqual(a.projected(onto: .zero), .zero)
        assertVec(Vec2(1, -1).reflected(normal: .unitY), Vec2(1, 1))
        XCTAssertEqual(a.reflected(normal: Vec2(0.6, 0.8)).length, a.length, accuracy: 1e-12)
    }

    func testFiniteAndRounding() {
        XCTAssertTrue(a.isFinite)
        XCTAssertFalse(Vec2(.nan, 0).isFinite)
        XCTAssertFalse(Vec2(0, .infinity).isFinite)
        XCTAssertEqual(Vec2(0.1 * 3, 1.23456).rounded(toPlaces: 2), Vec2(0.3, 1.23))
        XCTAssertEqual(Vec2(2.5, -2.5).rounded(toPlaces: 0), Vec2(3, -3))
    }

    func testCodableIsCompactArray() throws {
        let data = try TestJSON.encode(Vec2(1.5, -2))
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "[1.5,-2]")
        XCTAssertEqual(try TestJSON.decode(Vec2.self, from: Data("[3,4]".utf8)), Vec2(3, 4))
        XCTAssertEqual(try TestJSON.decode(Vec2.self, from: TestJSON.encode(a)), a)
        XCTAssertEqual(try TestJSON.decode([Vec2].self, from: TestJSON.encode([a, b, c])), [a, b, c])
        XCTAssertThrowsError(try TestJSON.decode(Vec2.self, from: Data("[1]".utf8)))
        XCTAssertThrowsError(try TestJSON.decode(Vec2.self, from: Data("[1,2,3]".utf8)))
        XCTAssertThrowsError(try TestJSON.decode(Vec2.self, from: Data("{\"x\":1,\"y\":2}".utf8)))
    }

    func testAdditiveArithmetic() {
        XCTAssertEqual([a, b, c].reduce(.zero, +), a + b + c)
        func sum<T: AdditiveArithmetic>(_ xs: [T]) -> T { xs.reduce(.zero, +) }
        XCTAssertEqual(sum([Vec2(1, 2), Vec2(3, 4)]), Vec2(4, 6))
    }

    func testHashable() {
        XCTAssertEqual(Set([Vec2(1, 2), Vec2(1, 2), Vec2(2, 1)]).count, 2)
    }

    func testCoreGraphicsBridging() {
        let p = Vec2(12.5, -3)
        XCTAssertEqual(Vec2(p.cgPoint), p)
        XCTAssertEqual(Vec2(p.cgSize), p)
        XCTAssertEqual(p.cgPoint, CGPoint(x: 12.5, y: -3))
        XCTAssertEqual(Vec2(CGSize(width: 4, height: 5)), Vec2(4, 5))
    }
}

final class AngleMathTests: XCTestCase {
    func testWrapRange() {
        XCTAssertEqual(AngleMath.wrap(0), 0)
        XCTAssertEqual(AngleMath.wrap(.pi), .pi, "π stays π")
        XCTAssertEqual(AngleMath.wrap(-.pi), .pi, "-π maps to π: range is (-π, π]")
        XCTAssertEqual(AngleMath.wrap(3 * .pi), .pi, accuracy: 1e-12)
        XCTAssertEqual(AngleMath.wrap(2 * .pi), 0, accuracy: 1e-12)
        XCTAssertEqual(AngleMath.wrap(.pi / 2 + 4 * .pi), .pi / 2, accuracy: 1e-12)
        XCTAssertEqual(AngleMath.wrap(-.pi / 2 - 10 * .pi), -.pi / 2, accuracy: 1e-12)
        XCTAssertEqual(AngleMath.wrap(.pi + 0.1), -.pi + 0.1, accuracy: 1e-12)
        XCTAssertEqual(AngleMath.wrap(-.pi - 0.1), .pi - 0.1, accuracy: 1e-12)
        XCTAssertEqual(AngleMath.wrap(.nan), 0)
        XCTAssertEqual(AngleMath.wrap(.infinity), 0)
        for i in -2000...2000 {
            let x = Double(i) * 0.0137
            let w = AngleMath.wrap(x)
            XCTAssertTrue(w > -.pi && w <= .pi, "\(x) wrapped to \(w)")
            XCTAssertEqual(cos(w), cos(x), accuracy: 1e-9)
            XCTAssertEqual(sin(w), sin(x), accuracy: 1e-9)
        }
    }

    func testShortestDifference() {
        XCTAssertEqual(AngleMath.shortestDifference(from: 0, to: 1), 1)
        XCTAssertEqual(AngleMath.shortestDifference(from: 1, to: 0), -1)
        // Across the ±π seam the short way is 0.2, not -2π+0.2.
        XCTAssertEqual(AngleMath.shortestDifference(from: .pi - 0.1, to: -.pi + 0.1), 0.2, accuracy: 1e-12)
        XCTAssertEqual(AngleMath.shortestDifference(from: -.pi + 0.1, to: .pi - 0.1), -0.2, accuracy: 1e-12)
        XCTAssertEqual(AngleMath.shortestDifference(from: 0, to: 2 * .pi), 0, accuracy: 1e-12)
        XCTAssertEqual(AngleMath.shortestDifference(from: 0.3, to: 0.3 + 6 * .pi), 0, accuracy: 1e-9)
    }

    func testLerpAngleTakesShortArc() {
        XCTAssertEqual(AngleMath.lerpAngle(0, 1, 0.5), 0.5, accuracy: 1e-12)
        let a = Double.pi - 0.1, b = -Double.pi + 0.1
        XCTAssertEqual(AngleMath.lerpAngle(a, b, 0), a, accuracy: 1e-12)
        XCTAssertEqual(AngleMath.lerpAngle(a, b, 1), b, accuracy: 1e-12)
        XCTAssertEqual(abs(AngleMath.lerpAngle(a, b, 0.5)), .pi, accuracy: 1e-12, "midpoint is at ±π, not 0")
        XCTAssertEqual(AngleMath.lerpAngle(a, b, 0.25), .pi - 0.05, accuracy: 1e-12)
    }

    func testRotateTowardAndConversions() {
        XCTAssertEqual(AngleMath.rotate(0, toward: 1, maxDelta: 0.25), 0.25, accuracy: 1e-12)
        XCTAssertEqual(AngleMath.rotate(0, toward: -1, maxDelta: 0.25), -0.25, accuracy: 1e-12)
        XCTAssertEqual(AngleMath.rotate(0, toward: 0.1, maxDelta: 0.25), 0.1, accuracy: 1e-12)
        XCTAssertEqual(AngleMath.rotate(.pi - 0.05, toward: -.pi + 0.05, maxDelta: 0.06), -.pi + 0.01, accuracy: 1e-12)
        XCTAssertEqual(AngleMath.radians(fromDegrees: 180), .pi, accuracy: 1e-15)
        XCTAssertEqual(AngleMath.degrees(fromRadians: .pi / 2), 90, accuracy: 1e-12)
    }
}
