import XCTest
import GameCore
import RealtimeKit
@testable import Racing

/// Bumps over a call. My kart is predicted (where it is now) and the host settles every bump; before bumps were
/// predicted, my kart drove into a rival on my screen and was only knocked a round trip later, when the host's
/// snapshot arrived, as a sudden correction. Now my prediction meets each rival where it is by now (the host's
/// newest snapshot carried on) with the host's own contact maths, so the knock shows at once and the host's result
/// lands as a small correction.
final class PredictedBumpTests: XCTestCase {
    // MARK: The shared maths

    /// The prediction's bump and the host's `collide` are the same maths: from the same two karts, my kart ends up
    /// in the same place with the same speed, knockback and wobble.
    func testPredictedBumpIsTheHostsBumpForMyKart() {
        var s = makeState(players: 2)
        let base = s.racers[0].car.position
        s.racers[0].car = CarState(position: base, heading: 0.3, speed: 180)
        s.racers[0].kart.boost = 5
        // About 3 units inside touching.
        s.racers[1].car = CarState(position: base + Vec2(13, 7), heading: -0.2, speed: 120)
        s.racers[1].kart.push = Vec2(-20, 4)
        s.racers[1].shield = 40
        var mine = s.racers[0].car, kart = s.racers[0].kart
        var rival = Rival(Racing.publicView(s).cars[1])!
        // The snapshot rounds to two decimals: use exactly what it shows on the host side too.
        s.racers[1].car = rival.car
        s.racers[1].kart.push = rival.kart.push
        var effects: [GameEffect] = []
        RaceSimulation.collide(&s, effects: &effects)
        CarPredictor.bump(&mine, &kart, shielded: false, against: &rival)
        XCTAssertEqual(mine.position.distance(to: s.racers[0].car.position), 0, accuracy: 1e-9)
        XCTAssertEqual(mine.speed, s.racers[0].car.speed, accuracy: 1e-9)
        XCTAssertEqual(kart.push.distance(to: s.racers[0].kart.push), 0, accuracy: 1e-9)
        XCTAssertEqual(kart.wobble, s.racers[0].kart.wobble)
        XCTAssertGreaterThan(kart.wobble, 0, "a real bump")
        // The rival is moved in my phone's picture of it just as the host moved it.
        XCTAssertEqual(rival.car.position.distance(to: s.racers[1].car.position), 0, accuracy: 1e-9)
        XCTAssertEqual(rival.kart.push.distance(to: s.racers[1].kart.push), 0, accuracy: 1e-9)
    }

