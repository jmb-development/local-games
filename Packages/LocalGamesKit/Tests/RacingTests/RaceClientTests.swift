import XCTest
import GameCore
import RealtimeKit
@testable import Racing

final class RaceClientTests: XCTestCase {
    private let me = PlayerID("p1")
    private let other = PlayerID("p2")

    private func view(tick: Int, phase: Racing.Phase = .racing, cars: [Racing.CarView], trackID: RaceTrackID = 0) -> Racing.PublicView {
        Racing.PublicView(tick: tick, phase: phase, countdown: 0, raceTime: Double(tick) * Racing.dt, trackID: trackID,
                          laps: 3, closing: nil, cars: cars)
    }

    private func car(_ id: PlayerID, _ x: Double, _ y: Double, heading: Double = 0, speed: Double = 0,
                     finish: Double? = nil) -> Racing.CarView {
        Racing.CarView(id: id, x: x, y: y, heading: heading, speed: speed, lap: 0, progress: 0, place: 1, finishTime: finish)
    }

    // MARK: Interpolation

    func testInterpolationBlendsPositionsAndHeadingsTheShortWay() {
        let a = view(tick: 1, cars: [car(me, 0, 0, heading: 3.1), car(other, 100, 0)])
        let b = view(tick: 2, cars: [car(me, 10, 20, heading: -3.1), car(other, 900, 0)])
        let mid = RaceInterpolation.interpolate(a, b, 0.5)
        XCTAssertEqual(mid.car(me)?.x ?? 0, 5, accuracy: 1e-9)
        XCTAssertEqual(mid.car(me)?.y ?? 0, 10, accuracy: 1e-9)
        XCTAssertEqual(abs(mid.car(me)?.heading ?? 0), .pi, accuracy: 1e-6, "crosses ±π, not through 0")
        XCTAssertEqual(mid.car(other)?.x, 900, "a teleport is not blended")
        let joined = RaceInterpolation.interpolate(view(tick: 1, cars: []), b, 0.5)
        XCTAssertEqual(joined.cars, b.cars, "cars missing from the older snapshot are shown as-is")
    }

    // MARK: Input pacing

    func testInputSenderSendsOnChangeAndAsHeartbeat() {
        var sender = RaceInputSender()
        let a = CarInput(steer: 0, throttle: 1)
        XCTAssertTrue(sender.shouldSend(a, at: 0))
        XCTAssertFalse(sender.shouldSend(a, at: 0.05))
        XCTAssertTrue(sender.shouldSend(CarInput(steer: 1, throttle: 1), at: 0.06), "changes go out at once")
        XCTAssertFalse(sender.shouldSend(CarInput(steer: 1, throttle: 1), at: 0.12))
        XCTAssertTrue(sender.shouldSend(CarInput(steer: 1, throttle: 1), at: 0.161), "at least every 100 ms")
    }

    // MARK: Prediction

    func testPredictorInputHistoryAndRTT() {
        var p = CarPredictor()
        XCTAssertEqual(p.input(at: 0), .none)
        let s1 = p.record(CarInput(steer: 1, throttle: 1), at: 1.0)
        let s2 = p.record(CarInput(steer: -1, throttle: 1), at: 1.2)
        XCTAssertEqual(s2, s1 + 1)
        XCTAssertEqual(p.input(at: 1.1).steer, 1)
        XCTAssertEqual(p.input(at: 1.25).steer, -1)
        p.acknowledge(s1, at: 1.09)
        XCTAssertEqual(p.rtt, 0.09, accuracy: 1e-9)
        p.acknowledge(s2, at: 1.25)
        XCTAssertEqual(p.rtt, 0.05, accuracy: 1e-9, "minimum of recent samples")
        p.acknowledge(999, at: 2)   // unknown seq: ignored
        XCTAssertEqual(p.rtt, 0.05, accuracy: 1e-9)
        // Old history is trimmed but the input active at the cutoff is kept.
        p.record(CarInput(steer: 0.5, throttle: 1), at: 5)
        XCTAssertEqual(p.history.count, 2)
        XCTAssertEqual(p.input(at: 4).steer, -1)
    }

