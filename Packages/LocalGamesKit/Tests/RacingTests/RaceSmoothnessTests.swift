import XCTest
import GameCore
import RealtimeKit
import Networking
@testable import Racing

/// Frame smoothness. The chase camera is pinned to my kart, so any wobble in where my kart is drawn moves the whole
/// world on screen (what the owner saw as "screen tearing", including against the computer). The simulation runs at
/// 30 steps a second and the screen at 60 or 120 frames; these tests check what is drawn in between.
final class RaceSmoothnessTests: XCTestCase {
    // MARK: Measures

    /// Third difference of a path sampled once per display frame: how suddenly the motion changes from one frame
    /// to the next. A smooth path at racing speed scores near 0; a velocity kink at every simulation step shows as
    /// a spike on every fourth frame at 120 Hz.
    static func jerk(_ p: [Vec2]) -> [Double] {
        guard p.count > 3 else { return [] }
        return (0..<(p.count - 3)).map { i -> Double in
            let ahead: Vec2 = p[i + 3] - p[i + 2] * 3
            let behind: Vec2 = p[i + 1] * 3 - p[i]
            return (ahead + behind).length
        }
    }

    static func rms(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        return (values.map { $0 * $0 }.reduce(0, +) / Double(values.count)).squareRoot()
    }

    // MARK: The curve

    func testCurvePassesThroughBothEndsAndKeepsTheVelocity() {
        let p0 = Vec2(0, 0), p1 = Vec2(8, 1)
        let m0 = Vec2(8, 0), m1 = Vec2(7.8, 2)
        XCTAssertEqual(RaceCurve.point(p0, m0, p1, m1, 0).distance(to: p0), 0, accuracy: 1e-9)
        XCTAssertEqual(RaceCurve.point(p0, m0, p1, m1, 1).distance(to: p1), 0, accuracy: 1e-9)
        // The slope at each end is the tangent given there (so neighbouring segments join without a kink).
        let h = 1e-5
        let start = (RaceCurve.point(p0, m0, p1, m1, h) - p0) * (1 / h)
        let end = (p1 - RaceCurve.point(p0, m0, p1, m1, 1 - h)) * (1 / h)
        XCTAssertEqual(start.distance(to: m0), 0, accuracy: 1e-3)
        XCTAssertEqual(end.distance(to: m1), 0, accuracy: 1e-3)
    }

    func testCurveFallsBackToAStraightLineWhenTheTangentsDontFit() {
        // A wall hit: arriving fast, leaving almost stopped. A cubic would overshoot, so the line is used.
        let p0 = Vec2(0, 0), p1 = Vec2(2, 0)
        XCTAssertFalse(RaceCurve.tangentsFit(p0, Vec2(9, 0), p1, Vec2(1, 0)))
        XCTAssertEqual(RaceCurve.point(p0, Vec2(9, 0), p1, Vec2(1, 0), 0.5).distance(to: Vec2(1, 0)), 0, accuracy: 1e-9)
        // Standing still: nothing to curve.
        XCTAssertFalse(RaceCurve.tangentsFit(p0, .zero, Vec2(0.01, 0), .zero))
        XCTAssertFalse(RaceCurve.tangentsFit(p0, Vec2(.nan, 0), p1, Vec2(2, 0)))
        // Ordinary racing: a gentle bend fits, and the curve stays between the ends.
        XCTAssertTrue(RaceCurve.tangentsFit(p0, Vec2(8, 0), Vec2(8, 0.5), Vec2(8, 1)))
        for k in 0...10 {
            let x = RaceCurve.point(p0, Vec2(8, 0), Vec2(8, 0.5), Vec2(8, 1), Double(k) / 10).x
            XCTAssertGreaterThanOrEqual(x, -1e-9)
            XCTAssertLessThanOrEqual(x, 8 + 1e-9)
        }
    }

    // MARK: My kart