    /// When the host meets my kart second (a rival with an earlier seat is A, my kart B), the prediction meets them
    /// the same way round: the same result for my kart, even from exactly on top of each other, where only the
    /// order says which way each kart is pushed.
    func testMyKartAsTheHostsSecondKartIsBumpedTheHostsWay() {
        for offset in [Vec2(-14, 6), .zero] {
            var s = makeState(players: 2)
            // On the snapshot's own grid, so "on top of each other" survives its rounding.
            let base = Vec2(s.racers[1].car.position.x.rounded(), s.racers[1].car.position.y.rounded())
            s.racers[1].car = CarState(position: base, heading: 0.3, speed: 150)
            s.racers[0].car = CarState(position: base + offset, heading: -0.2, speed: 120)
            s.racers[0].kart.push = Vec2(10, 4)
            let view = Racing.publicView(s)
            s.racers[0].car = view.cars[0].carState
            s.racers[0].kart.push = view.cars[0].kart.push
            var mine = s.racers[1].car, kart = s.racers[1].kart
            // The order comes from the snapshot: the rival is listed before my kart.
            var p = CarPredictor()
            p.reconcile(server: mine, kart: kart, at: 1, course: RaceCourse(bare: RaceTracks.track(0)),
                        others: view.cars, me: s.racers[1].id)
            XCTAssertEqual(p.rivals.map(\.first), [true], "the rival is the host's A (and my kart isn't a rival)")
            var rival = Rival(view.cars[0])!
            rival.first = true
            var effects: [GameEffect] = []
            RaceSimulation.collide(&s, effects: &effects)
            CarPredictor.bump(&mine, &kart, shielded: false, against: &rival)
            let name = "offset \(offset)"
            XCTAssertEqual(mine.position.distance(to: s.racers[1].car.position), 0, accuracy: 1e-9, name)
            XCTAssertEqual(mine.speed, s.racers[1].car.speed, accuracy: 1e-9, name)
            XCTAssertEqual(kart.push.distance(to: s.racers[1].kart.push), 0, accuracy: 1e-9, name)
            XCTAssertEqual(rival.car.position.distance(to: s.racers[0].car.position), 0, accuracy: 1e-9, name)
            XCTAssertNotEqual(kart.push, .zero, name)
        }
        // On top of each other my kart, as B, goes the host's way (+x), not the way it would go as A.
        var s = makeState(players: 2)
        let base = Vec2(s.racers[1].car.position.x.rounded(), s.racers[1].car.position.y.rounded())
        s.racers[0].car = CarState(position: base, heading: 0, speed: 0)
        s.racers[1].car = CarState(position: base, heading: 0, speed: 0)
        var mine = s.racers[1].car, kart = s.racers[1].kart
        var rival = Rival(Racing.publicView(s).cars[0])!
        rival.first = true
        CarPredictor.bump(&mine, &kart, shielded: false, against: &rival)
        XCTAssertGreaterThan(mine.position.x, base.x)
        XCTAssertGreaterThan(kart.push.x, 0)
    }

    /// A rival is never carried through the outer wall: one racing at the wall on the next stretch of road over,
    /// across the grass from my kart, stops at the wall as on the host, and neither bumps my kart nor is drawn on
    /// my side of it.
    func testARivalOnTheOtherSideOfAWallIsNeverBumped() throws {
        // Two long straights joined by hairpins, their walls (99 units out from each centreline) 34 units apart.
        let halfWidth = 40.0, limit = halfWidth + RacePhysics.grassWidth - RacePhysics.carRadius
        let gap = 2 * RacePhysics.carRadius + 12
        let r = limit + gap / 2
        var points: [Vec2] = stride(from: 0.0, through: 3000, by: 50).map { Vec2($0, 0) }
        for i in 1..<20 {
            let a = -Double.pi / 2 + Double.pi * Double(i) / 20
            points.append(Vec2(3000 + cos(a) * r, r + sin(a) * r))
        }
        points += stride(from: 3000.0, through: 0, by: -50).map { Vec2($0, 2 * r) }
        for i in 1..<20 {
            let a = Double.pi / 2 + Double.pi * Double(i) / 20
            points.append(Vec2(cos(a) * r, r + sin(a) * r))
        }
        let track = Track(points, halfWidth: halfWidth)
        let course = RaceCourse(bare: track)
        // The rival at its wall on the first straight, heading straight for the second; my kart parked just across
        // the grass, inside its own wall.
        var view = Racing.CarView(id: PlayerID("r"), x: 1500, y: limit - 0.5, heading: .pi / 2, speed: 200, lap: 0,
                                  progress: 0, place: 1)
        let mine = CarState(position: Vec2(1500, 2 * r - limit + 0.5), heading: 0, speed: 0)
        // Over a slow call (a 0.3 s round trip) the rival is carried on 0.3 s.
        var p = CarPredictor()
        let seq = p.record(.none, at: 0)
        p.acknowledge(seq, at: 0.3)
        // Carried straight on regardless of the wall it would be right on top of my kart by then.
        var free = Rival(view)!
        var closest = Double.infinity
        for _ in 0..<9 {
            free.step(Racing.dt)
            closest = min(closest, free.car.position.distance(to: mine.position))
        }
        XCTAssertLessThan(closest, 2 * RacePhysics.carRadius, "the setup would bump without the wall")
        p.reconcile(server: mine, kart: .none, at: 1, course: course, others: [view])
        XCTAssertEqual(p.kart.push, .zero, "no bump through the wall")
        XCTAssertEqual(p.state!.position.distance(to: mine.position), 0, accuracy: 0.5)
        for f in 0...30 {
            let t = 1 + Double(f) / 120
            p.advance(to: t, course: course)
            let drawn = try XCTUnwrap(p.rivalStates(at: t)[PlayerID("r")])
            XCTAssertLessThanOrEqual(drawn.position.y, limit + 1e-6, "drawn on its own side of the wall")
        }
        XCTAssertEqual(p.kart.push, .zero)
    }

