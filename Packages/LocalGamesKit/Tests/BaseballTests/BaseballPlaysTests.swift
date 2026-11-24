import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Plays at the bag (`BaseballPlays.swift`): throws chosen from what a fielder can see, never from a Run the runner
/// hasn't acted on; the race at the bag and the close play staged before its call; rundowns; slides and the work at
/// the bag; and the computer turning two.
final class BaseballPlaysTests: XCTestCase {
    typealias B = Baseball

    private func index(_ run: B.RunPlay, _ start: Int) -> Int { run.index(start)! }

    /// The batter standing on first after a single, nobody else on.
    private func batterOnFirst(at t: Double = 5) -> B.RunPlay {
        var run = B.contactRun(bases: 0, hold: nil)
        run.runners[0] = run.runners[0].advanced(to: t)
        XCTAssertEqual(run.runners[0].touched, 1)
        return run
    }

    // MARK: No reading intent

    /// A Run sends the batter for second at `t`: for `fielderReaction` the fielders still read him as standing on
    /// first, so no throw is chosen for second off the call alone; once they have seen him go, it is.
    func testNoThrowIsChosenFromARunTheRunnerHasNotActedOn() {
        var run = batterOnFirst()
        let t = 5.0
        let call = B.RunCall(pitch: 1, seq: 1, runner: 0, go: true, time: t)
        XCTAssertEqual(B.applyCall(&run, call, at: t), [0: 2])
        // An infielder with the ball near second: a throw there would get him if they knew he was going.
        let from = B.basePosition(2) + Vec2(-8, -4)
        XCTAssertEqual(B.bestLiveThrow(run, from: from, leaves: t), 2, "the real race: he is out at second")
        let seen = B.fielderView(run, at: t + 0.05)
        XCTAssertEqual(seen.runners[0].goal, 1, "the fielders still read him on first")
        XCTAssertNil(B.bestLiveThrow(seen, from: from, leaves: t + 0.05), "no throw off the tap alone")
        XCTAssertTrue(B.liveThrowTargets(seen, from: from, leaves: t + 0.05).isEmpty, "nothing lit on the pad either")
        let later = t + B.fielderReaction + 0.01
        XCTAssertEqual(B.fielderView(run, at: later).runners[0].goal, 2, "seen once he has gone")
        XCTAssertEqual(B.bestLiveThrow(B.fielderView(run, at: later), from: from, leaves: later), 2)
    }

    /// A Back after a Run, both inside the reaction: the fielders still read the base he was going for first.
    func testTwoQuickCallsAreReadAsTheFirstLegUntilSeen() {
        var run = batterOnFirst()
        _ = B.applyCall(&run, B.RunCall(pitch: 1, seq: 1, runner: 0, go: true, time: 5), at: 5)
        _ = B.applyCall(&run, B.RunCall(pitch: 1, seq: 2, runner: 0, go: false, time: 5.1), at: 5.1)
        XCTAssertEqual(run.runners[0].goal, 1)
        XCTAssertEqual(run.runners[0].was, 1, "what the fielders saw at the Back: still first")
        XCTAssertEqual(B.fielderView(run, at: 5.2).runners[0].goal, 1)
    }

    // MARK: The race at the bag

    /// A throw to second with the forced runner from first: beaten by a step it is a plain out at once; beaten
    /// by less than `closePlay` it is staged: the runner slides on in, and the call waits `closeCallBeat`.
    func testAForceIsBallOnTheBagAgainstTheFootAndACloseOneIsStaged() throws {
        // The forced runner from first reaches second at `runnerToFirst` (`contactRunners`).
        let reach = B.runnerToFirst
        for (ball, close) in [(reach - 0.8, false), (reach - 0.1, true)] {
            var run = B.contactRun(bases: 0b001, hold: nil)
            B.judgeArrival(&run, base: 2, at: ball, hit: thrown(to: 2, caught: ball))
            let r = run.runners[index(run, 1)]
            XCTAssertNotNil(r.out, "out at second either way (ball at \(ball))")
            if close {
                XCTAssertTrue(run.events?.isEmpty ?? true, "the call waits")
                let call = try XCTUnwrap(run.calling?.first)
                XCTAssertEqual(call.made ?? 0, reach, accuracy: 1e-3, "foot against ball")
                XCTAssertEqual(call.at, reach + B.closeCallBeat, accuracy: 1e-3)
                XCTAssertNil(call.tag, "a force needs no tag")
                XCTAssertEqual(r.spot(at: call.at), 2, accuracy: 1e-6, "he slides all the way in")
                B.makeDueCalls(&run, at: call.at - 0.01)
                XCTAssertNil(run.events)
                B.makeDueCalls(&run, at: call.at)
                XCTAssertEqual(run.events?.last?.out, true)
                XCTAssertNil(run.calling)
            } else {
                XCTAssertEqual(run.events?.last?.out, true, "called at once")
                XCTAssertNil(run.calling)
                XCTAssertLessThan(r.spot(at: 10), 2, "stopped where the ball beat him")
            }
        }
    }

