import XCTest
@testable import RealtimeKit

final class CarModelTests: XCTestCase {
    let params = CarParams(maxSpeed: 100, acceleration: 50, brake: 200, turnRate: 2, drag: 25,
                           maxReverseSpeed: 30, fullTurnSpeed: 20)
    let dt = 1.0 / 60

    private func run(_ car: CarState, _ input: CarInput, ticks: Int, params: CarParams? = nil) -> [CarState] {
        var states: [CarState] = []
        var c = car
        for _ in 0..<ticks {
            c = CarModel.step(c, input: input, params: params ?? self.params, dt: dt)
            states.append(c)
        }
        return states
    }

    func testAcceleratesToExactlyMaxSpeed() {
        let states = run(CarState(), CarInput(throttle: 1), ticks: 240)
        for (a, b) in zip(states, states.dropFirst()) { XCTAssertGreaterThanOrEqual(b.speed, a.speed) }
        XCTAssertTrue(states.allSatisfy { $0.speed <= 100 }, "never exceeds maxSpeed")
        // 100 / 50 = 2 s = 120 ticks (allow one tick of rounding).
        let reached = states.firstIndex { $0.speed == 100 }!
        XCTAssertTrue((119...120).contains(reached), "reached max at tick \(reached)")
        XCTAssertEqual(states.last!.speed, 100)
        XCTAssertEqual(states[29].speed, 50 * 30 * dt, accuracy: 1e-9)
        XCTAssertEqual(states.last!.heading, 0, "no steer, no turn")
        XCTAssertEqual(states.last!.position.y, 0)
        XCTAssertGreaterThan(states.last!.position.x, 0)
    }

    func testBrakesToExactlyZeroThenReverses() {
        let moving = CarState(speed: 100)
        let states = run(moving, CarInput(throttle: -1), ticks: 120)
        // 100 / 200 = 0.5 s = 30 ticks of braking.
        let stopped = states.firstIndex { $0.speed == 0 }!
        XCTAssertTrue((29...30).contains(stopped), "stopped at tick \(stopped)")
        XCTAssertTrue(states[..<stopped].allSatisfy { $0.speed > 0 }, "braking never overshoots into reverse")
        XCTAssertLessThan(states[stopped + 1].speed, 0, "then reverses")
        XCTAssertEqual(states.last!.speed, -30, "capped at maxReverseSpeed")
        XCTAssertTrue(states.allSatisfy { $0.speed >= -30 })

        var noReverse = params
        noReverse.maxReverseSpeed = 0
        let held = run(moving, CarInput(throttle: -1), ticks: 120, params: noReverse)
        XCTAssertEqual(held.last!.speed, 0, "with reversing disabled the brake just stops the car")
        XCTAssertEqual(held.last!.position, held[60].position)
    }

    func testBrakePressureScales() {
        XCTAssertEqual(CarModel.newSpeed(100, throttle: -0.5, params: params, dt: 0.1), 90, accuracy: 1e-9)
        XCTAssertEqual(CarModel.newSpeed(100, throttle: -0.01, params: params, dt: 0.1), 97.5, accuracy: 1e-9,
                       "a feather-light brake is never weaker than coasting")
        XCTAssertEqual(CarModel.newSpeed(-20, throttle: 1, params: params, dt: 0.05), -10, accuracy: 1e-9)
        XCTAssertEqual(CarModel.newSpeed(0, throttle: 7, params: params, dt: 1), 50, "throttle is clamped")
        XCTAssertEqual(CarModel.newSpeed(.nan, throttle: 1, params: params, dt: 0.1), 5, accuracy: 1e-9)
    }

    func testCoastsToAStopWithDrag() {
        let states = run(CarState(speed: 50), .none, ticks: 180)
        XCTAssertEqual(states[59].speed, 25, accuracy: 1e-9, "drag 25/s² for 1 s")
        XCTAssertEqual(states.last!.speed, 0)
        XCTAssertTrue(states.allSatisfy { $0.speed >= 0 }, "coasting never reverses")
        let backwards = run(CarState(speed: -20), .none, ticks: 120)
        XCTAssertEqual(backwards.last!.speed, 0)
    }

