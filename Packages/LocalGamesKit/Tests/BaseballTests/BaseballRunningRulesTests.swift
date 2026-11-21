import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// The running rules held to their promises: nobody shares a base or passes a runner, nobody is lost, a base the
/// old play gave is only kept where no throw was still to come, an early Go is no better than a good tag-up,
/// closed plays stay closed, phones forget calls the host will never take, and the timeout throw goes where
/// someone is running.
final class BaseballRunningRulesTests: XCTestCase {
    typealias B = Baseball

    private func record(_ kind: B.HitKind, hang: Double = 0, runners: [Int], fieldTime: Double = 2) -> B.HitRecord {
        B.HitRecord(kind: kind, speed: 30, launch: hang > 0 ? 40 : 5, spray: 0, hang: hang, distance: 60, fielder: 7,
                    fieldX: 0, fieldY: 60, fieldTime: fieldTime, runners: runners, runs: runners.filter { $0 == 4 }.count)
    }

    private func call(_ seq: Int, _ runners: Int, go: Bool, at time: Double) -> B.RunCall {
        B.RunCall(pitch: 1, seq: seq, runners: runners, go: go, time: time)
    }

    // MARK: 1. Never two runners on a base

    /// Runners on first and second, a fly: All go while it is up, then the runner on second held back, and the
    /// ball is caught. The runner from first can't be left on second with them.
    func testHoldingTheLeadRunnerOnAFlyNeverPutsTwoOnABase() {
        var run = B.RunPlay(by: nil, bases: 0b011, outs: 0, hold: 2.0, plan: B.contactPlan(bases: 0b011, hold: true),
                            planAt: nil)
        run.calls = [call(1, B.RunCall.all, go: true, at: 0.5), call(2, 1 << 2, go: false, at: 0.8)]
        run.plan = [0, 1, 2, -1]
        run.planAt = 2.0
        let end = B.runTrace(run, at: 9)
        let onBase = end.filter { !$0.out && $0.target < 4 }.map(\.target)
        XCTAssertEqual(Set(onBase).count, onBase.count, "\(end.map(\.target))")
        let ends = B.race(run, clock: B.RunClock(), from: nil, to: nil, outs: 0, at: 9).ends
        XCTAssertEqual(ends.filter { (1...3).contains($0) }.count, Set(ends.filter { (1...3).contains($0) }).count,
                       "\(ends)")
    }