    /// A tag play adds the tag: a runner sent from second to third who is in after the ball but before the glove
    /// gets down on him (`tagSeconds`) is safe, and by so little it is a close play.
    func testATagPlayCountsTheTagAndAJustSafeOneIsClose() throws {
        var run = B.contactRun(bases: 0b010, hold: nil)
        let i = index(run, 2)
        let t = 1.0
        _ = B.applyCall(&run, B.RunCall(pitch: 1, seq: 1, runner: 2, go: true, time: t), at: t)
        let reach = run.runners[i].leaves + run.runners[i].timeTo(3)
        // The ball held at third only just before he gets there: inside the tag.
        let caught = reach - B.tagSeconds / 2
        let hit = thrown(to: 3, caught: caught)
        XCTAssertTrue(B.outsAt(run, base: 3, at: caught).isEmpty, "the tag would come too late")
        B.judgeArrival(&run, base: 3, at: caught, hit: hit)
        B.touch(&run, i, base: 3, at: reach, hit: hit)
        let call = try XCTUnwrap(run.calling?.first, "a close safe, staged")
        XCTAssertFalse(call.out)
        XCTAssertEqual(call.tag, true)
        XCTAssertEqual(call.at, reach + B.closeCallBeat, accuracy: 1e-3)
        // A step slower, and the tag is on first: out, and close.
        var late = B.contactRun(bases: 0b010, hold: nil)
        _ = B.applyCall(&late, B.RunCall(pitch: 1, seq: 1, runner: 2, go: true, time: t), at: t)
        let tagged = reach - B.tagSeconds - 0.1
        B.judgeArrival(&late, base: 3, at: tagged, hit: thrown(to: 3, caught: tagged))
        let out = try XCTUnwrap(late.calling?.first)
        XCTAssertTrue(out.out)
        XCTAssertEqual(out.made ?? 0, tagged + B.tagSeconds, accuracy: 1e-3, "the tag goes on")
    }

