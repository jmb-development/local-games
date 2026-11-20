import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Fielding on the stick: the left thumb's stick runs the fielder (seen through the camera, smoothly, as fast as it
/// is pushed), Catch is timed, Dive flies out the way the stick points. The host walks the same marks as every
/// phone, the phone sends at most `chaseSendRate` a second and draws its own run at once, Easy helps and Pro doesn't,
/// and a play nobody runs on the stick is exactly the old play.
final class BaseballStickTests: XCTestCase {
    typealias B = Baseball

    // MARK: Finding plays

    /// A table with a fielding chance open (the swing just made it) that someone runs (`FieldChance.by`), from the
    /// first seed and swing that gives one matching `want`, at `difficulty`.
    private func chanceTable(players: Int = 2, difficulty: SpoonBallDifficulty = .easy,
                             seeds: ClosedRange<UInt64> = 1...800,
                             _ want: (B.FieldChance) -> Bool = { _ in true }) throws -> (Table, B.FieldChance) {
        for seed in seeds {
            var rng = GameRNG(seed: seed &* 31 &+ 7)
            var sim = Table(playerCount: players, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: true))
            sim.state.difficulty = difficulty
            let y = Double.random(in: -0.8...0.8, using: &rng)
            let late = Double.random(in: -0.12...0.12, using: &rng)
            let over = Double.random(in: -0.4...0.4, using: &rng)
            let power = Double.random(in: 0.2...1, using: &rng)
            guard let pitcher = sim.state.pitcher, let batter = sim.state.batter else { continue }
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), as: pitcher)
            guard let p = sim.state.pitch else { continue }
            while B.phaseElapsed(sim.state) < p.plateTime + max(late, 0) + 0.02 { try sim.tick(B.dt) }
            try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + late, height: p.y + over, power: power)),
                         as: batter)
            if let chance = sim.state.chance, chance.by != nil, want(chance) { return (sim, chance) }
        }
        throw XCTSkip("no fielding chance like that")
    }

    private func tick(_ sim: inout Table, to time: Double) throws {
        while B.phaseElapsed(sim.state) < time - 1e-9 { try sim.tick(B.dt) }
    }

    private func stick(_ sim: Table, _ seq: Int, _ time: Double, _ stick: Vec2) -> B.ChaseMark {
        B.ChaseMark(pitch: sim.state.pitchNumber, seq: seq, time: time, stick: stick)
    }

    /// A made-up fly to `fielder` (easy by default): the glove spot `point`, the ball there at `time`.
    private func fly(fielder: Int = 7, point: Vec2 = Vec2(0, 70), time: Double = 3,
                     difficulty: SpoonBallDifficulty = .easy) -> B.FieldChance {
        var chance = B.FieldChance(fielder: fielder, x: point.x, y: point.y, time: time, window: B.flyWindow,
                                   hang: time, dive: false, by: PlayerID("p1"))
        chance.difficulty = difficulty
        chance.window = B.round(B.flyWindow * difficulty.tuning.catchWindow, 3)
        return chance
    }

    // MARK: The stick

    func testTheStickPointsTheWayTheCameraLooks() {
        // From behind home looking out to centre field: up is toward centre, right is toward right field (+x).
        let behind = SpoonBallFraming.Shot(eye: [0, 10, 20], look: [0, 0, -60], fieldOfView: 40)
        XCTAssertEqual(B.stickToField(Vec2(0, 1), shot: behind).x, 0, accuracy: 0.01)
        XCTAssertEqual(B.stickToField(Vec2(0, 1), shot: behind).y, 1, accuracy: 0.01)
        XCTAssertEqual(B.stickToField(Vec2(1, 0), shot: behind).x, 1, accuracy: 0.01)
        // From the outfield looking in at home: up is toward home, right is toward third (-x).
        let facingIn = SpoonBallFraming.Shot(eye: [0, 10, -90], look: [0, 0, 0], fieldOfView: 40)
        XCTAssertEqual(B.stickToField(Vec2(0, 1), shot: facingIn).y, -1, accuracy: 0.01)
        XCTAssertEqual(B.stickToField(Vec2(1, 0), shot: facingIn).x, -1, accuracy: 0.01)
        // Half pushed stays half; never longer than full; no camera yet is the view from behind home.
        XCTAssertEqual(B.stickToField(Vec2(0, 0.5), shot: facingIn).length, 0.5, accuracy: 0.01)
        XCTAssertLessThanOrEqual(B.stickToField(Vec2(3, 4), shot: behind).length, B.stickLimit)
        XCTAssertEqual(B.stickToField(Vec2(0, 1), shot: nil), Vec2(0, 1))
    }

    func testTheFloatingStickHasADeadZoneAndAnEdge() {
        let o = Vec2(100, 200)
        XCTAssertEqual(SpoonBallStick.vector(from: o, to: o + Vec2(3, 2)), .zero, "a resting thumb never creeps")
        let up = SpoonBallStick.vector(from: o, to: o + Vec2(0, -SpoonBallStick.radius))
        XCTAssertEqual(up.y, 1, accuracy: 1e-9, "screen up is stick up")
        XCTAssertEqual(SpoonBallStick.vector(from: o, to: o + Vec2(500, 0)).length, 1, accuracy: 1e-9)
        let half = SpoonBallStick.vector(from: o, to: o + Vec2(SpoonBallStick.radius / 2, 0))
        XCTAssertGreaterThan(half.x, 0.3)
        XCTAssertLessThan(half.x, 0.5)
        XCTAssertEqual(SpoonBallStick.knob(from: o, to: o + Vec2(500, 0)), o + Vec2(SpoonBallStick.radius, 0))
    }

    /// No bursts: from a stand the fielder speeds up smoothly to full speed, never faster, and pulls up smoothly
    /// when let go on Pro (no stopping dead, no going backwards).
    func testTheRunSpeedsUpAndPullsUpSmoothly() {
        let chance = fly(fielder: 7, point: Vec2(0, 60), time: 4.5, difficulty: .pro)
        let speed = B.chaseSpeed(fielder: 7, chance: chance)
        let route = [B.ChaseMark(pitch: 1, seq: 1, time: 0, stick: Vec2(1, 0)),
                     B.ChaseMark(pitch: 1, seq: 2, time: 2, stick: .zero)]
        var last = B.steeredPosition(route: route, fielder: 7, chance: chance, at: 0)
        var lastSpeed = 0.0
        var top = 0.0
        for k in 1...Int(4 / B.chaseStep) {
            let t = Double(k) * B.chaseStep
            let p = B.steeredPosition(route: route, fielder: 7, chance: chance, at: t)
            let v = (p - last).length / B.chaseStep
            XCTAssertLessThanOrEqual(v, speed + 1e-6, "never faster than the fielder runs, t \(t)")
            XCTAssertLessThanOrEqual(abs(v - lastSpeed), speed / B.stickStop * B.chaseStep + 1e-6, "no burst, t \(t)")
            if t < 2 { XCTAssertGreaterThanOrEqual(p.x, last.x - 1e-9, "running right") }
            if t > 2.3 { XCTAssertLessThan(v, 1e-6, "stood still after pulling up, t \(t)") }
            top = max(top, v)
            last = p
            lastSpeed = v
        }
        XCTAssertEqual(top, speed, accuracy: 0.01, "full stick is full speed")
        let run = B.stickRun(route: route, fielder: 7, chance: chance, at: 1)
        XCTAssertEqual(run.velocity.x, speed, accuracy: 0.01, "and the run says which way it goes (the facing)")
    }

    /// Easy: let go, the fielder jogs on to the ball by itself; Pro: they stand where they are.
    func testLettingGoJogsToTheBallOnEasyOnly() {
        for level in [SpoonBallDifficulty.easy, .pro] {
            let chance = fly(fielder: 7, point: Vec2(10, 70), time: 4, difficulty: level)
            let route = [B.ChaseMark(pitch: 1, seq: 1, time: 0.2, stick: Vec2(-1, 0)),
                         B.ChaseMark(pitch: 1, seq: 2, time: 0.8, stick: .zero)]
            let gap = (B.steeredPosition(route: route, fielder: 7, chance: chance, at: chance.time) - chance.point).length
            if level == .easy {
                XCTAssertLessThanOrEqual(gap, B.fielderReach, "Easy brings them in")
                XCTAssertTrue(B.catches(at: chance.time, chance: chance, route: route))
            } else {
                XCTAssertGreaterThan(gap, B.fielderReach + 3, "Pro leaves them where they pulled up")
                XCTAssertFalse(B.catches(at: chance.time, chance: chance, route: route))
            }
        }
    }

    /// The stick is the run: pushed the wrong way, the ball drops; run under it, it is caught in the window only.
    func testTheCatchNeedsTheFielderThereAndThePressInTime() throws {
        let chance = fly(fielder: 7, point: Vec2(0, 66), time: 3.5, difficulty: .pro)
        let away = [B.ChaseMark(pitch: 1, seq: 1, time: 0.1, stick: Vec2(1, 0))]
        XCTAssertFalse(B.catches(at: chance.time, chance: chance, route: away))
        // Straight in at the shadow (home is at 0,78) and let go on top of it.
        func run(_ r: Double) -> [B.ChaseMark] {
            [B.ChaseMark(pitch: 1, seq: 1, time: 0.1, stick: Vec2(0, -1)),
             B.ChaseMark(pitch: 1, seq: 2, time: r, stick: .zero)]
        }
        let release = try XCTUnwrap(stride(from: 0.3, to: 3, by: 0.01).first {
            B.chaseGap(route: run($0), chance: chance) < 1
        })
        let under = run(release)
        let at = B.steeredPosition(route: under, fielder: 7, chance: chance, at: chance.time)
        XCTAssertLessThanOrEqual((at - chance.point).length, B.fielderReach, "\(at)")
        XCTAssertTrue(B.catches(at: chance.time, chance: chance, route: under))
        XCTAssertTrue(B.catches(at: chance.time + chance.window * 0.9, chance: chance, route: under))
        XCTAssertFalse(B.catches(at: chance.time + chance.window * 1.2, chance: chance, route: under))
        XCTAssertFalse(B.catches(at: chance.time - chance.window * 1.2, chance: chance, route: under))
        // The Catch never lays out by itself on the stick, and the window is the chance's own.
        XCTAssertFalse(B.laysOut(route: away, chance: chance))
        XCTAssertEqual(B.catchWindow(chance, route: away), chance.window)
    }

    // MARK: Diving

    func testADiveTakesTheBallWhenItCoversItInTime() {
        let chance = fly(fielder: 7, point: Vec2(0, 70), time: 3, difficulty: .pro)
        // Ran in to 6 short of the ball, then stood.
        let route = [B.ChaseMark(pitch: 1, seq: 1, time: 0, stick: Vec2(0, -1)),
                     B.ChaseMark(pitch: 1, seq: 2, time: 0.15, stick: .zero)]
        let stood = B.steeredPosition(route: route, fielder: 7, chance: chance, at: chance.time)
        let gap = (stood - chance.point).length
        XCTAssertGreaterThan(gap, B.fielderReach)
        XCTAssertLessThan(gap, B.fielderReach + B.diveRange)
        XCTAssertFalse(B.catches(at: chance.time, chance: chance, route: route), "a Catch is short")
        let toward = (chance.point - stood) * (1 / gap)
        let band = B.chaseBandOpens(chance)
        XCTAssertTrue(B.diveCatches(at: chance.time - 0.1, toward: toward, chance: chance, route: route))
        XCTAssertTrue(B.diveCatches(at: band + 0.01, toward: toward, chance: chance, route: route))
        XCTAssertFalse(B.diveCatches(at: band - 0.05, toward: toward, chance: chance, route: route), "too early")
        XCTAssertFalse(B.diveCatches(at: chance.time + chance.window + 0.05, toward: toward, chance: chance,
                                     route: route), "too late")
        XCTAssertFalse(B.diveCatches(at: chance.time, toward: toward * -1, chance: chance, route: route), "wrong way")
        // The dive is drawn flying out to the ball, never past it, and lying there.
        var dived = chance
        dived.layout = chance.time - 0.1
        dived.layoutX = toward.x
        dived.layoutY = toward.y
        let lying = B.steeredPosition(route: route, fielder: 7, chance: dived, at: chance.time + 0.5)
            + B.layoutSlide(route: route, chance: dived, at: chance.time + 0.5)
        XCTAssertLessThanOrEqual((lying - chance.point).length, B.fielderReach)
        let pose = B.layoutPose(route: route, chance: dived, at: chance.time)
        XCTAssertEqual(pose?.toward.x ?? 9, toward.x, accuracy: 0.02)
    }

    /// Through the host: a dive is recorded with its way, judged, and the throw waits for the fielder to get up.
    func testTheHostRecordsTheDiveAndJudgesIt() throws {
        let (start, chance) = try chanceTable { $0.hang > 2 && B.chaseBandOpens($0) > 1.2 }
        let by = try XCTUnwrap(chance.by)
        var sim = start
        // Toward the ball, then stop 6 short of it.
        let home = B.fielderHomes[chance.fielder]
        let d = chance.point - home
        let way = d * (1 / d.length)
        let speed = B.chaseSpeed(fielder: chance.fielder, chance: chance)
        let stopAt = max(0.2, (d.length - 6) / speed)
        try tick(&sim, to: 0.1)
        try sim.send(.chase(stick(sim, 1, 0.1, way)), as: by)
        try tick(&sim, to: 0.1 + stopAt)
        try sim.send(.chase(stick(sim, 2, 0.1 + stopAt, .zero)), as: by)
        XCTAssertEqual(sim.state.route.count, 2)
        let at = B.chaseBandOpens(chance) + 0.05
        try tick(&sim, to: at)
        let made = B.diveCatches(at: at, toward: way, chance: chance, route: sim.state.route)
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: at, dive: way)), as: by)
        let recorded = sim.state.chance ?? sim.state.hit?.chance
        XCTAssertEqual(recorded?.layout, B.round(at, 3))
        XCTAssertEqual(recorded?.layoutToward?.x ?? 9, way.x, accuracy: 0.01)
        if let choice = sim.state.throwChoice {
            XCTAssertTrue(made)
            XCTAssertGreaterThanOrEqual(choice.opens, chance.time + B.diveGetUp - 1e-9, "up before the throw")
        } else {
            XCTAssertEqual(sim.state.hit?.fielded, made)
        }
        // A dive that isn't a way to go is turned away.
        var bad = start
        XCTAssertThrowsError(try bad.send(.field(B.CatchAttempt(pitch: bad.state.pitchNumber, time: 0,
                                                               dive: Vec2(3, 0))), as: by))
    }

    // MARK: The host's route

    func testTheHostKeepsStickMarksUntilTheBallArrives() throws {
        var (sim, chance) = try chanceTable { B.chaseBandOpens($0) > 1 }
        let by = try XCTUnwrap(chance.by)
        try tick(&sim, to: 0.2)
        try sim.send(.chase(stick(sim, 1, 0.2, Vec2(0.6, 0.8))), as: by)
        // Past the band (where hold-to-steer locks) a stick still steers, up to the ball arriving.
        let late = B.chaseBandOpens(chance) + 0.02
        try tick(&sim, to: late)
        try sim.send(.chase(stick(sim, 2, late, Vec2(-1, 0))), as: by)
        XCTAssertEqual(sim.state.route.count, 2)
        XCTAssertEqual(sim.state.route.last?.stick, Vec2(-1, 0))
        // One play is run one way: a target mark on a stick run is turned away, as is an over-long stick.
        XCTAssertThrowsError(try sim.send(.chase(B.ChaseMark(pitch: sim.state.pitchNumber, seq: 3, time: late,
                                                            target: chance.point)), as: by))
        var long = B.ChaseMark(pitch: sim.state.pitchNumber, seq: 3, time: late, stick: Vec2(1, 0))
        long.sx = 2
        XCTAssertThrowsError(try sim.send(.chase(long), as: by))
        // Someone else's stick is turned away.
        let other = sim.players.map(\.id).first { $0 != by }!
        XCTAssertThrowsError(try sim.send(.chase(stick(sim, 4, late, Vec2(1, 0))), as: other))
    }

    /// The runner leaving mid-run lets go of the stick (the host adds it), so the fielder never runs on forever.
    func testTheRunnerLeavingLetsGoOfTheStick() throws {
        var (sim, chance) = try chanceTable(players: 4) { B.chaseBandOpens($0) > 1 }
        let by = try XCTUnwrap(chance.by)
        try tick(&sim, to: 0.2)
        try sim.send(.chase(stick(sim, 1, 0.2, Vec2(1, 0))), as: by)
        try tick(&sim, to: 0.5)
        try sim.playerLeft(by)
        XCTAssertNotNil(sim.state.chance, "the play goes on without them")
        XCTAssertNil(sim.state.chance?.by)
        XCTAssertEqual(sim.state.route.last?.stick, .zero)
    }

    // MARK: The phone

    private func phone(_ sim: Table, me: PlayerID, at now: Double = 0) -> BaseballClient {
        let c = BaseballClient(me: me)
        c.steeringEnabled = true
        c.receive(sim.publicView(), at: now)
        return c
    }

    /// The phone sends at most `chaseSendRate` marks a second, only for a real change, nothing before the stick is
    /// first pushed, and draws a mark waiting for its slot at once (so the fielder answers the thumb straight away).
    func testThePhoneSendsTheStickAtABoundedRateAndDrawsItAtOnce() throws {
        let (sim, chance) = try chanceTable { B.chaseBandOpens($0) > 1.5 }
        let c = phone(sim, me: try XCTUnwrap(chance.by))
        XCTAssertNil(c.stickMoved(.zero, now: 0.05), "a thumb resting on the stick sends nothing")
        XCTAssertNil(c.stickReleased(now: 0.06), "nor does lifting it")
        guard case let .chase(first)? = c.stickMoved(Vec2(0, 1), now: 0.1) else { return XCTFail("the first push") }
        XCTAssertNotNil(first.stick)
        XCTAssertNil(c.stickMoved(Vec2(0.02, 1), now: 0.15), "no real change")
        XCTAssertNil(c.stickMoved(Vec2(1, 0), now: 0.16), "too soon: it waits for the slot")
        XCTAssertEqual(c.drawnRoute.count, 2, "but is drawn at once")
        var sent = [first]
        var now = 0.16
        while now < 1.5 {
            now += 0.02
            // Wiggling the stick every frame.
            let a = now * 9
            if case let .chase(mark)? = c.stickMoved(Vec2(cos(a), sin(a)), now: now) { sent.append(mark) }
            if case let .chase(mark)? = c.chaseTick(now: now) { sent.append(mark) }
        }
        for (a, b) in zip(sent, sent.dropFirst()) {
            XCTAssertGreaterThanOrEqual(b.time - a.time, 1 / B.chaseSendRate - 0.021, "at most 8 a second")
            XCTAssertGreaterThan(b.seq, a.seq)
        }
        guard case let .chase(lift)? = c.stickReleased(now: now + 0.2) else { return XCTFail("the let-go goes out") }
        XCTAssertEqual(lift.stick, .zero)
    }

    /// A held stick under a camera that turns is sent again, pointing the new way on the field.
    func testAHeldStickFollowsTheCamera() throws {
        let (sim, chance) = try chanceTable { B.chaseBandOpens($0) > 1.5 }
        let c = phone(sim, me: try XCTUnwrap(chance.by))
        c.cameraShot = SpoonBallFraming.Shot(eye: [0, 10, 20], look: [0, 0, -60], fieldOfView: 40)
        guard case let .chase(a)? = c.stickMoved(Vec2(0, 1), now: 0.1) else { return XCTFail("a mark") }
        XCTAssertEqual(a.stick?.y ?? 0, 1, accuracy: 0.01)
        c.cameraShot = SpoonBallFraming.Shot(eye: [-60, 10, -40], look: [20, 0, -40], fieldOfView: 40)
        guard case let .chase(b)? = c.chaseTick(now: 0.5) else { return XCTFail("sent again") }
        XCTAssertEqual(b.stick?.x ?? 0, 1, accuracy: 0.01, "up is now toward +x on the field")
    }

    /// The host and the phone walk the same marks to the same spot; a mark that reaches the host late moves the
    /// fielder only a little, and the phone blends it in (no teleport).
    func testTheHostAndThePhoneAgreeAndLagNeverTeleports() throws {
        var (sim, chance) = try chanceTable { B.chaseBandOpens($0) > 1.5 }
        let by = try XCTUnwrap(chance.by)
        let c = phone(sim, me: by)
        var marks: [B.ChaseMark] = []
        for (k, t) in stride(from: 0.1, to: 1.2, by: 0.2).enumerated() {
            let a = Double(k)
            if case let .chase(m)? = c.stickMoved(Vec2(cos(a), sin(a)), now: t) { marks.append(m) }
        }
        XCTAssertGreaterThan(marks.count, 3)
        for m in marks {
            try tick(&sim, to: m.time + 0.01)
            try sim.send(.chase(m), as: by)
        }
        c.receive(sim.publicView(), at: B.phaseElapsed(sim.state))
        for t in [0.5, 1.0, 1.5, chance.time] {
            XCTAssertEqual(B.steeredPosition(route: sim.state.route, fielder: chance.fielder, chance: chance, at: t),
                           B.steeredPosition(route: c.drawnRoute, fielder: chance.fielder, chance: chance, at: t))
        }
        // A watcher's phone: the host's route grows by a mark from 0.25 s ago; drawn frame to frame, no jump.
        let watcher = BaseballClient(me: sim.players.map(\.id).first { $0 != by }!)
        watcher.steeringEnabled = true
        var view = sim.publicView()
        view.route = Array((view.route ?? []).dropLast())
        let base = 1.4
        watcher.receive(view, at: base)
        var last = watcher.fielderSpot(chance.fielder, hit: nil, chance: chance, choice: nil, held: 0, now: base)
        let speed = B.chaseSpeed(fielder: chance.fielder, chance: chance)
        for k in 1...30 {
            let now = base + Double(k) / 60
            if k == 5 { watcher.receive(sim.publicView(), at: now) }
            let p = watcher.fielderSpot(chance.fielder, hit: nil, chance: chance, choice: nil, held: 0, now: now)
            XCTAssertLessThan((p - last).length, speed * 2.5 / 60 + 0.3, "frame \(k)")
            last = p
        }
    }

    /// Catch: the first press too early is forgiven ("Wait for it"); on Easy a press a beat before the window waits
    /// for it and catches, on Pro the same press is early and drops.
    func testCatchTimingOnEasyAndPro() throws {
        for level in [SpoonBallDifficulty.easy, .pro] {
            let (sim, chance) = try chanceTable(difficulty: level) { B.chaseBandOpens($0) > 1 && !$0.dive }
            let c = phone(sim, me: try XCTUnwrap(chance.by))
            XCTAssertNil(c.catchPress(at: 0.2), "too early: forgiven")
            XCTAssertNotNil(c.earlyTapAt)
            XCTAssertTrue(c.showsWaitForIt(at: 0.3))
            // A beat before the window (inside the band on both levels).
            let grace = chance.time - chance.window - 0.05
            let action = c.catchPress(at: grace)
            if level == .easy {
                XCTAssertNil(action, "waits for the window")
                guard case let .field(attempt)? = c.chaseTick(now: chance.time) else { return XCTFail("made") }
                XCTAssertLessThanOrEqual(abs(attempt.time - chance.time), chance.window, "in time")
                XCTAssertEqual(c.myCatchMade, true, "the fielder ran there by itself")
                XCTAssertEqual(c.myCatchFeel, .juggled, "held, at the edge of the window")
            } else {
                guard case .field? = action else { return XCTFail("taken as it comes") }
                XCTAssertEqual(c.myCatchMade, false)
                XCTAssertEqual(c.myCatchFeel, .bobbled, "the glove was there, a beat early")
                let misplay = try XCTUnwrap(c.myMisplay, "a clean hook for the misplayed ball")
                XCTAssertEqual(misplay.fielder, chance.fielder)
                XCTAssertGreaterThan(misplay.touch, 0)
                XCTAssertLessThanOrEqual(misplay.touch, 1)
            }
        }
    }

    /// Dive on the phone: the stick's way, or at the ball with the stick let go; judged here as the host will.
    func testThePhonesDiveGoesTheStickWayOrAtTheBall() throws {
        let (sim, chance) = try chanceTable { B.chaseBandOpens($0) > 1 }
        let me = try XCTUnwrap(chance.by)
        let idle = phone(sim, me: me)
        let band = B.chaseBandOpens(chance) + 0.01
        guard case let .field(attempt)? = idle.divePress(at: band) else { return XCTFail("a dive") }
        let toward = try XCTUnwrap(attempt.diveToward)
        let at = B.steeredPosition(route: [], fielder: chance.fielder, chance: chance, at: band)
        let ball = chance.point - at
        if ball.length > 0.5 { XCTAssertGreaterThan(toward.dot(ball * (1 / ball.length)), 0.99, "at the ball") }
        XCTAssertEqual(idle.myCatchMade, B.diveCatches(at: attempt.time, toward: toward, chance: chance, route: []))
        XCTAssertNotNil(idle.drawnChance(chance)?.layoutToward, "drawn diving at once")

        let pushed = phone(sim, me: me)
        pushed.cameraShot = SpoonBallFraming.Shot(eye: [0, 10, 20], look: [0, 0, -60], fieldOfView: 40)
        _ = pushed.stickMoved(Vec2(1, 0), now: 0.1)
        guard case let .field(sideways)? = pushed.divePress(at: band) else { return XCTFail("a dive") }
        XCTAssertEqual(sideways.diveToward?.x ?? 0, 1, accuracy: 0.02, "the stick's way")
    }

    /// Easy: a Catch just out of reach dives at the ball by itself; on Pro it is just short.
    func testAnEasyCatchJustShortBecomesADive() throws {
        for level in [SpoonBallDifficulty.easy, .pro] {
            var (sim, found) = try chanceTable(difficulty: level)
            let me = try XCTUnwrap(found.by)
            var chance = fly(fielder: 7, point: Vec2(0, 70), time: 3, difficulty: level)
            chance.by = me
            sim.state.chance = chance
            sim.state.route = []
            // Run off sideways, then let go at the moment that leaves the fielder a dive short of the ball.
            func route(_ r: Double) -> [B.ChaseMark] {
                [B.ChaseMark(pitch: sim.state.pitchNumber, seq: 1, time: 0, stick: Vec2(1, 0)),
                 B.ChaseMark(pitch: sim.state.pitchNumber, seq: 2, time: r, stick: .zero)]
            }
            let release = try XCTUnwrap(stride(from: 0.2, to: 2.9, by: 0.01).first { r in
                let gap = B.chaseGap(route: route(r), chance: chance)
                return gap > B.fielderReach + 1 && gap < B.fielderReach + B.diveRange - 1
            }, "\(level)")
            let c = phone(sim, me: me)
            _ = c.stickMoved(Vec2(1, 0), now: 0)
            _ = c.stickReleased(now: release)
            XCTAssertEqual(c.drawnRoute, route(release))
            guard case let .field(attempt)? = c.catchPress(at: chance.time) else { return XCTFail("a try") }
            if level == .easy {
                XCTAssertNotNil(attempt.diveToward, "dived for it")
                XCTAssertEqual(c.myCatchMade, true)
            } else {
                XCTAssertNil(attempt.diveToward)
                XCTAssertEqual(c.myCatchMade, false)
                XCTAssertEqual(c.myCatchFeel, .outOfReach)
            }
        }
    }

    // MARK: Feel, cue and wire

    func testHowATryWentAndTheTimingCue() {
        let chance = fly(time: 3)
        let w = chance.window
        XCTAssertEqual(B.catchFeel(made: true, reached: true, time: 3, chance: chance, window: w), .clean)
        XCTAssertEqual(B.catchFeel(made: true, reached: true, time: 3 + w * 0.8, chance: chance, window: w), .juggled)
        XCTAssertEqual(B.catchFeel(made: false, reached: true, time: 3 + w * 1.3, chance: chance, window: w), .bobbled)
        XCTAssertEqual(B.catchFeel(made: false, reached: true, time: 2, chance: chance, window: w), .early)
        XCTAssertEqual(B.catchFeel(made: false, reached: false, time: 3, chance: chance, window: w), .outOfReach)
        // The cue closes as the ball comes in and lights for the window, on both levels; Easy's band is wider.
        let early = B.catchCue(at: 1, chance: chance, route: [])
        XCTAssertEqual(early.closing, 1)
        XCTAssertFalse(early.live)
        let now = B.catchCue(at: 3 - w / 2, chance: chance, route: [])
        XCTAssertTrue(now.live)
        XCTAssertLessThan(now.closing, 0.2)
        let pro = B.catchCue(at: 3, chance: fly(time: 3, difficulty: .pro), route: [])
        XCTAssertTrue(pro.live)
        XCTAssertLessThan(pro.window, B.catchCue(at: 3, chance: chance, route: []).window)
    }

    /// The new fields only ever add to the message: a stick mark and a dive carry them, an old mark or try doesn't.
    func testTheWireOnlyGainsOptionalFields() throws {
        let old = try String(decoding: GameCoding.encoder.encode(B.ChaseMark(pitch: 1, seq: 1, time: 1,
                                                                             target: Vec2(1, 2))), as: UTF8.self)
        XCTAssertFalse(old.contains("sx"))
        let tap = try String(decoding: GameCoding.encoder.encode(B.CatchAttempt(pitch: 1, time: 1)), as: UTF8.self)
        XCTAssertFalse(tap.contains("dx"))
        let mark = B.ChaseMark(pitch: 1, seq: 1, time: 1, stick: Vec2(0.6, 0.8))
        XCTAssertEqual(try GameCoding.decode(B.ChaseMark.self, from: GameCoding.encode(mark)), mark)
        let dive = B.CatchAttempt(pitch: 1, time: 1, dive: Vec2(0, 1))
        XCTAssertEqual(try GameCoding.decode(B.CatchAttempt.self, from: GameCoding.encode(dive)), dive)
    }

    /// With the gate off the phone fields the old way: the stick sends nothing, Catch is the old tap.
    func testWithTheGateOffNothingChanges() throws {
        let (sim, chance) = try chanceTable { B.chaseBandOpens($0) > 1 }
        let c = BaseballClient(me: try XCTUnwrap(chance.by))
        c.steeringEnabled = false
        c.receive(sim.publicView(), at: 0)
        XCTAssertFalse(c.usesStick)
        XCTAssertNil(c.stickMoved(Vec2(1, 0), now: 0.1))
        XCTAssertNil(c.divePress(at: B.chaseBandOpens(chance) + 0.01))
        XCTAssertNil(c.catchPress(at: 0.1), "the old tap's early grace")
    }
}