    /// My kart turning steadily at racing speed, drawn at 120 Hz straight from the predictor: no kink at the steps.
    func testPredictedKartIsDrawnWithoutAKinkAtEverySimulationStep() {
        let track = RaceTracks.track(0)
        let pose = track.pose(atDistance: 300)
        var predictor = CarPredictor()
        predictor.record(CarInput(steer: 0.5, throttle: 1), at: 0)
        predictor.reconcile(server: CarState(position: pose.position, heading: pose.heading, speed: 220), at: 1,
                            track: track)
        var drawn: [Vec2] = []
        var t = 1.0
        // Half a second: still on the road (off it, the grass and the wall change the motion for real).
        for _ in 0..<60 {
            t += 1.0 / 120
            predictor.advance(to: t, track: track)
            guard let car = predictor.render(at: t, track: track) else { return XCTFail() }
            drawn.append(car.position)
        }
        let jerks = Self.jerk(drawn)
        // Moving ~1.8 units a frame round a bend: drawing by coasting on from the last step and then jumping onto
        // the next spiked to about 0.08 here on every fourth frame; the curve stays well below that.
        XCTAssertLessThan(jerks.max() ?? 1, 0.012, "no step kinks")
        // Still where the simulation says at every step (the curve passes through each step exactly).
        XCTAssertEqual(predictor.render(at: predictor.stateTime, track: track)?.position.distance(to: predictor.state!.position) ?? 1,
                       0, accuracy: 1e-6)
    }

    /// The prediction runs one step ahead of the frame being drawn, so a frame always falls inside a step.
    func testPredictionStaysOneStepAheadOfTheFrame() {
        let track = RaceTracks.track(0)
        let pose = track.pose(atDistance: 300)
        var predictor = CarPredictor()
        predictor.record(CarInput(steer: 0, throttle: 1), at: 0)
        predictor.reconcile(server: CarState(position: pose.position, heading: pose.heading, speed: 200), at: 1,
                            track: track)
        for k in 1...50 {
            let t = 1 + Double(k) * 0.0071
            predictor.advance(to: t, track: track)
            XCTAssertGreaterThanOrEqual(predictor.stateTime, t - 1e-6)
            XCTAssertLessThan(predictor.stateTime, t + Racing.dt + 1e-6)
        }
    }

    /// Flying off a spoon ramp: the height drawn between steps is continuous, landing included.
    func testAirHeightIsContinuousAcrossSteps() {
        let course = RaceCourse.course(6)
        let track = course.track
        let pose = track.pose(atDistance: 700)
        var predictor = CarPredictor()
        predictor.record(CarInput(steer: 0, throttle: 1), at: 0)
        var kart = KartState()
        kart.air = 12
        kart.airSteps = 12
        predictor.reconcile(server: CarState(position: pose.position, heading: pose.heading, speed: 200), kart: kart,
                            at: 1, course: course)
        var last: Double?
        var t = 1.0
        var biggest = 0.0
        for _ in 0..<80 {
            t += 1.0 / 120
            predictor.advance(to: t, course: course)
            let h = predictor.airHeight(at: t)
            if let last { biggest = max(biggest, abs(h - last)) }
            last = h
        }
        XCTAssertLessThan(biggest, 2.5, "no jumps in height between frames")
        XCTAssertEqual(last ?? 1, 0, accuracy: 1e-9, "back on the road")
    }

    // MARK: Other karts

