import XCTest
import GameCore
import RealtimeKit
@testable import Racing

/// How steering *feels*: a scripted thumb on the steer buttons, driving through the real client (`RaceClient`:
/// `SteerRamp`, input sender, prediction, camera) against the real host simulation, rendered at 120 Hz.
///
/// The "human" sees only what the screen shows (the predicted car), reacts after a short delay and presses one
/// button at a time, full on or off, exactly like a thumb on the pad.
struct HumanDriveRun {
    /// Fraction of host steps spent on the grass.
    var offTrackFraction: Double
    /// The car hit the invisible wall at the edge of the grass at least once.
    var hitWall: Bool
    /// Laps completed in the time allowed.
    var laps: Int
    /// Root-mean-square and peak change of the drawn car's yaw rate from one 120 Hz frame to the next (rad/s per
    /// frame): how abruptly the car on screen starts and stops turning.
    var carYawJerkRMS: Double
    var carYawJerkMax: Double
    /// The same for the camera heading (how abruptly the whole world swings).
    var cameraYawJerkRMS: Double
    var cameraYawJerkMax: Double
    /// Root-mean-square second difference of the camera focus point between frames (world units): judder.
    var cameraJudderRMS: Double

    /// Drives `seconds` on `trackID` at full throttle. `latency` is one way; `renderJitter` is the spread of the
    /// moment the frame callback reads the clock, relative to the display's vsync.
    static func drive(trackID: RaceTrackID, seconds: Double = 40, latency: Double = 0.02, reaction: Double = 0.12,
                      renderJitter: Double = 0.0015, useFrameClock: Bool = true) throws -> HumanDriveRun {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 1, seed: seed(forTrack: trackID))
        try sim.skipCountdown()
        let me = sim[0]
        let track = RaceTracks.track(trackID)
        let client = RaceClient(me: me)
        var renderClock = RenderClock()
        let frame = 1.0 / 120
        var t = 0.0, nextStep = Racing.dt, nextInputTick = 0.0
        var toHost: [(at: Double, action: Racing.Action)] = []
        var toClient: [(at: Double, view: Racing.PublicView, priv: Racing.PrivateView)] = []
        var seen: [(time: Double, car: Racing.CarView)] = []
        var held = 0.0
        var offSteps = 0, steps = 0, hitWall = false
        var carYaw: [Double] = [], camYaw: [Double] = [], camPos: [Vec2?] = []
        // Until when the host has the kart knocked, spun or falling on purpose (a scene's hazards and drops): the
        // drawn car jumps then by design, so judder leaves those moments out.
        var shovedUntil = -1.0