    func testCorrectionsBlendSmoothlyAndHugeOnesSnap() {
        let track = RaceTracks.track(0)
        let pose = track.pose(atDistance: 400)
        var p = CarPredictor()
        p.acknowledge(p.record(CarInput(steer: 0, throttle: 0), at: 0), at: 0)   // rtt 0
        let server = CarState(position: pose.position, heading: pose.heading, speed: 0)
        p.reconcile(server: server, at: 0, track: track)
        XCTAssertEqual(p.render(at: 0, track: track)?.position, server.position)
        // The host says we are 30 units further on: the view must not jump…
        let moved = CarState(position: server.position + Vec2(angle: pose.heading) * 30, heading: pose.heading, speed: 0)
        let before = p.render(at: 0.5, track: track)!
        p.reconcile(server: moved, at: 0.5, track: track)
        XCTAssertEqual(p.render(at: 0.5, track: track)!.position.distance(to: before.position), 0, accuracy: 1e-6)
        // …and converges within a second.
        p.advance(to: 0.6, track: track)
        let partway = p.render(at: 0.6, track: track)!.position.distance(to: moved.position)
        XCTAssertGreaterThan(partway, 1)
        XCTAssertLessThan(partway, 30)
        for i in 1...54 { p.advance(to: 0.6 + Double(i) / 60, track: track) }   // frame by frame, as drawn
        XCTAssertEqual(p.render(at: 1.5, track: track)!.position.distance(to: moved.position), 0, accuracy: 0.05)
        // A teleport-sized correction snaps.
        let far = CarState(position: track.pose(atDistance: 1500).position, heading: 0, speed: 0)
        p.reconcile(server: far, at: 2, track: track)
        XCTAssertEqual(p.render(at: 2, track: track)!.position.distance(to: far.position), 0, accuracy: 1e-6)
    }

    /// Simulates a 40 ms each-way link: the host applies inputs late and its snapshots arrive late. With a
    /// host-authoritative model the local car should be shown where the host *will* have it once the input
    /// being pressed now arrives (one one-way latency ahead) — so steering reacts instantly. The prediction must
    /// track that far better than the raw (late) snapshot does.
    func testPredictionHidesLatency() {
        let track = RaceTracks.track(0)
        let start = track.pose(atDistance: 200)
        let latency = 0.04, frame = 1.0 / 60, dt = Racing.dt
        var server = CarState(position: start.position, heading: start.heading, speed: 200)
        var serverSeg: Int? = nil, serverInput = CarInput.none
        var serverHistory: [(time: Double, car: CarState)] = [(0, server)]
        var predictor = CarPredictor(), sender = RaceInputSender()
        var toHost: [(at: Double, input: CarInput, seq: Int)] = []
        var acks: [(at: Double, seq: Int)] = []
        var snaps: [(at: Double, car: CarState)] = []
        var latest = server
        var nextTick = dt, t = 0.0
        var samples: [(time: Double, predicted: Vec2, snapshot: Vec2)] = []
        // The player steers by what they see (the predicted car), with some extra weaving.
        func control(_ t: Double) -> CarInput {
            let seen = predictor.render(at: t, track: track) ?? latest
            let view = Racing.CarView(id: PlayerID("me"), x: seen.position.x, y: seen.position.y, heading: seen.heading,
                                      speed: seen.speed, lap: 0, progress: 0, place: 1)
            return CarInput(steer: autopilot(view, track: track).steer + sin(t * 3) * 0.4, throttle: 1)
        }
        while t < 4 {
            t += frame
            let input = control(t)
            if sender.shouldSend(input, at: t) {
                let seq = predictor.record(input, at: t)
                toHost.append((t + latency, input, seq))
            }
            while let first = toHost.first, first.at <= t {   // host receives
                serverInput = first.input
                acks.append((t + latency, first.seq))
                toHost.removeFirst()
            }
            while nextTick <= t {                              // host steps and broadcasts
                let out = RacePhysics.step(server, input: serverInput, track: track, segment: serverSeg, dt: dt)
                server = out.car; serverSeg = out.segment
                serverHistory.append((nextTick, server))
                snaps.append((nextTick + latency, server))
                nextTick += dt
            }
            while let a = acks.first, a.at <= t { predictor.acknowledge(a.seq, at: t); acks.removeFirst() }
            while let s = snaps.first, s.at <= t {
                predictor.reconcile(server: s.car, at: t, track: track)
                latest = s.car
                snaps.removeFirst()
            }
            predictor.advance(to: t, track: track)
            guard t > 1, let shown = predictor.render(at: t, track: track) else { continue }
            samples.append((t, shown.position, latest.position))
        }
        func serverPosition(at time: Double) -> Vec2? {
            guard let i = serverHistory.lastIndex(where: { $0.time <= time }), i + 1 < serverHistory.count else { return nil }
            let a = serverHistory[i], b = serverHistory[i + 1]
            return a.car.position.lerp(to: b.car.position, (time - a.time) / (b.time - a.time))
        }
        var predictedError: [Double] = [], snapshotError: [Double] = []
        for s in samples {
            guard let truth = serverPosition(at: s.time + latency) else { continue }
            predictedError.append(s.predicted.distance(to: truth))
            snapshotError.append(s.snapshot.distance(to: truth))
        }
        let meanPredicted = predictedError.reduce(0, +) / Double(predictedError.count)
        let meanSnapshot = snapshotError.reduce(0, +) / Double(snapshotError.count)
        XCTAssertGreaterThan(predictedError.count, 100)
        XCTAssertEqual(predictor.rtt, 2 * latency, accuracy: 0.03)
        XCTAssertLessThan(meanPredicted, 6, "prediction stays close to where the host will have the car")
        XCTAssertLessThan(meanPredicted, meanSnapshot / 2, "and is much better than showing the raw snapshot")
        XCTAssertLessThan(predictedError.max()!, 20, "corrections stay small")
        XCTAssertGreaterThan(server.speed, 200, "the car kept racing on the road")
    }