    /// A rival up in the air, a finished rival, and my own kart once it has finished, never bump (as on the host).
    func testFlyingAndFinishedKartsAreNotBumped() {
        let track = RaceTracks.track(0)
        let course = RaceCourse(bare: track)
        let pose = track.pose(atDistance: 100)
        let mine = CarState(position: pose.position, heading: pose.heading, speed: 100)
        func rival(air: Int? = nil, finished: Bool = false) -> Racing.CarView {
            let p = pose.position + Vec2(angle: pose.heading) * 12
            var v = Racing.CarView(id: PlayerID("r"), x: p.x, y: p.y, heading: pose.heading, speed: 0, lap: 0,
                                   progress: 0, place: 1)
            v.air = air
            v.finishTime = finished ? 30 : nil
            return v
        }
        func knocked(_ v: Racing.CarView, meFinished: Bool = false) -> Bool {
            var p = CarPredictor()
            p.reconcile(server: mine, kart: .none, at: 1, course: course, others: [v], finished: meFinished)
            return p.kart.push != .zero
        }
        XCTAssertTrue(knocked(rival()), "an ordinary rival right in front is bumped")
        XCTAssertFalse(knocked(rival(air: 1009)), "one flying off a ramp is sailed under")
        XCTAssertFalse(knocked(rival(finished: true)), "a finished kart is a ghost")
        XCTAssertFalse(knocked(rival(), meFinished: true), "and so is mine once it has finished")
    }

    // MARK: Over a call, end to end

    struct Scenario {
        /// My kart starts this far to the side of the rival (which starts on the centreline)...
        var myLane: Double
        /// ...and steers for this lane from `steerAt` seconds after "GO".
        var aimLane: Double
        var steerAt: Double = 1.4
        /// The rival's throttle (mine is always flat out).
        var rivalThrottle: Double = 1
        /// One-way latency (seconds), and up to this much more on each message at random (so they can arrive out of
        /// order, as over a call).
        var latency: Double = 0.1
        var jitter: Double = 0
        /// Seconds after "GO" to run for.
        var seconds: Double = 3
        /// Hold this steer from `steerAt` instead of steering for `aimLane` by what my screen shows.
        var fixedSteer: Double? = nil
        var predictsBumps = true
        /// Snapshots the host sends from this many seconds after "GO", for `dropFor` seconds, never arrive.
        var dropAfter: Double? = nil
        var dropFor: Double = 0
    }

    struct Outcome {
        /// The host's first contact between the two karts, on my predicted timeline (host time less one latency:
        /// my kart there is driven by inputs I sent one latency before the host used them).
        var hostContact: Double?
        /// When my prediction first showed my kart knocked (its predicted time).
        var predictedKnock: Double?
        /// Largest correction offset (how far my drawn kart was pulled to the host's result) from the host's
        /// contact on, and before it (ordinary driving over the call).
        var maxCorrectionAfter: Double = 0
        var maxCorrectionBefore: Double = 0
        /// Host steps in contact, and frames my prediction showed a knock.
        var hostContactSteps = 0
        var predictedKnockFrames = 0
        /// Gap between my drawn kart and the drawn rival on the frame my prediction first showed the knock.
        var drawnGapAtKnock: Double?
        /// Closest the two drawn karts came (centre to centre).
        var closestDrawn: Double = .infinity
        /// How far the rival is drawn toward my timeline on each frame (`RaceClient.rivalBlend`), seconds after
        /// "GO"; the most it moved the rival on any one frame by changing; and the rival's biggest frame-to-frame
        /// change of motion as drawn (units per frame, per frame).
        var weights: [(t: Double, weight: Double)] = []
        var maxBlendStep: Double = 0
        /// The furthest the rival was drawn from where the snapshots show it (what it used to jump back by).
        var maxShift: Double = 0
        var maxRivalJerk: Double = 0
    }