    func testOtherKartsAreInterpolatedOnACurveThatPassesThroughTheSnapshots() {
        func view(_ tick: Int, _ car: Racing.CarView) -> Racing.PublicView {
            Racing.PublicView(tick: tick, phase: .racing, countdown: 0, raceTime: Double(tick) * Racing.dt, trackID: 0,
                              laps: 3, closing: nil, cars: [car])
        }
        // A kart turning steadily: three snapshots along a circle of radius 120 at 240 units/s. As in the
        // simulation, each snapshot's heading is the direction of the step that led into it.
        let id = PlayerID("p2"), r = 120.0, v = 240.0, w = v / r
        func onCircle(_ k: Int) -> Racing.CarView {
            let a = w * Racing.dt * Double(k)
            let chord = 2 * r * sin(w * Racing.dt / 2)
            return Racing.CarView(id: id, x: r * sin(a), y: r * (1 - cos(a)), heading: a - w * Racing.dt / 2,
                                  speed: chord / Racing.dt, lap: 0, progress: 0, place: 1)
        }
        let a = view(1, onCircle(1)), b = view(2, onCircle(2)), c = view(3, onCircle(3))
        var drawn: [Vec2] = []
        for (from, to) in [(a, b), (b, c)] {
            for k in 0..<4 { drawn.append(RaceInterpolation.interpolate(from, to, Double(k) / 4).cars[0].position) }
        }
        drawn.append(c.cars[0].position)
        XCTAssertEqual(RaceInterpolation.interpolate(a, b, 0).cars[0].position.distance(to: a.cars[0].position), 0, accuracy: 1e-9)
        XCTAssertEqual(RaceInterpolation.interpolate(a, b, 1).cars[0].position.distance(to: b.cars[0].position), 0, accuracy: 1e-9)
        // Close to the true circle all the way (straight lines cut the corner; the curve follows it).
        for (i, p) in drawn.enumerated() {
            XCTAssertEqual(p.distance(to: Vec2(0, r)), r, accuracy: 0.02, "frame \(i)")
        }
    }

    // MARK: End to end

    struct Run {
        /// My kart as drawn on each display frame, from one second into the race.
        var mine: [Vec2] = []
        /// The rival relative to my kart on each frame.
        var relative: [Vec2] = []
        /// Each frame's time, and the frames on which my predicted kart was knocked (a bump: the two karts start
        /// side by side and drive the same line).
        var times: [Double] = []
        var knocks: [Double] = []
        /// The rival as the snapshot buffer shows it on each frame (world position): how a rival away from my kart is
        /// drawn (one beside me is drawn on my own timeline instead).
        var rival: [Vec2] = []
    }