        // A tiny deterministic LCG for the render-timing jitter.
        var state: UInt64 = 12345
        func noise() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53) - 0.5
        }

        // Thumb logic: aim at a point ahead on the centreline; press the side the car needs to turn, release
        // inside a small dead band.
        func decide(from car: Racing.CarView) -> Double {
            let proj = track.closestPoint(to: car.position)
            let target = track.point(atDistance: proj.distanceAlong + 120)
            let diff = AngleMath.shortestDifference(from: car.heading, to: (target - car.position).angle)
            if diff > 0.07 { return 1 }
            if diff < -0.07 { return -1 }
            return 0
        }

        func push(_ now: Double) {
            let steer = client.rampedSteer(target: held, at: now)
            if let action = client.action(for: CarInput(steer: steer, throttle: 1), at: now) {
                toHost.append((now + latency, action))
            }
        }

        while t < seconds {
            t += frame
            // The host.
            while let m = toHost.first, m.at <= t {
                try sim.send(m.action, as: me)
                toHost.removeFirst()
            }
            while nextStep <= t {
                try sim.step()
                steps += 1
                let r = sim.racer(me)
                if r.offTrack { offSteps += 1 }
                let proj = track.closestPoint(to: r.car.position)
                if proj.distance > track.halfWidth + RacePhysics.grassWidth - RacePhysics.carRadius - 0.5 { hitWall = true }
                if r.hazardCooldown > 0 || r.kart.fall > 0 { shovedUntil = nextStep + latency + 0.6 }
                toClient.append((nextStep + latency, sim.publicView(), sim.privateView(for: me)))
                nextStep += Racing.dt
            }
            // The phone: network in, thumb, controls out (on change and on the 30 Hz input loop).
            while let m = toClient.first, m.at <= t {
                client.receive(m.view, m.priv, at: t)
                toClient.removeFirst()
            }
            let wall = t + noise() * renderJitter * 2
            let renderTime = useFrameClock ? renderClock.time(wall: wall, frameDelta: frame) : wall
            guard let f = client.frame(at: renderTime), let mine = f.view.car(me) else { continue }
            seen.append((t, mine))
            carYaw.append(mine.heading)
            camYaw.append(f.cameraHeading)
            camPos.append(t < shovedUntil ? nil : mine.position)
            if let past = seen.last(where: { $0.time <= t - reaction }) {
                let want = decide(from: past.car)
                if want != held { held = want; push(t) }
            }
            if t >= nextInputTick { push(t); nextInputTick = t + 0.033 }
        }

        func jerk(_ angles: [Double]) -> (rms: Double, max: Double) {
            guard angles.count > 3 else { return (0, 0) }
            var rates: [Double] = []
            for i in 1..<angles.count { rates.append(AngleMath.shortestDifference(from: angles[i - 1], to: angles[i]) / frame) }
            var sum = 0.0, peak = 0.0
            for i in 1..<rates.count {
                let d = abs(rates[i] - rates[i - 1])
                sum += d * d
                peak = max(peak, d)
            }
            return ((sum / Double(rates.count - 1)).squareRoot(), peak)
        }
        var judder = 0.0, samples = 0
        if camPos.count > 2 {
            for i in 2..<camPos.count {
                guard let a = camPos[i - 2], let b = camPos[i - 1], let c = camPos[i] else { continue }
                let d = c - b * 2 + a
                judder += d.length * d.length
                samples += 1
            }
            judder = samples > 0 ? (judder / Double(samples)).squareRoot() : 0
        }
        let car = jerk(carYaw), cam = jerk(camYaw)
        return HumanDriveRun(offTrackFraction: Double(offSteps) / Double(max(steps, 1)), hitWall: hitWall,
                             laps: sim.racer(me).lap, carYawJerkRMS: car.rms, carYawJerkMax: car.max,
                             cameraYawJerkRMS: cam.rms, cameraYawJerkMax: cam.max, cameraJudderRMS: judder)
    }
}

/// The tightest corner of a circuit: where the centreline turns most over a short stretch.
func tightestCorner(_ track: Track, window: Double = 60) -> (distance: Double, radius: Double) {
    var best = (distance: 0.0, radius: Double.infinity)
    var d = 0.0
    while d < track.length {
        let turn = abs(AngleMath.shortestDifference(from: track.heading(atDistance: d - window / 2),
                                                    to: track.heading(atDistance: d + window / 2)))
        let radius = turn > 1e-9 ? window / turn : .infinity
        if radius < best.radius { best = (d, radius) }
        d += 5
    }
    return best
}

final class SteeringFeelTests: XCTestCase {
    /// Drives every circuit with the scripted thumb through the full client and reports the feel numbers.
    /// Before this tuning (press lock 0.45 / ramp 0.12 s / release 0.06 s, exponential camera at 7/s, wall-clock
    /// frame times, one-step-clamped prediction render) the same run measured about: car yaw jerk RMS 1.6 (peak 6),
    /// camera yaw jerk RMS 0.52 (peak 1.9), judder RMS 0.94.
    func testHumanDrivesEveryTrackSmoothlyAndStaysOnTheRoad() throws {
        for info in RaceTracks.all {
            let r = try HumanDriveRun.drive(trackID: info.id)
            print(String(format: "%@: grass %.3f, laps %d, car yaw jerk rms %.3f (peak %.2f), camera yaw jerk rms %.3f (peak %.2f), judder %.4f",
                         info.name, r.offTrackFraction, r.laps, r.carYawJerkRMS, r.carYawJerkMax, r.cameraYawJerkRMS,
                         r.cameraYawJerkMax, r.cameraJudderRMS))
            XCTAssertFalse(r.hitWall, info.name)
            XCTAssertLessThan(r.offTrackFraction, 0.02, "\(info.name): flat out with button steering stays on the road")
            XCTAssertGreaterThanOrEqual(r.laps, 1, info.name)
            XCTAssertLessThan(r.carYawJerkRMS, 0.6, "\(info.name): the car's turn builds and settles progressively")
            XCTAssertLessThan(r.cameraYawJerkRMS, 0.2, "\(info.name): the view swings smoothly")
            XCTAssertLessThan(r.cameraJudderRMS, 0.2, "\(info.name): no judder from frame timing or corrections")
        }
    }