    /// What the player sees decides the call (John: "beat by the throw to a base and yet still safe"). The ball
    /// in the cover's glove at the bag clearly before the runner gets there (by `clearly`, plus the figure easing
    /// onto the bag behind the rules, `Follower.runner`) is an out, force or tag, however the race reaches the host
    /// (the throw judged as it gets there, or the runner touching the bag with the ball already in the glove); and
    /// a runner in clearly before the ball is safe, never put out for heading there.
    func testARunnerTheBallClearlyBeatIsOutAndOneClearlyFirstIsSafe() throws {
        let clearly = 0.2
        // How far behind the rules the scene draws a runner pulling up on a bag: a figure following a runner at
        // full stride who stops dead on a bag.
        var follow = Follower(at: Vec2(1, 0))
        var drawnAt = 0.0
        for frame in 1...600 {
            let t = Double(frame) / 60
            follow.step(to: Vec2(min(2, 1 + t * B.runnerSpeed), 0), dt: 1.0 / 60, limits: Follower.runner)
            if follow.position.x >= 2 - 0.02 { drawnAt = t; break }
        }
        let ease = max(0, drawnAt - 1 / B.runnerSpeed)
        XCTAssertLessThan(ease, 0.15, "the drawn runner keeps up with the rules")

        // (start, base, forced): the runner from first forced to second; sent from second to third (a tag); the
        // batter stretching a hit to second (a tag).
        for (bases, start, base) in [(0b001, 1, 2), (0b010, 2, 3), (0, 0, 2)] {
            for (ahead, wantOut) in [(clearly + ease, true), (-clearly, false)] {
                for viaTouch in [false, true] {
                    var run = B.contactRun(bases: bases, hold: nil)
                    let i = index(run, start)
                    if B.forcedTo(run, i) != base {
                        _ = B.applyCall(&run, B.RunCall(pitch: 1, seq: 1, runner: start, go: true, time: 1), at: 1)
                    }
                    // The batter past first, on to second.
                    if start == 0, let first = run.runners[i].nextTouch() {
                        run.runners[i] = run.runners[i].advanced(to: first.at + 0.01)
                    }
                    let r = run.runners[i]
                    let reach = B.reachTime(r, base: base)
                    XCTAssertTrue(reach.isFinite, "runner \(start) is on his way to \(base)")
                    let caught = reach - ahead
                    let hit = thrown(to: base, caught: caught)
                    // In time order: the throw judged as it gets there (or, `viaTouch`, a runner who only headed
                    // there after it got there, touching with the ball waiting), and the runner touching.
                    if caught <= reach {
                        if !viaTouch { B.judgeArrival(&run, base: base, at: caught, hit: hit) }
                        if run.runners[i].out == nil { B.touch(&run, i, base: base, at: reach, hit: hit) }
                    } else {
                        B.touch(&run, i, base: base, at: reach, hit: hit)
                        B.judgeArrival(&run, base: base, at: caught, hit: hit)
                    }
                    B.makeDueCalls(&run, at: .infinity)
                    let calls = (run.events ?? []).filter { $0.start == start && $0.base == base }
                    let what = "runner \(start) to \(base), ball \(ahead > 0 ? "ahead" : "behind") by \(abs(ahead)) s"
                    if wantOut {
                        XCTAssertNotNil(run.runners[i].out, "\(what): out")
                        XCTAssertEqual(calls.last?.out, true, "\(what): called out")
                    } else {
                        XCTAssertNil(run.runners[i].out, "\(what): safe")
                        XCTAssertFalse(calls.contains { $0.out }, "\(what): never called out")
                    }
                }
            }
        }
    }

    // MARK: Rundowns

    /// A runner from second sent for third, the ball at third well before him: caught in a rundown, not out on
    /// the spot. Played out with auto running juking, it ends (a tag or a bag) within a few seconds, and the
    /// fielders throw it back and forth on the way.
    func testCaughtBetweenBasesIsARundownThatEndsInAFewSeconds() throws {
        var tags = 0, escapes = 0, throwsSeen = 0
        for pitch in 1...24 {
            var run = rundownPlay(autoOn: true)
            let ended = try play(&run, pitch: pitch)
            let rd = try XCTUnwrap(run.rundown)
            XCTAssertLessThan(ended - rd.began, 6, "a few seconds (pitch \(pitch))")
            throwsSeen = max(throwsSeen, rd.throwsMade)
            if rd.escaped == true { escapes += 1 } else { tags += 1 }
            let r = run.runners[index(run, 2)]
            XCTAssertEqual(r.out != nil, rd.escaped != true)
            XCTAssertNil(r.jog, "back to full stride once it is over")
        }
        XCTAssertGreaterThan(tags, escapes, "usually a tag")
        XCTAssertGreaterThan(escapes, 0, "but a bad throw now and then lets one go")
        XCTAssertGreaterThanOrEqual(throwsSeen, 2, "back and forth")
    }

    /// A runner nobody steers (a person off auto) runs on into the fielder with the ball: tagged quickly. Their
    /// Run and Back steer them only between the two bags.
    func testARundownIsSteeredBetweenItsTwoBags() throws {
        var run = rundownPlay(autoOn: false)
        let i = index(run, 2)
        let t = run.rundown!.began + 0.05
        XCTAssertNil(B.steered(run, i, go: true, to: 4, at: t), "not past the bag ahead")
        let run3 = try XCTUnwrap(B.steered(run, i, go: true, to: nil, at: t))
        XCTAssertEqual(run3.goal, 3, "Run: for third")
        XCTAssertEqual(run3.jog, B.rundownStride, "still jogging in the rundown")
        let ended = try play(&run, pitch: 3)
        XCTAssertNotNil(run.runners[i].out)
        XCTAssertLessThan(ended - run.rundown!.began, 3)
        XCTAssertEqual(run.events?.last?.tag, true)
    }

    // MARK: Drawn the same on every phone

