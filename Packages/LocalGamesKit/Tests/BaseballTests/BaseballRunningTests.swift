import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Base running (`Baseball.baseRunning`), played through the host: the runners are live (the host moves them every
/// step), Run and Back steer them any time the ball is live, and every Out and Safe is made when it happens.
final class BaseballRunningTests: XCTestCase {
    typealias B = Baseball

    // MARK: Helpers

    private func tick(_ sim: inout Table, to time: Double) throws {
        while B.phaseElapsed(sim.state) < time - 1e-9, sim.state.phase == .play { try sim.tick(B.dt) }
    }

    private func playOut(_ sim: inout Table) throws {
        var waited = 0.0
        while sim.state.phase == .play, waited < 45 { try sim.tick(B.dt); waited += B.dt }
    }

    /// Ticks until `done` holds (or the play is over, or `limit` play-clock seconds).
    private func tick(_ sim: inout Table, until done: (Table) -> Bool, limit: Double = 40) throws {
        while !done(sim), sim.state.phase == .play, B.phaseElapsed(sim.state) < limit { try sim.tick(B.dt) }
    }

    private var seq = 0
    private func call(_ sim: Table, runners: Int = B.RunCall.all, go: Bool, to: Int? = nil) -> B.Action {
        seq += 1
        return .run(B.RunCall(pitch: sim.state.pitchNumber, seq: seq, runners: runners, go: go,
                              time: B.phaseElapsed(sim.state), to: to))
    }

    private func runner(_ sim: Table, _ start: Int) throws -> B.LiveRunner {
        let run = try XCTUnwrap(sim.state.run)
        return try XCTUnwrap(run.runners.first { $0.start == start })
    }

    private func spot(_ sim: Table, _ start: Int) throws -> Double {
        try runner(sim, start).spot(at: B.phaseElapsed(sim.state))
    }

    /// A table (base running on, whatever the build) with `bases` and `outs`, and a ball in play that `accept`
    /// likes, from random swings. The batting side's runners are a person's (the waiting teammate) unless
    /// `computerRuns`.
    private func ballInPlay(players: Int = 4, bases: Int, outs: Int = 0, running: Bool = true, seeds: Int = 4000,
                            computerRuns: Bool = false, flight: Bool = B.realFlight,
                            _ accept: (Table) -> Bool) throws -> Table {
        var rng = GameRNG(seed: 9)
        for seed in 1...UInt64(seeds) {
            var sim = Table(playerCount: players, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: B.chaseFielding, running: running,
                                             flight: flight))
            if computerRuns { sim.state.bots = Set(sim.state.teams[sim.state.half]) }
            sim.state.bases = bases
            sim.state.outs = outs
            let y = Double.random(in: -0.8...0.8, using: &rng)
            let late = Double.random(in: -0.1...0.1, using: &rng)
            let over = Double.random(in: -0.35...0.35, using: &rng)
            let power = Double.random(in: 0.2...1, using: &rng)
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), as: try XCTUnwrap(sim.state.pitcher))
            let p = try XCTUnwrap(sim.state.pitch)
            while B.phaseElapsed(sim.state) < p.plateTime + max(late, 0) + 0.02 { try sim.tick(B.dt) }
            try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + late, height: p.y + over, power: power)),
                         as: try XCTUnwrap(sim.state.batter))
            if sim.state.phase == .play, sim.state.chance != nil || sim.state.hit != nil, accept(sim) { return sim }
        }
        throw XCTSkip("no such play found")
    }

    /// A clean hit nobody can catch, far enough out that the fielder gets to it late.
    private func cleanHit(bases: Int, outs: Int = 0, later than: Double = 2.5) throws -> Table {
        try ballInPlay(bases: bases, outs: outs) {
            $0.state.chance == nil && $0.state.hit.map { $0.kind != .homeRun && $0.fieldTime > than } == true
        }
    }

    private func fielder(_ sim: Table) -> PlayerID {
        sim.state.chance?.by ?? sim.state.teams[1 - sim.state.half][0]
    }

    private func runBy(_ sim: Table) throws -> PlayerID { try XCTUnwrap(sim.state.run?.by) }

    // MARK: The gate

    func testTheGateIsOnInEveryBuild() {
        XCTAssertTrue(B.baseRunningInAppStoreBuilds, "the owner put it in 1.0 (Nov 20)")
        XCTAssertTrue(B.baseRunningOn(testBuild: false), "App Store builds run the runners too")
        XCTAssertTrue(B.baseRunningOn(testBuild: true), "Xcode and Labs builds run the runners")
        XCTAssertTrue(B.rules(chase: true, running: true).contains("Run button"))
        XCTAssertFalse(B.rules(chase: true, running: false).contains("Run button"))
    }

    /// With it off, nothing new is on the wire and calls are turned away.
    func testWithTheGateOffThereIsNoRunningPlay() throws {
        var sim = try ballInPlay(bases: 1, running: false) { $0.state.chance != nil }
        XCTAssertNil(sim.state.run)
        XCTAssertNil(sim.publicView().run)
        let teammate = sim.state.teams[sim.state.half][1]
        XCTAssertThrowsError(try sim.send(call(sim, go: true), as: teammate))
        try playOut(&sim)
        XCTAssertNil(sim.state.hit?.relayTo)
        let data = try GameCoding.encode(sim.publicView())
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"rp\""))
    }

    /// With base running off, every fixture play settles exactly as before (the old play is still the game then).
    func testWithRunningOffNobodyChoosingIsTheOldPlay() throws {
        var checked = 0
        for line in OldPlayFixture.lines.split(separator: "\n") {
            let seed = try XCTUnwrap(UInt64(line.split(separator: " ")[0]))
            XCTAssertEqual(try OldPlays.run(seed: seed, running: false), String(line), "seed \(seed)")
            checked += 1
        }
        XCTAssertEqual(checked, 656)
    }

    // MARK: Live runners

    /// A clean hit is live, not on the board: the batter runs to first and stops, the forced runner goes a base,
    /// and the play goes on the board only once everyone stands on a base and the fielder has the ball.
    func testACleanHitIsLiveUntilEveryoneStandsOnABase() throws {
        var sim = try cleanHit(bases: 0b001, later: 3.5)
        let before = (outs: sim.state.outs, runs: sim.state.runs)
        let hit = try XCTUnwrap(sim.state.hit, "the ball is drawn from its record")
        XCTAssertNil(sim.state.run?.done)
        XCTAssertEqual(sim.state.bases, 0b001, "nothing on the board yet")
        try tick(&sim, to: 1.5)
        XCTAssertGreaterThan(try spot(sim, 0), 0.1, "the batter is on the way")
        XCTAssertLessThan(try spot(sim, 0), 1)
        XCTAssertGreaterThan(try spot(sim, 1), 1.3, "the forced runner too")
        try tick(&sim, to: B.runnerToFirst + 0.05)
        XCTAssertEqual(try spot(sim, 0), 1, accuracy: 1e-6, "on first at the old force clock")
        XCTAssertEqual(try spot(sim, 1), 2, accuracy: 1e-6)
        XCTAssertNil(sim.state.run?.done, "the ball is still loose")
        try tick(&sim) { $0.state.run?.done != nil }
        let done = try XCTUnwrap(sim.state.run?.done)
        XCTAssertGreaterThanOrEqual(done, hit.fieldTime + B.liveEndBeat - 0.05, "once the fielder has it, a beat")
        XCTAssertEqual(sim.state.bases, 0b011, "first and second")
        XCTAssertEqual(sim.state.outs, before.outs)
        XCTAssertEqual(sim.state.runs, before.runs)
        XCTAssertEqual(sim.state.hit?.kind, .single)
        XCTAssertNil(sim.state.run?.events, "nobody was thrown at, so nobody was called")
        try playOut(&sim)
        XCTAssertEqual(sim.state.phase, .aim)
    }

    /// Run sends every runner on (nothing picked): each tap one more base.
    func testRunWithNothingPickedSendsEveryRunnerOnABase() throws {
        var sim = try cleanHit(bases: 0b001, later: 3)
        let by = try runBy(sim)
        try tick(&sim, to: 0.8)
        try sim.send(call(sim, go: true), as: by)
        XCTAssertEqual(try runner(sim, 1).goal, 3, "the runner from first for third")
        XCTAssertEqual(try runner(sim, 0).goal, 2, "the batter for second")
        try sim.send(call(sim, go: true), as: by)
        XCTAssertEqual(try runner(sim, 1).goal, 4, "again: home")
        XCTAssertEqual(try runner(sim, 0).goal, 3, "and the batter third")
    }

    /// The headline case: a runner halfway to second can be sent back to first, then on again, and is drawn
    /// running each way at the moment of each call (no plan, no freeze).
    func testChangeYourMindMidRun() throws {
        var sim = try cleanHit(bases: 0, later: 3.2)
        let by = try runBy(sim)
        try tick(&sim, to: B.runnerToFirst + 0.1)
        XCTAssertEqual(try spot(sim, 0), 1, accuracy: 1e-6)
        try sim.send(call(sim, go: true), as: by)
        try tick(&sim, to: B.runnerToFirst + 1.1)
        let out = try spot(sim, 0)
        XCTAssertGreaterThan(out, 1.3, "on the way to second")
        XCTAssertLessThan(out, 2)
        try sim.send(call(sim, go: false), as: by)
        XCTAssertEqual(try runner(sim, 0).goal, 1, "Back: to the last base touched")
        try tick(&sim, to: B.runnerToFirst + 1.4)
        let turned = try spot(sim, 0)
        XCTAssertLessThan(turned, out, "running back at once")
        try sim.send(call(sim, go: true), as: by)
        XCTAssertEqual(try runner(sim, 0).goal, 2, "and on again")
        try tick(&sim, to: B.runnerToFirst + 1.7)
        XCTAssertGreaterThan(try spot(sim, 0), turned, "running forward again")
        // Every step the runner moved at most a stride's worth: nobody jumps.
        var last = try spot(sim, 0)
        for _ in 0..<30 {
            try sim.tick(B.dt)
            guard sim.state.run?.done == nil else { break }
            let now = try spot(sim, 0)
            XCTAssertLessThanOrEqual(abs(now - last), B.runnerSpeed * B.dt + 1e-6)
            last = now
        }
    }

    /// An out is judged when the throw gets there, not before: no call while the ball is in the air, and the
    /// runner keeps running until it arrives.
    func testAnOutIsJudgedWhenTheThrowArrives() throws {
        var sim = try ballInPlay(bases: 0) { sim in
            guard let chance = sim.state.chance, chance.hang == 0, chance.time < 1.2 else { return false }
            return B.basePosition(1).length > 0 && (B.basePosition(1) - chance.point).length > 12
        }
        let chance = try XCTUnwrap(sim.state.chance)
        try tick(&sim, to: chance.time)
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielder(sim))
        let choice = try XCTUnwrap(sim.state.throwChoice, "fielded with the batter running: a throw to pick")
        XCTAssertTrue(choice.targets.contains(1))
        try tick(&sim, to: choice.opens + B.pickupSeconds)
        try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: 1, time: B.phaseElapsed(sim.state))),
                     as: choice.thrower)
        let plan = try XCTUnwrap(B.throwTimeline(try XCTUnwrap(sim.state.hit)))
        XCTAssertEqual(plan.base, 1)
        XCTAssertNil(sim.state.run?.events, "nothing called with the ball in the air")
        try tick(&sim, to: plan.arrive - 0.05)
        XCTAssertNil(sim.state.run?.events, "still nothing a moment before it gets there")
        XCTAssertNil(try runner(sim, 0).out)
        try tick(&sim, to: plan.arrive + B.runnerTie + B.dt)
        let event = try XCTUnwrap(sim.state.run?.events?.last)
        XCTAssertEqual(event.base, 1)
        XCTAssertEqual(event.start, 0)
        let batter = try runner(sim, 0)
        if event.out {
            XCTAssertEqual(event.at, plan.arrive, accuracy: 0.02, "out as the ball gets there")
            XCTAssertNotNil(batter.out)
            XCTAssertLessThan(batter.s, 1, "short of the bag")
        } else {
            XCTAssertLessThanOrEqual(event.at, plan.arrive + B.runnerTie + 1e-6, "safe as they touched it")
            XCTAssertEqual(batter.touched, 1)
        }
        try playOut(&sim)
        XCTAssertEqual(sim.state.phase == .aim || sim.state.phase == .switchSides, true)
    }

    /// A runner who gets there first is called safe at that moment, with the throw still on its way; the throw
    /// arriving after them gets nobody.
    func testSafeIsCalledAsTheRunnerTouchesTheBase() throws {
        var sim = try cleanHit(bases: 0)
        try tick(&sim, to: 2)
        // A throw to first in the air, leaving at 3.0 and getting there 0.8 s later: after the batter (3.4).
        var hit = try XCTUnwrap(sim.state.hit)
        let from = B.basePosition(1) + Vec2(0, 0.8 * B.throwSpeed)
        hit.chance = B.FieldChance(fielder: 3, x: from.x, y: from.y, time: 2, window: 0, hang: 0, dive: false)
        hit.throwTo = 1
        hit.throwAt = 3
        hit.relayTo = 0
        sim.state.hit = hit
        sim.state.run?.throwsMade = 1
        sim.state.run?.judged = 0
        let plan = try XCTUnwrap(B.throwTimeline(hit))
        XCTAssertEqual(plan.arrive, 3.8, accuracy: 0.01)
        try tick(&sim, to: B.runnerToFirst - 0.05)
        XCTAssertNil(sim.state.run?.events, "nothing called before they get there")
        try tick(&sim, to: B.runnerToFirst + 0.04)
        let event = try XCTUnwrap(sim.state.run?.events?.last, "called as they touched first")
        XCTAssertFalse(event.out)
        XCTAssertEqual(event.base, 1)
        XCTAssertEqual(event.start, 0)
        XCTAssertEqual(event.at, B.runnerToFirst, accuracy: 0.02)
        try tick(&sim, to: plan.arrive + 0.2)
        XCTAssertEqual(sim.state.run?.events?.count, 1, "the ball getting there after them gets nobody")
        XCTAssertNil(try runner(sim, 0).out)
    }

    /// A fielder with the ball and a sure out never lets it go: with no pick made, they throw on their own at the
    /// last moment the throw still gets the runner.
    func testNoPickStillGetsTheSureOut() throws {
        var sim = try ballInPlay(bases: 0) { $0.state.chance.map { $0.hang == 0 } == true }
        let chance = try XCTUnwrap(sim.state.chance)
        try tick(&sim, to: chance.time)
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielder(sim))
        XCTAssertNotNil(sim.state.throwChoice)
        try tick(&sim) { $0.state.hit?.throwTo != nil }
        let plan = try XCTUnwrap(B.throwTimeline(try XCTUnwrap(sim.state.hit)))
        XCTAssertEqual(plan.base, 1)
        try tick(&sim) { $0.state.run?.done != nil }
        XCTAssertEqual(sim.state.run?.events?.last?.out, true, "out at first")
        XCTAssertEqual(sim.state.hit?.kind, .groundOut)
    }

    /// Each base on the picker keeps the runner who started the play there, the whole play (John's Nov 21
    /// playtest: the bases relabelled mid-play, Bat to 1st, 2nd to 3rd, so the button under his thumb changed
    /// who it was for). Run and Back are for the lead runner to begin with, named on the buttons; a base picks its
    /// runner by hand, again lets go, and All is still there.
    func testEachBaseKeepsItsRunnerAndTheButtonsAreForTheLeadRunner() async throws {
        var sim = try cleanHit(bases: 0b001, later: 3)
        let by = try runBy(sim)
        let phone = BaseballClient(me: by)
        try tick(&sim, to: 0.5)
        phone.receive(sim.publicView(), at: 100)
        // Clock: the play view arrived at 100 (play time 0 there), so play time t is 100 + t - 0.5 here.
        func now() -> Double { 100 + B.phaseElapsed(sim.state) - 0.5 }
        let picks = phone.runnerPicks(at: now())
        XCTAssertEqual(picks.map(\.base), [0, 1], "the batter at home, the runner from first at first")
        XCTAssertEqual(picks.map(\.start), [0, 1])
        XCTAssertFalse(phone.runsAll)
        XCTAssertNil(phone.runSelection, "nothing picked by hand")
        XCTAssertEqual(phone.runTarget(at: now()), 1, "the lead runner to begin with")
        XCTAssertEqual(picks.filter(\.selected).map(\.start), [1])
        let go = phone.runButton(go: true, at: now())
        XCTAssertEqual(go.word, "Send to 3rd", "forced to second already: Run sends them on to third")
        XCTAssertTrue(go.title.hasSuffix("Runner on 1st: send to 3rd"), go.title)
        let action = try XCTUnwrap(phone.sendRun(go: true, at: now()))
        guard case .run(let sent) = action else { return XCTFail("a run call") }
        XCTAssertEqual(sent.runners, 1 << 1, "the lead runner alone, not everyone")
        try sim.send(action, as: by)
        XCTAssertEqual(try runner(sim, 1).goal, 3, "the runner from first for third")
        XCTAssertEqual(try runner(sim, 0).goal, 1, "the batter still for first only")
        // After first: the bases still pick who they picked.
        try tick(&sim, to: B.runnerToFirst + 0.3)
        phone.receive(sim.publicView(), at: now())
        let later = phone.runnerPicks(at: now())
        XCTAssertEqual(later.map(\.base), [0, 1], "the bases keep their runners")
        XCTAssertEqual(later.map(\.start), [0, 1])
        // The home base picks the batter, wherever he is; again lets go.
        phone.selectBase(0, at: now())
        XCTAssertEqual(phone.runSelection, 0)
        XCTAssertEqual(phone.runTarget(at: now()), 0)
        phone.selectBase(0, at: now())
        XCTAssertNil(phone.runSelection)
        // All, and All again back to the lead runner.
        phone.selectAll()
        XCTAssertTrue(phone.runsAll)
        XCTAssertNil(phone.runTarget(at: now()))
        XCTAssertTrue(phone.runnerPicks(at: now()).allSatisfy(\.selected))
        phone.selectAll()
        XCTAssertFalse(phone.runsAll)
    }

    /// One dot per runner on the picker, wherever they are (on a bag too), and it moves every frame from the live
    /// legs alone, with no new view from the host in between (in John's playtest the dots stood still between
    /// the host's runner events, and a runner showed twice: the lit base he left and a dot).
    func testOneDotPerRunnerMovingEveryFrame() throws {
        let sim = try cleanHit(bases: 0b001, later: 3)
        let by = try runBy(sim)
        let phone = BaseballClient(me: by)
        // The view as the ball leaves the spoon (play time 0 at local 100), and nothing more from the host.
        phone.receive(sim.publicView(), at: 100)
        let frame = 1.0 / 60
        var last: [Int: Double] = [:]
        var t = B.trotStart + 0.05
        while t < B.runnerToFirst - 0.1 {
            let dots = phone.runnerDots(at: 100 + t)
            XCTAssertEqual(dots.map(\.start).sorted(), [0, 1], "one dot a runner at \(t)")
            for dot in dots where dot.start == 0 {
                if let before = last[0] {
                    XCTAssertGreaterThan(dot.s, before, "the batter's dot moves every frame (\(t))")
                    XCTAssertLessThan(dot.s - before, 0.05, "and smoothly")
                }
                last[0] = dot.s
            }
            t += frame
        }
    }

    /// Back for one runner goes for the nearest safe bag (`Baseball.holdChoice`): a runner on a bag holds there
    /// (which matters while auto running has them); one just rounding a bag is back on it; short of halfway back
    /// to the bag behind; past halfway on to the bag ahead when it is safe; and back when the ball is waiting on
    /// the bag ahead.
    func testBackGoesForTheNearestSafeBag() throws {
        let t = 2.0
        func with(_ s: Double, target: Int, touched: Int) -> B.RunPlay {
            var run = B.contactRun(bases: 0b001, hold: nil)
            // The batter is out already, so nobody behind is heading for first.
            var batter = B.LiveRunner(start: 0, s: 0.5, at: 1, target: 1)
            batter.out = 1
            run.runners = [batter, B.LiveRunner(start: 1, s: s, at: t, target: target, touched: touched)]
            return run
        }
        let onBag = with(1, target: 1, touched: 1)
        let standing = try XCTUnwrap(B.holdChoice(onBag, start: 1, ball: nil, onAuto: true, at: t))
        XCTAssertEqual(standing.kind, .stay)
        XCTAssertEqual(standing.word, "Hold 1st")
        XCTAssertTrue(standing.live && standing.steerOnly, "on auto: holding them matters")
        XCTAssertFalse(try XCTUnwrap(B.holdChoice(onBag, start: 1, ball: nil, onAuto: false, at: t)).live,
                       "steered already: nothing to do")
        let rounding = try XCTUnwrap(B.holdChoice(with(1.2, target: 2, touched: 1), start: 1, ball: nil,
                                                  onAuto: false, at: t))
        XCTAssertEqual(rounding.word, "Hold 1st")
        XCTAssertTrue(rounding.live)
        let short = try XCTUnwrap(B.holdChoice(with(1.4, target: 2, touched: 1), start: 1, ball: nil, onAuto: false,
                                               at: t))
        XCTAssertEqual(short.word, "Back to 1st")
        XCTAssertNil(short.to)
        let far = B.LiveBall(from: Vec2(0, 120), leaves: t + 6)
        let past = try XCTUnwrap(B.holdChoice(with(1.7, target: 3, touched: 1), start: 1, ball: far, onAuto: false,
                                              at: t))
        XCTAssertEqual(past.word, "Stop at 2nd", "past halfway, second safe: stop there")
        XCTAssertEqual(past.to, 2)
        XCTAssertTrue(past.live)
        XCTAssertFalse(past.steerOnly, "it changes their leg: they were going for third")
        // The ball on second already, the runner past halfway but further from it than a tag takes: back to
        // first when first is safe (a throw from second to first and the tag), else on (neither safe: the nearer).
        let waiting = B.LiveBall(from: B.basePosition(2), leaves: t)
        let s = 2 - (B.tagSeconds + 0.1) * B.runnerSpeed
        if s > 1.5 {
            let beaten = try XCTUnwrap(B.holdChoice(with(s, target: 2, touched: 1), start: 1, ball: waiting,
                                                    onAuto: false, at: t))
            let backSafe = waiting.arrival(at: 1) + B.tagSeconds >= t + (s - 1) / B.runnerSpeed
            XCTAssertEqual(beaten.word, backSafe ? "Back to 1st" : "Stop at 2nd", "the ball is on second already")
        }
        // Short of halfway with the ball on second: back.
        let early = try XCTUnwrap(B.holdChoice(with(1.45, target: 2, touched: 1), start: 1, ball: waiting,
                                               onAuto: false, at: t))
        XCTAssertEqual(early.word, "Back to 1st")
    }

    /// Who is running where, named (John's playtest: "Running" with two runners).
    func testTheRunnerLineNamesWho() {
        func spot(_ start: Int, _ s: Double, _ target: Int) -> B.RunnerSpot {
            B.RunnerSpot(start: start, s: s, target: target, touched: Int(s))
        }
        XCTAssertEqual(BaseballClient.runnersLine([spot(2, 2.5, 3)], first: 2), "Runner to 3rd")
        XCTAssertEqual(BaseballClient.runnersLine([spot(0, 1.4, 2), spot(2, 3.2, 4)], first: 0),
                       "Batter to 2nd, runner home")
        XCTAssertEqual(BaseballClient.runnersLine([spot(1, 1.5, 1), spot(2, 2.5, 3)], first: nil),
                       "Runner from 2nd to 3rd, runner from 1st back to 1st")
    }

    /// Run and Back never send outside a live play, and the host turns a late one away.
    func testNoRunCallsOutsideALivePlay() throws {
        var sim = try cleanHit(bases: 0b001)
        let by = try runBy(sim)
        try playOut(&sim)
        XCTAssertEqual(sim.state.phase, .aim)
        let phone = BaseballClient(me: by)
        phone.receive(sim.publicView(), at: 10)
        XCTAssertFalse(phone.runsRunners)
        XCTAssertNil(phone.sendRun(go: true, at: 10.5))
        XCTAssertNil(phone.sendRun(go: false, at: 10.5))
        XCTAssertFalse(phone.runButton(go: true, at: 10.5).enabled)
        let late = B.RunCall(pitch: sim.state.pitchNumber, seq: 99, runners: B.RunCall.all, go: true, time: 0)
        XCTAssertThrowsError(try sim.send(.run(late), as: by))
    }

    /// The Steal button before the pitch takes no tap for its first second (John's Nov 21 playtest: a tap 2 s
    /// into the next wait called a steal for the runner on second).
    func testTheStealButtonIsQuietAtFirst() throws {
        var sim = Table(playerCount: 2, seed: 4)
        sim.overrideState(B.initialState(players: sim.players, seed: 4, chase: true, running: true, stealing: true))
        sim.state.bases = 0b010
        let batter = try XCTUnwrap(sim.state.batter)
        let phone = BaseballClient(me: batter)
        phone.receive(sim.publicView(), at: 10)
        XCTAssertTrue(phone.armsSteal)
        XCTAssertFalse(phone.stealArmButton(at: 10.5).enabled)
        XCTAssertNil(phone.sendStealArm(at: 10.5))
        let after = 10 + BaseballClient.stealArmQuietSeconds + 0.05
        XCTAssertTrue(phone.stealArmButton(at: after).enabled)
        XCTAssertNotNil(phone.sendStealArm(at: after))
    }

    /// The pick resets to All on the next play.
    func testThePickResetsAfterThePlay() async throws {
        var sim = try cleanHit(bases: 0b001)
        let by = try runBy(sim)
        let phone = BaseballClient(me: by)
        phone.receive(sim.publicView(), at: 10)
        phone.selectRunner(1)
        try playOut(&sim)
        phone.receive(sim.publicView(), at: 30)
        XCTAssertNil(phone.runSelection)
    }

    /// A fly caught with a runner who left early: they head back to touch the bag, and a throw there before they
    /// do doubles them off, called as the ball arrives.
    func testLeavingEarlyOnACaughtFlyGetsYouDoubledOff() throws {
        var sim = try ballInPlay(bases: 0b001) { sim in
            guard let chance = sim.state.chance, chance.hang > 0, chance.time > 1.8 else { return false }
            return sim.state.ifFielded?.kind == .flyOut
        }
        let chance = try XCTUnwrap(sim.state.chance)
        let by = try runBy(sim)
        XCTAssertEqual(try runner(sim, 1).goal, 1, "waiting on the bag for the fly")
        try tick(&sim, to: 0.6)
        try sim.send(call(sim, runners: 1 << 1, go: true), as: by)
        XCTAssertEqual(try runner(sim, 1).goal, 2, "off early")
        try tick(&sim, to: chance.time)
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielder(sim))
        XCTAssertTrue(sim.state.run?.caught == true)
        XCTAssertNotNil(try runner(sim, 0).out, "the batter is out on the catch")
        let back = try runner(sim, 1)
        XCTAssertEqual(back.retouch, true, "has to get back")
        XCTAssertEqual(back.target, 1)
        // Sent on again: they still touch first before going.
        try sim.send(call(sim, runners: 1 << 1, go: true), as: by)
        XCTAssertEqual(try runner(sim, 1).target, 1)
        XCTAssertEqual(try runner(sim, 1).then, 2)
        try sim.send(call(sim, runners: 1 << 1, go: false), as: by)
        XCTAssertEqual(try runner(sim, 1).goal, 1)
        let choice = try XCTUnwrap(sim.state.throwChoice)
        XCTAssertTrue(B.liveTargets(try XCTUnwrap(sim.state.run), at: B.phaseElapsed(sim.state)).contains(1),
                      "their bag is a base a throw matters at")
        _ = choice
        let leaves = max(B.phaseElapsed(sim.state), B.liveRelease(chance))
        let arrive = leaves + B.throwFlight(from: chance.point, to: 1)
        let r = try runner(sim, 1)
        let reach = r.leaves + r.timeTo(1)
        try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: 1, time: B.phaseElapsed(sim.state))),
                     as: choice.thrower)
        try tick(&sim) { $0.state.run?.events != nil || $0.state.run?.done != nil }
        // Doubling off is a tag: out exactly when the ball beat them back by more than the tag takes.
        let out = arrive + B.tagSeconds < reach
        if out {
            let event = try XCTUnwrap(sim.state.run?.events?.last)
            XCTAssertEqual(event.base, 1)
            XCTAssertEqual(event.start, 1)
            XCTAssertTrue(event.out)
            XCTAssertEqual(event.at, arrive, accuracy: 0.03)
        } else {
            XCTAssertNil(sim.state.run?.events?.first { $0.out && $0.start == 1 }, "back in time: not out")
            XCTAssertNil(try runner(sim, 1).out)
        }
    }

    /// A runner standing on their bag at the catch tags up: Run sends them at once, and the throw races them.
    func testATagUpGoesAtOnceAfterTheCatch() throws {
        var sim = try ballInPlay(bases: 0b100) { sim in
            guard let chance = sim.state.chance, chance.hang > 0, chance.time > 2 else { return false }
            return sim.state.ifFielded?.kind == .flyOut && chance.point.length > 45
        }
        let chance = try XCTUnwrap(sim.state.chance)
        let by = try runBy(sim)
        try tick(&sim, to: chance.time)
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielder(sim))
        XCTAssertNil(try runner(sim, 3).retouch, "on the bag at the catch")
        try tick(&sim, to: chance.time + 0.3)
        let phone = BaseballClient(me: by)
        phone.receive(sim.publicView(), at: 50)
        let go = phone.runButton(go: true, at: 50)
        XCTAssertTrue(go.enabled)
        XCTAssertTrue(go.urgent, "a tag-up is on: the button pulses")
        XCTAssertEqual(go.word, "Go!")
        XCTAssertFalse(go.waiting)
        XCTAssertEqual(phone.runnerHeadline(at: 50), "Caught! Tap Go!")
        // The base ahead glows on the field, where to go.
        XCTAssertEqual(phone.drawnRunners(at: 50).first { $0.start == 3 }?.lit, 4)
        try sim.send(call(sim, runners: 1 << 3, go: true), as: by)
        XCTAssertEqual(try runner(sim, 3).goal, 4)
        try tick(&sim, to: chance.time + 0.6)
        XCTAssertGreaterThan(try spot(sim, 3), 3, "running home now")
        try playOut(&sim)
    }

    /// Nobody passes the runner ahead, and two runners never head for one base.
    func testNoPassingAndNoSharing() throws {
        var sim = try cleanHit(bases: 0b001, later: 3)
        let by = try runBy(sim)
        try tick(&sim, to: 0.8)
        // The batter alone: second is where the runner ahead is going, so no.
        try sim.send(call(sim, runners: 1, go: true), as: by)
        XCTAssertEqual(try runner(sim, 0).goal, 1, "can't head for the lead runner's base")
        try sim.send(call(sim, runners: 1, go: true, to: 3), as: by)
        XCTAssertEqual(try runner(sim, 0).goal, 1, "nor past them")
        // The lead runner back: first is where the batter is going (a force), so no.
        try sim.send(call(sim, runners: 1 << 1, go: false), as: by)
        XCTAssertEqual(try runner(sim, 1).goal, 2, "forced: can't go back to the batter's base")
        // Lead on, then the batter may follow.
        try sim.send(call(sim, runners: 1 << 1, go: true), as: by)
        try sim.send(call(sim, runners: 1, go: true), as: by)
        XCTAssertEqual(try runner(sim, 1).goal, 3)
        XCTAssertEqual(try runner(sim, 0).goal, 2)
        // Never, while the play runs, is the trailing runner drawn past the lead runner.
        while sim.state.phase == .play, sim.state.run?.done == nil {
            let t = B.phaseElapsed(sim.state)
            let run = try XCTUnwrap(sim.state.run)
            let a = run.runners[0], b = run.runners[1]
            if a.out == nil, b.out == nil, b.inPlay { XCTAssertLessThan(a.spot(at: t), b.spot(at: t) + 1e-6) }
            try sim.tick(B.dt)
        }
    }

    /// A computer running the runners plays the same live play: it sends its own runners on a ball in the gap,
    /// through the same calls.
    func testAComputerRunsTheSameLivePlay() throws {
        // A deep fly that drops (nobody tries for it): the ball is loose a long time.
        var sim = try ballInPlay(bases: 0, computerRuns: true) {
            guard let chance = $0.state.chance, chance.hang > 0, let missed = $0.state.ifMissed else { return false }
            return missed.kind.isHit && missed.fieldTime > 6 && missed.kind != .homeRun
        }
        let by = try runBy(sim)
        XCTAssertTrue(sim.state.bots.contains(by))
        var bot = BaseballBot(me: by, skill: BotSkill(level: 0.8), seed: 3)
        var waited = 0.0
        while sim.state.phase == .play, sim.state.run?.done == nil, waited < 20 {
            let ctx = BotContext<B>(me: by, players: sim.players, publicView: sim.publicView(), privateView: .init(),
                                    localState: NoLocalState(), skill: BotSkill(level: 0.8), now: waited)
            for action in bot.act(ctx).actions {
                if case .run = action { try sim.send(action, as: by) }
            }
            try sim.tick(B.dt)
            waited += B.dt
        }
        XCTAssertGreaterThan(sim.state.run?.calls ?? 0, 0, "it sent its runner on")
        XCTAssertGreaterThanOrEqual(try runner(sim, 0).goal, 2, "for at least a double on a ball that deep")
    }

    /// The play ends on its own once everyone stands on a base with the ball held, and never just freezes: every
    /// sampled play is over in reasonable time, and every runner ends on a base, home or out.
    func testEveryPlayEndsWithEveryoneOnABase() throws {
        var rng = GameRNG(seed: 21)
        var plays = 0
        for seed in 1...UInt64(160) {
            var sim = Table(playerCount: 4, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: B.chaseFielding, running: true))
            sim.state.bases = Int.random(in: 0...7, using: &rng)
            sim.state.outs = Int.random(in: 0...2, using: &rng)
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: Double.random(in: -0.6...0.6, using: &rng), accuracy: 1)),
                         as: try XCTUnwrap(sim.state.pitcher))
            let p = try XCTUnwrap(sim.state.pitch)
            while B.phaseElapsed(sim.state) < p.plateTime + 0.02 { try sim.tick(B.dt) }
            try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime, height: p.y, power: 0.8)),
                         as: try XCTUnwrap(sim.state.batter))
            guard sim.state.phase == .play, sim.state.run != nil else { continue }
            plays += 1
            if let chance = sim.state.chance, Double.random(in: 0..<1, using: &rng) < 0.6 {
                try tick(&sim, to: chance.time)
                try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielder(sim))
            }
            // A person who taps Run now and then.
            let by = try runBy(sim)
            var t = 0.0
            while sim.state.phase == .play, sim.state.run?.done == nil, t < 30 {
                if Double.random(in: 0..<1, using: &rng) < 0.01 { try sim.send(call(sim, go: Bool.random(using: &rng)), as: by) }
                try sim.tick(B.dt)
                t += B.dt
            }
            XCTAssertNotNil(sim.state.run?.done, "seed \(seed): the play ended (\(t) s)")
            XCTAssertLessThan(t, 25, "seed \(seed)")
            let run = try XCTUnwrap(sim.state.run)
            let over = sim.state.outs >= B.outsPerHalf
            for r in run.runners where r.inPlay && !over {
                XCTAssertEqual(r.spot(at: t + 5), Double(r.target), accuracy: 1e-6, "seed \(seed): on a base")
            }
            try playOut(&sim)
        }
        XCTAssertGreaterThan(plays, 60)
    }

    /// The host and a phone agree on where every runner is, from the view alone.
    func testEveryPhoneDrawsTheHostsRunners() throws {
        var sim = try cleanHit(bases: 0b011, later: 3)
        let by = try runBy(sim)
        try tick(&sim, to: 1)
        try sim.send(call(sim, go: true), as: by)
        for t in stride(from: 1.2, through: 4, by: 0.4) {
            try tick(&sim, to: t)
            let view = sim.publicView()
            let decoded = try GameCoding.decode(B.PublicView.self, from: GameCoding.encode(view))
            let spots = try XCTUnwrap(B.runnerSpots(decoded, at: t))
            for spot in spots {
                let host = try runner(sim, spot.start).spot(at: t)
                XCTAssertEqual(spot.s, host, accuracy: 1e-3, "runner \(spot.start) at \(t)")
            }
        }
    }

    /// A call from someone who isn't running the runners, or for another pitch, is refused; one after the play is
    /// over is dropped.
    func testCallsMustBeTheRunnersAndInTime() throws {
        var sim = try cleanHit(bases: 0b001)
        let by = try runBy(sim)
        let other = sim.state.teams[sim.state.half].first { $0 != by } ?? sim.state.teams[1 - sim.state.half][0]
        XCTAssertThrowsError(try sim.send(call(sim, go: true), as: other))
        XCTAssertThrowsError(try sim.send(.run(B.RunCall(pitch: sim.state.pitchNumber + 1, seq: 9, runners: 3, go: true,
                                                          time: 0)), as: by))
        XCTAssertThrowsError(try sim.send(.run(B.RunCall(pitch: sim.state.pitchNumber, seq: 9, runners: 3, go: true,
                                                          time: 0, to: 7)), as: by))
        try tick(&sim) { $0.state.run?.done != nil }
        let bases = sim.state.bases
        try sim.send(call(sim, go: true), as: by)
        XCTAssertEqual(sim.state.bases, bases, "over: nothing changes")
    }

    /// A runner leaving mid-play hands the controls on, and the play goes on.
    func testTheRunnerLeavingHandsTheControlsOn() throws {
        var sim = try cleanHit(bases: 0b001)
        let by = try runBy(sim)
        try sim.playerLeft(by)
        XCTAssertNotEqual(sim.state.run?.by, by)
        try playOut(&sim)
        XCTAssertNotEqual(sim.state.phase, .play)
    }

    /// A ball a fielder could reach at the wall that goes on over it is a home run, not a live play: everyone
    /// trots home and it counts (it was once picked up and played as a single).
    func testAHomeRunPastTheGloveIsAHomeRun() throws {
        var sim = try ballInPlay(bases: 0b001) { $0.state.chance.map { $0.hang > 0 } == true && $0.state.ifMissed != nil }
        // Its missed ending made a home run (as a deep fly past a leaping fielder's glove is).
        var over = try XCTUnwrap(sim.state.ifMissed)
        over.kind = .homeRun
        B.settle(&over, runners: [4, 4, -1, -1], bases: 0b001)
        sim.state.ifMissed = over
        let runs = sim.state.runs[sim.state.half]
        let chance = try XCTUnwrap(sim.state.chance)
        try tick(&sim) { $0.state.chance == nil }
        XCTAssertGreaterThan(B.phaseElapsed(sim.state), chance.time)
        XCTAssertEqual(sim.state.hit?.kind, .homeRun)
        XCTAssertNil(sim.state.run, "no running play: the trot")
        // On the board as it clears the wall.
        try tick(&sim) { $0.state.homeRunScoresAt == nil }
        XCTAssertEqual(sim.state.runs[sim.state.half], runs + 2)
    }

    /// The state with a live play on it goes through the wire and back unchanged.
    func testALivePlayRoundTrips() throws {
        var sim = try cleanHit(bases: 0b101)
        try tick(&sim, to: 1)
        XCTAssertEqual(try sim.codableRoundTrip(), sim.state)
        let view = sim.publicView()
        XCTAssertEqual(try GameCoding.decode(B.PublicView.self, from: GameCoding.encode(view)), view)
    }
}