    // MARK: RaceClient

    func testClientFramePredictsMyCarAndInterpolatesOthers() {
        let client = RaceClient(me: me)
        XCTAssertNil(client.frame(at: 0))
        let track = RaceTracks.track(0)
        let pose = track.pose(atDistance: 300)
        let mine = car(me, pose.position.x, pose.position.y, heading: pose.heading, speed: 200)
        client.receive(view(tick: 10, cars: [mine, car(other, 0, -520)]), at: 1.0)
        client.receive(view(tick: 11, cars: [mine, car(other, 10, -520)]), at: 1.0 + Racing.dt)
        XCTAssertNotNil(client.track)
        client.recordInput(CarInput(steer: 0, throttle: 1), at: 1.0)
        let frame = client.frame(at: 1.0 + Racing.dt + client.buffer.delay - Racing.dt / 2)!
        let otherX = frame.view.car(other)!.x
        XCTAssertGreaterThan(otherX, 0)
        XCTAssertLessThan(otherX, 10, "the other car is interpolated between snapshots")
        XCTAssertNotEqual(frame.view.car(me)!.position, mine.position, "my car is predicted ahead of the snapshot")
        XCTAssertLessThan(frame.camera.distance(to: mine.position), 120, "the camera follows my car")

        // After my finish the car keeps being predicted, coasting hands-off like the host does.
        let done = car(me, pose.position.x, pose.position.y, heading: pose.heading, speed: 200, finish: 60)
        client.receive(view(tick: 12, cars: [done, car(other, 20, -520)]), at: 1.2)
        XCTAssertTrue(client.predictor.isActive)
        XCTAssertEqual(client.predictor.history.last?.input, CarInput.none)
        // Race over: no prediction, the snapshot is shown as-is.
        client.receive(view(tick: 13, phase: .finished, cars: [done, car(other, 20, -520)]), at: 2)
        XCTAssertFalse(client.predictor.isActive)
        // A different track resets the buffer.
        client.receive(view(tick: 3, phase: .countdown, cars: [car(me, 1, 1)], trackID: 2), at: 3)
        XCTAssertEqual(client.trackID, 2)
        XCTAssertEqual(client.buffer.count, 1)
    }