    /// Slow thumbs and a laggy network still get round.
    ///
    /// Flat out with no braking and late, all-or-nothing presses this driver clips some kerbs; it must not spend
    /// more than a sliver of the race on the grass. One reaction time alone is chaotic (a few milliseconds turn a
    /// clipped kerb into a trip across the grass), so each circuit is driven with three and the mean is checked.
    /// Measured before the grip and acceleration curves (`RacePhysics.grip`): per-circuit means 0.017...0.088, all
    /// twelve 0.048 on average; after: 0.015...0.081, 0.046 on average. Since drifting needs the Drift button (held
    /// turns used to drift, so this driver got slides and mini-boosts it never asked for): 0.007...0.094, 0.036.
    func testSlowReactionsAndLatencyStillMakeEveryCorner() throws {
        var total = 0.0
        for info in RaceTracks.all {
            var grass = 0.0
            for reaction in [0.17, 0.2, 0.23] {
                let r = try HumanDriveRun.drive(trackID: info.id, seconds: 30, latency: 0.05, reaction: reaction)
                XCTAssertFalse(r.hitWall, "\(info.name), reaction \(reaction)")
                grass += r.offTrackFraction / 3
            }
            total += grass
            print(String(format: "%@ (slow thumb, 50 ms latency): mean grass %.3f", info.name, grass))
            XCTAssertLessThan(grass, 0.1, info.name)
        }
        let mean = total / Double(RaceTracks.count)
        XCTAssertLessThan(mean, 0.05, "on average a slow thumb stays on the road")
    }

    /// The tightest corner of every circuit, taken at top speed with button steering (eased and trimmed exactly as
    /// the client does): holding the button through it keeps the car on the road.
    func testFullLockAtRaceSpeedMakesEveryTightestCorner() {
        let params = RacePhysics.params
        for info in RaceTracks.all {
            let track = info.track
            let corner = tightestCorner(track)
            // The car's tightest circle at top speed with the trimmed lock must fit inside the corner with room.
            let carRadius = params.maxSpeed
                / (RacePhysics.turnRate(atSpeed: params.maxSpeed) * SteerRamp.lockScale(speed: params.maxSpeed))
            XCTAssertLessThan(carRadius, corner.radius + track.halfWidth * 0.5,
                              "\(info.name): corner radius \(corner.radius), car needs \(carRadius)")
            let start = track.pose(atDistance: corner.distance - 300)
            var car = CarState(position: start.position, heading: start.heading, speed: params.maxSpeed)
            var ramp = SteerRamp()
            var segment: Int? = nil
            var worst = 0.0
            var travelled = 0.0
            while travelled < 600 {
                // Hold the button toward the road ahead whenever the nose points outside it.
                let proj = track.closestPoint(to: car.position)
                let aim = track.point(atDistance: proj.distanceAlong + 120)
                let diff = AngleMath.shortestDifference(from: car.heading, to: (aim - car.position).angle)
                let held: Double = diff > 0.05 ? 1 : (diff < -0.05 ? -1 : 0)
                let steer = ramp.update(target: held, dt: Racing.dt) * SteerRamp.lockScale(speed: car.speed)
                let out = RacePhysics.step(car, input: CarInput(steer: steer, throttle: 1), track: track,
                                           segment: segment, dt: Racing.dt)
                travelled += out.car.position.distance(to: car.position)
                car = out.car
                segment = out.segment
                worst = max(worst, track.closestPoint(to: car.position).distance)
            }
            print(String(format: "%@: tightest corner radius %.0f, car's circle at top speed %.0f, widest line %.1f of %.0f",
                         info.name, corner.radius, carRadius, worst, track.halfWidth))
            XCTAssertLessThan(worst, track.halfWidth, "\(info.name): stays on the road through the tightest corner")
        }
    }
}