    /// Many random plays and random taps: at every moment no runner passes the one ahead, the play ends with
    /// nobody sharing a base and nobody lost (outs, runs and runners on base add up to the runners in the play),
    /// whatever the throw.
    func testRandomRunningNeverBreaksTheBasePaths() {
        var rng = GameRNG(seed: 2024)
        var checked = 0
        for _ in 0..<3000 {
            let bases = Int.random(in: 0...7, using: &rng)
            let fly = Bool.random(using: &rng)
            let hold: Double? = fly ? Double.random(in: 0.8...3.5, using: &rng) : nil
            var run = B.RunPlay(by: nil, bases: bases, outs: Int.random(in: 0...2, using: &rng), hold: hold,
                                plan: B.contactPlan(bases: bases, hold: fly), planAt: nil)
            let caught = fly && Bool.random(using: &rng)
            // A plan like the old play's: everyone up the same number of bases (a caught fly: the batter out and
            // the runners staying, or the one on third tagging home).
            let up = caught ? 0 : Int.random(in: 1...3, using: &rng)
            var plan = [-1, -1, -1, -1]
            for start in 0...3 where run.has(start) { plan[start] = min(start + up, 4) }
            if caught {
                plan[0] = 0
                if run.has(3), Bool.random(using: &rng) { plan[3] = 4 }
            }
            run.plan = plan
            run.planAt = fly ? hold : 0
            if Bool.random(using: &rng) { run.safe = Int.random(in: 0...15, using: &rng) }
            var t = 0.0
            var calls: [B.RunCall] = []
            for seq in 1...Int.random(in: 1...6, using: &rng) {
                t += Double.random(in: 0.05...1.2, using: &rng)
                calls.append(call(seq, Int.random(in: 1...B.RunCall.all, using: &rng), go: Bool.random(using: &rng),
                                  at: t))
            }
            run.calls = calls
            let starts = (0...3).filter { run.has($0) }
            var time = 0.0
            while time <= 12 {
                let spots = B.runTrace(run, at: time)
                let live = spots.filter { !$0.out }.sorted { $0.start < $1.start }
                for (a, b) in zip(live, live.dropFirst()) where a.s < 4 {
                    XCTAssertLessThanOrEqual(a.s, b.s + 1e-9, "a runner passed another at \(time): \(spots) \(run)")
                }
                time += 0.25
            }
            let end = B.runTrace(run, at: 30)
            let onBase = end.filter { !$0.out && $0.target < 4 }.map(\.target)
            XCTAssertEqual(Set(onBase).count, onBase.count, "two runners on a base: \(end) \(run)")
            let release = (hold ?? 1.5) + B.throwRelease
            let targets = B.racedTargets(run, clock: B.RunClock(release: release))
            for base in [nil] + targets.map(Optional.some) {
                let ends = B.race(run, clock: B.RunClock(release: release), from: Vec2(0, 40), to: base,
                                  outs: run.outs).ends
                let placed = starts.map { ends[$0] }
                XCTAssertTrue(placed.allSatisfy { (0...4).contains($0) }, "a runner lost: \(ends) \(run)")
                let stand = placed.filter { (1...3).contains($0) }
                XCTAssertEqual(Set(stand).count, stand.count, "two runners on a base: \(ends) \(run)")
                for start in starts where ends[start] != 0 {
                    XCTAssertGreaterThanOrEqual(ends[start], max(start, 1), "a runner ended behind their start: \(ends)")
                }
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 3000)
    }

    // MARK: 2. Safe only where no throw is still to come

    /// The old play's runner ends assumed the throw nobody has made yet: a runner whose base a throw can still go
    /// to is not safe there. A deep fly with a runner on third (home can be thrown to), a grounder with runners on
    /// first and third (second can), the bases loaded (home can). A base no throw can reach still is.
    func testABaseAThrowCanStillReachIsNotGivenAway() {
        // Deep fly, runner on third tagging home in the old play.
        var fly = B.RunPlay(by: nil, bases: 0b100, outs: 0, hold: 2.0, plan: B.contactPlan(bases: 0b100, hold: true),
                            planAt: nil)
        fly.setPlan(record(.flyOut, hang: 2.0, runners: [0, -1, -1, 4]), caught: true)
        fly.planAt = 2.0
        XCTAssertEqual(fly.plan, [0, -1, -1, 4])
        XCTAssertEqual((fly.safe ?? 0) & (1 << 3), 0, "home can still be thrown to")
        fly.calls = [call(1, 1 << 3, go: true, at: 1.0)]
        XCTAssertTrue(B.racedTargets(fly, clock: B.RunClock(release: 2.0 + B.throwRelease)).contains(4))
        let shallow = B.race(fly, clock: B.RunClock(release: 2.0 + B.throwRelease), from: Vec2(0, 25), to: 4, outs: 0)
        XCTAssertEqual(shallow.ends[3], 0, "a quick throw home beats the tag")

        // Grounder, runners on first and third: the old play threw to first (the runner from first safe at
        // second), but second can still be thrown to.
        var grounder = B.RunPlay(by: nil, bases: 0b101, outs: 0, hold: nil, plan: B.contactPlan(bases: 0b101, hold: false),
                                 planAt: nil)
        grounder.setPlan(record(.groundOut, runners: [0, 2, -1, 3]), caught: false)
        XCTAssertEqual((grounder.safe ?? 0) & (1 << 1), 0, "second can still be thrown to")
        XCTAssertNotEqual((grounder.safe ?? 0) & (1 << 3), 0, "third can't: the runner there keeps it")

        // Bases loaded: the force at home stays.
        var loaded = B.RunPlay(by: nil, bases: 0b111, outs: 0, hold: nil, plan: B.contactPlan(bases: 0b111, hold: false),
                               planAt: nil)
        loaded.setPlan(record(.groundOut, runners: [0, 2, 3, 4]), caught: false)
        XCTAssertEqual(loaded.safe ?? 0, 0, "every base can still be thrown to")

        // A clean single: nothing was ever to be thrown, and the old play's bases stand.
        var single = B.RunPlay(by: nil, bases: 0b010, outs: 0, hold: nil, plan: [], planAt: 0)
        single.setPlan(record(.single, runners: [1, -1, 4, -1]), caught: false)
        XCTAssertEqual(single.safe, 0b101)
    }

    /// A runner held up short of the old play's base loses its word for them: a single that scores the runner from
    /// second, who is held at third (Back) and then sent on home (Go) late. They are no longer safe, a throw home
    /// is offered, and a throw from the outfield beats them.
    func testHeldUpThenSentOnIsNoLongerSafe() {
        var single = B.RunPlay(by: nil, bases: 0b010, outs: 0, hold: nil, plan: [], planAt: 0)
        single.setPlan(record(.single, runners: [1, -1, 4, -1]), caught: false)
        XCTAssertEqual(single.safe, 0b101)
        let release = 2.0 + B.throwRelease
        let clock = B.RunClock(release: release)

        // Nobody touched them: the old play's run stands.
        var untouched = single
        untouched.calls = [call(1, 1 << 0, go: true, at: 0.3)]
        XCTAssertFalse(B.racedTargets(untouched, clock: clock).contains(4))
        XCTAssertEqual(B.race(untouched, clock: clock, from: Vec2(0, 60), to: 4, outs: 0).ends[2], 4)

        // Back at 0.3 s, Go at 1.9 s: short of home in between, so the race decides it.
        var held = single
        held.calls = [call(1, 1 << 2, go: false, at: 0.3), call(2, 1 << 2, go: true, at: 1.9)]
        let spot = B.runTrace(held, clock: clock, at: release)[1]
        XCTAssertEqual(spot.start, 2)
        XCTAssertEqual(spot.target, 4)
        XCTAssertEqual(spot.short, 3, "held at third")
        XCTAssertFalse(held.isSafe(spot))
        XCTAssertTrue(B.racedTargets(held, clock: clock).contains(4), "a throw home is offered")
        XCTAssertLessThan(B.runMargin(held, clock: clock, from: Vec2(0, 60), runner: 2) ?? .infinity, -B.runnerTie,
                          "a computer reads the throw as beating them")
        XCTAssertEqual(B.race(held, clock: clock, from: Vec2(0, 60), to: 4, outs: 0).ends[2], 0, "thrown out at home")

        // The same before the play is decided: the batter held at first while a fly is up, and it drops for a
        // double. Sent on to second after that, they are no longer safe there.
        var drop = B.RunPlay(by: nil, bases: 0, outs: 0, hold: 2.0, plan: B.contactPlan(bases: 0, hold: true), planAt: nil)
        drop.setPlan(record(.double, runners: [2, -1, -1, -1]), caught: false)
        drop.planAt = 2.0
        XCTAssertEqual(drop.safe, 0b1)
        drop.calls = [call(1, 1 << 0, go: true, at: 0.5), call(2, 1 << 0, go: false, at: 1.0),
                      call(3, 1 << 0, go: true, at: 2.5)]
        let batter = B.runTrace(drop, clock: B.RunClock(release: 3.0), at: 3.0)[0]
        XCTAssertEqual(batter.target, 2)
        XCTAssertFalse(drop.isSafe(batter))
        XCTAssertTrue(B.racedTargets(drop, clock: B.RunClock(release: 3.0)).contains(2))
    }

    /// Go then Back while a fly is up leaves the runner on the bag, no time lost: when it drops for a single and the
    /// batter forces them on to second, they are as safe there as a runner nobody touched.
    func testGoThenBackWhileTheFlyIsUpCostsNothing() {
        func play(_ calls: [B.RunCall]) -> B.RunPlay {
            var run = B.RunPlay(by: nil, bases: 0b001, outs: 0, hold: 2.0, plan: B.contactPlan(bases: 0b001, hold: true),
                                planAt: nil)
            run.setPlan(record(.single, hang: 2.0, runners: [1, 2, -1, -1]), caught: false)
            run.planAt = 2.0
            run.calls = calls.isEmpty ? nil : calls
            return run
        }
        let untouched = play([]), held = play([call(1, 1 << 1, go: true, at: 0.5), call(2, 1 << 1, go: false, at: 0.8)])
        XCTAssertEqual(untouched.safe, 0b11)
        let clock = B.RunClock(release: 3.0)
        let spot = B.runTrace(held, clock: clock, at: 3.0).first { $0.start == 1 }!
        XCTAssertEqual(spot.target, 2, "forced on by the batter")
        XCTAssertTrue(held.isSafe(spot), "no time lost on the bag")
        XCTAssertEqual(B.runTrace(held, clock: clock, at: 3.0).first { $0.start == 1 }!.s,
                       B.runTrace(untouched, clock: clock, at: 3.0).first { $0.start == 1 }!.s, accuracy: 1e-9)
        XCTAssertFalse(B.racedTargets(held, clock: clock).contains(2))
        XCTAssertEqual(B.race(held, clock: clock, from: Vec2(0, 30), to: 2, outs: 0).ends[1], 2, "can't be forced out")
        // Sent on past second after that, they are raced there.
        let greedy = play([call(1, 1 << 1, go: true, at: 0.5), call(2, 1 << 1, go: false, at: 0.8),
                           call(3, 1 << 1, go: true, at: 2.5)])
        let on = B.runTrace(greedy, clock: clock, at: 3.0).first { $0.start == 1 }!
        XCTAssertEqual(on.target, 3)
        XCTAssertFalse(greedy.isSafe(on))
    }

    /// A stealer from first held at the bag (Back) while a fly is up lost time an untouched runner didn't: when it
    /// drops for a single and the batter forces them on to second, the race decides it, and a quick throw there
    /// beats them. The stealer nobody touched is raced too, and makes it.
    func testAStealerHeldUpOnAFlyIsRacedWhenForcedOn() {
        func play(_ calls: [B.RunCall]) -> B.RunPlay {
            var run = B.RunPlay(by: nil, bases: 0b001, outs: 0, hold: 2.0, plan: B.contactPlan(bases: 0b001, hold: true),
                                planAt: nil)
            run.steal = 1 << 1
            run.jump = 0.4
            run.setPlan(record(.single, hang: 2.0, runners: [1, 2, -1, -1]), caught: false)
            run.planAt = 2.0
            run.calls = calls
            return run
        }
        let release = 2.0 + B.throwRelease
        let clock = B.RunClock(release: release)
        let near = Vec2(0, 50)
        let held = play([call(1, 1 << 1, go: false, at: 0.3)])
        let spot = B.runTrace(held, clock: clock, at: release).first { $0.start == 1 }!
        XCTAssertEqual(spot.target, 2, "forced on by the batter")
        XCTAssertFalse(held.isSafe(spot), "held up, they lost time")
        XCTAssertTrue(B.racedTargets(held, clock: clock).contains(2))
        XCTAssertEqual(B.race(held, clock: clock, from: near, to: 2, outs: 0).ends[1], 0, "the throw beats them")

        let untouched = play([])
        let on = B.runTrace(untouched, clock: clock, at: release).first { $0.start == 1 }!
        XCTAssertEqual(on.target, 2)
        XCTAssertEqual(B.race(untouched, clock: clock, from: near, to: 2, outs: 0).ends[1], 2, "already there")
    }

    // MARK: 3. An early Go is no better than a good tag-up

    /// A Go the moment the fly goes up, a Go once the runner is back on the bag, and a Go just after the catch
    /// all leave the bag at the catch: the same runner arrives at the same moment.
    func testAnEarlyGoTagsUpLikeAGoodOne() {
        func run(goAt: Double) -> B.RunPlay {
            var run = B.RunPlay(by: nil, bases: 0b001, outs: 0, hold: 2.0, plan: B.contactPlan(bases: 0b001, hold: true),
                                planAt: nil)
            run.calls = [call(1, 1 << 1, go: true, at: goAt)]
            run.plan = [0, 1, -1, -1]
            run.planAt = 2.0
            return run
        }
        let early = run(goAt: 0.1), onBag = run(goAt: 1.5), after = run(goAt: 2.1)
        for t in [2.3, 3.0, 3.6, 5.0] {
            let a = B.runTrace(early, at: t)[1].s, b = B.runTrace(onBag, at: t)[1].s, c = B.runTrace(after, at: t)[1].s
            XCTAssertEqual(a, b, accuracy: 1e-9, "at \(t)")
            XCTAssertEqual(a, c, accuracy: 1e-9, "at \(t)")
        }
        XCTAssertEqual(B.runTrace(early, at: 2.0)[1].s, 1, accuracy: 1e-9, "on the bag at the catch")
        XCTAssertEqual(B.runTrace(early, at: 1.0)[1].target, 2, "the base they'll go for lights up at once")
    }

    // MARK: Host helpers

    private func tick(_ sim: inout Table, to time: Double) throws {
        while B.phaseElapsed(sim.state) < time - 1e-9, sim.state.phase == .play { try sim.tick(B.dt) }
    }

    /// A table (base running on) with `bases`, and a ball in play that `accept` likes, from random swings.
    /// `computerRuns`: the batting side are computers that choose nothing, so the play is the old one until a call
    /// reopens it; otherwise a person runs the runners and the play is raced from the start (`Baseball.ownsRun`).
    private func ballInPlay(bases: Int, outs: Int = 0, seeds: Int = 4000, computerRuns: Bool = false,
                            _ accept: (Table) -> Bool) throws -> Table {
        var rng = GameRNG(seed: 9)
        for seed in 1...UInt64(seeds) {
            var sim = Table(playerCount: 4, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: B.chaseFielding, running: true))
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

    /// Fields the open chance on time; returns the throw being picked, if there is one.
    private func fieldIt(_ sim: inout Table) throws -> B.ThrowChoice? {
        let chance = try XCTUnwrap(sim.state.chance)
        try tick(&sim, to: chance.time)
        let by = chance.by ?? sim.state.teams[1 - sim.state.half][0]
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: by)
        return sim.state.throwChoice
    }

    // MARK: 4. A closed play stays closed

    /// Once the throw is made, calls are closed: a call stamped at the very start of the play is dropped, the play
    /// is never reopened and nothing is counted twice. A computer's untouched old play closes at `closes` 0; a
    /// person's play (raced from the start, `Baseball.ownsRun`) is settled by its race (`runDone`), its calls as
    /// they were.
    func testAClosedPlayTakesNoCallEvenOneStampedAtTheStart() throws {
        for computerRuns in [true, false] {
            var sim = try ballInPlay(bases: 0b001, computerRuns: computerRuns) { sim in
                // A grounder with a throw to pick (real flight makes a double-play ball of every one with a runner on).
                sim.state.chance.map { $0.hang == 0 } == true
                    && [.groundOut, .doublePlay].contains(sim.state.ifFielded?.kind)
            }
            let by = try XCTUnwrap(sim.state.run?.by)
            let choice = try XCTUnwrap(try fieldIt(&sim))
            try tick(&sim, to: choice.opens + 0.05)
            try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: choice.auto,
                                                 time: choice.opens + 0.05)), as: choice.thrower)
            if computerRuns {
                XCTAssertEqual(sim.state.run?.closes, 0)
                XCTAssertNil(sim.state.run?.calls)
            } else {
                XCTAssertTrue(sim.state.runDone, "the race put it on the board")
                XCTAssertEqual(sim.state.run?.calls, [])
            }
            XCTAssertNil(sim.state.runBoard)
            let calls = sim.state.run?.calls
            let (outs, runs, bases) = (sim.state.outs, sim.state.runs, sim.state.bases)
            try sim.send(.run(B.RunCall(pitch: sim.state.pitchNumber, seq: 1, runner: 1, go: true, time: 0)), as: by)
            XCTAssertEqual(sim.state.run?.calls, calls, "a closed play isn't reopened (computer \(computerRuns))")
            for _ in 0..<90 where sim.state.phase == .play { try sim.tick(B.dt) }
            if sim.state.phase == .play {
                XCTAssertEqual(sim.state.outs, outs)
                XCTAssertEqual(sim.state.runs, runs)
                XCTAssertEqual(sim.state.bases, bases)
            }
        }
    }

    /// The same for a call on a play with nothing left open to change: no chance, no throw, nothing on the board
    /// to take back (a person's raced play: already settled by its race).
    func testAFirstCallNeedsSomethingOpen() throws {
        for computerRuns in [true, false] {
            var sim = try ballInPlay(bases: 0b001, computerRuns: computerRuns) { sim in
                // A grounder with a throw to pick (real flight makes a double-play ball of every one with a runner on).
                sim.state.chance.map { $0.hang == 0 } == true
                    && [.groundOut, .doublePlay].contains(sim.state.ifFielded?.kind)
            }
            let by = try XCTUnwrap(sim.state.run?.by)
            let choice = try XCTUnwrap(try fieldIt(&sim))
            try tick(&sim, to: choice.opens + 0.05)
            try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: choice.auto,
                                                 time: choice.opens + 0.05)), as: choice.thrower)
            // Even with the window forced open again, nothing is left to reopen.
            let calls = sim.state.run?.calls
            sim.state.run?.closes = nil
            try sim.send(.run(B.RunCall(pitch: sim.state.pitchNumber, seq: 1, runner: 1, go: true,
                                        time: B.phaseElapsed(sim.state))), as: by)
            XCTAssertEqual(sim.state.run?.calls, calls, "computer \(computerRuns)")
        }
    }

    // MARK: 6. The timeout throw goes where someone is running

    /// A double-play ball with a runner on first: while the throw is picked the runner is sent on to third, so
    /// nobody runs to second any more. The throw made if nobody picks goes to a base a runner is heading for.
    func testTheThrowNobodyPicksFollowsTheRunners() throws {
        var sim = try ballInPlay(bases: 0b001) { sim in
            sim.state.chance.map { $0.hang == 0 } == true && sim.state.ifFielded?.kind == .doublePlay
        }
        let by = try XCTUnwrap(sim.state.run?.by)
        let choice = try XCTUnwrap(try fieldIt(&sim))
        XCTAssertEqual(choice.auto, 2)
        let now = B.phaseElapsed(sim.state)
        try sim.send(.run(B.RunCall(pitch: sim.state.pitchNumber, seq: 1, runner: 1, go: true, time: now)), as: by)
        let run = try XCTUnwrap(sim.state.run)
        XCTAssertTrue(run.raced)
        let picked = try XCTUnwrap(sim.state.throwChoice)
        let heading = B.racedTargets(run, clock: B.runClock(sim.state))
        XCTAssertTrue(heading.contains(picked.auto), "auto \(picked.auto), runners heading for \(heading)")
        XCTAssertTrue(picked.targets.contains(picked.auto))
    }

    // MARK: 5. Phones forget calls the host will never take

    private func phoneOnAGrounder() throws -> (Table, BaseballClient) {
        let sim = try ballInPlay(bases: 0b001) { $0.state.chance.map { $0.hang == 0 } == true }
        let phone = BaseballClient(me: try XCTUnwrap(sim.state.run?.by))
        phone.receive(sim.publicView(), at: 10)
        return (sim, phone)
    }

    /// A call the host never shows back (it was turned away as too late) stops being drawn once it is older than
    /// the host would ever take.
    func testAPhoneStopsDrawingACallTheHostWillNeverTake() throws {
        let (_, phone) = try phoneOnAGrounder()
        phone.selectRunner(1)
        XCTAssertNotNil(phone.sendRun(go: true, at: 10.2))
        XCTAssertEqual(phone.runnerSpots(at: 10.3)?.first { $0.start == 1 }?.target, 3)
        _ = phone.runTick(now: 10.2 + B.maxSwingLag + 0.5)
        XCTAssertTrue(phone.runDesk.pending.isEmpty)
        XCTAssertNotEqual(phone.modelRunners(at: phone.playTime(at: 10.2 + B.maxSwingLag + 0.6))?
            .first { $0.start == 1 }?.target, 3, "drawn as the host has it")
    }

    /// Taps faster than calls may go out never pile up: a tap while a call waits for its slot joins it when it
    /// goes the same way (one call for both), and a tap the other way waits until it has gone.
    func testTapsWaitingForASlotBecomeOneCall() throws {
        let (_, phone) = try phoneOnAGrounder()
        XCTAssertNotNil(phone.sendRun(go: true, at: 10.2), "All go: the runner to third, the batter to second")
        phone.selectRunner(1)
        XCTAssertNil(phone.sendRun(go: true, at: 10.22), "the runner home: waits for its slot")
        XCTAssertFalse(phone.runButton(go: false, at: 10.23).enabled, "the other way waits until it has gone")
        phone.selectRunner(0)
        XCTAssertNil(phone.sendRun(go: true, at: 10.24), "the batter to third: joins the waiting call")
        XCTAssertEqual(phone.runDesk.pending.count, 2)
        let queued = try XCTUnwrap(phone.runTick(now: 10.2 + 1 / B.runSendRate))
        guard case let .run(next) = queued else { return XCTFail("\(queued)") }
        XCTAssertEqual(next.seq, 2)
        XCTAssertEqual(next.runners, 1 << 1 | 1 << 0, "one call for both")
        XCTAssertNil(phone.runTick(now: 10.2 + 2 / B.runSendRate), "nothing else waiting")
        let spots = try XCTUnwrap(phone.modelRunners(at: phone.playTime(at: 10.5)))
        XCTAssertEqual(spots.first { $0.start == 1 }?.target, 4)
        XCTAssertEqual(spots.first { $0.start == 0 }?.target, 3)
    }

    /// At the most calls a play keeps (`runCallCap`), the buttons are off.
    func testTheButtonsAreOffAtTheCallCap() throws {
        let (sim, phone) = try phoneOnAGrounder()
        var view = sim.publicView()
        var run = try XCTUnwrap(view.run)
        run.calls = (1...B.runCallCap).map {
            B.RunCall(pitch: view.pitchNumber, seq: $0, runners: 1 << 1, go: $0 % 2 == 1, time: 0.1 + 0.01 * Double($0))
        }
        run.seen = B.runCallCap
        view.run = run
        phone.receive(view, at: 10)
        XCTAssertFalse(phone.runButton(go: true, at: 10.3).enabled)
        XCTAssertFalse(phone.runButton(go: false, at: 10.3).enabled)
        XCTAssertNil(phone.sendRun(go: true, at: 10.3))
    }

    // MARK: Real flight

    /// A table with base running and real flight both on, `bases` on, and a ball in play `accept` likes.
    private func realFlightPlay(bases: Int, _ accept: (Table) -> Bool) throws -> Table {
        var rng = GameRNG(seed: 21)
        for seed in 1...6000 as ClosedRange<UInt64> {
            var sim = Table(playerCount: 4, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: B.chaseFielding, running: true,
                                             flight: true))
            sim.state.bases = bases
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

    /// Plays a raced play out until it is on the board, and checks nobody was lost: every runner in the play ends
    /// out, on a base or home, nobody shares a base, and the board says the same, from `outs` and `runs` (the
    /// board before the play). Returns the ends.
    private func settleAndCheck(_ sim: inout Table, bases: Int, outs: Int, runs: Int) throws -> [Int] {
        var steps = 0
        while !sim.state.runDone, sim.state.phase == .play, steps < 900 {
            try sim.tick(B.dt)
            steps += 1
        }
        XCTAssertTrue(sim.state.runDone, "the raced play settles")
        let hit = try XCTUnwrap(sim.state.hit)
        let starts = (0...3).filter { $0 == 0 || bases & (1 << ($0 - 1)) != 0 }
        let ends = starts.map { hit.runners[$0] }
        XCTAssertTrue(ends.allSatisfy { (0...4).contains($0) }, "\(hit.runners)")
        let stand = ends.filter { (1...3).contains($0) }
        XCTAssertEqual(Set(stand).count, stand.count, "\(hit.runners)")
        let made = ends.filter { $0 == 0 }.count
        if outs + made < B.outsPerHalf {
            XCTAssertEqual(sim.state.outs, outs + made)
            XCTAssertEqual(sim.state.runs.reduce(0, +), runs + ends.filter { $0 == 4 }.count)
            XCTAssertEqual(sim.state.bases, stand.reduce(0) { $0 | 1 << ($1 - 1) })
        } else {
            // The third out: the half is over and nobody scores on the play.
            XCTAssertGreaterThanOrEqual(sim.state.outs, B.outsPerHalf)
            XCTAssertEqual(sim.state.runs.reduce(0, +), runs, "no runs on a play that makes the third out")
            XCTAssertEqual(sim.state.hit?.counted ?? 0, 0)
        }
        return ends
    }

    /// Real flight on: a fly caught with a runner on third the old play kept there, who tags up after the catch.
    /// The play is raced: the batter is out, and the runner scores or is thrown out at home, with nobody lost.
    func testATagUpOnARealFlightCatchIsRaced() throws {
        var sim = try realFlightPlay(bases: 0b100) { sim in
            guard let chance = sim.state.chance else { return false }
            // A fly the old play doesn't send them home on: the tag-up is theirs.
            return chance.flight != nil && chance.hang > 0 && chance.time > 1.2 && sim.state.ifFielded?.kind == .flyOut
                && sim.state.ifFielded?.runners[3] == 3
        }
        let by = try XCTUnwrap(sim.state.run?.by)
        let chance = try XCTUnwrap(sim.state.chance)
        XCTAssertNotNil(chance.flight, "the catch is on the real flight")
        _ = try fieldIt(&sim)
        let tag = B.phaseElapsed(sim.state) + 0.05
        try tick(&sim, to: tag)
        try sim.send(.run(B.RunCall(pitch: sim.state.pitchNumber, seq: 1, runner: 3, go: true, time: tag)), as: by)
        XCTAssertEqual(sim.state.run?.raced, true)
        XCTAssertNil(sim.state.runBoard, "the old play is off the board")
        let (outs, runs) = (sim.state.outs, sim.state.runs.reduce(0, +))
        // The throw home is offered and made: the runner left the bag at the catch, a leg from home; the ball
        // leaves the hand at the release (the race stands still while it is picked). Out only if it beats them.
        let choice = try XCTUnwrap(sim.state.throwChoice)
        XCTAssertTrue(choice.targets.contains(4), "\(choice.targets)")
        let release = chance.time + B.throwRelease
        let runnerHome = chance.time + B.runnerLegSeconds
        let ballHome = release + B.throwFlight(from: chance.point, to: 0)
        let expected = runnerHome > ballHome + B.runnerTie ? 0 : 4
        try tick(&sim, to: choice.opens + 0.05)
        try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: 4, time: choice.opens + 0.05)),
                     as: choice.thrower)
        let ends = try settleAndCheck(&sim, bases: 0b100, outs: outs, runs: runs)
        XCTAssertEqual(ends[0], 0, "caught: the batter is out")
        XCTAssertEqual(ends[1], expected, "the runner from third: \(ends), home \(runnerHome), ball \(ballHome)")
        XCTAssertEqual(sim.state.hit?.throwTo, 4)
    }

    /// Real flight on: a hit that caroms off the wall with a runner on first, everyone sent on. The play is raced
    /// with the ball run down where the carom took it; the runner from first gets at least to second (or is out),
    /// nobody is lost.
    func testRunnersAdvanceOnARealFlightCarom() throws {
        var sim = try realFlightPlay(bases: 0b001) { sim in
            guard let hit = sim.state.hit, let launch = hit.flightLaunch, hit.kind.isHit, hit.kind != .homeRun else {
                return false
            }
            let flight = B.ballFlight(launch)
            return flight.wall != nil && !flight.over && sim.state.run?.closes.map { $0 > 0.5 } == true
        }
        let by = try XCTUnwrap(sim.state.run?.by)
        let launch = try XCTUnwrap(sim.state.hit?.flightLaunch)
        let fieldTime = try XCTUnwrap(sim.state.hit?.fieldTime)
        try tick(&sim, to: 0.4)
        try sim.send(.run(B.RunCall(pitch: sim.state.pitchNumber, seq: 1, runners: B.RunCall.all, go: true,
                                    time: 0.4)), as: by)
        XCTAssertEqual(sim.state.run?.raced, true)
        XCTAssertNil(sim.state.runBoard, "the old play is off the board")
        let (outs, runs) = (sim.state.outs, sim.state.runs.reduce(0, +))
        // A fielder runs it down where the carom took it, and the ball is drawn along the real flight to the glove.
        while sim.state.chance == nil, !sim.state.runDone, sim.state.phase == .play { try sim.tick(B.dt) }
        let chance = try XCTUnwrap(sim.state.chance)
        XCTAssertEqual(chance.flight, launch, "the raced fielding spot carries the flight")
        XCTAssertEqual(chance.time, fieldTime, accuracy: 1e-9)
        let run = try XCTUnwrap(sim.state.run)
        let choice = try XCTUnwrap(sim.state.throwChoice, "someone is running: a throw to pick")
        // Throw at the batter's base; whoever else is running makes it, and the batter's race is the margin a
        // computer would read.
        let release = chance.time + B.throwRelease
        let clock = B.RunClock(release: release)
        let spots = B.runTrace(run, clock: clock, at: release)
        let batter = try XCTUnwrap(spots.first { $0.start == 0 })
        let runner = try XCTUnwrap(spots.first { $0.start == 1 })
        XCTAssertGreaterThanOrEqual(runner.target, 3, "everyone sent on: the runner from first goes for third")
        let base = choice.targets.contains(batter.target) ? batter.target : choice.auto
        let margin = B.runMargin(run, clock: clock, from: chance.point, runner: base == batter.target ? 0 : 1)
        try tick(&sim, to: choice.opens + 0.05)
        try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: base, time: choice.opens + 0.05)),
                     as: choice.thrower)
        let ends = try settleAndCheck(&sim, bases: 0b001, outs: outs, runs: runs)
        let thrownAt = base == batter.target ? 0 : 1
        let other = 1 - thrownAt
        let otherTarget = thrownAt == 0 ? runner.target : batter.target
        if let margin, margin.isFinite {
            XCTAssertEqual(ends[thrownAt], margin < -B.runnerTie ? 0 : base, "thrown at: \(ends), margin \(margin)")
        } else {
            XCTAssertEqual(ends[thrownAt], base, "the old play had them safe there: \(ends)")
        }
        XCTAssertEqual(ends[other], otherTarget, "not thrown at: they make the base they ran for (\(ends))")
    }

    // MARK: A third-out catch ends the half

    /// Two out, a runner on first sent on the moment a fly goes up, and it is caught: that is the third out, so
    /// the play is settled there, with no throw to pick and no run counted.
    func testAThirdOutCatchAfterAnEarlyGoEndsTheHalf() throws {
        var sim = try ballInPlay(bases: 0b001, outs: 2) { sim in
            sim.state.chance.map { $0.hang > 0.8 && $0.time > 1.0 } == true && sim.state.ifFielded?.kind == .flyOut
        }
        let by = try XCTUnwrap(sim.state.run?.by)
        try tick(&sim, to: 0.2)
        try sim.send(.run(B.RunCall(pitch: sim.state.pitchNumber, seq: 1, runner: 1, go: true, time: 0.2)), as: by)
        XCTAssertEqual(sim.state.run?.raced, true)
        let runs = sim.state.runs
        XCTAssertNil(try fieldIt(&sim), "nothing to throw for")
        XCTAssertTrue(sim.state.runDone)
        XCTAssertEqual(sim.state.outs, B.outsPerHalf)
        XCTAssertEqual(sim.state.hit?.runners.first, 0, "the batter is out on the catch")
        XCTAssertEqual(sim.state.runs, runs)
        let half = sim.state.half
        for _ in 0..<Int(10 * B.stepRate) where sim.state.half == half && sim.state.phase != .over {
            try sim.tick(B.dt)
        }
        XCTAssertTrue(sim.state.half != half || sim.state.phase == .switchSides || sim.state.phase == .over,
                      "the sides switch")
    }

    // MARK: Raced double plays follow the double-play rule

    /// Real flight: a raced grounder with a runner on first and nobody out, thrown to second. The relay on to first
    /// gets the batter exactly when the double-play rule turns two (`turnsTwo`: fed from where it was fielded,
    /// turned, thrown across), over fielding spots and times on both sides of the line.
    func testARacedDoublePlayTurnsTwoExactlyWhenTheRuleDoes() {
        var two = 0, one = 0
        for fieldTime in stride(from: 0.4, through: 2.2, by: 0.05) {
            for distance in stride(from: 18.0, through: 42.0, by: 4.0) {
                for degrees in stride(from: -40.0, through: 40.0, by: 10.0) {
                    let point = B.polar(distance, degrees)
                    var run = B.RunPlay(by: nil, bases: 0b001, outs: 0, hold: nil,
                                        plan: B.contactPlan(bases: 0b001, hold: false), planAt: nil)
                    var dp = record(.doublePlay, runners: [0, 0, -1, -1], fieldTime: fieldTime)
                    dp.fieldX = point.x
                    dp.fieldY = point.y
                    run.setPlan(dp, caught: false)
                    run.planAt = fieldTime
                    run.calls = []
                    let clock = B.RunClock(release: fieldTime + B.throwRelease)
                    let outcome = B.race(run, clock: clock, from: point, to: 2, outs: 0, realFlight: true)
                    guard outcome.ends[1] == 0 else { continue }
                    let turns = B.turnsTwo(fieldTime: fieldTime, from: point, realFlight: true)
                    XCTAssertEqual(outcome.ends[0] == 0, turns, "fielded at \(point) at \(fieldTime)")
                    XCTAssertEqual(outcome.relay, turns)
                    if turns { two += 1 } else { one += 1 }
                }
            }
        }
        XCTAssertGreaterThan(two, 50, "some turn two")
        XCTAssertGreaterThan(one, 50, "some don't")
    }

    /// Real flight: a raced double play is drawn on the rule's timing. The relay is held at second for the turn and
    /// reaches first exactly when the batter is drawn out there, which is when the race put them out; the play
    /// is shown until then. The rules table's quick pivot is drawn as before.
    func testTheDrawnRelayReachesFirstAsTheBatterIsOut() throws {
        let fieldTime = 0.7, point = B.polar(30, -12)
        XCTAssertTrue(B.turnsTwo(fieldTime: fieldTime, from: point, realFlight: true))
        var run = B.RunPlay(by: nil, bases: 0b001, outs: 0, hold: nil, plan: B.contactPlan(bases: 0b001, hold: false),
                            planAt: nil)
        var hit = record(.doublePlay, runners: [0, 0, -1, -1], fieldTime: fieldTime)
        hit.fieldX = point.x
        hit.fieldY = point.y
        run.setPlan(hit, caught: false)
        run.planAt = fieldTime
        run.calls = []
        let thrown = 1.4
        let clock = B.RunClock(release: fieldTime + B.throwRelease, thrown: thrown)
        let chance = B.FieldChance(fielder: 4, x: point.x, y: point.y, time: fieldTime, window: 0.4, hang: 0, dive: false,
                                   flight: B.BallLaunch(speed: 20, launch: -5, spray: -12))
        let race = B.race(run, clock: clock, from: chance.point, to: 2, outs: 0, realFlight: true)
        XCTAssertEqual(race.ends[0], 0)
        XCTAssertTrue(race.relay)
        hit.chance = chance
        hit.throwTo = 2
        hit.throwAt = thrown
        hit.relay = true
        let plan = try XCTUnwrap(B.throwTimeline(hit))
        let relayArrive = try XCTUnwrap(plan.relayArrive)
        // The relay reaches first as the race has the batter out (race clock: the pick stood still).
        let release = fieldTime + B.throwRelease
        let outOnRaceClock = try XCTUnwrap(race.outAt[0])
        XCTAssertEqual(relayArrive - (thrown - release), outOnRaceClock, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(plan.relayStart), plan.arrive + B.doublePlayTurn - 0.3,
                                    "held at second for the turn")
        let choice = B.ThrowChoice(targets: [1, 2], auto: 2, opens: fieldTime, window: B.throwWindow, thrower: PlayerID("p1"))
        let ball = B.thrownBall(plan, chance: chance, choice: choice, at: relayArrive)
        XCTAssertEqual((ball.position - B.basePosition(1)).length, 0, accuracy: 1e-6)
        let before = B.thrownBall(plan, chance: chance, choice: choice, at: relayArrive - 0.05)
        XCTAssertGreaterThan((before.position - B.basePosition(1)).length, 0.5, "still on its way")
        let batter = { (t: Double) in B.settledRunners(run, hit: hit, at: t).first { $0.start == 0 }! }
        XCTAssertFalse(batter(relayArrive - 0.02).out)
        XCTAssertTrue(batter(relayArrive).out)
        XCTAssertGreaterThanOrEqual(hit.duration, relayArrive + B.throwSettle - 1e-9)

        // The rules table: the quick pivot, as ever.
        var table = hit
        table.chance = B.FieldChance(fielder: 4, x: point.x, y: point.y, time: fieldTime, window: 0.4, hang: 0,
                                     dive: false)
        let old = try XCTUnwrap(B.throwTimeline(table))
        XCTAssertEqual(try XCTUnwrap(old.relayStart), old.arrive + B.relayPivot, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(old.relayArrive),
                       old.arrive + B.relayPivot + B.throwFlight(from: B.basePosition(2), to: 1), accuracy: 1e-9)
    }

    /// The bases loaded, one out, a raced grounder thrown to second, with real flight and with the rules table. When
    /// the relay is late (real flight: `turnsTwo` says no) the batter is safe, that is only the second out, and the
    /// runner from third, forced home, scores: the run counts, with runners left on first and third. When it turns
    /// two the half is over, the runner from third is still forced home (never left on third with the runner from
    /// second) and nothing counts. (The rules table's raced relay, its quick pivot, turned two on every one here.)
    func testARacedBasesLoadedDoublePlayWithOneOutCountsTheForcedRunWhenTheRelayIsLate() throws {
        var late = [false: 0, true: 0], turned = [false: 0, true: 0]
        var rng = GameRNG(seed: 63)
        for flight in [false, true] {
            for seed in 1...4000 as ClosedRange<UInt64> where late[flight]! < 4 || turned[flight]! < 4 {
                var sim = Table(playerCount: 4, seed: seed)
                sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: B.chaseFielding, running: true,
                                                 flight: flight))
                sim.state.bases = 0b111
                sim.state.outs = 1
                let y = Double.random(in: -0.8...0.8, using: &rng)
                let swingLate = Double.random(in: -0.1...0.1, using: &rng)
                let over = Double.random(in: -0.35...0.35, using: &rng)
                let power = Double.random(in: 0.2...1, using: &rng)
                let side = Double.random(in: -0.15...0.15, using: &rng)
                let kind: B.PitchKind = [.simmer, .swirl].randomElement(using: &rng)!
                try sim.send(.pitch(B.Aim(kind: kind, x: 0, y: y, accuracy: 1)), as: try XCTUnwrap(sim.state.pitcher))
                let p = try XCTUnwrap(sim.state.pitch)
                while B.phaseElapsed(sim.state) < p.plateTime + max(swingLate, 0) + 0.02 { try sim.tick(B.dt) }
                try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + swingLate, height: p.y + over,
                                            power: power, x: p.x + side)), as: try XCTUnwrap(sim.state.batter))
                guard sim.state.phase == .play, let chance = sim.state.chance, chance.hang == 0, chance.foul != true,
                      [.groundOut, .doublePlay].contains(sim.state.ifFielded?.kind),
                      let by = sim.state.run?.by else { continue }
                // The runner on second sent home and held up again at third, the base they're forced to: the play
                // is raced with everyone running for the old play's bases.
                try sim.send(.run(B.RunCall(pitch: sim.state.pitchNumber, seq: 1, runner: 2, go: true,
                                            time: B.phaseElapsed(sim.state))), as: by)
                try sim.tick(B.dt)
                try sim.send(.run(B.RunCall(pitch: sim.state.pitchNumber, seq: 2, runner: 2, go: false,
                                            time: B.phaseElapsed(sim.state))), as: by)
                guard sim.state.run?.raced == true, let choice = try fieldIt(&sim), choice.targets.contains(2) else {
                    continue
                }
                let runs = sim.state.runs.reduce(0, +)
                try tick(&sim, to: choice.opens + 0.05)
                try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: 2, time: choice.opens + 0.05)),
                             as: choice.thrower)
                let ends = try settleAndCheck(&sim, bases: 0b111, outs: 1, runs: runs)
                guard ends[1] == 0 else { continue }
                let what = "seed \(seed) flight \(flight): \(ends)"
                XCTAssertEqual(ends[3], 4, "the runner from third is forced home, \(what)")
                XCTAssertEqual(ends[2], 3, "the runner from second is forced to third, \(what)")
                if ends[0] == 0 {
                    turned[flight]! += 1
                    XCTAssertEqual(sim.state.hit?.kind, .doublePlay, what)
                    XCTAssertEqual(sim.state.runs.reduce(0, +), runs, "the third out: no run, \(what)")
                } else {
                    late[flight]! += 1
                    XCTAssertEqual(ends[0], 1, "the batter beats the relay, \(what)")
                    XCTAssertEqual(sim.state.outs, 2, what)
                    XCTAssertEqual(sim.state.runs.reduce(0, +), runs + 1, "the forced run counts, \(what)")
                    XCTAssertEqual(sim.state.hit?.counted, 1, what)
                    XCTAssertEqual(sim.state.bases, 0b101, "first and third, \(what)")
                }
            }
        }
        print("RACED LOADED late \(late) turned \(turned)")
        XCTAssertGreaterThan(late[true]!, 0, "real flight: a late relay")
        XCTAssertGreaterThan(turned[true]!, 0, "real flight: two turned")
        XCTAssertGreaterThan(turned[false]!, 0, "the rules table: two turned")
    }

    // MARK: An early-tapped catch is the catch

    /// Taps the catch `early` seconds before the ball reaches the glove (inside the window): the host takes it there
    /// and then. Returns the throw being picked, if there is one.
    private func catchEarly(_ sim: inout Table, by: Double = 0.14) throws -> B.ThrowChoice? {
        let chance = try XCTUnwrap(sim.state.chance)
        let early = min(by, chance.window * 0.9)
        try tick(&sim, to: chance.time - early)
        let fielder = chance.by ?? sim.state.teams[1 - sim.state.half][0]
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: B.phaseElapsed(sim.state))), as: fielder)
        XCTAssertNotEqual(sim.state.chance, chance, "the catch is taken")
        return sim.state.throwChoice
    }

    /// Two out, a runner on first sent on as a fly goes up, and the catch tapped a moment early: it is still the
    /// third out. The batter is out, nobody scores, nobody shares a base.
    func testAnEarlyTappedThirdOutCatchPutsTheBatterOut() throws {
        var sim = try ballInPlay(bases: 0b001, outs: 2) { sim in
            sim.state.chance.map { $0.hang > 0.8 && $0.time > 1.0 && $0.window >= 0.1 } == true
                && sim.state.ifFielded?.kind == .flyOut
        }
        let by = try XCTUnwrap(sim.state.run?.by)
        try tick(&sim, to: 0.2)
        try sim.send(.run(B.RunCall(pitch: sim.state.pitchNumber, seq: 1, runner: 1, go: true, time: 0.2)), as: by)
        let runs = sim.state.runs
        XCTAssertNil(try catchEarly(&sim))
        XCTAssertTrue(sim.state.runDone)
        XCTAssertEqual(sim.state.hit?.runners.first, 0, "the batter is out on the catch")
        XCTAssertEqual(sim.state.outs, B.outsPerHalf)
        XCTAssertEqual(sim.state.runs, runs)
    }

    /// Nobody on, the batter sent on for second as a fly goes up, and the catch tapped a moment early: there is no
    /// throw to make (nobody else is running), and the batter is out.
    func testAnEarlyTappedCatchWithNoThrowPutsTheBatterOut() throws {
        var sim = try ballInPlay(bases: 0) { sim in
            sim.state.chance.map { $0.hang > 0.8 && $0.time > 1.0 && $0.window >= 0.1 } == true
                && sim.state.ifFielded?.kind == .flyOut
        }
        let by = try XCTUnwrap(sim.state.run?.by)
        try tick(&sim, to: 0.2)
        try sim.send(.run(B.RunCall(pitch: sim.state.pitchNumber, seq: 1, runner: 0, go: true, time: 0.2)), as: by)
        XCTAssertEqual(sim.state.run?.raced, true)
        XCTAssertNil(try catchEarly(&sim), "nobody to throw at")
        XCTAssertTrue(sim.state.runDone)
        XCTAssertEqual(sim.state.hit?.runners.first, 0, "the batter is out on the catch")
        XCTAssertEqual(sim.state.outs, 1)
        XCTAssertEqual(sim.state.bases, 0)
    }

    /// Many raced plays with random runners, outs, Go and Back calls, catches tapped anywhere in their window and
    /// throws to random offered bases: a ball caught in the air always puts the batter out, no two runners end on
    /// one base, the board agrees with the play, and no run scores on a play that makes the third out.
    func testRacedPlaysKeepTheirPromisesWithAnyTapTiming() throws {
        var rng = GameRNG(seed: 77)
        var caughtInAir = 0, plays = 0
        for seed in 1...1500 as ClosedRange<UInt64> {
            var sim = Table(playerCount: 4, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: B.chaseFielding, running: true))
            let bases = Int.random(in: 0...7, using: &rng)
            let outs = Int.random(in: 0...2, using: &rng)
            sim.state.bases = bases
            sim.state.outs = outs
            let y = Double.random(in: -0.8...0.8, using: &rng)
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), as: try XCTUnwrap(sim.state.pitcher))
            let p = try XCTUnwrap(sim.state.pitch)
            let late = Double.random(in: -0.1...0.1, using: &rng)
            while B.phaseElapsed(sim.state) < p.plateTime + max(late, 0) + 0.02 { try sim.tick(B.dt) }
            try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + late,
                                        height: p.y + Double.random(in: -0.35...0.35, using: &rng),
                                        power: Double.random(in: 0.2...1, using: &rng))),
                         as: try XCTUnwrap(sim.state.batter))
            guard sim.state.phase == .play, let run = sim.state.run, let by = run.by, sim.state.chance != nil else {
                continue
            }
            let runsBefore = sim.state.runs.reduce(0, +)
            // A call or two while the ball is out there.
            var seq = 0
            for _ in 0..<Int.random(in: 1...3, using: &rng) {
                guard let chance = sim.state.chance else { break }
                let at = Double.random(in: 0.1...max(0.15, chance.time - 0.1), using: &rng)
                guard at > B.phaseElapsed(sim.state) else { continue }
                try tick(&sim, to: at)
                seq += 1
                let call = B.RunCall(pitch: sim.state.pitchNumber, seq: seq, runners: Int.random(in: 1...15, using: &rng),
                                     go: Bool.random(using: &rng), time: B.phaseElapsed(sim.state))
                try? sim.send(.run(call), as: by)
            }
            guard sim.state.run?.raced == true, let chance = sim.state.chance else { continue }
            plays += 1
            // The catch, tapped anywhere in its window (or not at all).
            if Double.random(in: 0..<1, using: &rng) < 0.85 {
                let off = Double.random(in: -0.9...0.9, using: &rng) * chance.window
                try tick(&sim, to: max(B.phaseElapsed(sim.state), chance.time + off))
                if sim.state.chance == chance {
                    let fielder = chance.by ?? sim.state.teams[1 - sim.state.half][0]
                    try? sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: B.phaseElapsed(sim.state))),
                                  as: fielder)
                }
            }
            var steps = 0
            while !sim.state.runDone, sim.state.phase == .play, steps < 1500 {
                try sim.tick(B.dt)
                if let choice = sim.state.throwChoice, B.phaseElapsed(sim.state) >= choice.opens + 0.05 {
                    let base = choice.targets.randomElement(using: &rng) ?? choice.auto
                    try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: base,
                                                         time: B.phaseElapsed(sim.state))), as: choice.thrower)
                }
                steps += 1
            }
            XCTAssertTrue(sim.state.runDone, "seed \(seed): the play settles")
            guard let hit = sim.state.hit else { continue }
            let starts = (0...3).filter { $0 == 0 || bases & (1 << ($0 - 1)) != 0 }
            let ends = starts.map { hit.runners[$0] }
            if hit.fielded == true, (hit.chance?.hang ?? 0) > 0 {
                caughtInAir += 1
                XCTAssertEqual(hit.runners[0], 0, "seed \(seed): caught in the air, the batter is out: \(hit.runners)")
            }
            let stand = ends.filter { (1...3).contains($0) }
            XCTAssertEqual(Set(stand).count, stand.count, "seed \(seed): two on a base: \(hit.runners)")
            let made = ends.filter { $0 == 0 }.count
            if outs + made >= B.outsPerHalf {
                XCTAssertEqual(sim.state.runs.reduce(0, +), runsBefore, "seed \(seed): a run on the third out")
            } else {
                XCTAssertEqual(sim.state.outs, outs + made, "seed \(seed)")
                XCTAssertEqual(sim.state.runs.reduce(0, +), runsBefore + ends.filter { $0 == 4 }.count, "seed \(seed)")
                XCTAssertEqual(sim.state.bases, stand.reduce(0) { $0 | 1 << ($1 - 1) }, "seed \(seed)")
            }
        }
        print("RACED plays \(plays) caught in the air \(caughtInAir)")
        XCTAssertGreaterThan(plays, 200)
        XCTAssertGreaterThan(caughtInAir, 30)
    }

    // MARK: One auto throw

    /// Over many raced plays (random runners, outs and Go/Back calls, some made while the throw is picked), the
    /// throw the host makes if nobody picks is always the one the throw pad stars and a computer fielder picks
    /// (`BaseballBot.sensibleThrow`, the pick its `pickThrow` makes when it works out the best base), each from
    /// the public view its phone gets.
    func testTheHostThePadAndTheComputerAgreeOnTheThrow() throws {
        var rng = GameRNG(seed: 91)
        var compared = 0
        for seed in 1...4000 as ClosedRange<UInt64> {
            var sim = Table(playerCount: 4, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: B.chaseFielding, running: true))
            sim.state.bases = Int.random(in: 1...7, using: &rng)
            sim.state.outs = Int.random(in: 0...1, using: &rng)
            let y = Double.random(in: -0.8...0.8, using: &rng)
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), as: try XCTUnwrap(sim.state.pitcher))
            let p = try XCTUnwrap(sim.state.pitch)
            let late = Double.random(in: -0.1...0.1, using: &rng)
            while B.phaseElapsed(sim.state) < p.plateTime + max(late, 0) + 0.02 { try sim.tick(B.dt) }
            try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + late,
                                        height: p.y + Double.random(in: -0.35...0.35, using: &rng),
                                        power: Double.random(in: 0.2...1, using: &rng))),
                         as: try XCTUnwrap(sim.state.batter))
            guard sim.state.phase == .play, let by = sim.state.run?.by else { continue }
            let phone = BaseballClient(me: by)
            var seq = 0
            var steps = 0
            while !sim.state.runDone, sim.state.phase == .play, steps < 900 {
                try sim.tick(B.dt)
                steps += 1
                let now = B.phaseElapsed(sim.state)
                if let chance = sim.state.chance, sim.state.throwChoice == nil, abs(now - chance.time) < B.dt / 2 {
                    try? sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: now)),
                                  as: chance.by ?? sim.state.teams[1 - sim.state.half][0])
                }
                if seq < 4, Double.random(in: 0..<1, using: &rng) < 0.04 {
                    seq += 1
                    try? sim.send(.run(B.RunCall(pitch: sim.state.pitchNumber, seq: seq,
                                                 runners: Int.random(in: 1...15, using: &rng),
                                                 go: Double.random(in: 0..<1, using: &rng) < 0.7, time: now)), as: by)
                }
                guard steps % 3 == 0, let choice = sim.state.throwChoice, sim.state.chance != nil,
                      let run = sim.state.run, run.raced else { continue }
                let view = sim.publicView()
                phone.receive(view, at: 100 + now)
                compared += 1
                XCTAssertEqual(phone.recommendedThrow, choice.auto, "seed \(seed): the pad's star, \(choice.targets)")
                XCTAssertEqual(BaseballBot.sensibleThrow(view, choice: try XCTUnwrap(view.throwChoice),
                                                         chance: try XCTUnwrap(view.chance)),
                               choice.auto, "seed \(seed): the computer's pick")
            }
        }
        print("AUTO THROW compared \(compared)")
        XCTAssertGreaterThan(compared, 500)
    }

    // MARK: Foul pop-ups (real flight)

    /// A table with base running and real flight on, `bases` on, and a foul pop-up a fielder can get under.
    private func foulPop(bases: Int) throws -> Table {
        var rng = GameRNG(seed: 17)
        for seed in 1...6000 as ClosedRange<UInt64> {
            var sim = Table(playerCount: 4, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: B.chaseFielding, running: true,
                                             flight: true))
            sim.state.bases = bases
            let y = Double.random(in: -0.8...0.8, using: &rng)
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), as: try XCTUnwrap(sim.state.pitcher))
            let p = try XCTUnwrap(sim.state.pitch)
            let early = Double.random(in: -0.15...0.15, using: &rng)
            while B.phaseElapsed(sim.state) < p.plateTime + max(early, 0) + 0.02 { try sim.tick(B.dt) }
            // The spoon under the ball pops it up.
            try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + early,
                                        height: p.y - Double.random(in: 0...0.35, using: &rng),
                                        power: Double.random(in: 0.2...1, using: &rng), x: p.x)),
                         as: try XCTUnwrap(sim.state.batter))
            if sim.state.chance?.foul == true, sim.state.chance.map({ $0.time > 1.2 }) == true { return sim }
        }
        throw XCTSkip("no foul pop found")
    }

    /// A foul pop-up caught with a runner on third: the runners wait on their bags for it like any fly, and the
    /// runner who tags up after the catch is raced home, out only if the throw beats them.
    func testACaughtFoulPopIsATagUp() throws {
        var sim = try foulPop(bases: 0b100)
        let run = try XCTUnwrap(sim.state.run, "the runners are in the play")
        XCTAssertNotNil(run.hold, "they wait on the bag for the fly")
        let by = try XCTUnwrap(run.by)
        let chance = try XCTUnwrap(sim.state.chance)
        _ = try fieldIt(&sim)
        XCTAssertEqual(sim.state.hit?.chance?.foul ?? sim.state.chance?.foul, true)
        let tag = B.phaseElapsed(sim.state) + 0.05
        try tick(&sim, to: tag)
        try sim.send(.run(B.RunCall(pitch: sim.state.pitchNumber, seq: 1, runner: 3, go: true, time: tag)), as: by)
        XCTAssertEqual(sim.state.run?.raced, true)
        XCTAssertNil(sim.state.runBoard, "the old play is off the board")
        let (outs, runs) = (sim.state.outs, sim.state.runs.reduce(0, +))
        let choice = try XCTUnwrap(sim.state.throwChoice)
        XCTAssertTrue(choice.targets.contains(4), "\(choice.targets)")
        let release = chance.time + B.throwRelease
        let runnerHome = chance.time + B.runnerLegSeconds
        let ballHome = release + B.throwFlight(from: chance.point, to: 0)
        let expected = runnerHome > ballHome + B.runnerTie ? 0 : 4
        try tick(&sim, to: choice.opens + 0.05)
        try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: 4, time: choice.opens + 0.05)),
                     as: choice.thrower)
        let ends = try settleAndCheck(&sim, bases: 0b100, outs: outs, runs: runs)
        XCTAssertEqual(ends[0], 0, "caught: the batter is out")
        XCTAssertEqual(ends[1], expected, "the runner from third: \(ends), home \(runnerHome), ball \(ballHome)")
    }

    /// A steal and then a foul pop-up nobody catches: a dead ball, so the stealer is back on first and nobody is
    /// drawn running, on the host or on any phone.
    func testAMissedFoulPopEndsASteal() throws {
        var rng = GameRNG(seed: 23)
        for seed in 1...6000 as ClosedRange<UInt64> {
            var sim = Table(playerCount: 4, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: B.chaseFielding, running: true,
                                             stealing: true, flight: true))
            sim.state.bases = 0b001
            let y = Double.random(in: -0.8...0.8, using: &rng)
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), as: try XCTUnwrap(sim.state.pitcher))
            let p = try XCTUnwrap(sim.state.pitch)
            while B.phaseElapsed(sim.state) < 0.1 { try sim.tick(B.dt) }
            let stealer = try XCTUnwrap(B.stealBy(sim.state))
            try sim.send(.run(B.RunCall(pitch: p.number, seq: 1, runners: 1 << 1, go: true, time: 0.1)), as: stealer)
            XCTAssertNotNil(sim.state.steal)
            let early = Double.random(in: -0.15...0.15, using: &rng)
            while B.phaseElapsed(sim.state) < p.plateTime + max(early, 0) + 0.02 { try sim.tick(B.dt) }
            try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + early,
                                        height: p.y - Double.random(in: 0...0.35, using: &rng),
                                        power: Double.random(in: 0.2...1, using: &rng), x: p.x)),
                         as: try XCTUnwrap(sim.state.batter))
            guard sim.state.chance?.foul == true else { continue }
            XCTAssertEqual(sim.state.run?.steal, 1 << 1, "the stealer is on the way")
            var steps = 0
            while sim.state.chance != nil, sim.state.phase == .play, steps < 900 {
                try sim.tick(B.dt)
                steps += 1
            }
            XCTAssertEqual(sim.state.call, .foul)
            XCTAssertNil(sim.state.steal)
            XCTAssertNil(sim.state.run)
            let view = sim.publicView()
            XCTAssertNil(view.steal, "nobody drawn stealing on a dead ball")
            XCTAssertNil(view.run)
            XCTAssertEqual(sim.state.bases, 0b001)
            return
        }
        throw XCTSkip("no foul pop found")
    }

    /// A foul pop-up nobody catches with runners on first and second, both sent on while it is up: it is a dead
    /// ball, so everyone goes back to their bag, nobody scores or is out, and the count gets its strike.
    func testAMissedFoulPopSendsTheRunnersBack() throws {
        var sim = try foulPop(bases: 0b011)
        let by = try XCTUnwrap(sim.state.run?.by)
        let (outs, runs, strikes) = (sim.state.outs, sim.state.runs, sim.state.strikes)
        try tick(&sim, to: 0.3)
        try sim.send(.run(B.RunCall(pitch: sim.state.pitchNumber, seq: 1, runners: B.RunCall.all, go: true, time: 0.3)),
                     as: by)
        XCTAssertEqual(sim.state.run?.raced, true)
        XCTAssertEqual(B.runTrace(try XCTUnwrap(sim.state.run), at: 0.4).first { $0.start == 2 }?.target, 3)
        // Nobody tries for it.
        var steps = 0
        while sim.state.chance != nil, sim.state.phase == .play, steps < 900 {
            try sim.tick(B.dt)
            steps += 1
        }
        XCTAssertEqual(sim.state.call, .foul)
        XCTAssertNil(sim.state.run, "nobody runs on a dead ball")
        XCTAssertNil(sim.publicView().run)
        XCTAssertNil(sim.state.throwChoice)
        XCTAssertEqual(sim.state.bases, 0b011, "back on first and second")
        XCTAssertEqual(sim.state.outs, outs)
        XCTAssertEqual(sim.state.runs, runs)
        XCTAssertEqual(sim.state.strikes, min(strikes + 1, B.strikesForOut - 1))
        steps = 0
        while sim.state.phase == .play, steps < 900 {
            try sim.tick(B.dt)
            steps += 1
        }
        XCTAssertEqual(sim.state.phase, .aim, "the at-bat goes on")
        XCTAssertEqual(sim.state.bases, 0b011)
    }
}