    func testClientIgnoresOutOfOrderSnapshotsAndUsesAcks() {
        let client = RaceClient(me: me)
        client.receive(view(tick: 5, phase: .countdown, cars: [car(me, 0, 0)]), at: 0)
        client.receive(view(tick: 4, phase: .countdown, cars: [car(me, 50, 0)]), at: 0.01)
        XCTAssertEqual(client.buffer.latestSnapshot?.car(me)?.x, 0)
        let seq = client.recordInput(CarInput(steer: 0, throttle: 1), at: 1)
        client.receive(Racing.PrivateView(bestLap: nil, place: 1, ack: seq), at: 1.03)
        XCTAssertEqual(client.predictor.rtt, 0.03, accuracy: 1e-9)
        client.receive(Racing.PrivateView(bestLap: nil, place: 1, ack: seq), at: 1.5)   // re-sent copy: no new sample
        XCTAssertEqual(client.predictor.rtt, 0.03, accuracy: 1e-9)
        // Controls: sent on change, paced otherwise, numbered upwards.
        let held = CarInput(steer: 1, throttle: 1)
        guard case let .input(steer, throttle, first, _, _)? = client.action(for: held, at: 2) else { return XCTFail() }
        XCTAssertEqual(steer, 1)
        XCTAssertEqual(throttle, 1)
        XCTAssertGreaterThan(first, seq)
        XCTAssertNil(client.action(for: held, at: 2.05))
        guard case let .input(_, _, second, _, _)? = client.action(for: held, at: 2.11) else { return XCTFail() }
        XCTAssertEqual(second, first + 1)
        // Track 0's middle is off the road; a point on its centre line is on it.
        XCTAssertFalse(client.isOnRoad(car(me, 0, 0)), "the infield is off the road")
        let onRoad = RaceTracks.track(0).centerline.points[0]
        XCTAssertTrue(client.isOnRoad(car(me, onRoad.x, onRoad.y)))
        XCTAssertTrue(RaceClient(me: me).isOnRoad(car(me, 0, 0)), "no track yet: assume on the road")
    }

    // MARK: Camera

    func testCameraShowsAboutAQuarterOfTheLap() {
        let track = RaceTracks.track(0)
        let size = Vec2(390, 844)
        let scale = RaceCamera.scale(viewSize: size, trackLength: track.length)
        XCTAssertEqual(size.length / scale, track.length * RaceCamera.visibleFraction, accuracy: 1)
        let center = RaceCamera.toScreen(Vec2(10, 20), camera: Vec2(10, 20), heading: 1.2, scale: scale, viewSize: size)
        XCTAssertEqual(center, Vec2(195, 844 * RaceCamera.anchor.y))
        let fit = RaceCamera.fit(bounds: track.bounds!, side: 100, padding: 8)
        let corner = (track.bounds!.max - fit.origin) * fit.scale + fit.inset
        XCTAssertLessThanOrEqual(corner.x, 92 + 1e-9)
        XCTAssertLessThanOrEqual(corner.y, 92 + 1e-9)
        XCTAssertEqual(RaceCamera.scale(viewSize: .zero, trackLength: 100), 1)
    }

    func testChaseCameraPointsTheCarUpAndKeepsLeftOnTheLeft() {
        let size = Vec2(400, 800)
        let anchor = Vec2(400 * RaceCamera.anchor.x, 800 * RaceCamera.anchor.y)
        // Whichever way the car faces, the road ahead is straight up the screen and its left is screen-left.
        for heading in [0, 0.7, .pi / 2, .pi, -2.0] {
            let carPos = Vec2(100, -50)
            let forward = Vec2(angle: heading)
            let ahead = RaceCamera.toScreen(carPos + forward * 10, camera: carPos, heading: heading, scale: 2, viewSize: size)
            XCTAssertEqual(ahead.x, anchor.x, accuracy: 1e-9)
            XCTAssertEqual(ahead.y, anchor.y - 20, accuracy: 1e-9)
            // `right` is the car's right on a y-down screen (`CarState.right`).
            let right = RaceCamera.toScreen(carPos + forward.perpendicular * 10, camera: carPos, heading: heading,
                                            scale: 2, viewSize: size)
            XCTAssertEqual(right.x, anchor.x + 20, accuracy: 1e-9)
            XCTAssertEqual(right.y, anchor.y, accuracy: 1e-9)
        }
    }

