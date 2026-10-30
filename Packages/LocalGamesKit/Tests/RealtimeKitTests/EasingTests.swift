import XCTest
@testable import RealtimeKit

final class EasingTests: XCTestCase {
    let curves: [(String, (Double) -> Double)] = [
        ("linear", Easing.linear), ("easeIn", Easing.easeIn), ("easeOut", Easing.easeOut),
        ("easeInOut", Easing.easeInOut), ("smoothStep", Easing.smoothStep), ("smootherStep", Easing.smootherStep),
    ]

    func testCurvesHitEndpointsClampAndIncrease() {
        for (name, f) in curves {
            XCTAssertEqual(f(0), 0, accuracy: 1e-15, name)
            XCTAssertEqual(f(1), 1, accuracy: 1e-15, name)
            XCTAssertEqual(f(-3), 0, accuracy: 1e-15, "\(name) clamps below")
            XCTAssertEqual(f(7), 1, accuracy: 1e-15, "\(name) clamps above")
            var previous = f(0)
            for i in 1...100 {
                let v = f(Double(i) / 100)
                XCTAssertGreaterThanOrEqual(v, previous, name)
                previous = v
            }
        }
    }

    func testCurveShapes() {
        for t in stride(from: 0.05, to: 1, by: 0.05) {
            XCTAssertLessThanOrEqual(Easing.easeIn(t), t)
            XCTAssertGreaterThanOrEqual(Easing.easeOut(t), t)
            // Symmetric S-curves: f(1 - t) = 1 - f(t).
            XCTAssertEqual(Easing.easeInOut(1 - t), 1 - Easing.easeInOut(t), accuracy: 1e-12)
            XCTAssertEqual(Easing.smoothStep(1 - t), 1 - Easing.smoothStep(t), accuracy: 1e-12)
        }
        XCTAssertEqual(Easing.easeInOut(0.5), 0.5, accuracy: 1e-15)
        XCTAssertEqual(Easing.smoothStep(0.5), 0.5, accuracy: 1e-15)
        XCTAssertEqual(Easing.smootherStep(0.5), 0.5, accuracy: 1e-15)
        XCTAssertEqual(Easing.easeOut(0.5), 0.875, accuracy: 1e-15)
        XCTAssertEqual(Easing.smoothStep(10, 20, 15), 0.5, accuracy: 1e-15)
        XCTAssertEqual(Easing.smoothStep(10, 20, 5), 0)
        XCTAssertEqual(Easing.smoothStep(10, 20, 25), 1)
        XCTAssertEqual(Easing.clamp01(.nan), 0)
    }

    func testScalarHelpers() {
        XCTAssertEqual(Easing.lerp(10, 20, 0.25), 12.5)
        XCTAssertEqual(Easing.lerp(10, 20, 2), 30, "unclamped")
        XCTAssertEqual(Easing.inverseLerp(10, 20, 12.5), 0.25)
        XCTAssertEqual(Easing.inverseLerp(5, 5, 9), 0, "degenerate range")
        XCTAssertEqual(Easing.remap(5, from: 0, 10, to: 100, 200), 150)
    }

    func testDampIsFrameRateIndependent() {
        var a = 0.0, b = 0.0
        a = Easing.damp(a, toward: 10, rate: 5, dt: 0.1)
        for _ in 0..<10 { b = Easing.damp(b, toward: 10, rate: 5, dt: 0.01) }
        XCTAssertEqual(a, b, accuracy: 1e-12)
        XCTAssertEqual(a, 10 * (1 - exp(-0.5)), accuracy: 1e-12)
        XCTAssertEqual(Easing.damp(3, toward: 10, rate: 5, dt: 0), 3)
        var v = Vec2.zero
        for _ in 0..<10 { v = Easing.damp(v, toward: Vec2(10, -10), rate: 5, dt: 0.01) }
        assertVec(v, Vec2(a, -a), accuracy: 1e-12)
    }
}