    /// A race against one autopiloted rival: the real `Racing` reducer as the host, stepped at 30 Hz (each tick a
    /// little late), joined to this phone's `RaceClient` by a loopback with `latency` and arrival `jitter`, drawn
    /// at `refresh` Hz through `RaceClient.frame(wall:displayTime:)` exactly as the 3D view does (display time on
    /// the even vsync clock, the wall clock read with jitter).
    /// With `link`, both directions go over that made-up link instead (`LinkModel`: stalls, bursts and loss).
    static func loopback(seconds: Double = 5, latency: Double, jitter: Double, refresh: Double = 120,
                         seed: UInt64 = 7, link: LaggedTransport.Settings? = nil, adaptive: Bool = true) throws -> Run {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 2, seed: 42)
        let me = sim[0], rival = sim[1]
        let client = RaceClient(me: me)
        var rng = seed
        func noise() -> Double {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Double(rng >> 11) / Double(1 << 53)
        }
        client.adaptsDelay = adaptive
        var up = link.map { LinkModel(settings: $0, seed: seed) }
        var down = link.map { LinkModel(settings: $0, seed: seed &+ 1) }
        /// When something sent now arrives (`nil`: lost).
        func arrival(_ model: inout LinkModel?, _ now: Double) -> Double? {
            guard model != nil else { return now + latency + noise() * jitter }
            return model!.deliveryTime(sentAt: now, reliable: false)
        }
        var toHost: [(at: Double, action: Racing.Action)] = []
        var toClient: [(at: Double, view: Racing.PublicView, priv: Racing.PrivateView)] = []
        let frame = 1.0 / refresh
        var nextTick = Racing.dt, nextInput = 0.0, t = 0.0
        var run = Run()
        var lastPush = 0.0
        let track = RaceTracks.track(sim.publicView().trackID)
        while t < seconds + Double(Racing.countdownSteps) * Racing.dt {
            t += frame
            while let first = toHost.first, first.at <= t {
                try? sim.send(first.action, as: me)
                toHost.removeFirst()
            }
            while nextTick + noise() * jitter <= t {
                let view = sim.publicView()
                if let car = view.car(rival), view.phase == .racing {
                    let drive = autopilot(car, track: track)
                    try? sim.send(.input(steer: drive.steer, throttle: drive.throttle), as: rival)
                }
                try sim.step()
                if let at = arrival(&down, t) {
                    let index = toClient.firstIndex { $0.at > at } ?? toClient.endIndex
                    toClient.insert((at, sim.publicView(), sim.privateView(for: me)), at: index)
                }
                nextTick += Racing.dt
            }
            while let first = toClient.first, first.at <= t {
                client.receive(first.view, first.priv, at: first.at)
                toClient.removeFirst()
            }
            let drawn = client.frame(wall: t + noise() * jitter, displayTime: t)
            if t >= nextInput {
                nextInput = t + 0.033
                if let mine = drawn?.view.car(me) {
                    let steer = min(max(autopilot(mine, track: track).steer + sin(t * 2.5) * 0.35, -1), 1)
                    if let action = client.action(for: CarInput(steer: steer, throttle: 1), at: t),
                       let at = link == nil ? t + latency : arrival(&up, t) {
                        let index = toHost.firstIndex { $0.at > at } ?? toHost.endIndex
                        toHost.insert((at, action), at: index)
                    }
                }
            }
            guard let drawn, drawn.view.phase == .racing, drawn.view.raceTime > 1,
                  let mine = drawn.view.car(me), let other = drawn.view.car(rival) else { continue }
            run.mine.append(mine.position)
            run.relative.append(other.position - mine.position)
            if let shown = client.buffer.sample(renderTime: t, interpolate: RaceInterpolation.interpolate)?.car(rival) {
                run.rival.append(shown.position)
            }
            run.times.append(t)
            let push = client.predictor.kart.push.length
            if push > lastPush + 5 { run.knocks.append(t) }
            lastPush = push
        }
        return run
    }

    /// `jerk(p)` for frames `times`, leaving out the moments just around a knock (`knocks`): a bump is meant to
    /// jolt my kart, at once and solidly, so only steady driving is held to these numbers.
    static func steadyJerk(_ p: [Vec2], _ run: Run) -> [Double] {
        let all = jerk(p)
        return all.indices.compactMap { i -> Double? in
            let from = run.times[i], to = run.times[i + 3]
            let nearKnock = run.knocks.contains { to >= $0 - Self.knockBefore && from <= $0 + Self.knockAfter }
            return nearKnock ? nil : all[i]
        }
    }

    /// Seconds either side of a knock that `steadyJerk` leaves out.
    static let knockBefore: Double = 0.05
    static let knockAfter: Double = 0.25

    func testRacingTheComputerDrawsMyKartSmoothly() throws {
        // Against the computer the host is this phone: next to no latency, a millisecond or two of timer jitter.
        let run = try Self.loopback(latency: 0.002, jitter: 0.002)
        XCTAssertGreaterThan(run.mine.count, 400)
        let jerks = Self.steadyJerk(run.mine, run), relative = Self.steadyJerk(run.relative, run)
        XCTAssertGreaterThan(jerks.count, 300, "most of the run is steady driving")
        XCTAssertGreaterThan(relative.count, 300)
        // Before this fix: rms about 0.048 with spikes on every fourth frame, even with no jitter at all; now about
        // 0.023.
        XCTAssertLessThan(Self.rms(jerks), 0.03, "my kart (and so the whole world) moves smoothly")
        XCTAssertLessThan(Self.rms(relative), 0.05, "the rival moves smoothly beside me")
    }

    func testRacingOverACallDrawsMyKartSmoothly() throws {
        let run = try Self.loopback(latency: 0.06, jitter: 0.004)
        XCTAssertGreaterThan(run.mine.count, 400)
        let jerks = Self.steadyJerk(run.mine, run), relative = Self.steadyJerk(run.relative, run)
        XCTAssertGreaterThan(jerks.count, 300, "most of the run is steady driving")
        XCTAssertGreaterThan(relative.count, 300)
        // Real corrections arrive over a call (the host saw my inputs a round trip late), so this sits higher than
        // against the computer; before this fix it was about 0.046 with less jitter than this.
        XCTAssertLessThan(Self.rms(jerks), 0.04)
        XCTAssertLessThan(Self.rms(relative), 0.06)
    }

    func testSixtyHertzScreensToo() throws {
        let run = try Self.loopback(latency: 0.002, jitter: 0.002, refresh: 60)
        XCTAssertGreaterThan(run.mine.count, 200)
        let jerks = Self.steadyJerk(run.mine, run)
        XCTAssertGreaterThan(jerks.count, 150, "most of the run is steady driving")
        // Frames are twice as long, so the same smoothness scores 8x higher on this measure.
        XCTAssertLessThan(Self.rms(jerks), 0.2)
    }

    /// How the rival moves on screen frame to frame: the share of frames it stood still (while racing at speed) and
    /// its biggest move in one frame, against its typical one.
    static func rivalMotion(_ run: Run) -> (frozen: Double, worst: Double, typical: Double) {
        let moves = zip(run.rival.dropFirst(), run.rival).map { $0.distance(to: $1) }
        guard !moves.isEmpty else { return (0, 0, 0) }
        let typical = moves.sorted()[moves.count / 2]
        let frozen = Double(moves.filter { $0 < typical * 0.05 }.count) / Double(moves.count)
        return (frozen, moves.max() ?? 0, typical)
    }

    /// Peer-to-peer Wi-Fi (stalls of 100–200 ms about once a second, then a burst): the rival keeps moving instead
    /// of freezing and then hopping, and my own kart is drawn as smoothly as before.
    func testRacingOverPeerToPeerWiFiKeepsTheRivalMoving() throws {
        let fixed = try Self.loopback(seconds: 10, latency: 0, jitter: 0.002, link: .peerToPeer, adaptive: false)
        let adaptive = try Self.loopback(seconds: 10, latency: 0, jitter: 0.002, link: .peerToPeer)
        let before = Self.rivalMotion(fixed), after = Self.rivalMotion(adaptive)
        XCTAssertGreaterThan(after.typical, 0.5, "the rival is racing")
        XCTAssertLessThan(after.frozen, before.frozen / 2, "far fewer frames with the rival standing still")
        XCTAssertLessThan(after.worst, before.worst, "a smaller hop when a burst lands")
        XCTAssertLessThan(after.worst, after.typical * 4, "no visible hop")
        // My kart is predicted at "now": the adaptive delay leaves it alone.
        let mineBefore = Self.rms(Self.steadyJerk(fixed.mine, fixed)), mineAfter = Self.rms(Self.steadyJerk(adaptive.mine, adaptive))
        XCTAssertLessThan(mineAfter, mineBefore * 1.2 + 0.005)
    }

    /// Prints the smoothness numbers (set `SMOOTH_REPORT` to see them).
    func testReportSmoothness() throws {
        guard ProcessInfo.processInfo.environment["SMOOTH_REPORT"] != nil else { return }
        for (latency, refresh) in [(0.002, 120.0), (0.06, 120), (0.002, 60), (0.1, 120)] {
            let run = try Self.loopback(latency: latency, jitter: latency > 0.01 ? 0.004 : 0.002, refresh: refresh)
            print(String(format: "SMOOTH latency %.3f %.0f Hz: mine all %.4f steady %.4f, relative all %.4f steady %.4f, knocks %d",
                         latency, refresh, Self.rms(Self.jerk(run.mine)), Self.rms(Self.steadyJerk(run.mine, run)),
                         Self.rms(Self.jerk(run.relative)), Self.rms(Self.steadyJerk(run.relative, run)),
                         run.knocks.count))
        }
        let links: [(String, LaggedTransport.Settings?)] = [("same room", nil), ("FaceTime", SimulatedLag.faceTime.settings),
                                                            ("no Wi-Fi", .peerToPeer)]
        for (name, link) in links {
            for adaptive in [false, true] {
                let run = try Self.loopback(seconds: 10, latency: 0.002, jitter: 0.002, link: link, adaptive: adaptive)
                let rival = Self.rivalMotion(run)
                print(String(format: "RIVAL %@ %@: rival frozen %.1f%%, worst move %.1f (typical %.2f), mine steady jerk %.4f",
                             name, adaptive ? "adaptive" : "fixed   ", rival.frozen * 100, rival.worst, rival.typical,
                             Self.rms(Self.steadyJerk(run.mine, run))))
            }
        }
    }
}