    func testCameraHeadingFollowsTheCarSmoothly() {
        let client = RaceClient(me: me)
        client.receive(view(tick: 1, cars: [car(me, 0, 0, heading: 0)]), at: 0)
        XCTAssertEqual(client.frame(at: 0.2)?.cameraHeading ?? .nan, 0, accuracy: 1e-6)
        client.receive(view(tick: 2, cars: [car(me, 0, 0, heading: 1.5)]), at: 0.3)
        client.receive(view(tick: 3, cars: [car(me, 0, 0, heading: 1.5)]), at: 0.4)
        var last = 0.0
        for i in 1...40 {
            guard let heading = client.frame(at: 0.6 + Double(i) / 60)?.cameraHeading else { return XCTFail("no frame") }
            XCTAssertGreaterThanOrEqual(heading, last - 1e-9, "turns steadily toward the car, never overshooting back")
            last = heading
        }
        XCTAssertEqual(last, 1.5, accuracy: 0.05, "catches up within a fraction of a second")
    }

    func testCameraStartsTurningGentlyAndNeverOvershoots() {
        // A spring, not a rigid mount or a plain exponential: when the car turns, the view's turn rate builds up
        // from zero instead of jumping, and it settles without swinging past the car.
        let client = RaceClient(me: me)
        client.receive(view(tick: 1, cars: [car(me, 0, 0, heading: 0)]), at: 0)
        _ = client.frame(at: 0.2)
        client.receive(view(tick: 2, cars: [car(me, 0, 0, heading: 1)]), at: 0.3)
        client.receive(view(tick: 3, cars: [car(me, 0, 0, heading: 1)]), at: 0.4)
        var headings: [Double] = []
        for i in 1...120 {
            guard let h = client.frame(at: 0.5 + Double(i) / 120)?.cameraHeading else { return XCTFail("no frame") }
            headings.append(h)
        }
        let firstStep = headings[1] - headings[0]
        let biggestStep = zip(headings.dropFirst(), headings).map { $0 - $1 }.max()!
        XCTAssertLessThan(firstStep, biggestStep * 0.6, "the swing eases in")
        XCTAssertTrue(headings.allSatisfy { $0 <= 1 + 1e-9 }, "never past the car")
        XCTAssertEqual(headings.last!, 1, accuracy: 0.02, "settled within a second")
    }

    // MARK: Steering ramp

    func testSteerRampPressRegistersAtOnceThenBuildsAlongAnSCurve() {
        var ramp = SteerRamp()
        XCTAssertEqual(ramp.update(target: 1, dt: 0), 0, "no time, no change")
        let first = ramp.update(target: 1, dt: 0.001)
        XCTAssertGreaterThanOrEqual(first, SteerRamp.pressLock, "a press turns the car straight away")
        XCTAssertLessThan(first, SteerRamp.pressLock + 0.01, "but only gently")
        // Build up in 1/120 s frames and check the shape: slow, faster, slow, reaching full lock on time.
        var values = [first]
        var t = 0.001
        while t < SteerRamp.rampUpTime + 0.02 {
            values.append(ramp.update(target: 1, dt: 1.0 / 120))
            t += 1.0 / 120
        }
        let steps = zip(values.dropFirst(), values).map { $0 - $1 }
        XCTAssertTrue(steps.allSatisfy { $0 >= -1e-12 }, "never backs off while held")
        let middle = steps[steps.count / 2 - 2]
        XCTAssertLessThan(steps[0], middle * 0.5, "eases in")
        XCTAssertEqual(ramp.value, 1, "full lock after rampUpTime")
        // Halfway through the ramp the lock is halfway between the press lock and full (smoothstep midpoint).
        var half = SteerRamp()
        _ = half.update(target: 1, dt: 1e-6)
        _ = half.update(target: 1, dt: SteerRamp.rampUpTime / 4)
        XCTAssertEqual(half.update(target: 1, dt: SteerRamp.rampUpTime / 4), (1 + SteerRamp.pressLock) / 2, accuracy: 0.01)
    }