final class SmoothFollowTests: XCTestCase {
    func testConvergesWithoutOvershoot() {
        var follow = SmoothFollow(position: .zero, smoothTime: 0.3)
        let target = Vec2(100, 0)
        var previous = 0.0
        for frame in 1...120 {
            let p = follow.update(target: target, dt: 1.0 / 60)
            XCTAssertLessThanOrEqual(p.x, 100, "never overshoots (frame \(frame))")
            XCTAssertGreaterThanOrEqual(p.x, previous, "approaches monotonically")
            XCTAssertEqual(p.y, 0, accuracy: 1e-12)
            previous = p.x
        }
        // Critically damped: after 3 × smoothTime only (1 + 6)e^-6 ≈ 1.7 % of the gap remains.
        var settle = SmoothFollow(position: .zero, smoothTime: 0.3)
        for _ in 0..<54 { settle.update(target: target, dt: 1.0 / 60) }
        XCTAssertEqual(settle.position.x, 100, accuracy: 3)
        XCTAssertGreaterThan(follow.position.x, 99.5)
    }

    func testStableForHugeTimeStepsAndEdgeCases() {
        var follow = SmoothFollow(position: .zero, smoothTime: 0.2)
        let p = follow.update(target: Vec2(10, 10), dt: 10)
        assertVec(p, Vec2(10, 10), accuracy: 0.01, "lands (almost) on target, no blow-up")
        XCTAssertTrue(follow.velocity.isFinite)

        var instant = SmoothFollow(position: .zero, smoothTime: 0)
        XCTAssertEqual(instant.update(target: Vec2(5, 5), dt: 0.016), Vec2(5, 5))
        XCTAssertEqual(instant.velocity, .zero)

        var frozen = SmoothFollow(position: Vec2(1, 1))
        XCTAssertEqual(frozen.update(target: Vec2(5, 5), dt: 0), Vec2(1, 1))

        var snapped = SmoothFollow(position: .zero)
        snapped.update(target: Vec2(50, 0), dt: 0.1)
        snapped.snap(to: Vec2(-3, 4))
        XCTAssertEqual(snapped.position, Vec2(-3, 4))
        XCTAssertEqual(snapped.velocity, .zero)
    }

    func testMaxSpeedLimitsMovement() {
        var follow = SmoothFollow(position: .zero, smoothTime: 0.1, maxSpeed: 10)
        var previous = Vec2.zero
        for _ in 0..<30 {
            let p = follow.update(target: Vec2(1000, 0), dt: 1.0 / 60)
            XCTAssertLessThanOrEqual(p.distance(to: previous), 10.0 / 60 * 2 + 1e-9)
            previous = p
        }
    }

    func testFollowsMovingTargetWithBoundedLag() {
        var follow = SmoothFollow(position: .zero, smoothTime: 0.25)
        var target = Vec2.zero
        let velocity = Vec2(60, 30)
        for _ in 0..<600 {
            target += velocity / 60
            follow.update(target: target, dt: 1.0 / 60)
        }
        // Steady-state lag of a critically damped follower is about velocity × smoothTime.
        let lag = target.distance(to: follow.position)
        XCTAssertLessThan(lag, velocity.length * 0.25 * 1.1)
        XCTAssertGreaterThan(lag, velocity.length * 0.25 * 0.5)
    }

    func testScalarSmoothDamp() {
        var velocity = 0.0
        var x = 0.0
        for _ in 0..<200 {
            x = SmoothFollow.smoothDamp(current: x, target: -50, velocity: &velocity, smoothTime: 0.2, dt: 1.0 / 60)
            XCTAssertGreaterThanOrEqual(x, -50)
        }
        XCTAssertEqual(x, -50, accuracy: 0.01)
        var v2 = 5.0
        XCTAssertEqual(SmoothFollow.smoothDamp(current: 1, target: 2, velocity: &v2, smoothTime: 0, dt: 0.1), 2)
        XCTAssertEqual(v2, 0)
    }

    func testCodable() throws {
        var follow = SmoothFollow(position: Vec2(1, 2), smoothTime: 0.4, maxSpeed: 9)
        follow.update(target: Vec2(10, 10), dt: 0.05)
        XCTAssertEqual(try TestJSON.roundTrip(follow), follow)
    }
}