    /// A long, plain stretch of road (no pads or set pieces, gently curved at most): a seed and the centreline
    /// distance it starts at.
    static func straight() -> (seed: UInt64, distance: Double) {
        for seed in UInt64(1)...400 {
            let s = quickState(players: 2, seed: seed)
            let course = RaceCourse.course(for: s.circuit)
            let track = course.track
            let length = track.length
            func near(_ x: Double, _ d: Double) -> Bool {
                var rel = (x - d).truncatingRemainder(dividingBy: length)
                if rel < -100 { rel += length }
                return rel > -100 && rel < 1100
            }
            for d in stride(from: 0.0, to: length, by: 25) {
                let h0 = track.pose(atDistance: d).heading
                guard stride(from: 0.0, to: 1100, by: 40).allSatisfy({
                    abs(AngleMath.shortestDifference(from: h0, to: track.pose(atDistance: d + $0).heading)) < 0.15
                }) else { continue }
                guard !course.pads.contains(where: { near($0.distance, d) }),
                      !course.obstacles.contains(where: { near($0.distance, d) }) else { continue }
                return (seed, d)
            }
        }
        fatalError("no plain straight found")
    }

    static func lateral(_ p: Vec2, track: Track) -> Double {
        let proj = track.closestPoint(to: p)
        return (p - proj.point).dot(track.direction(atDistance: proj.distanceAlong).perpendicular)
    }

    static func steer(_ car: CarState, toward lane: Double, track: Track) -> Double {
        let proj = track.closestPoint(to: car.position)
        let target = track.pose(atDistance: proj.distanceAlong + 110, lateralOffset: lane).position
        let diff = AngleMath.shortestDifference(from: car.heading, to: (target - car.position).angle)
        return min(max(diff * 3, -1), 1)
    }