    func testSteerRampReleasesAndSwitchesSmoothly() {
        var ramp = SteerRamp()
        for _ in 0..<20 { _ = ramp.update(target: 1, dt: 0.033) }
        XCTAssertEqual(ramp.value, 1)
        XCTAssertEqual(ramp.update(target: 0, dt: SteerRamp.releaseTime / 2), 0.5, accuracy: 1e-9,
                       "letting go straightens up at a steady rate")
        XCTAssertEqual(ramp.update(target: 0, dt: SteerRamp.releaseTime / 2), 0, accuracy: 1e-9)
        // Pressed again mid-release: carries on from where the wheel is (never below the press lock).
        for _ in 0..<20 { _ = ramp.update(target: 1, dt: 0.033) }
        let releasing = ramp.update(target: 0, dt: SteerRamp.releaseTime * 0.3)
        XCTAssertGreaterThanOrEqual(ramp.update(target: 1, dt: 0.001), releasing)
        // Switching sides unwinds through straight first, then presses the other way.
        for _ in 0..<20 { _ = ramp.update(target: 1, dt: 0.033) }
        let unwinding = ramp.update(target: -1, dt: SteerRamp.switchTime / 2)
        XCTAssertEqual(unwinding, 0.5, accuracy: 1e-9, "still turning the old way, less")
        let switched = ramp.update(target: -1, dt: SteerRamp.switchTime / 2 + 0.001)
        XCTAssertLessThanOrEqual(switched, -SteerRamp.pressLock)
        XCTAssertGreaterThan(switched, -SteerRamp.pressLock - 0.01)
        for _ in 0..<20 { _ = ramp.update(target: -5, dt: 0.05) }
        XCTAssertEqual(ramp.value, -1, "targets are clamped")
        XCTAssertGreaterThan(ramp.update(target: 0, dt: 10), -1, "a long stall moves at most one 0.1 s step")
        let before = ramp.value
        XCTAssertEqual(ramp.update(target: 1, dt: .nan), before, "bad dt is ignored")
        // Partial analog targets never overshoot.
        var soft = SteerRamp()
        XCTAssertEqual(soft.update(target: 0.2, dt: 0.016), 0.2, accuracy: 1e-9)
        for _ in 0..<10 { _ = soft.update(target: 0.6, dt: 0.1) }
        XCTAssertEqual(soft.value, 0.6, accuracy: 1e-9)
        for _ in 0..<10 { _ = soft.update(target: 0.3, dt: 0.1) }
        XCTAssertEqual(soft.value, 0.3, accuracy: 1e-9)
    }

    func testSteerRampTapIsASmallCorrection() {
        // A 100 ms tap, sampled at the 30 Hz input rate, then let go: it clearly steers, but turns the car only a
        // few degrees (the old instant 45 % lock and 0.12 s ramp made the same tap a ~20 degree swerve).
        var ramp = SteerRamp()
        var integral = 0.0
        for i in 0..<12 {
            let held: Double = i < 3 ? 1 : 0
            integral += ramp.update(target: held, dt: 1.0 / 30) / 30
        }
        let degrees = integral * RacePhysics.params.turnRate * 180 / .pi
        XCTAssertGreaterThan(degrees, 3, "a tap steers")
        XCTAssertLessThan(degrees, 12, "but only a little")
        XCTAssertEqual(ramp.value, 0)
    }

    func testSteerRampCurveInverse() {
        for f in stride(from: 0.0, through: 1.0, by: 0.1) {
            XCTAssertEqual(SteerRamp.curveFraction(of: SteerRamp.heldLock(f)), f, accuracy: 1e-6)
        }
        XCTAssertEqual(SteerRamp.curveFraction(of: 0.1), 0)
        XCTAssertEqual(SteerRamp.curveFraction(of: 1), 1)
    }