    /// A runner going into a bag with a throw coming slides in, and stays down a beat on it; the fielder there
    /// stretches for the throw and sweeps the tag at the call's moment.
    func testTheSlideAndTheTagAreDrawnFromThePlay() throws {
        var run = B.contactRun(bases: 0b010, hold: nil)
        run.ballFielder = 5
        let i = index(run, 2)
        _ = B.applyCall(&run, B.RunCall(pitch: 1, seq: 1, runner: 2, go: true, time: 1), at: 1)
        let reach = run.runners[i].leaves + run.runners[i].timeTo(3)
        // The ball in the glove at third only just before he gets there: a close safe.
        let caught = reach - B.tagSeconds / 2
        let hit = thrown(to: 3, caught: caught)
        XCTAssertEqual(B.liveSlide(start: 2, run: run, hit: hit, at: reach - 1), 0, "running")
        XCTAssertGreaterThan(B.liveSlide(start: 2, run: run, hit: hit, at: reach - 0.05), 0.3, "going in")
        B.judgeArrival(&run, base: 3, at: caught, hit: hit)
        B.touch(&run, i, base: 3, at: reach, hit: hit)
        XCTAssertEqual(B.liveSlide(start: 2, run: run, hit: hit, at: reach + 0.2), 1, "down on the bag")
        XCTAssertEqual(B.liveSlide(start: 2, run: run, hit: hit, at: reach + 2), 0, "and up")
        // No throw at all: no slide.
        XCTAssertEqual(B.liveSlide(start: 2, run: run, hit: nil, at: reach - 0.05), 0)
        let cover = try XCTUnwrap(run.covers?.cover(3)?.fielder)
        let stretch = try XCTUnwrap(B.bagWork(cover, run: run, hit: hit, at: caught - 0.15))
        XCTAssertGreaterThan(stretch.stretch, 0.5, "reaching for the throw")
        let made = try XCTUnwrap(run.calling?.first?.made)
        XCTAssertEqual(B.bagWork(cover, run: run, hit: hit, at: made)?.tag ?? 0, 1, accuracy: 1e-9, "the tag down")
        XCTAssertNil(B.bagWork(cover, run: run, hit: hit, at: made + 2))
    }

    /// The new play states are plain data on the wire: a play with a close call waiting and a rundown comes back
    /// the same, and an old phone's play (none of the new keys) still decodes.
    func testTheNewPlayStatesTravelAsData() throws {
        var run = rundownPlay(autoOn: true)
        B.call(&run, B.RunEvent(start: 0, base: 1, out: true, at: 4, tag: false, made: 3.6))
        let back = try GameCoding.decode(B.RunPlay.self, from: GameCoding.encode(run))
        XCTAssertEqual(back, run)
        let old = #"{"b":0,"o":0,"rr":[{"w":0,"s":0,"t":0,"g":1,"b":0}],"ev":[{"w":0,"b":1,"o":true,"t":3}]}"#
        let decoded = try GameCoding.decode(B.RunPlay.self, from: Data(old.utf8))
        XCTAssertNil(decoded.rundown)
        XCTAssertNil(decoded.events?.first?.close)
        XCTAssertNil(decoded.runners.first?.jog)
    }

    // MARK: The figures

    typealias Fig = SpoonBallFigure

    /// The sprint's stride is matched to the speed: at a runner's pace the feet sweep the ground the figure covers
    /// (it glided over about three times what its feet did on the shared run), up to the cadence cap.
    func testTheSprintStrideKeepsUpWithTheGround() {
        let speed: Float = 16   // figure units a second
        var stride: Float = 0
        for _ in 0..<60 { stride = Fig.sprintAdvance(stride: stride, speed: speed, delta: 1 / 60) }
        let cycles = Float(1) * speed / Fig.sprintStrideLength
        XCTAssertEqual(stride, (2 * .pi * cycles).truncatingRemainder(dividingBy: 2 * .pi), accuracy: 1e-3)
        // The ground a stride's feet sweep at full reach is the stride's length.
        let pose = Fig.pose(Fig.sprinting(run: 1, stride: .pi / 2))
        let ahead = pose.shinLeft.point([0, -Fig.shin, 0]).x, behind = pose.shinRight.point([0, -Fig.shin, 0]).x
        XCTAssertEqual(2 * (ahead - behind), Fig.sprintStrideLength, accuracy: 0.35, "two steps a stride")
        XCTAssertLessThanOrEqual(Fig.sprintAdvance(stride: 0, speed: 1000, delta: 0.01),
                                 2 * .pi * Fig.sprintMaxCadence * 0.01 + 1e-4, "never faster than the cap")
        // The arms pump: a hand forward of the chest on one side, back on the other.
        let hands = (Fig.sprinting(run: 1, stride: .pi / 2).glove!, Fig.sprinting(run: 1, stride: .pi / 2).hand!)
        XCTAssertGreaterThan(abs(hands.0.x - hands.1.x), 1.2)
    }