    /// The real `Racing` reducer as the host, stepped at 30 Hz, joined to my phone's `RaceClient` by a loopback
    /// with `latency` each way and drawn at 120 Hz. During the countdown both karts are put side by side on a
    /// plain straight (the rival on the centreline); from "GO" the rival drives along it and I drive flat out,
    /// steering by what my screen shows, as a player does.
    static func run(_ sc: Scenario) throws -> Outcome {
        let (seed, start) = straight()
        var state = quickState(players: 2, seed: seed)
        state.itemsOn = false
        let me = state.racers[0].id, rival = state.racers[1].id
        let course = RaceCourse.course(for: state.circuit)
        let track = course.track
        for (i, lane) in [(0, sc.myLane), (1, 0.0)] {
            let pose = track.pose(atDistance: start, lateralOffset: lane)
            let proj = track.closestPoint(to: pose.position)
            state.racers[i].car = CarState(position: pose.position, heading: pose.heading, speed: 0)
            state.racers[i].segment = proj.segmentIndex
            state.racers[i].progress = track.progress(atDistance: proj.distanceAlong)
        }
        let client = RaceClient(me: me)
        client.predictsBumps = sc.predictsBumps
        var toHost: [(at: Double, action: Racing.Action)] = []
        var toClient: [(at: Double, view: Racing.PublicView, priv: Racing.PrivateView)] = []
        let frame = 1.0 / 120
        var t = 0.0, nextTick = Racing.dt, nextInput = 0.0
        var go: Double?
        var out = Outcome()
        var lastPush = Vec2.zero
        var corrections: [(Double, Double)] = []
        var lastBlend: RivalBlend?
        var drawnRival: [Vec2] = []
        var rng: UInt64 = 7
        func noise() -> Double {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Double(rng >> 11) / Double(1 << 53)
        }
        let end = Double(Racing.countdownSteps + 5) * Racing.dt + sc.seconds
        while t < end {
            t += frame
            while let first = toHost.first, first.at <= t {
                _ = try? Racing.reduce(&state, .action(first.action, from: me))
                toHost.removeFirst()
            }
            while nextTick <= t {
                if state.phase == .racing, let i = state.racers.firstIndex(where: { $0.id == rival }) {
                    let s = steer(state.racers[i].car, toward: 0, track: track)
                    _ = try Racing.reduce(&state, .action(.input(steer: s, throttle: sc.rivalThrottle), from: rival))
                }
                let wasRacing = state.phase == .racing
                _ = try Racing.reduce(&state, .tick(elapsed: Racing.dt))
                if !wasRacing && state.phase == .racing { go = nextTick }
                // Contact on the host: my kart picks up knockback from nothing (there is nothing else on this road
                // to knock it), or keeps being shoved while touching.
                let mine = state.racers[0]
                let touching = mine.car.position.distance(to: state.racers[1].car.position)
                    <= 2 * RacePhysics.carRadius + 1e-6
                if touching || (lastPush == .zero && mine.kart.push != .zero) {
                    out.hostContactSteps += 1
                    if out.hostContact == nil { out.hostContact = nextTick - sc.latency }
                }
                lastPush = mine.kart.push
                let arrives = nextTick + sc.latency + noise() * sc.jitter
                let index = toClient.firstIndex { $0.at > arrives } ?? toClient.endIndex
                let dropped = go.flatMap { go in sc.dropAfter.map { nextTick >= go + $0 && nextTick < go + $0 + sc.dropFor } }
                if dropped != true {
                    toClient.insert((arrives, Racing.publicView(state), Racing.privateView(state, for: me)), at: index)
                }
                nextTick += Racing.dt
            }
            while let first = toClient.first, first.at <= t {
                client.receive(first.view, first.priv, at: first.at)
                toClient.removeFirst()
            }
            let drawn = client.frame(at: t)
            if t >= nextInput, let mine = drawn?.view.car(me) {
                nextInput = t + 0.033
                let steering = go.map { t - $0 >= sc.steerAt } == true
                let s = steering ? sc.fixedSteer ?? steer(mine.carState, toward: sc.aimLane, track: track)
                    : steer(mine.carState, toward: sc.myLane, track: track)
                if let action = client.action(for: CarInput(steer: s, throttle: 1), at: t) {
                    let arrives = t + sc.latency + noise() * sc.jitter
                    let index = toHost.firstIndex { $0.at > arrives } ?? toHost.endIndex
                    toHost.insert((arrives, action), at: index)
                }
            }
            guard let go, t > go + 0.5, let view = drawn?.view, view.phase == .racing,
                  let mine = view.car(me), let other = view.car(rival) else { continue }
            let gap = mine.position.distance(to: other.position)
            out.closestDrawn = min(out.closestDrawn, gap)
            let blend = client.rivalBlend[rival] ?? RivalBlend()
            out.weights.append((t - go, blend.weight))
            if let last = lastBlend {
                out.maxBlendStep = max(out.maxBlendStep, abs(blend.weight - last.weight) * blend.shift.length)
            }
            out.maxShift = max(out.maxShift, blend.shift.length * blend.weight)
            lastBlend = blend
            drawnRival.append(other.position)
            if drawnRival.count >= 3 {
                let n = drawnRival.count
                let jerk = (drawnRival[n - 1] - drawnRival[n - 2]) - (drawnRival[n - 2] - drawnRival[n - 3])
                out.maxRivalJerk = max(out.maxRivalJerk, jerk.length)
            }
            corrections.append((t, client.predictor.offset.length))
            if client.predictor.kart.push != .zero {
                out.predictedKnockFrames += 1
                if out.predictedKnock == nil {
                    out.predictedKnock = client.predictor.stateTime
                    out.drawnGapAtKnock = gap
                }
            }
        }
        // The contact is only known on the host a latency after it happened on my timeline: split afterwards.
        for (t, correction) in corrections {
            if let contact = out.hostContact, t >= contact {
                out.maxCorrectionAfter = max(out.maxCorrectionAfter, correction)
            } else {
                out.maxCorrectionBefore = max(out.maxCorrectionBefore, correction)
            }
        }
        return out
    }