    func testLockIsTrimmedOnlyAtSpeed() {
        let top = RacePhysics.params.maxSpeed
        XCTAssertEqual(SteerRamp.lockScale(speed: 0), 1)
        XCTAssertEqual(SteerRamp.lockScale(speed: SteerRamp.trimFromSpeed), 1)
        XCTAssertEqual(SteerRamp.lockScale(speed: top), SteerRamp.highSpeedLock, accuracy: 1e-12)
        XCTAssertEqual(SteerRamp.lockScale(speed: top * 2), SteerRamp.highSpeedLock, accuracy: 1e-12)
        XCTAssertEqual(SteerRamp.lockScale(speed: -top), SteerRamp.highSpeedLock, accuracy: 1e-12, "reversing too")
        XCTAssertEqual(SteerRamp.lockScale(speed: .nan), 1)
        var last = 1.0
        for v in stride(from: 0.0, through: top, by: 10) {
            let s = SteerRamp.lockScale(speed: v)
            XCTAssertLessThanOrEqual(s, last + 1e-12)
            last = s
        }
    }

    func testClientRampsHeldSteering() {
        let client = RaceClient(me: me)
        XCTAssertEqual(client.rampedSteer(target: 0, at: 10), 0)
        let pressed = client.rampedSteer(target: 1, at: 10.001)
        XCTAssertGreaterThan(pressed, SteerRamp.pressLock, "touch-down steers even right after an input tick")
        XCTAssertLessThan(pressed, 0.5)
        for i in 1...12 { _ = client.rampedSteer(target: 1, at: 10 + 0.033 * Double(i)) }
        XCTAssertEqual(client.rampedSteer(target: 1, at: 10.5), 1, "no car to predict yet: full lock")
        XCTAssertGreaterThan(client.rampedSteer(target: 0, at: 10.533), 0, "release eases out")
        XCTAssertEqual(client.rampedSteer(target: 0, at: 10.533 + SteerRamp.releaseTime), 0, "and finishes promptly")
    }

    // MARK: Frame pacing

    func testRenderClockPacesFramesEvenlyAndTracksTheWallClock() {
        var clock = RenderClock()
        XCTAssertEqual(clock.time(wall: 5, frameDelta: nil), 5, "starts on the wall clock")
        var state: UInt64 = 7
        var last = 5.0, steps: [Double] = []
        var wall = 5.0
        for _ in 0..<600 {
            wall += 1.0 / 120
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let noise = (Double(state >> 11) / Double(1 << 53) - 0.5) * 0.004   // +-2 ms callback jitter
            let t = clock.time(wall: wall + noise, frameDelta: 1.0 / 120)
            steps.append(t - last)
            last = t
        }
        XCTAssertLessThan(steps.map { abs($0 - 1.0 / 120) }.max()!, 0.00025, "frame steps stay within 0.25 ms of even")
        XCTAssertEqual(last, wall, accuracy: 0.002, "no drift from the wall clock")
        // A hitch (or a suspended app) jumps straight to the wall clock; time never runs backwards.
        XCTAssertEqual(clock.time(wall: wall + 1, frameDelta: 1.0 / 120), wall + 1)
        XCTAssertEqual(clock.time(wall: wall, frameDelta: 1.0 / 120), wall + 1, "never backwards")
        XCTAssertEqual(clock.time(wall: .nan, frameDelta: 1.0 / 120), wall + 1)
        XCTAssertEqual(clock.time(wall: wall + 2, frameDelta: -1), wall + 2, "a bad interval falls back to the wall clock")
    }

    func testClientFrameUsesTheDisplayClock() {
        let client = RaceClient(me: me)
        client.receive(view(tick: 1, cars: [car(me, 0, 0)]), at: 0)
        XCTAssertNotNil(client.frame(wall: 1, displayTime: 500))
        XCTAssertNotNil(client.frame(wall: 1.0101, displayTime: 500 + 1.0 / 120))
    }

    // MARK: Prediction rendering