    func testPartialThrottleCruises() {
        XCTAssertEqual(run(CarState(), CarInput(throttle: 0.5), ticks: 240).last!.speed, 50)
        XCTAssertEqual(run(CarState(speed: 100), CarInput(throttle: 0.5), ticks: 240).last!.speed, 50,
                       "easing off slows to the new target via drag")
        XCTAssertEqual(run(CarState(), CarInput(throttle: -0.5), ticks: 240).last!.speed, -15)
    }

    func testSteeringRightAndLeft() {
        let car = CarState(speed: 100) // facing +x
        let right = CarModel.step(car, input: CarInput(steer: 1, throttle: 1), params: params, dt: dt)
        XCTAssertEqual(right.heading, 2 * dt, accuracy: 1e-12, "full turn rate above fullTurnSpeed")
        XCTAssertGreaterThan(right.position.y, 0, "right turn heads toward +y (down the screen)")
        let left = CarModel.step(car, input: CarInput(steer: -1, throttle: 1), params: params, dt: dt)
        XCTAssertEqual(left.heading, -2 * dt, accuracy: 1e-12)
        XCTAssertLessThan(left.position.y, 0)

        // Holding right for a quarter turn ends up facing +y.
        let quarter = run(car, CarInput(steer: 1, throttle: 1), ticks: Int((Double.pi / 2 / 2 / dt).rounded()))
        XCTAssertEqual(quarter.last!.heading, .pi / 2, accuracy: 2 * dt)
        XCTAssertEqual(quarter.last!.forward.y, 1, accuracy: 1e-3)
        XCTAssertGreaterThan(quarter.last!.position.x, 0)
        XCTAssertGreaterThan(quarter.last!.position.y, 0)
    }

    func testTurnRateScalesWithSpeed() {
        let parked = CarModel.step(CarState(), input: CarInput(steer: 1), params: params, dt: dt)
        XCTAssertEqual(parked.heading, 0, "a parked car cannot spin on the spot")
        let slow = CarModel.step(CarState(speed: 10), input: CarInput(steer: 1, throttle: 0.1), params: params, dt: dt)
        XCTAssertEqual(slow.heading, 0.5 * 2 * dt, accuracy: 1e-12, "half of fullTurnSpeed: half the turn rate")
        let reversing = CarModel.step(CarState(speed: -30), input: CarInput(steer: 1, throttle: -1), params: params, dt: dt)
        XCTAssertLessThan(reversing.heading, 0, "reversing inverts steering, like a real car")
    }

    func testFullCircleReturnsToStart() {
        // Constant speed 60 with full lock: a circle of radius 60 / 2 = 30 in π seconds.
        let start = CarState(position: Vec2(5, 5), speed: 60)
        var p = params
        p.maxSpeed = 60
        let ticks = Int((Double.pi / dt).rounded())
        let states = run(start, CarInput(steer: 1, throttle: 1), ticks: ticks, params: p)
        XCTAssertEqual(states.last!.position.distance(to: start.position), 0, accuracy: 1)
        let farthest = states.map { $0.position.distance(to: start.position) }.max()!
        XCTAssertEqual(farthest, 60, accuracy: 0.5, "diameter = 2 × speed / turnRate")
        XCTAssertTrue(states.allSatisfy { $0.heading > -.pi && $0.heading <= .pi }, "heading stays wrapped")
    }