    /// Runs `sc` with bumps predicted and without (as before), and prints both.
    static func compare(_ name: String, _ sc: Scenario) throws -> (now: Outcome, before: Outcome) {
        var old = sc
        old.predictsBumps = false
        let now = try run(sc), before = try run(old)
        func ms(_ o: Outcome) -> String {
            o.predictedKnock.flatMap { k in o.hostContact.map { String(format: "%+.0f ms", (k - $0) * 1000) } } ?? "-"
        }
        func gap(_ o: Outcome) -> String { o.drawnGapAtKnock.map { String(format: "%.1f", $0) } ?? "-" }
        print("\(name):")
        for (label, o) in [("before (host only)", before), ("bumps predicted", now)] {
            print("  \(label): knock shown \(ms(o)) after the host's contact; largest correction "
                  + String(format: "%.1f after contact (%.1f before it); ", o.maxCorrectionAfter, o.maxCorrectionBefore)
                  + "drawn gap at the knock \(gap(o)) (touching is \(2 * RacePhysics.carRadius)), "
                  + String(format: "closest drawn %.1f", o.closestDrawn))
        }
        return (now, before)
    }

    /// Steering into a rival beside me over a FaceTime-like call (100 ms each way): by what my screen shows (as a
    /// player does), holding a steer, and with messages arriving unevenly.
    func testBumpingARivalOverACallKnocksMyKartAtOnceAndBarelyCorrects() throws {
        // I start 12 units clear of touching the rival.
        let lane = 2 * RacePhysics.carRadius + 12
        var held = Scenario(myLane: lane, aimLane: -10)
        held.fixedSteer = -0.3
        var uneven = Scenario(myLane: lane, aimLane: -10)
        uneven.jitter = 0.03
        let dt = Racing.dt
        let cases = [("steering by sight", Scenario(myLane: lane, aimLane: -10)), ("holding a steer", held),
                     ("100 ms + up to 30 ms jitter", uneven)]
        for (name, sc) in cases {
            let (now, before) = try Self.compare(name, sc)
            let contact = try XCTUnwrap(now.hostContact, "\(name): the karts met on the host")
            let oldContact = try XCTUnwrap(before.hostContact)
            // (a) The knock shows on my phone within a step or two of the contact, not a round trip later. (With
            // uneven arrivals my own kart's prediction is a few units out anyway, so the contact can come a few
            // steps early or late on my phone.)
            let knock = try XCTUnwrap(now.predictedKnock)
            let slack = (sc.jitter > 0 ? 5 : 2) * dt + 1e-6
            XCTAssertLessThanOrEqual(abs(knock - contact), slack, "\(name): knocked as it touches the rival")
            let oldKnock = try XCTUnwrap(before.predictedKnock)
            XCTAssertGreaterThan(oldKnock - oldContact, 2 * sc.latency - dt, "\(name): before, a round trip late")
            // (b) The host's result lands as a much smaller correction than before. With uneven arrivals my own
            // kart is already corrected by a few units before any contact (the 0.4 ratio was within 0.1 there even
            // at the old kart size), so there the bump may add only a little on top of that, and never more than
            // half the host-only correction.
            if sc.jitter > 0 {
                XCTAssertLessThan(now.maxCorrectionAfter,
                                  max(before.maxCorrectionAfter * 0.4, now.maxCorrectionBefore + 1), name)
                XCTAssertLessThan(now.maxCorrectionAfter, before.maxCorrectionAfter * 0.5, name)
            } else {
                XCTAssertLessThan(now.maxCorrectionAfter, before.maxCorrectionAfter * 0.4, name)
            }
            // And on my screen the rival is right there when my kart is knocked (it was drawn some 70 units behind,
            // where the snapshots showed it a round trip ago), and the two are never drawn inside each other.
            let gap = try XCTUnwrap(now.drawnGapAtKnock)
            XCTAssertLessThan(gap, 2 * RacePhysics.carRadius + 4, "\(name): the rival is drawn where I hit it")
            XCTAssertGreaterThan(try XCTUnwrap(before.drawnGapAtKnock), 50)
            XCTAssertGreaterThan(now.closestDrawn, 2 * RacePhysics.carRadius - 1, name)
        }
    }

