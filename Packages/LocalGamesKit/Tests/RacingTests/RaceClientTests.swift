import XCTest
import GameCore
import RealtimeKit
@testable import Racing

final class RaceClientTests: XCTestCase {
    private let me = PlayerID("p1")
    private let other = PlayerID("p2")

    private func view(tick: Int, phase: Racing.Phase = .racing, cars: [Racing.CarView], trackID: Int = 0) -> Racing.PublicView {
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
        p.advance(to: 1.5, track: track)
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
        let frame = client.frame(at: 1.0 + Racing.dt + 0.1 - Racing.dt / 2)!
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
        guard case let .input(steer, throttle, first)? = client.action(for: held, at: 2) else { return XCTFail() }
        XCTAssertEqual(steer, 1)
        XCTAssertEqual(throttle, 1)
        XCTAssertGreaterThan(first, seq)
        XCTAssertNil(client.action(for: held, at: 2.05))
        guard case let .input(_, _, second)? = client.action(for: held, at: 2.11) else { return XCTFail() }
        XCTAssertEqual(second, first + 1)
        XCTAssertFalse(client.isOnRoad(car(me, 0, 0)), "the oval's infield is grass")
        XCTAssertTrue(client.isOnRoad(car(me, 900, 0)))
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

    // MARK: Steering ramp

    func testSteerRampEasesInAndReleasesQuickly() {
        var ramp = SteerRamp()
        XCTAssertEqual(ramp.update(target: 1, dt: 0), 0, "no time, no change")
        let early = ramp.update(target: 1, dt: 0.016)
        XCTAssertGreaterThanOrEqual(early, SteerRamp.pressLock, "a tap turns the car straight away")
        XCTAssertLessThan(early, 1, "but isn't full lock yet")
        for _ in 0..<4 { _ = ramp.update(target: 1, dt: 0.033) }
        XCTAssertEqual(ramp.value, 1, "holding builds to full lock")
        _ = ramp.update(target: 0, dt: SteerRamp.releaseTime + 0.01)
        XCTAssertEqual(ramp.value, 0, "letting go straightens up promptly")
        // Switching sides jumps straight to a partial lock the other way, then builds from there.
        for _ in 0..<6 { _ = ramp.update(target: 1, dt: 0.033) }
        let switched = ramp.update(target: -1, dt: 0.001)
        XCTAssertLessThanOrEqual(switched, -SteerRamp.pressLock)
        XCTAssertGreaterThan(switched, -1)
        for _ in 0..<20 { _ = ramp.update(target: 5, dt: 0.05) }
        XCTAssertEqual(ramp.value, 1, "targets are clamped")
        XCTAssertLessThan(ramp.update(target: 0, dt: 10), 1, "a long stall moves at most one 0.1 s step")
        let before = ramp.value
        XCTAssertEqual(ramp.update(target: 1, dt: .nan), before, "bad dt is ignored")
    }

    func testSteerRampTapTurnsMeaningfully() {
        // An 80 ms tap sampled at the 30 Hz input rate averages well over the press lock, so short taps steer.
        var ramp = SteerRamp()
        var total = 0.0
        for _ in 0..<3 { total += ramp.update(target: 1, dt: 0.027) }
        XCTAssertGreaterThan(total / 3, 0.6)
        // Partial analog targets (none today, but clamp-safe) never overshoot.
        var soft = SteerRamp()
        XCTAssertEqual(soft.update(target: 0.3, dt: 0.016), 0.3, accuracy: 1e-9)
    }

    func testClientRampsHeldSteering() {
        let client = RaceClient(me: me)
        XCTAssertEqual(client.rampedSteer(target: 0, at: 10), 0)
        let pressed = client.rampedSteer(target: 1, at: 10.001)
        XCTAssertGreaterThan(pressed, SteerRamp.pressLock, "touch-down steers even right after an input tick")
        XCTAssertLessThan(pressed, 1)
        for i in 1...6 { _ = client.rampedSteer(target: 1, at: 10 + 0.033 * Double(i)) }
        XCTAssertEqual(client.rampedSteer(target: 1, at: 10.3), 1)
        XCTAssertEqual(client.rampedSteer(target: 0, at: 10.4), 0, "release straightens within a tick or two")
    }
}