    func testDeterministicAcrossRunsAndCodable() throws {
        func script(_ i: Int) -> CarInput {
            CarInput(steer: sin(Double(i) * 0.05), throttle: i % 200 < 150 ? 1 : -0.7)
        }
        func simulate(from car: CarState, range: Range<Int>) -> CarState {
            var c = car
            for i in range { CarModel.step(&c, input: script(i), params: .standard, dt: dt) }
            return c
        }
        let a = simulate(from: CarState(), range: 0..<1000)
        let b = simulate(from: CarState(), range: 0..<1000)
        XCTAssertEqual(a, b, "bit-for-bit identical")
        // Serialising mid-run (host state snapshot) and continuing gives the same result.
        let mid = try TestJSON.roundTrip(simulate(from: CarState(), range: 0..<400))
        XCTAssertEqual(simulate(from: mid, range: 400..<1000), a)
        XCTAssertEqual(try TestJSON.roundTrip(CarParams.standard), .standard)
        XCTAssertEqual(try TestJSON.roundTrip(CarInput(steer: 0.25, throttle: -1)), CarInput(steer: 0.25, throttle: -1))
    }

    func testInputClampingAndBadDt() {
        XCTAssertEqual(CarInput(steer: 5, throttle: -3), CarInput(steer: 1, throttle: -1))
        XCTAssertEqual(CarInput(steer: .nan, throttle: .infinity), CarInput(steer: 0, throttle: 1))
        var raw = CarInput()
        raw.steer = 40 // bypasses init clamping; step clamps again
        let turned = CarModel.step(CarState(speed: 100), input: raw, params: params, dt: dt)
        XCTAssertEqual(turned.heading, 2 * dt, accuracy: 1e-12)
        let car = CarState(position: Vec2(1, 2), heading: 0.3, speed: 40)
        XCTAssertEqual(CarModel.step(car, input: CarInput(throttle: 1), params: params, dt: 0), car)
        XCTAssertEqual(CarModel.step(car, input: CarInput(throttle: 1), params: params, dt: -1), car)
        XCTAssertEqual(CarModel.step(car, input: CarInput(throttle: 1), params: params, dt: .nan), car)
    }

    func testDerivedVectorsAndDefaults() {
        let car = CarState(heading: .pi / 2, speed: 10)
        assertVec(car.forward, .unitY, accuracy: 1e-12)
        assertVec(car.right, Vec2(-1, 0), accuracy: 1e-12)
        assertVec(car.velocity, Vec2(0, 10), accuracy: 1e-12)
        let p = CarParams(maxSpeed: 120, acceleration: 1, brake: 1, turnRate: 1, drag: 1)
        XCTAssertEqual(p.maxReverseSpeed, 40)
        XCTAssertEqual(p.fullTurnSpeed, 30)
        XCTAssertGreaterThan(CarParams(maxSpeed: 0, acceleration: 1, brake: 1, turnRate: 1, drag: 1).fullTurnSpeed, 0)
    }

    func testCarDrivesALapOfTheSquareTrack() {
        // Integration: a simple pursuit driver keeps the car on the road and progress keeps increasing.
        let track = Track([Vec2(0, 0), Vec2(300, 0), Vec2(300, 300), Vec2(0, 300)], halfWidth: 20)
        let p = CarParams(maxSpeed: 80, acceleration: 60, brake: 200, turnRate: 3, drag: 30)
        var car = CarState(position: track.point(atDistance: 0), heading: track.heading(atDistance: 0))
        var laps = 0.0
        var lastProgress = track.progress(of: car.position)
        for _ in 0..<(60 * 30) {
            let here = track.closestPoint(to: car.position)
            let aim = track.point(atDistance: here.distanceAlong + 30)
            let error = AngleMath.shortestDifference(from: car.heading, to: (aim - car.position).angle)
            car = CarModel.step(car, input: CarInput(steer: error * 3, throttle: 1), params: p, dt: dt)
            XCTAssertTrue(track.isInside(car.position), "left the road at \(car.position)")
            let progress = track.progress(of: car.position)
            let delta = Track.progressDelta(from: lastProgress, to: progress)
            XCTAssertGreaterThanOrEqual(delta, -1e-9, "progress went backwards at \(car.position)")
            laps += delta
            lastProgress = progress
            if laps >= 1 { break }
        }
        XCTAssertGreaterThanOrEqual(laps, 1, "completes a lap in 30 s")
    }
}