    /// Snapshots stop coming for a moment on a slow call (a 300 ms round trip) while a rival drives right beside
    /// me. A short gap (a snapshot or six) keeps the rival drawn on my timeline throughout (it used to jump back
    /// the whole way, over 100 units, and forward again). A long one eases it back to where the snapshots show it
    /// and, once they come again, forward again, over a quarter of a second or more each way. (When a long gap
    /// ends, the snapshots themselves jump on to catch up, for every kart; that is `SnapshotBuffer`'s, not this.)
    func testARivalNeverJumpsWhenSnapshotsStopAndStartAgain() throws {
        let side = 2 * RacePhysics.carRadius + 10
        for gap in [0.2, 1.2] {
            var sc = Scenario(myLane: side, aimLane: side)
            sc.latency = 0.15
            sc.seconds = 4
            sc.dropAfter = 1.5
            sc.dropFor = gap
            let o = try Self.run(sc)
            let during = o.weights.filter { $0.t > 1.5 && $0.t < 1.5 + gap + 0.5 }.map(\.weight)
            let lowest = try XCTUnwrap(during.min())
            let end = try XCTUnwrap(o.weights.last?.weight)
            print(String(format: "snapshot gap %.1f s: weight lowest %.2f, at the end %.2f; biggest step from the "
                          + "blend %.2f units (it used to jump %.0f); biggest rival jerk %.2f units/frame²", gap, lowest, end,
                          o.maxBlendStep, o.maxShift, o.maxRivalJerk))
            XCTAssertEqual(o.hostContactSteps, 0)
            // At most 1/30 of the way on any one frame (120 Hz).
            XCTAssertLessThan(o.maxBlendStep, o.maxShift / 30, "gap \(gap): the rival eases between the two pictures")
            XCTAssertGreaterThan(end, 0.95, "gap \(gap): back on my timeline")
            if gap < 0.5 {
                XCTAssertGreaterThan(lowest, 0.95, "a short gap doesn't send the rival back at all")
                XCTAssertLessThan(o.maxBlendStep, 1, "and it drives on smoothly")
                XCTAssertLessThan(o.maxRivalJerk, 2)
            } else {
                XCTAssertLessThan(lowest, 0.5, "a long gap eases it back to the snapshots")
            }
        }
    }

    /// (c) Passing a rival at a safe distance never bumps on my phone, whichever kart is quicker.
    func testPassingARivalWithRoomToSpareIsNeverABump() throws {
        let gap = 2 * RacePhysics.carRadius + 10
        for rivalThrottle in [0.55, 1.0] {
            for jitter in [0, 0.03] {
                var sc = Scenario(myLane: gap, aimLane: gap, rivalThrottle: rivalThrottle)
                sc.seconds = 4
                sc.jitter = jitter
                let o = try Self.run(sc)
                XCTAssertEqual(o.hostContactSteps, 0, "they never touched on the host")
                XCTAssertEqual(o.predictedKnockFrames, 0, "and never on my phone either")
                XCTAssertGreaterThan(o.closestDrawn, 2 * RacePhysics.carRadius + 4, "nor looked as if they did")
            }
        }
    }
}