    /// Down in a slide, lying back `slideTip` and dropped `slideDrop`: the lead shoe is on the table well ahead
    /// of the hips, and the hips sit just off it.
    func testTheSlidesLeadLegLiesAlongTheTable() {
        let pose = Fig.pose(Fig.sliding(down: 1))
        let theta = Fig.slideTip
        func world(_ p: SIMD3<Float>) -> SIMD2<Float> {
            SIMD2(p.x * cos(theta) - p.y * sin(theta), p.x * sin(theta) + p.y * cos(theta) - Fig.slideDrop)
        }
        let ankle = world(pose.shinRight.point([0, -Fig.shin, 0]))
        let hips = world(pose.chest.position)
        XCTAssertEqual(ankle.y, Fig.ankleY, accuracy: 0.3, "the lead shoe on the table")
        XCTAssertGreaterThan(ankle.x - hips.x, 0, "out ahead")
        XCTAssertGreaterThan(hips.y, 0, "the hips off the table")
        XCTAssertLessThan(hips.y, Fig.hipY, "and down low")
    }

    /// Stretching for a throw the glove reaches out ahead; sweeping a tag it goes down by the bag.
    func testTheStretchAndTheTagReach() {
        let ready = Fig.pose(Fig.stretching(0, side: .left)).handLeft
        let stretched = Fig.pose(Fig.stretching(1, side: .left)).handLeft
        XCTAssertGreaterThan(stretched.x - ready.x, 0.8)
        let tag = Fig.pose(Fig.tagging(1, side: .left)).handLeft
        XCTAssertLessThan(tag.y, Fig.hipY * 0.6, "down at the bag")
    }

    // MARK: The computer turns two

    /// A grounder to the infield with a runner on first and nobody out, the fielding side a computer's and the
    /// batting side a person's on auto running: the computer throws to second, the pivot steps on the bag (the
    /// kid's full turn, `relayTurn`) and relays to first, turning two on a routine one. It is a race, not a rule:
    /// the same plays with a quicker batter (a step faster to first than the relay) are one out, at second.
    func testTheComputerTurnsTwoAndAQuickerRunnerBeatsTheRelay() throws {
        var doubles = 0, chances = 0, beaten = 0
        for seed in 1...UInt64(3000) where chances < 10 {
            guard let routine = try doublePlayChance(seed: seed, quickerBy: 0) else { continue }
            chances += 1
            if routine.kind == .doublePlay {
                doubles += 1
                XCTAssertEqual(routine.throwTo, 2, "to second first")
                XCTAssertEqual(routine.relayTo, 1, "then on to first")
                let quick = try XCTUnwrap(try doublePlayChance(seed: seed, quickerBy: 0.5))
                XCTAssertNotEqual(quick.kind, .doublePlay, "a quicker runner beats the relay (seed \(seed))")
                if quick.kind != .doublePlay { beaten += 1 }
            }
        }
        XCTAssertGreaterThanOrEqual(chances, 6)
        XCTAssertGreaterThan(doubles, chances / 2, "the computer turns two on a routine grounder")
        XCTAssertEqual(beaten, doubles)
    }