    func testPredictionRendersContinuouslyAcrossStepsAndSlightlyEarlyFrames() {
        let track = RaceTracks.track(0)
        let pose = track.pose(atDistance: 300)
        var predictor = CarPredictor()
        predictor.record(CarInput(steer: 0.5, throttle: 1), at: 0)
        predictor.reconcile(server: CarState(position: pose.position, heading: pose.heading, speed: 200), at: 1, track: track)
        let base = predictor.stateTime
        // Rendering more than a step past the last advance covers the whole gap (it used to stop after one step,
        // so a snapshot reconciled between frames measured its correction from the wrong place).
        guard let far = predictor.render(at: base + Racing.dt * 2.5, track: track) else { return XCTFail() }
        var manual = predictor
        manual.advance(to: base + Racing.dt * 2.5, track: track)
        guard let stepped = manual.render(at: base + Racing.dt * 2.5, track: track) else { return XCTFail() }
        XCTAssertEqual(far.position.distance(to: stepped.position), 0, accuracy: 0.05)
        // A frame drawn a millisecond before the newest step extrapolates back along the motion: no freeze.
        guard let early = predictor.render(at: base - 0.002, track: track),
              let now = predictor.render(at: base, track: track),
              let later = predictor.render(at: base + 0.002, track: track) else { return XCTFail() }
        XCTAssertEqual(early.position.distance(to: now.position), now.speed * 0.002, accuracy: 0.01)
        XCTAssertEqual(early.position.distance(to: now.position), now.position.distance(to: later.position), accuracy: 0.01)
        XCTAssertLessThan(early.heading, now.heading, "still turning right")
    }

    func testCorrectionsBlendOutWithoutAVelocityStep() {
        // The visual correction starts moving gently: the first frame after a correction lands barely moves it,
        // so the chase camera pinned to the car doesn't jolt 30 times a second.
        let track = RaceTracks.track(0)
        let pose = track.pose(atDistance: 300)
        var predictor = CarPredictor()
        predictor.record(CarInput(steer: 0, throttle: 1), at: 0)
        let server = CarState(position: pose.position, heading: pose.heading, speed: 200)
        predictor.reconcile(server: server, at: 1, track: track)
        let frame = 1.0 / 120
        predictor.advance(to: 1.2, track: track)
        let atCorrection = predictor.render(at: 1.2, track: track)!.position
        var moved = server
        moved.position += Vec2(angle: pose.heading).perpendicular * 6
        predictor.reconcile(server: moved, at: 1.2, track: track)
        let start = predictor.offset.length
        XCTAssertGreaterThan(start, 4)
        XCTAssertEqual(predictor.render(at: 1.2, track: track)!.position.distance(to: atCorrection), 0, accuracy: 1e-6,
                       "no jump where the correction lands")
        var lengths = [start]
        for i in 1...60 {
            predictor.advance(to: 1.2 + Double(i) * frame, track: track)
            lengths.append(predictor.offset.length)
        }
        let first = lengths[0] - lengths[1], later = lengths[6] - lengths[7]
        XCTAssertLessThan(first, later, "eases out of the correction")
        // The correction also carries the difference in velocity between the old and new prediction (so the drawn
        // motion doesn't change speed in one frame; `RaceSmoothnessTests` measures that end to end): it may swell
        // by a hair before it shrinks, never by much.
        XCTAssertLessThan(lengths.max()!, start * 1.1, "never grows much")
        XCTAssertLessThan(lengths.last!, start * 0.1, "mostly gone within half a second")
    }

    func testReplayStartsFromTheInputTheHostAcknowledged() {
        var predictor = CarPredictor()
        let a = predictor.record(CarInput(steer: -1, throttle: 1), at: 0)
        let b = predictor.record(CarInput(steer: 1, throttle: 1), at: 0.05)
        predictor.acknowledge(a, at: 0.1)
        XCTAssertEqual(predictor.replayInput(at: 0.07).steer, 1, "not yet acknowledged, but sent by then")
        predictor.acknowledge(b, at: 0.12)
        XCTAssertEqual(predictor.replayInput(at: 0.01).steer, 1, "the host already uses b: never replay a")
        XCTAssertEqual(predictor.input(at: 0.01).steer, -1)
    }
}