    /// One play: seed `seed`'s ball in play with a runner on first, if it is a ground ball to an infielder; the
    /// batter's run to first `quickerBy` seconds quicker. The computer fielding throws as its pick opens, to the
    /// host's best base (`BaseballBot.pickThrow`); the host turns the relay.
    private func doublePlayChance(seed: UInt64, quickerBy: Double) throws -> B.HitRecord? {
        var rng = GameRNG(seed: seed)
        var sim = Table(playerCount: 4, seed: seed)
        sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: B.chaseFielding, running: true,
                                         flight: true))
        sim.state.autoRunOn = true
        sim.state.bots = Set(sim.state.teams[1 - sim.state.half])
        sim.state.bases = 0b001
        sim.state.outs = 0
        let y = Double.random(in: -0.8...0.8, using: &rng)
        let late = Double.random(in: -0.1...0.1, using: &rng)
        let over = Double.random(in: 0...0.35, using: &rng)
        let power = Double.random(in: 0.2...1, using: &rng)
        try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), as: try XCTUnwrap(sim.state.pitcher))
        let p = try XCTUnwrap(sim.state.pitch)
        while B.phaseElapsed(sim.state) < p.plateTime + max(late, 0) + 0.02 { try sim.tick(B.dt) }
        try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + late, height: p.y + over, power: power)),
                     as: try XCTUnwrap(sim.state.batter))
        guard sim.state.phase == .play, let chance = sim.state.chance, chance.hang == 0,
              (2...5).contains(chance.fielder), var run = sim.state.run, let b = run.index(0) else { return nil }
        if quickerBy > 0 {
            run.runners[b].pace = 1 / (B.runnerToFirst - quickerBy - B.trotStart)
            sim.state.run = run
        }
        while B.phaseElapsed(sim.state) < chance.time - 1e-9 { try sim.tick(B.dt) }
        let fielder = chance.by ?? sim.state.teams[1 - sim.state.half][0]
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielder)
        guard let opened = sim.state.throwChoice else { return nil }
        while B.phaseElapsed(sim.state) < opened.opens - 1e-9 { try sim.tick(B.dt) }
        let pick = try XCTUnwrap(sim.state.throwChoice)
        try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: pick.auto,
                                             time: B.phaseElapsed(sim.state))), as: pick.thrower)
        var waited = 0.0
        while sim.state.phase == .play, sim.state.run?.done == nil, waited < 30 {
            try sim.tick(B.dt)
            waited += B.dt
        }
        return sim.state.hit
    }

    // MARK: The throw's skill check

    /// A computer's throw is steadier the higher the difficulty: wild now and then on Easy, very seldom on Pro.
    /// (A person's throw has no grade to roll: it is a good throw on the tap, `BaseballFieldingInputTests`.)
    func testAComputersThrowsGradeByDifficulty() {
        func computer(_ difficulty: SpoonBallDifficulty, _ grade: B.ThrowGrade) -> Double {
            Double((0..<1000).filter { B.computerThrowGrade(difficulty: difficulty, roll: (Double($0) + 0.5) / 1000) == grade }.count) / 1000
        }
        XCTAssertGreaterThan(computer(.easy, .wild), 0, "the computer throws wild now and then on Easy")
        XCTAssertLessThan(computer(.easy, .wild), 0.2, "but seldom")
        XCTAssertLessThan(computer(.pro, .wild), 0.02, "very seldom on Pro")
        XCTAssertLessThan(computer(.pro, .poor), computer(.easy, .poor))
        XCTAssertEqual(B.ThrowGrade.wild.words, "Wild throw!")
        XCTAssertEqual(B.ThrowGrade.great.words, "Great throw")
        XCTAssertNil(B.ThrowGrade.good.words)
    }

    /// A wild throw gets past the bag: nobody is out there, the ball is loose for `wideRecover`, and the runners go
    /// on: the batter ends further round than on the same play's good throw.
    func testAWildThrowLetsTheRunnersGoOn() throws {
        var compared = 0
        for seed in 1...UInt64(400) where compared < 3 {
            guard let good = try throwPlay(seed: seed, strength: .strong),
                  let wild = try throwPlay(seed: seed, strength: .wide) else { continue }
            compared += 1
            XCTAssertEqual(wild.hit.wide, true)
            XCTAssertEqual(wild.hit.throwGrade, .wild)
            XCTAssertFalse(wild.events.contains { $0.out && $0.base == 1 }, "nobody out where it went wild")
            XCTAssertGreaterThan(wild.batterEnd, good.batterEnd, "the batter goes on (seed \(seed))")
        }
        XCTAssertGreaterThanOrEqual(compared, 2)
    }

    /// Seed `seed`'s ground ball with nobody on, fielded by an infielder, thrown to first with `strength`, played
    /// out: the throw's record, the calls, and where the batter ended (bases).
    private func throwPlay(seed: UInt64, strength: B.ThrowStrength) throws
        -> (hit: B.HitRecord, events: [B.RunEvent], batterEnd: Int)? {
        var rng = GameRNG(seed: seed)
        var sim = Table(playerCount: 2, seed: seed)
        sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: B.chaseFielding, running: true,
                                         flight: true))
        sim.state.autoRunOn = true
        sim.state.bases = 0
        let y = Double.random(in: -0.8...0.8, using: &rng)
        let late = Double.random(in: -0.1...0.1, using: &rng)
        let over = Double.random(in: 0...0.35, using: &rng)
        try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), as: try XCTUnwrap(sim.state.pitcher))
        let p = try XCTUnwrap(sim.state.pitch)
        while B.phaseElapsed(sim.state) < p.plateTime + max(late, 0) + 0.02 { try sim.tick(B.dt) }
        try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + late, height: p.y + over, power: 0.5)),
                     as: try XCTUnwrap(sim.state.batter))
        guard sim.state.phase == .play, let chance = sim.state.chance, chance.hang == 0,
              (2...5).contains(chance.fielder) else { return nil }
        while B.phaseElapsed(sim.state) < chance.time - 1e-9 { try sim.tick(B.dt) }
        let fielder = chance.by ?? sim.state.teams[1 - sim.state.half][0]
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielder)
        guard let choice = sim.state.throwChoice else { return nil }
        while B.phaseElapsed(sim.state) < choice.opens - 1e-9 { try sim.tick(B.dt) }
        var state = sim.state
        _ = B.resolveLiveThrow(&state, to: 1, at: B.phaseElapsed(state), strength: strength)
        sim.overrideState(state)
        var waited = 0.0
        while sim.state.phase == .play, sim.state.run?.done == nil, waited < 30 {
            try sim.tick(B.dt)
            waited += B.dt
        }
        guard let run = sim.state.run, let hit = sim.state.hit, let batter = run.runners.first(where: { $0.start == 0 })
        else { return nil }
        return (hit, run.events ?? [], batter.out != nil ? 0 : batter.touched)
    }

    // MARK: Helpers

    /// A throw from short to `base`, held there at `caught`.
    private func thrown(to base: Int, caught: Double) -> B.HitRecord {
        var hit = B.HitRecord(kind: .single, speed: 30, launch: 5, spray: 0, hang: 0, distance: 30, fielder: 5,
                              fieldX: -8, fieldY: 30, fieldTime: 1, runners: [1, -1, -1, -1], runs: 0)
        let from = Vec2(-8, 30)
        hit.chance = B.FieldChance(fielder: 5, x: from.x, y: from.y, time: 1, window: 0.3, hang: 0, dive: false)
        hit.choice = B.ThrowChoice(targets: [base], auto: base, opens: 1, window: 1, thrower: PlayerID("p2"))
        hit.throwTo = base
        let flight = 0.5
        hit.throwAt = caught - flight
        hit.throwFlight = flight
        hit.relayTo = 0
        return hit
    }

    /// A runner from second sent for third and caught in a rundown as the ball gets there at 2.0 s.
    private func rundownPlay(autoOn: Bool) -> B.RunPlay {
        var run = B.contactRun(bases: 0b010, hold: nil)
        run.ballFielder = 5
        run.autoOn = autoOn ? true : nil
        _ = B.applyCall(&run, B.RunCall(pitch: 1, seq: 1, runner: 2, go: true, time: 1.0), at: 1.0)
        let t = 2.0
        let p = run.runners[index(run, 2)].spot(at: t)
        XCTAssertGreaterThan(3 - p, B.rundownGap, "well short")
        B.judgeArrival(&run, base: 3, at: t, hit: thrown(to: 3, caught: t))
        XCTAssertNotNil(run.liveRundown, "caught in a rundown")
        XCTAssertNil(run.runners[index(run, 2)].out, "not out on the spot")
        return run
    }

    /// Plays a rundown out (touches, the host's step) and returns when it ended.
    private func play(_ run: inout B.RunPlay, pitch: Int) throws -> Double {
        var t = run.rundown!.began
        let i = index(run, 2)
        while run.liveRundown != nil, t < run.rundown!.began + 10 {
            t += B.dt
            if let touch = run.runners[i].nextTouch(), touch.at <= t {
                B.touch(&run, i, base: touch.base, at: touch.at, hit: nil)
            }
            B.advanceRundown(&run, at: t, pitch: pitch, difficulty: .easy)
        }
        return try XCTUnwrap(run.rundown?.over)
    }
}
