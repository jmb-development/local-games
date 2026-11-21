import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Base running (`Baseball.baseRunning`): the batting side runs its runners with Go and Back, tags up on flies,
/// and every close play is a race between the runner and the throw.
final class BaseballRunningTests: XCTestCase {
    typealias B = Baseball

    // MARK: Helpers

    private func tick(_ sim: inout Table, to time: Double, phase: B.Phase = .play) throws {
        while B.phaseElapsed(sim.state) < time - 1e-9, sim.state.phase == phase { try sim.tick(B.dt) }
    }

    private func playOut(_ sim: inout Table) throws {
        var waited = 0.0
        while sim.state.phase == .play, waited < 25 { try sim.tick(B.dt); waited += B.dt }
    }

    private func call(_ sim: Table, seq: Int, runner: Int, go: Bool, at time: Double) -> B.Action {
        .run(B.RunCall(pitch: sim.state.pitchNumber, seq: seq, runner: runner, go: go, time: time))
    }

    /// A table (base running on, whatever the build) with `bases` and `outs`, and a ball in play that `accept`
    /// likes, from random swings. `computerRuns`: the batting side are computers (that choose nothing unless the
    /// test calls for them), so the play is the old play until a call reopens it (`Baseball.ownsRun`).
    private func ballInPlay(players: Int = 4, bases: Int, outs: Int = 0, running: Bool = true, seeds: Int = 4000,
                            computerRuns: Bool = false, _ accept: (Table) -> Bool) throws -> Table {
        var rng = GameRNG(seed: 9)
        for seed in 1...UInt64(seeds) {
            var sim = Table(playerCount: players, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: B.chaseFielding, running: running))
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

    private func fielder(_ sim: Table) -> PlayerID {
        sim.state.chance?.by ?? sim.state.teams[1 - sim.state.half][0]
    }

    // MARK: The gate

    func testTheGateIsOnInEveryBuild() {
        XCTAssertTrue(B.baseRunningInAppStoreBuilds, "the owner put it in 1.0 (Nov 20)")
        XCTAssertTrue(B.baseRunningOn(testBuild: false), "App Store builds run the runners too")
        XCTAssertTrue(B.baseRunningOn(testBuild: true), "Xcode and Labs builds run the runners")
        XCTAssertTrue(B.rules(chase: true, running: true).contains("Go button"))
        XCTAssertFalse(B.rules(chase: true, running: false).contains("Go button"))
    }

    /// With it off, nothing new is on the wire and calls are turned away.
    func testWithTheGateOffThereIsNoRunningPlay() throws {
        var sim = try ballInPlay(bases: 1, running: false) { $0.state.chance != nil }
        XCTAssertNil(sim.state.run)
        XCTAssertNil(sim.publicView().run)
        let teammate = sim.state.teams[sim.state.half][1]
        XCTAssertThrowsError(try sim.send(call(sim, seq: 1, runner: 1, go: true, at: 0.1), as: teammate))
        try playOut(&sim)
        XCTAssertNil(sim.state.hit?.relay)
        let data = try GameCoding.encode(sim.publicView())
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"rp\""))
    }

    /// Nobody choosing is the old play: every fixture play settles exactly as before, with base running on and off.
    func testNobodyChoosingIsTheOldPlay() throws {
        for running in [true, false] {
            var checked = 0
            for line in OldPlayFixture.lines.split(separator: "\n") {
                let seed = try XCTUnwrap(UInt64(line.split(separator: " ")[0]))
                let now = try OldPlays.run(seed: seed, running: running)
                XCTAssertEqual(now, String(line), "seed \(seed), running \(running)")
                checked += 1
            }
            XCTAssertEqual(checked, 656)
        }
    }

    // MARK: The runners (pure)

    func testRunnersBreakOnContactAndReachTheNextBaseOnTheOldClock() {
        let run = B.RunPlay(by: nil, bases: 1, outs: 0, hold: nil, plan: B.contactPlan(bases: 1, hold: false), planAt: nil)
        XCTAssertEqual(run.plan, [1, 2, -1, -1], "the batter and the forced runner run")
        let early = B.runTrace(run, at: 0.2)
        XCTAssertEqual(early[0].s, 0, "the batter finishes the swing")
        XCTAssertGreaterThan(early[1].s, 1.25, "the runner breaks from the lead-off at once")
        let there = B.runTrace(run, at: B.runnerToFirst)
        XCTAssertEqual(there[0].s, 1, accuracy: 1e-9)
        XCTAssertEqual(there[1].s, 2, accuracy: 1e-9)
        XCTAssertFalse(there[0].moving)
        // Pure: the same play at the same moment is the same runners.
        XCTAssertEqual(B.runTrace(run, at: 1.7), B.runTrace(run, at: 1.7))
    }

    func testGoSendsARunnerOnAndBackBringsThemBack() {
        // A clean single with a runner on first: the plan has them at first and second.
        let run = B.RunPlay(by: nil, bases: 1, outs: 0, hold: nil, plan: [1, 2, -1, -1], planAt: 0)
        let go = B.RunCall(pitch: 1, seq: 1, runner: 1, go: true, time: 1)
        XCTAssertEqual(B.runChoice(run, runner: 1, go: true, pitch: 1, at: 1), 3, "Go 3rd")
        XCTAssertNil(B.runChoice(run, runner: 0, go: true, pitch: 1, at: 1), "second is taken by the runner ahead")
        var after = B.runTrace(run, extra: [go], at: 1.5)
        XCTAssertEqual(after[1].target, 3)
        XCTAssertTrue(after[1].controlled)
        XCTAssertEqual(B.runChoice(run, extra: [go], runner: 0, go: true, pitch: 1, at: 1.5), 2,
                       "with the lead runner going on, the batter can stretch it")
        // Back: a base sooner, while they're still short of second.
        let back = B.RunCall(pitch: 1, seq: 2, runner: 1, go: false, time: 2)
        after = B.runTrace(run, extra: [go, back], at: 2.5)
        XCTAssertEqual(after[1].target, 2)
        // Back again would put them on first, where the batter is going: never two runners on a base.
        XCTAssertNil(B.runChoice(run, extra: [go, back], runner: 1, go: false, pitch: 1, at: 2.5))
        let end = B.runTrace(run, extra: [go, back], at: 9)
        XCTAssertEqual(end.map(\.s), [1, 2])
        XCTAssertTrue(end.allSatisfy { !$0.moving }, "everyone ends on a base, never between")
        // Turned around past the base: back to the one they touched.
        let late = B.RunCall(pitch: 1, seq: 2, runner: 1, go: false, time: B.runnerToFirst + 0.6)
        let turned = B.runTrace(run, extra: [go, late], at: B.runnerToFirst + 0.6)
        XCTAssertGreaterThan(turned[1].s, 2)
        XCTAssertEqual(turned[1].target, 2)
        XCTAssertEqual(B.runTrace(run, extra: [go, late], at: 9)[1].s, 2, accuracy: 1e-9)
    }

    /// On a fly the runners wait on the bag. A Go while it is up keeps them there and sends them the moment it is
    /// caught (nobody is ever caught off the bag by a thumb); a Go after the catch counts from the catch. Only a
    /// runner already running when it was hit (a steal) can be doubled off.
    func testTagUps() {
        let hold = 2.0
        var run = B.RunPlay(by: nil, bases: 4, outs: 0, hold: hold, plan: B.contactPlan(bases: 4, hold: true), planAt: nil)
        XCTAssertEqual(run.plan, [1, -1, -1, 3], "the runner on third waits")
        let waiting = B.runTrace(run, at: 1.5)
        XCTAssertTrue(waiting[1].holding)
        XCTAssertEqual(waiting[1].s, 3, accuracy: 1e-9, "back on the bag")
        let early = B.RunCall(pitch: 1, seq: 1, runner: 3, go: true, time: 0.6)
        let stays = B.runTrace(run, extra: [early], at: hold - 0.05)
        XCTAssertEqual(stays[1].s, 3, accuracy: 1e-9, "a Go while the ball is up waits on the bag")
        XCTAssertFalse(stays[1].left)
        XCTAssertEqual(stays[1].target, 4)
        // The catch.
        run.plan = [0, -1, -1, 3]
        run.planAt = hold
        XCTAssertTrue(run.caught)
        XCTAssertTrue(B.runTrace(run, extra: [early], at: hold + 0.2)[0].out, "the batter is out on the catch")
        XCTAssertEqual(B.runTrace(run, extra: [early], at: hold + B.runnerLegSeconds)[1].s, 4, accuracy: 1e-9,
                       "a perfect tag-up from the catch")
        let after = B.RunCall(pitch: 1, seq: 1, runner: 3, go: true, time: hold + 0.4)
        XCTAssertEqual(B.runTrace(run, extra: [after], at: hold + B.runnerLegSeconds)[1].s, 4, accuracy: 1e-9)
        // Nobody chose: the runner stays (never stranded between bases).
        XCTAssertEqual(B.runTrace(run, at: 9)[1].s, 3, accuracy: 1e-9)
        // A steal of third on a caught fly: off the bag, back they go, and a quick throw doubles them off.
        var stolen = B.RunPlay(by: nil, bases: 2, outs: 0, hold: hold, plan: [0, -1, 2, -1], planAt: hold)
        stolen.steal = 1 << 2
        stolen.jump = 0.6
        let off = B.runTrace(stolen, at: hold - 0.1)
        XCTAssertTrue(off[1].left)
        XCTAssertGreaterThan(off[1].s, 2.3)
        XCTAssertEqual(B.runTrace(stolen, at: hold + 0.2)[1].target, 2, "caught: back to second")
        let near = B.basePosition(2) + Vec2(0, 12)
        let doubled = B.race(stolen, clock: B.RunClock(release: hold + B.throwRelease), from: near, to: 2, outs: 0)
        XCTAssertEqual(doubled.ends[2], 0, "doubled off")
        XCTAssertEqual(B.racedKind(sampleRecord(.flyOut), ends: doubled.ends, batterTarget: 1), .doublePlay)
        XCTAssertEqual(B.race(run, clock: B.RunClock(release: hold + B.throwRelease), from: near, to: 3, outs: 0).ends[3], 3)
    }

    /// Two runners tagging up: All waits on the bags and both go at the catch, the one behind into the base the
    /// one ahead has left; picking only the lead runner leaves the other on their base.
    func testTagUpWithTwoRunners() {
        let hold = 2.4
        var run = B.RunPlay(by: nil, bases: 6, outs: 0, hold: hold, plan: B.contactPlan(bases: 6, hold: true), planAt: nil)
        let all = B.RunCall(pitch: 1, seq: 1, runners: B.RunCall.all, go: true, time: 1.0)
        XCTAssertEqual(B.runChoices(run, runners: B.RunCall.all, go: true, pitch: 1, at: 1.0), [0: 2, 2: 3, 3: 4],
                       "All: everyone a base on (the batter to second)")
        let waiting = B.runTrace(run, extra: [all], at: hold - 0.1)
        XCTAssertEqual(waiting.filter { $0.start > 0 }.map(\.s), [2, 3], "both wait on their bags")
        run.plan = [0, -1, 2, 3]
        run.planAt = hold
        let done = B.runTrace(run, extra: [all], at: hold + B.runnerLegSeconds + 0.01)
        XCTAssertEqual(done.filter { $0.start > 0 }.map(\.s), [3, 4], "both tagged up and moved up")
        // Only the runner on third.
        let lead = B.RunCall(pitch: 1, seq: 1, runner: 3, go: true, time: 1.0)
        XCTAssertEqual(B.runChoices(run, runners: 1 << 3, go: true, pitch: 1, at: 1.0), [3: 4])
        let one = B.runTrace(run, extra: [lead], at: 9)
        XCTAssertEqual(one.filter { $0.start > 0 }.map(\.s), [2, 4])
        // The runner on second alone can't go: third is taken until its runner goes.
        XCTAssertTrue(B.runChoices(run, runners: 1 << 2, go: true, pitch: 1, at: 1.0).isEmpty)
    }

    /// A race is decided by who gets there first: the runner's arrival from their run against the throw's from
    /// where the fielder is and `throwSpeed`, a tie (within `runnerTie`) going to the runner.
    func testRacesAreDecidedByArrival() {
        let hold = 2.0
        var run = B.RunPlay(by: nil, bases: 4, outs: 0, hold: hold, plan: [0, -1, -1, 3], planAt: hold)
        run.calls = [B.RunCall(pitch: 1, seq: 1, runner: 3, go: true, time: hold + 0.1)]
        let release = hold + B.throwRelease
        let runnerHome = hold + B.runnerLegSeconds
        func throwHome(spare: Double) -> Int {
            // A fielder exactly far enough out for the ball to arrive `spare` seconds before the runner.
            let flight = runnerHome - spare - release
            return B.race(run, clock: B.RunClock(release: release), from: Vec2(0, flight * B.throwSpeed), to: 4,
                          outs: 0).ends[3]
        }
        XCTAssertEqual(throwHome(spare: 0.3), 0, "the ball beats them: out")
        XCTAssertEqual(throwHome(spare: 0.12), 0)
        XCTAssertEqual(throwHome(spare: 0.05), 4, "a tie goes to the runner")
        XCTAssertEqual(throwHome(spare: -0.2), 4, "the runner beats the ball: safe")
        // Thinking about the throw costs nothing: the race stands still while it is picked.
        let picked = B.race(run, clock: B.RunClock(release: release, thrown: release + 1.4),
                            from: Vec2(0, (runnerHome - 0.3 - release) * B.throwSpeed), to: 4, outs: 0)
        XCTAssertEqual(picked.ends[3], 0)
        // A runner sent for an extra base can be thrown out there; with the throw elsewhere they make it.
        let single = B.RunPlay(by: nil, bases: 1, outs: 0, hold: nil, plan: [1, 2, -1, -1], planAt: 0)
        var greedy = single
        greedy.calls = [B.RunCall(pitch: 1, seq: 1, runner: 1, go: true, time: 0.5)]
        let rightField = B.polar(60, 30)
        let atThird = B.race(greedy, clock: B.RunClock(release: 2.8), from: rightField, to: 3, outs: 0)
        XCTAssertEqual(atThird.ends[1], 0, "out going for third on a ball fielded quickly in right")
        let atFirst = B.race(greedy, clock: B.RunClock(release: 2.8), from: rightField, to: 1, outs: 0)
        XCTAssertEqual(atFirst.ends[1], 3)
        XCTAssertEqual(atFirst.ends[0], 1)
    }

    /// Holding up never costs a runner a base the old play gave them: a runner it had safe can't be thrown out at
    /// that base or short of it (only going further is a risk), the batter can't be sent back home, and a runner
    /// sent on while a fly was up goes at least as far as everyone else when it drops.
    func testHoldingUpNeverCostsWhatTheOldPlayGave() {
        // An old double with a runner on second: the batter at second, the runner home, both safe.
        var double = B.RunPlay(by: nil, bases: 2, outs: 0, hold: nil, plan: [2, -1, 4, -1], planAt: 0)
        double.safe = 0b101
        let quick = Vec2(0, 30)
        var held = double
        held.calls = [B.RunCall(pitch: 1, seq: 1, runner: 0, go: false, time: 0.5)]
        XCTAssertEqual(B.runTrace(held, at: 0.6)[0].target, 1, "the batter held at first")
        let home = B.race(held, clock: B.RunClock(release: 1.5), from: quick, to: 4, outs: 0)
        XCTAssertEqual(home.ends[2], 4, "the old play had them score: a throw home can't get them")
        XCTAssertEqual(B.race(held, clock: B.RunClock(release: 1.5), from: quick, to: 1, outs: 0).ends[0], 1,
                       "nor the batter, held short of the base the old play gave")
        XCTAssertEqual(B.racedTargets(held, clock: B.RunClock(release: 1.5)), [], "no throw to pick: nobody to get")
        XCTAssertEqual(B.runMargin(held, clock: B.RunClock(release: 1.5), from: quick, runner: 2), .infinity)
        var unsafe = held
        unsafe.safe = nil
        XCTAssertEqual(B.race(unsafe, clock: B.RunClock(release: 1.5), from: quick, to: 4, outs: 0).ends[2], 0,
                       "the same throw beats a runner the old play hadn't made safe")
        // Going further than the old play took them is a race like any other.
        var greedy = double
        greedy.calls = [B.RunCall(pitch: 1, seq: 1, runner: 0, go: true, time: 0.5)]
        XCTAssertEqual(B.runTrace(greedy, at: 0.6)[0].target, 3)
        XCTAssertEqual(B.race(greedy, clock: B.RunClock(release: 1.5), from: quick, to: 3, outs: 0).ends[0], 0)
        // The batter never heads back home.
        let single = B.RunPlay(by: nil, bases: 0, outs: 0, hold: nil, plan: [1, -1, -1, -1], planAt: 0)
        XCTAssertNil(B.runChoice(single, runner: 0, go: false, pitch: 1, at: 0.5))
        // A Go while a fly is up, and it drops: they go as far as the play takes everyone, not just a base.
        var drop = B.RunPlay(by: nil, bases: 2, outs: 0, hold: 2.0, plan: B.contactPlan(bases: 2, hold: true),
                             planAt: nil)
        drop.calls = [B.RunCall(pitch: 1, seq: 1, runner: 2, go: true, time: 1.0)]
        drop.plan = [1, -1, 4, -1]
        drop.planAt = 2.0
        XCTAssertEqual(B.runTrace(drop, at: 9)[1].s, 4, accuracy: 1e-9)
        // Who the old play had safe: the runner on third stayed; the batter was out.
        XCTAssertEqual(B.runSafe(sampleRecord(.flyOut), caught: true, bases: 4), 0b1000)
    }

    /// Force plays still work: on a grounder the forced runner must run, a quick throw beats them, and a throw to
    /// second goes on to first for the batter.
    func testForcePlays() {
        let run = B.RunPlay(by: nil, bases: 1, outs: 0, hold: nil, plan: B.contactPlan(bases: 1, hold: false), planAt: nil)
        // The forced runner can't be sent back to first: the batter is coming.
        XCTAssertNil(B.runChoice(run, runner: 1, go: false, pitch: 1, at: 1))
        let short = B.fielderHomes[4]
        let two = B.race(run, clock: B.RunClock(release: 1.1), from: short, to: 2, outs: 0)
        XCTAssertEqual(two.ends[1], 0)
        XCTAssertEqual(two.ends[0], 0, "and on to first: two")
        XCTAssertTrue(two.relay)
        let twoOuts = B.race(run, clock: B.RunClock(release: 1.1), from: short, to: 2, outs: 2)
        XCTAssertEqual(twoOuts.ends[0], 1, "the third out ends it: no relay")
        XCTAssertFalse(twoOuts.relay)
        let first = B.race(run, clock: B.RunClock(release: 1.1), from: short, to: 1, outs: 0)
        XCTAssertEqual(first.ends, [0, 2, -1, -1])
        // A slow roller: everyone beats it.
        let late = B.race(run, clock: B.RunClock(release: 3.4), from: short, to: 2, outs: 0)
        XCTAssertEqual(late.ends, [1, 2, -1, -1])
    }

    // MARK: The host

    /// The runner-runner: the batter's teammate in two-a-side, the batter alone in one-on-one; nobody else's calls
    /// count, nor impossible ones.
    func testOnlyTheRunnerRunnerCallsAndOnlyLegalCalls() throws {
        var sim = try ballInPlay(bases: 1) { $0.state.chance != nil }
        let run = try XCTUnwrap(sim.state.run)
        let batter = try XCTUnwrap(sim.state.batter)
        let mate = try XCTUnwrap(sim.state.teams[sim.state.half].first { $0 != batter })
        XCTAssertEqual(run.by, mate)
        XCTAssertEqual(sim.publicView().run, run)
        XCTAssertThrowsError(try sim.send(call(sim, seq: 1, runner: 1, go: true, at: 0.05), as: batter))
        XCTAssertThrowsError(try sim.send(call(sim, seq: 1, runner: 1, go: true, at: 0.05), as: fielder(sim)))
        XCTAssertThrowsError(try sim.send(call(sim, seq: 1, runner: 1, go: true, at: 5), as: mate),
                             "from the future")
        XCTAssertThrowsError(try sim.send(call(sim, seq: 0, runner: 1, go: true, at: 0.05), as: mate))
        XCTAssertThrowsError(try sim.send(call(sim, seq: 1, runner: 7, go: true, at: 0.05), as: mate))
        let solo = try ballInPlay(players: 2, bases: 1) { $0.state.chance != nil }
        XCTAssertEqual(solo.state.run?.by, solo.state.batter, "one-a-side: the batter runs")
        XCTAssertEqual(sim.state.run?.calls, [], "a person's play is raced from the start, and nothing took")
    }

    /// A tag-up: the runner on third waits for the catch, goes, and the throw home is a race the board shows.
    func testATagUpAfterTheCatchIsARaceHome() throws {
        var sim = try ballInPlay(bases: 4) { sim in
            guard let chance = sim.state.chance, chance.hang > 1 else { return false }
            return sim.state.ifFielded?.kind == .flyOut
        }
        let chance = try XCTUnwrap(sim.state.chance)
        let run = try XCTUnwrap(sim.state.run)
        let by = try XCTUnwrap(run.by)
        XCTAssertEqual(run.hold, B.round(chance.time, 2))
        let half = sim.state.half, runs = sim.state.runs[half]
        try tick(&sim, to: chance.time)
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielder(sim))
        XCTAssertTrue(try XCTUnwrap(sim.state.run).caught)
        let go = chance.time + 0.25
        try tick(&sim, to: go + 0.05)
        try sim.send(call(sim, seq: 1, runner: 3, go: true, at: go), as: by)
        XCTAssertTrue(try XCTUnwrap(sim.state.run).raced)
        let choice = try XCTUnwrap(sim.state.throwChoice, "the catch is now a throw to pick")
        XCTAssertTrue(choice.targets.contains(4))
        XCTAssertEqual(sim.state.outs, run.outs, "the board is as it was before the ball was hit, until it's settled")
        try tick(&sim, to: choice.opens + 0.3)
        try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: 4, time: choice.opens + 0.2)),
                     as: choice.thrower)
        let hit = try XCTUnwrap(sim.state.hit)
        XCTAssertNotNil(hit.relay)
        let expected = B.race(try XCTUnwrap(sim.state.run), clock: B.RunClock(release: chance.time + B.throwRelease,
                                                                                 thrown: try XCTUnwrap(hit.throwAt)),
                              from: chance.point, to: 4, outs: run.outs)
        XCTAssertEqual(hit.runners, expected.ends)
        XCTAssertEqual(hit.runners[0], 0)
        XCTAssertEqual(sim.state.outs, run.outs + hit.outs)
        XCTAssertEqual(sim.state.runs[half], runs + (sim.state.outs < 3 ? hit.runs : 0))
        XCTAssertEqual(hit.kind, hit.runners[3] == 0 ? .doublePlay : .flyOut)
        try playOut(&sim)
        XCTAssertEqual(sim.state.phase == .aim || sim.state.phase == .switchSides || sim.state.finished, true)
    }

    /// The fielding side's catch taps (`.haptic(.medium, …)`) among `effects`.
    private func catchTaps(_ effects: ArraySlice<GameEffect>) -> [[PlayerID]] {
        effects.compactMap { effect -> [PlayerID]? in
            if case let .haptic(.medium, players) = effect { return players }
            return nil
        }
    }

    /// A tag-up called after the catch reopens the caught fly into a throw to pick (`reopenRun`): the catch has
    /// tapped the fielding side already (all but the catcher), so the reopened pick taps nobody again.
    func testAReopenedCatchDoesNotTapTheFieldersAgain() throws {
        var sim = try ballInPlay(bases: 4, computerRuns: true) { sim in
            guard let chance = sim.state.chance, chance.hang > 1 else { return false }
            return sim.state.ifFielded?.kind == .flyOut
        }
        let chance = try XCTUnwrap(sim.state.chance)
        let by = try XCTUnwrap(sim.state.run?.by)
        let catcher = fielder(sim)
        let side = sim.state.teams[1 - sim.state.half]
        try tick(&sim, to: chance.time)
        let atCatch = sim.effects.count
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: catcher)
        XCTAssertFalse(try XCTUnwrap(sim.state.run).raced, "the old play's catch, on the board")
        let caught = catchTaps(sim.effects[atCatch...])
        XCTAssertEqual(caught.count, 1, "one tap for the catch")
        XCTAssertEqual(Set(caught.first ?? []), Set(side.filter { $0 != catcher }), "the rest of the fielding side")
        let go = chance.time + 0.25
        try tick(&sim, to: go + 0.05)
        let atCall = sim.effects.count
        try sim.send(call(sim, seq: 1, runner: 3, go: true, at: go), as: by)
        XCTAssertNotNil(sim.state.throwChoice, "the catch is now a throw to pick")
        XCTAssertEqual(catchTaps(sim.effects[atCall...]), [], "no second tap, for the catcher or the rest")
    }

    /// The raced catch (a Go sent while the fly is up makes the play a race before the catch, so the catch goes
    /// through `resolveRacedCatch`): the fielding side gets one tap, not the catcher, whose own phone tapped.
    func testARacedCatchTapsTheRestOfTheSideOnce() throws {
        var sim = try ballInPlay(bases: 4) { sim in
            guard let chance = sim.state.chance, chance.hang > 1 else { return false }
            return sim.state.ifFielded?.kind == .flyOut
        }
        let chance = try XCTUnwrap(sim.state.chance)
        let by = try XCTUnwrap(sim.state.run?.by)
        let catcher = fielder(sim)
        let side = sim.state.teams[1 - sim.state.half]
        let go = chance.time / 2
        try tick(&sim, to: go + 0.05)
        try sim.send(call(sim, seq: 1, runner: 3, go: true, at: go), as: by)
        XCTAssertTrue(try XCTUnwrap(sim.state.run).raced, "raced before the catch")
        try tick(&sim, to: chance.time)
        let atCatch = sim.effects.count
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: catcher)
        XCTAssertNotNil(sim.state.throwChoice, "the raced catch opens a throw to pick")
        let taps = catchTaps(sim.effects[atCatch...])
        XCTAssertEqual(taps.count, 1, "one tap for the catch")
        let tapped = try XCTUnwrap(taps.first)
        XCTAssertFalse(tapped.contains(catcher), "not the catcher's phone: it tapped already")
        XCTAssertFalse(tapped.isEmpty, "an empty list would go to everyone")
        XCTAssertEqual(Set(tapped), Set(side.filter { $0 != catcher }), "the rest of the fielding side")
    }

    /// A clean hit is on the board at once; a Go takes it back off and the race puts it on again when a fielder
    /// has the ball.
    func testGoOnACleanHitReopensItAndTheRaceSettlesIt() throws {
        var sim = try ballInPlay(bases: 1, computerRuns: true) { sim in
            sim.state.chance == nil && sim.state.hit?.kind == .single && sim.state.hit!.fieldTime > 1.0
        }
        let run = try XCTUnwrap(sim.state.run)
        let by = try XCTUnwrap(run.by)
        XCTAssertNotEqual(sim.state.bases, 1, "the single is on the board")
        XCTAssertEqual(sim.state.hit?.counted, sim.state.hit?.runs)
        XCTAssertEqual(B.publicView(sim.state).run?.planAt, 0)
        try tick(&sim, to: 0.6)
        try sim.send(call(sim, seq: 1, runner: 0, go: true, at: 0.5), as: by)
        XCTAssertNil(sim.state.run?.calls, "second is taken: a call that changes nothing doesn't count")
        try sim.send(call(sim, seq: 2, runner: 1, go: true, at: 0.55), as: by)
        XCTAssertEqual(sim.state.run?.calls?.count, 1)
        XCTAssertEqual(sim.state.bases, 1, "back as it was before the ball was hit")
        XCTAssertEqual(sim.state.outs, 0)
        XCTAssertNil(sim.state.hit?.counted)
        try sim.send(call(sim, seq: 2, runner: 1, go: false, at: 0.6), as: by)
        XCTAssertEqual(sim.state.run?.calls?.count, 1, "an old number is dropped")
        var steps = 0
        while sim.state.runDone == false, steps < 600 {
            try sim.tick(B.dt)
            if let choice = sim.state.throwChoice, B.phaseElapsed(sim.state) >= choice.opens {
                try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: choice.auto,
                                                     time: B.phaseElapsed(sim.state))), as: choice.thrower)
            }
            steps += 1
        }
        let hit = try XCTUnwrap(sim.state.hit)
        XCTAssertNotNil(hit.relay)
        XCTAssertTrue([0, 3].contains(hit.runners[1]), "out at third or safe there: \(hit.runners)")
        XCTAssertEqual(sim.state.outs, hit.outs)
        XCTAssertEqual(sim.state.hasBase(3), hit.runners[1] == 3)
        try playOut(&sim)
    }

    /// A raced play lasts as the race ran it: the ball's own play (`baseDuration`) and until the race is done and
    /// the throw settled, not the settled play's longer clock (`HitRecord.duration`, the rules' runners going
    /// round at the settled pace), which the race's runners never ran.
    func testARacedPlayLastsAsTheRaceRanIt() throws {
        var sim = try ballInPlay(bases: 0) { sim in
            guard sim.state.chance != nil, let missed = sim.state.ifMissed else { return false }
            return missed.kind != .homeRun && missed.duration > missed.baseDuration + 0.5
        }
        let chance = try XCTUnwrap(sim.state.chance)
        var hit = try XCTUnwrap(sim.state.ifMissed)
        hit.chance = chance
        hit.fielded = false
        try tick(&sim, to: 0.5)
        let elapsed = B.phaseElapsed(sim.state)
        // Done early (the ball sets the length), or late (the race does), short of the settled clock either way.
        for finish in [1.0, (hit.baseDuration + hit.duration) / 2 - B.throwSettle] {
            var state = sim.state
            _ = B.settleRacedRecord(&state, hit, finish: finish)
            let length = max(hit.baseDuration, elapsed + 0.9, finish + B.throwSettle)
            XCTAssertEqual(Double(state.phaseSteps) / B.stepRate, length, accuracy: 2 / B.stepRate,
                           "\(hit.kind): \(hit.baseDuration) s ball, race done at \(finish)")
            XCTAssertLessThan(Double(state.phaseSteps) / B.stepRate, hit.duration,
                              "\(hit.kind): not the settled clock's \(hit.duration) s")
        }
    }

    /// What the host settles is what every phone draws: by the end of the play each runner stands on the base the
    /// play put them on (or is out).
    func testThePhoneDrawsWhatTheHostSettled() throws {
        for seed in 0..<12 {
            var sim = try ballInPlay(bases: [1, 3, 4, 5, 7][seed % 5], seeds: 400 + seed * 40) { sim in
                sim.state.chance != nil && sim.state.ifFielded?.kind.isHit == false
            }
            let chance = try XCTUnwrap(sim.state.chance)
            let by = try XCTUnwrap(sim.state.run?.by)
            let phone = BaseballClient(me: by)
            phone.receive(sim.publicView(), at: 0)
            try tick(&sim, to: chance.time)
            try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielder(sim))
            phone.receive(sim.publicView(), at: chance.time)
            let t = chance.time + 0.15
            try tick(&sim, to: t + 0.05)
            let starts = (0...3).filter { $0 == 0 || sim.state.run!.bases & (1 << ($0 - 1)) != 0 }
            var made = false
            for start in starts.reversed() where !made {
                phone.selectRunner(start)
                if let action = phone.sendRun(go: true, at: t) {
                    try sim.send(action, as: by)
                    made = true
                }
            }
            phone.receive(sim.publicView(), at: B.phaseElapsed(sim.state))
            var steps = 0
            while !sim.state.runDone, steps < 900 {
                try sim.tick(B.dt)
                phone.receive(sim.publicView(), at: B.phaseElapsed(sim.state))
                steps += 1
            }
            guard made, sim.state.runDone else { continue }
            let hit = try XCTUnwrap(sim.state.hit)
            let end = B.phaseElapsed(sim.state) + 8
            let spots = try XCTUnwrap(B.runnerSpots(sim.publicView(), at: end))
            for spot in spots {
                let settled = hit.runners[spot.start]
                if settled == 0 { XCTAssertTrue(spot.out, "seed \(seed) runner \(spot.start)") }
                else {
                    XCTAssertEqual(spot.target, settled, "seed \(seed) runner \(spot.start)")
                    XCTAssertEqual(spot.s, Double(settled), accuracy: 1e-6)
                }
            }
        }
    }

    /// The same calls give the same game, step for step.
    func testDeterministic() throws {
        func play() throws -> B.State {
            var sim = try ballInPlay(bases: 3) { $0.state.chance != nil }
            let chance = try XCTUnwrap(sim.state.chance)
            let by = try XCTUnwrap(sim.state.run?.by)
            try tick(&sim, to: 0.4)
            try sim.send(call(sim, seq: 1, runner: 2, go: true, at: 0.3), as: by)
            try tick(&sim, to: chance.time)
            try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielder(sim))
            try playOut(&sim)
            return sim.state
        }
        XCTAssertEqual(try play(), try play())
    }

    // MARK: The phone

    func testThePhoneDrawsMyCallAtOnceAndSendsNoFasterThanTheRate() throws {
        let sim = try ballInPlay(bases: 1) { $0.state.chance != nil && $0.state.chance!.hang == 0 }
        let by = try XCTUnwrap(sim.state.run?.by)
        let phone = BaseballClient(me: by)
        phone.receive(sim.publicView(), at: 10)
        XCTAssertTrue(phone.runsRunners)
        XCTAssertEqual(phone.runnerPicks(at: 10.1).map(\.start), [0, 1], "the batter and the runner from first")
        XCTAssertNil(phone.runSelection, "All is picked to begin with")
        let other = BaseballClient(me: sim.state.teams[1 - sim.state.half][0])
        other.receive(sim.publicView(), at: 10)
        XCTAssertFalse(other.runsRunners)
        XCTAssertTrue(other.runnerPicks(at: 10.1).isEmpty)
        // Pick the runner from first: Go to third (second is where they're forced to).
        phone.selectRunner(1)
        XCTAssertEqual(phone.runSelection, 1)
        XCTAssertEqual(phone.runnerPicks(at: 10.1).map(\.selected), [false, true])
        XCTAssertEqual(phone.runButton(go: true, at: 10.15).title, "Go to 3rd")
        XCTAssertEqual(phone.runButton(go: true, at: 10.15).word, "Go 3rd", "the word on the round Go button")
        let first = try XCTUnwrap(phone.sendRun(go: true, at: 10.2))
        guard case let .run(sent) = first else { return XCTFail("\(first)") }
        XCTAssertEqual(sent.seq, 1)
        XCTAssertEqual(sent.runners, 1 << 1, "only the picked runner")
        XCTAssertEqual(phone.runnerSpots(at: 10.3)?.first { $0.start == 1 }?.target, 3, "drawn at once")
        XCTAssertEqual(phone.runnerSpots(at: 10.3)?.first { $0.start == 0 }?.target, 1, "the batter left alone")
        // Too soon after: it waits for its slot.
        XCTAssertNil(phone.sendRun(go: false, at: 10.25))
        XCTAssertNil(phone.runTick(now: 10.3))
        let queued = try XCTUnwrap(phone.runTick(now: 10.2 + 1 / B.runSendRate))
        guard case let .run(second) = queued else { return XCTFail("\(queued)") }
        XCTAssertEqual(second.seq, 2)
        XCTAssertFalse(second.go)
        // Tapping the picked runner again goes back to All.
        phone.selectRunner(1)
        XCTAssertNil(phone.runSelection)
    }

    /// The diamond picker: All moves every runner who can go; one picked runner moves alone (send the runner on
    /// second home, hold the one from first at second, leave the batter alone).
    func testThePickerSendsAllOrJustThePickedRunner() throws {
        var sim = try ballInPlay(bases: 3) { sim in
            sim.state.chance == nil && sim.state.hit.map { $0.kind.isHit && $0.kind != .homeRun } == true
                && sim.state.hit!.fieldTime > 1.0
        }
        // Whatever the hit, the plan is a single with everyone a base on and the runner from second held at third.
        sim.state.run?.plan = [1, 2, 3, -1]
        let by = try XCTUnwrap(sim.state.run?.by)
        let phone = BaseballClient(me: by)
        phone.receive(sim.publicView(), at: 0)
        XCTAssertEqual(phone.runnerPicks(at: 0.1).map(\.start), [0, 1, 2])
        try tick(&sim, to: 0.45)
        // The runner from second, alone: home.
        phone.selectRunner(2)
        XCTAssertEqual(phone.runButton(go: true, at: 0.4).title, "Go home")
        XCTAssertEqual(phone.runButton(go: true, at: 0.4).word, "Go home")
        XCTAssertFalse(phone.runButton(go: true, at: 0.4).waits)
        XCTAssertFalse(phone.runButton(go: false, at: 0.4).enabled, "the runner from first is forced to second: no way back")
        let lead = try XCTUnwrap(phone.sendRun(go: true, at: 0.4))
        try sim.send(lead, as: by)
        var spots = B.runTrace(try XCTUnwrap(sim.state.run), at: 0.42)
        XCTAssertEqual(spots.map(\.target), [1, 2, 4], "only the runner from second moved on")
        // All: the batter and the runner from first move up behind them.
        phone.receive(sim.publicView(), at: 0.42)
        phone.selectRunner(nil)
        XCTAssertEqual(phone.runButton(go: true, at: 0.6).title, "All go")
        XCTAssertEqual(phone.runButton(go: true, at: 0.6).word, "All go")
        try tick(&sim, to: 0.7)
        let all = try XCTUnwrap(phone.sendRun(go: true, at: 0.65))
        guard case let .run(call) = all else { return XCTFail("\(all)") }
        XCTAssertEqual(call.runners, B.RunCall.all)
        try sim.send(all, as: by)
        spots = B.runTrace(try XCTUnwrap(sim.state.run), at: 0.7)
        XCTAssertEqual(spots.map(\.target), [2, 3, 4])
    }

    // MARK: A person decides every base

    /// Plays a raced play out on the host: every throw pick left to go where nobody picking sends it.
    private func settleRaced(_ sim: inout Table) throws {
        var steps = 0
        while !sim.state.runDone, sim.state.phase == .play, steps < 900 {
            try sim.tick(B.dt)
            steps += 1
        }
    }

    /// A person running the runners: nothing is taken for granted about the hit (Nov 20: "bake in 0 assumptions
    /// about how good of a hit it is and make them make all the decisions"). The batter runs to first and a forced
    /// runner a base; nobody goes further until a Go, and each Go is one base on from where they are heading.
    func testAPersonsRunnersGoOneBaseATap() {
        XCTAssertEqual(B.ownPlan(bases: 0b101, caught: false), [1, 2, -1, 3], "the forced runner on; third stays")
        XCTAssertEqual(B.ownPlan(bases: 0b111, caught: false), [1, 2, 3, 4])
        XCTAssertEqual(B.ownPlan(bases: 0b010, caught: true), [0, -1, 2, -1], "a catch: everyone on their bag")
        // The old rules called it a double off the wall; the person's batter still stops at first unless sent.
        let double = B.HitRecord(kind: .double, speed: 40, launch: 10, spray: 0, hang: 1, distance: 70, fielder: 8,
                                 fieldX: 0, fieldY: 70, fieldTime: 3, runners: [2, -1, -1, -1], runs: 0)
        var run = B.RunPlay(by: nil, bases: 0, outs: 0, hold: nil, plan: [], planAt: 0)
        run.setPlan(double, caught: false, own: true)
        XCTAssertEqual(run.plan, [1, -1, -1, -1])
        XCTAssertEqual(B.runTrace(run, at: 9)[0].s, 1, accuracy: 1e-9, "nobody tapped: on first")
        XCTAssertEqual(B.runChoice(run, runner: 0, go: true, pitch: 1, at: 0.5), 2, "Go 2nd, on the way to first")
        XCTAssertNil(B.runChoice(run, runner: 0, go: false, pitch: 1, at: 0.5), "no Back from first")
        let go = B.RunCall(pitch: 1, seq: 1, runner: 0, go: true, time: 0.5)
        XCTAssertEqual(B.runChoice(run, extra: [go], runner: 0, go: true, pitch: 1, at: 0.6), 3, "then Go 3rd")
        XCTAssertEqual(B.runChoice(run, extra: [go], runner: 0, go: false, pitch: 1, at: 0.6), 1, "or Back 1st")
        // First is theirs (the old play had them past it); second is a race.
        let spots = B.runTrace(run, extra: [go], at: 0.6)
        XCTAssertTrue(run.isSafe(spots[0].stopped(at: 1)))
        XCTAssertFalse(run.isSafe(spots[0]))
        // The old play (a computer running them) still had the batter on second without a tap.
        var old = run
        old.setPlan(double, caught: false)
        XCTAssertEqual(old.plan, [2, -1, -1, -1])
    }

    /// The owner's tag-up (Nov 20: "I can tag up and hit Go and they run from second to home"): a runner on second,
    /// a fly caught. Go sends them to third, not home; the throw to third is a real race there; going on home is
    /// a second Go, and a ball already waiting at third tags them out as they run through.
    func testATagUpIsARaceToTheNextBase() {
        let hold = 2.0
        let run = B.RunPlay(by: nil, bases: 0b010, outs: 0, hold: hold, plan: B.ownPlan(bases: 0b010, caught: true),
                            planAt: hold)
        XCTAssertTrue(run.caught)
        XCTAssertEqual(B.runTrace(run, at: 9)[1].s, 2, accuracy: 1e-9, "nobody tapped: they stay")
        let tag = B.RunCall(pitch: 1, seq: 1, runner: 2, go: true, time: hold + 0.2)
        XCTAssertEqual(B.runChoice(run, runner: 2, go: true, pitch: 1, at: hold + 0.2), 3, "Go 3rd")
        XCTAssertEqual(B.runTrace(run, extra: [tag], at: 20)[1].s, 3, accuracy: 1e-9, "a tag-up stops at third")
        XCTAssertEqual(B.runChoice(run, extra: [tag], runner: 2, go: true, pitch: 1, at: hold + 0.25), 4,
                       "home is another tap")
        let release = hold + B.throwRelease
        let clock = B.RunClock(release: release)
        var tagged = run
        tagged.calls = [tag]
        XCTAssertEqual(B.racedTargets(tagged, clock: clock), [3])
        // A throw to third that gets there `spare` seconds before the runner would.
        func third(spare: Double) -> Vec2 {
            B.basePosition(3) + Vec2(0, (hold + B.runnerLegSeconds - spare - release) * B.throwSpeed)
        }
        XCTAssertEqual(B.race(tagged, clock: clock, from: third(spare: 0.3), to: 3, outs: 0).ends[2], 0, "out at third")
        XCTAssertEqual(B.race(tagged, clock: clock, from: third(spare: -0.3), to: 3, outs: 0).ends[2], 3, "safe")
        // A slow throw off the meter (`throwMeter`) leaves later while the runner runs on: the same ball is beaten.
        XCTAssertEqual(B.race(tagged, clock: clock, from: third(spare: 0.3), to: 3, outs: 0,
                              late: B.slowThrowSeconds).ends[2], 3, "a slow throw: safe")
        // Every phone walks the runners from the pick, not from when the slow ball left (`racedThrowClock`).
        var slow = sampleRecord(.flyOut)
        slow.chance = B.FieldChance(fielder: 7, x: 0, y: 60, time: hold, window: 0.2, hang: 1, dive: false)
        slow.throwAt = hold + 1 + B.slowThrowSeconds
        slow.slow = true
        XCTAssertEqual(B.racedThrowClock(slow), B.RunClock(release: release, thrown: hold + 1))
        slow.slow = nil
        XCTAssertEqual(B.racedThrowClock(slow), B.RunClock(release: release, thrown: hold + 1 + B.slowThrowSeconds))
        // Sent on home as well: the throw to third can still get them there, running through.
        var greedy = tagged
        greedy.calls = [tag, B.RunCall(pitch: 1, seq: 2, runner: 2, go: true, time: hold + 0.25)]
        XCTAssertEqual(B.racedTargets(greedy, clock: clock), [3, 4], "third is in it as well as home")
        XCTAssertEqual(B.race(greedy, clock: clock, from: third(spare: 0.3), to: 3, outs: 0).ends[2], 0,
                       "tagged at third on the way home")
        XCTAssertEqual(B.race(greedy, clock: clock, from: third(spare: -0.3), to: 3, outs: 0).ends[2], 4,
                       "past third before the ball: they score")
        let margin = B.runMargin(tagged, extra: [greedy.calls![1]], clock: clock, from: third(spare: 0.3), runner: 2)
        XCTAssertLessThanOrEqual(margin ?? 0, -0.3 + 1e-6, "a computer sees the danger at third as well as at home")
        let far = B.basePosition(3) + Vec2(0, 200)
        XCTAssertEqual(B.runMargin(tagged, extra: [greedy.calls![1]], clock: clock, from: far, runner: 2) ?? 0,
                       min(release + B.throwFlight(from: far, to: 3) - (hold + B.runnerLegSeconds),
                           release + B.throwFlight(from: far, to: 4) - (hold + 2 * B.runnerLegSeconds)),
                       accuracy: 1e-6, "the closer call of third and home")
    }

    /// On the host, a person's tag-up: with nobody running the catch has no throw to pick yet (the camera stays on
    /// it, as on the old play's catch); it waits `tagWindow` for a tag-up. A Go then opens the pick, and is a race
    /// to third decided by the throw, never a run; nobody going, the runner stays.
    func testAPersonsTagUpOnTheHost() throws {
        for taps in [0, 1] {
            var sim = try ballInPlay(bases: 0b010) { sim in
                guard let chance = sim.state.chance, chance.hang > 1 else { return false }
                return sim.state.ifFielded?.kind == .flyOut
            }
            let chance = try XCTUnwrap(sim.state.chance)
            let by = try XCTUnwrap(sim.state.run?.by)
            XCTAssertEqual(sim.state.run?.calls, [], "a person's play: raced from the start")
            try tick(&sim, to: chance.time)
            try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielder(sim))
            XCTAssertEqual(sim.state.run?.plan, [0, -1, 2, -1], "caught: the runner stays unless sent")
            XCTAssertNil(sim.state.throwChoice, "nobody running: no throw to pick yet")
            XCTAssertTrue(B.heldForTagUp(sim.state))
            XCTAssertEqual(sim.state.run?.closes ?? 0, B.round(chance.time + B.tagWindow, 3), accuracy: 1e-9)
            XCTAssertEqual(sim.state.hit?.counted, nil, "not on the board")
            if taps == 0 {
                try settleRaced(&sim)
                XCTAssertTrue(sim.state.runDone, "settled when the window closed")
                let hit = try XCTUnwrap(sim.state.hit)
                XCTAssertEqual(hit.runners[0], 0, "the batter is out on the catch")
                XCTAssertEqual(hit.runners[2], 2, "nobody tapped: no free advance")
                XCTAssertNil(hit.throwTo)
                continue
            }
            try tick(&sim, to: chance.time + 0.3)
            try sim.send(call(sim, seq: 1, runner: 2, go: true, at: chance.time + 0.25), as: by)
            let choice = try XCTUnwrap(sim.state.throwChoice, "the tag-up opens the throw pick")
            XCTAssertEqual(choice.targets, [3])
            try tick(&sim, to: choice.opens + 0.25)
            try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: 3, time: choice.opens + 0.2)),
                         as: choice.thrower)
            let hit = try XCTUnwrap(sim.state.hit)
            XCTAssertEqual(hit.runners[0], 0, "the batter is out on the catch")
            XCTAssertTrue([0, 3].contains(hit.runners[2]), "a race at third: \(hit.runners)")
            XCTAssertEqual(hit.runs, 0)
            let expected = B.race(try XCTUnwrap(sim.state.run),
                                  clock: B.RunClock(release: chance.time + B.throwRelease,
                                                    thrown: try XCTUnwrap(hit.throwAt)),
                                  from: chance.point, to: 3, outs: 0)
            XCTAssertEqual(hit.runners, expected.ends)
            try playOut(&sim)
        }
    }

    /// The owner's double (Nov 20: "the advance is Go to 3rd even if you haven't even got to 1st yet"): one on one,
    /// the batter runs their own runners. Running to first, Go says "Go 2nd" and Back does nothing; after a Go,
    /// "Go 3rd" and "Back 1st". Nobody tapping, the batter stops at first; the hit isn't on the board until the
    /// race settles it.
    func testOnAHitTheButtonsSayTheNextBase() throws {
        func deepHit() throws -> Table {
            try ballInPlay(players: 2, bases: 0) { sim in
                sim.state.chance == nil && sim.state.hit.map { [.double, .triple].contains($0.kind) } == true
                    && sim.state.hit!.fieldTime > 1.5
            }
        }
        var sim = try deepHit()
        let run = try XCTUnwrap(sim.state.run)
        let by = try XCTUnwrap(run.by)
        XCTAssertEqual(by, sim.state.batter, "one on one: the batter runs")
        XCTAssertEqual(run.calls, [], "raced from the start")
        XCTAssertEqual(run.plan, [1, -1, -1, -1], "to first, whatever the old rules called it")
        XCTAssertNil(sim.state.hit?.counted, "nothing on the board yet")
        let phone = BaseballClient(me: by)
        phone.receive(sim.publicView(), at: 0)
        XCTAssertEqual(phone.runButton(go: true, at: 0.4).word, "Go 2nd")
        XCTAssertEqual(phone.runButton(go: true, at: 0.4).title, "Go to 2nd")
        XCTAssertFalse(phone.runButton(go: false, at: 0.4).enabled)
        XCTAssertEqual(phone.runnerHeadline(at: 0.4), "Running to 1st")
        try tick(&sim, to: 0.45)
        let sent = try XCTUnwrap(phone.sendRun(go: true, at: 0.4))
        try sim.send(sent, as: by)
        phone.receive(sim.publicView(), at: 0.45)
        XCTAssertEqual(phone.runButton(go: true, at: 0.7).word, "Go 3rd")
        XCTAssertEqual(phone.runButton(go: false, at: 0.7).word, "Back 1st")
        XCTAssertEqual(phone.runnerHeadline(at: 0.7), "Running to 2nd")
        try settleRaced(&sim)
        XCTAssertTrue([0, 2].contains(try XCTUnwrap(sim.state.hit).runners[0]), "out at second or safe there")
        // Nobody tapping: a single, whatever the old rules called it.
        var still = try deepHit()
        try settleRaced(&still)
        let hit = try XCTUnwrap(still.state.hit)
        XCTAssertEqual(hit.runners[0], 1)
        XCTAssertEqual(hit.kind, .single)
        XCTAssertEqual(still.state.bases, 0b001)
    }

    // MARK: Who runs the runners

    /// As in the console games: on a side of two, whoever isn't batting runs the runners (the controls swap as
    /// they take turns at bat); one on one, and the lone player of two against one, the batter does.
    func testWhoGetsTheRunnerControls() throws {
        // Two against two: seats alternate, so team 0 is players 0 and 2.
        var four = Table(playerCount: 4, seed: 3)
        four.overrideState(B.initialState(players: four.players, seed: 3, chase: true, running: true))
        XCTAssertEqual(four.state.batter, four[0])
        XCTAssertEqual(B.chooseRunBy(four.state), four[2])
        four.state.batter = four[2]
        XCTAssertEqual(B.chooseRunBy(four.state), four[0], "the controls swap with the batter")
        // One on one.
        var two = Table(playerCount: 2, seed: 3)
        two.overrideState(B.initialState(players: two.players, seed: 3, chase: true, running: true))
        XCTAssertEqual(B.chooseRunBy(two.state), two.state.batter)
        two.state.half = 1
        two.state.batter = two[1]
        XCTAssertEqual(B.chooseRunBy(two.state), two[1])
        // Two against one: team 0 is players 0 and 2, team 1 is player 1 alone.
        var three = Table(playerCount: 3, seed: 3)
        three.overrideState(B.initialState(players: three.players, seed: 3, chase: true, running: true))
        XCTAssertEqual(three.state.teams.map(\.count), [2, 1])
        XCTAssertEqual(B.chooseRunBy(three.state), three[2], "the pair: whoever isn't batting")
        three.state.half = 1
        three.state.batter = three[1]
        XCTAssertEqual(B.chooseRunBy(three.state), three[1], "the lone player bats and runs")
        // A teammate who left: the batter runs their own runners.
        four.state.batter = four[2]
        try four.playerLeft(four[0])
        XCTAssertEqual(B.chooseRunBy(four.state), four[2])
        // Off: nobody.
        var off = Table(playerCount: 4, seed: 3)
        off.overrideState(B.initialState(players: off.players, seed: 3, chase: true, running: false))
        XCTAssertNil(B.chooseRunBy(off.state))
    }

    /// A person keeps the runner controls from a computer teammate: in two against two with a person and a
    /// computer on the batting side, the person runs the runners whether they are waiting or batting; the
    /// computer gets them only on a side with no person.
    func testAPersonKeepsTheRunnerControlsFromAComputerTeammate() throws {
        var four = Table(playerCount: 4, seed: 3)
        four.overrideState(B.initialState(players: four.players, seed: 3, chase: true, running: true))
        // Team 0 is players 0 and 2.
        for (person, computer) in [(four[0], four[2]), (four[2], four[0])] {
            four.state.bots = [computer, four[1], four[3]]
            four.state.batter = person
            XCTAssertEqual(B.chooseRunBy(four.state), person, "batting, and still running the runners")
            four.state.batter = computer
            XCTAssertEqual(B.chooseRunBy(four.state), person, "waiting their turn: the usual rule")
        }
        // Two people: whoever isn't batting, as ever.
        four.state.bots = [four[1], four[3]]
        four.state.batter = four[0]
        XCTAssertEqual(B.chooseRunBy(four.state), four[2])
        // Two computers: the one waiting.
        four.state.bots = Set(four.players.map(\.id))
        XCTAssertEqual(B.chooseRunBy(four.state), four[2])
        // No steal for a person who is batting: nobody has to bat and run at once.
        four.state.bots = [four[2], four[1], four[3]]
        four.state.stealOn = true
        four.state.bases = 1
        XCTAssertEqual(B.chooseRunBy(four.state), four[0])
        XCTAssertNil(B.stealBy(four.state))
    }

    /// The runner panel (left thumb) and the throw pad (right thumb) never come up on the same phone at once: one
    /// is the batting side's, the other the fielding side's. Every phone, every view of whole games.
    @MainActor
    func testTheRunnerPanelAndTheThrowPadNeverShowTogether() async throws {
        guard B.baseRunning else { throw XCTSkip("base running is off in this run") }
        var runner = 0, thrower = 0
        for seed in 1...3 as ClosedRange<UInt64> {
            let arena = BotArena<Baseball>(skills: [BotSkill(level: 0), .easy, .medium, .hard], seed: seed)
            let phones = arena.ids.map { BaseballClient(me: $0) }
            var last = arena.publicView()
            while arena.result == nil, arena.step(until: arena.now + B.dt) {
                let view = arena.publicView()
                guard view != last else { continue }
                last = view
                for phone in phones {
                    phone.receive(view, at: arena.now)
                    XCTAssertFalse(phone.runsRunners && phone.showsThrowPad, "seed \(seed), pitch \(view.pitchNumber)")
                    if phone.runsRunners { runner += 1 }
                    if phone.showsThrowPad { thrower += 1 }
                }
            }
        }
        XCTAssertGreaterThan(runner, 0)
        XCTAssertGreaterThan(thrower, 0)
    }

    // MARK: Stealing (its own gate: `BaseballStealingTests`)

    func testStealingIsOnlyForTheOneNotBattingAndOnlyWhenTheMatchHasIt() throws {
        func table(players: Int, stealing: Bool) throws -> Table {
            var sim = Table(playerCount: players, seed: 4)
            sim.overrideState(B.initialState(players: sim.players, seed: 4, chase: true, running: true, stealing: stealing))
            sim.state.bases = 1
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: 0, accuracy: 1)), as: try XCTUnwrap(sim.state.pitcher))
            return sim
        }
        // Off: nobody may steal, and nothing is on the wire.
        var off = try table(players: 4, stealing: false)
        XCTAssertNil(off.publicView().stealBy)
        XCTAssertThrowsError(try off.send(call(off, seq: 1, runner: 1, go: true, at: 0.05), as: off[2]))
        // On, two a side: the one waiting their turn steals; the batter can't.
        var on = try table(players: 4, stealing: true)
        XCTAssertEqual(on.publicView().stealBy, on[2])
        XCTAssertThrowsError(try on.send(call(on, seq: 1, runner: 1, go: true, at: 0.05), as: on[0]))
        // On, one on one: the batter would have to bat and run at once, so nobody steals.
        var solo = try table(players: 2, stealing: true)
        XCTAssertNil(solo.publicView().stealBy)
        XCTAssertThrowsError(try solo.send(call(solo, seq: 1, runner: 1, go: true, at: 0.05), as: solo[0]))
        // A steal: the runner from first goes; the pitch is taken and the catcher throws to second.
        let phone = BaseballClient(me: on[2])
        phone.receive(on.publicView(), at: 0)
        XCTAssertTrue(phone.runsRunners)
        XCTAssertEqual(phone.runButton(go: true, at: 0.05).title, "Steal!")
        XCTAssertEqual(phone.runButton(go: true, at: 0.05).word, "Steal!")
        try tick(&on, to: 0.1, phase: .pitch)
        let action = try XCTUnwrap(phone.sendRun(go: true, at: 0.05))
        try on.send(action, as: on[2])
        let steal = try XCTUnwrap(on.publicView().steal)
        XCTAssertEqual(steal.runners, 1 << 1)
        phone.receive(on.publicView(), at: 0.1)
        XCTAssertFalse(phone.runCallsOpen(at: 0.2), "one steal a pitch")
        let pitch = try XCTUnwrap(on.state.pitch)
        try tick(&on, to: pitch.plateTime + 0.05, phase: .pitch)
        try on.send(.take(pitch.number), as: on[0])
        let settled = try XCTUnwrap(on.state.steal?.ends)
        let race = B.stealRace(steal, pitch: pitch, bases: 1, outs: 0, strikeout: false)
        XCTAssertEqual(settled, race.ends)
        if settled[1] == 0 {
            XCTAssertEqual(on.state.outs, 1)
        } else {
            XCTAssertEqual(on.state.bases & 2, 2, "safe at second")
        }
        XCTAssertEqual(on.state.bases & 1, on.state.call == .walk ? 1 : 0)
        // Against an average throw: a late jump is thrown out even on a slow pitch; a good one (a Go in the
        // wind-up) makes it on a slow pitch, not on a quick one.
        let quick = B.PitchRecord(number: 1, kind: .sizzler, x: 0, y: 0, aimX: 0, aimY: 0)
        let slow = B.PitchRecord(number: 1, kind: .simmer, x: 0, y: 0, aimX: 0, aimY: 0)
        let late = B.Steal(pitch: 1, runners: 1 << 1, time: slow.plateTime)
        XCTAssertEqual(B.stealRace(late, pitch: slow, bases: 1, outs: 0, strikeout: false).ends[1], 0)
        let early = B.Steal(pitch: 1, runners: 1 << 1, time: 0)
        XCTAssertEqual(B.stealRace(early, pitch: slow, bases: 1, outs: 0, strikeout: false).ends[1], 2)
        XCTAssertEqual(B.stealRace(early, pitch: quick, bases: 1, outs: 0, strikeout: false).ends[1], 0)
        XCTAssertEqual(B.stealRace(early, pitch: quick, bases: 1, outs: 2, strikeout: true).ends[1], 1,
                       "strike three for the third out: no throw")
        // Only to an open base (or behind a runner who is going too).
        XCTAssertEqual(B.stealable(1 << 1, bases: 3), 0)
        XCTAssertEqual(B.stealable((1 << 1) | (1 << 2), bases: 3), (1 << 1) | (1 << 2))
    }

    /// A steal and then the ball is hit: the stealers start the play on their way, and it is raced from the start.
    func testAStealIntoABallInPlayGivesAHeadStart() throws {
        for seed in 1...400 as ClosedRange<UInt64> {
            var sim = Table(playerCount: 4, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: true, running: true, stealing: true))
            sim.state.bases = 1
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: 0, accuracy: 1)), as: try XCTUnwrap(sim.state.pitcher))
            let p = try XCTUnwrap(sim.state.pitch)
            try sim.send(.run(B.RunCall(pitch: p.number, seq: 1, runner: 1, go: true, time: 0)), as: sim[2])
            try tick(&sim, to: p.plateTime + 0.02, phase: .pitch)
            try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime, height: p.y, power: 0.5)), as: sim[0])
            guard sim.state.phase == .play, let run = sim.state.run, sim.state.hit?.kind != .homeRun else { continue }
            XCTAssertEqual(run.steal, 1 << 1)
            // Off on the release from a standing start (speeding up over `2 * stealGetaway`): the stride's worth of
            // running by the swing.
            let running = p.plateTime - B.windup, ramp = 2 * B.stealGetaway
            let stride = running < ramp ? running * running / (2 * ramp) : running - B.stealGetaway
            XCTAssertEqual(try XCTUnwrap(run.jump), stride, accuracy: 0.01)
            XCTAssertTrue(run.raced, "decided by races from the start")
            XCTAssertNil(sim.state.steal)
            let start = B.runTrace(run, at: 0)
            XCTAssertGreaterThan(start[1].s, B.stealFrom(base: 1) + 0.2, "already on the way")
            XCTAssertEqual(start[1].s, B.stealFrom(base: 1) + stride * B.runnerSpeed, accuracy: 0.01)
            XCTAssertGreaterThanOrEqual(start[1].target, 2)
            XCTAssertEqual(sim.state.bases, 1, "nothing on the board until the race is run")
            try playOut(&sim)
            XCTAssertNotEqual(sim.state.phase, .play)
            return
        }
        XCTFail("no ball in play found")
    }

    // MARK: Computers

    /// Computer runners make calls the host takes (never turned away), and run sensibly: the strongest send runners
    /// only when the race looks good.
    @MainActor
    func testComputersRunWithoutRejections() async throws {
        guard B.baseRunning else { throw XCTSkip("base running is off in this run") }
        var calls = 0
        // Every level, the weakest included: strong runners hardly ever risk a base, so their calls are rare.
        for seed in 1...8 as ClosedRange<UInt64> {
            let skills: [BotSkill] = seed % 2 == 0 ? [.easy, .expert, .medium, .hard] : [BotSkill(level: 0), .easy]
            let arena = BotArena<Baseball>(skills: skills, seed: seed)
            var seen = Set<String>()
            while !arena.isOver, arena.now < 3600 {
                // Every host step: a play's calls are gone once the next pitch is on its way.
                _ = arena.step(until: arena.now + B.dt)
                if let run = arena.state.run, let made = run.calls {
                    for c in made { seen.insert("\(arena.state.pitchNumber)-\(c.seq)") }
                }
            }
            XCTAssertNotNil(arena.result)
            XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
            calls += seen.count
        }
        XCTAssertGreaterThan(calls, 0, "computer runners make some calls")
    }

    // MARK: Balance (a report, not a check: `SPOONBALL_BALANCE=1`)

    @MainActor
    func testBalanceReport() async throws {
        guard ProcessInfo.processInfo.environment["SPOONBALL_BALANCE"] == "1" else { throw XCTSkip("report only") }
        let games = Int(ProcessInfo.processInfo.environment["SPOONBALL_BALANCE_GAMES"] ?? "") ?? 100
        for level in [0, 0.15, 1.0] {
            var runs = 0, hits = 0, atBats = 0, n = 0
            // Steals (with stealing on): pitches the runners went on, of those the ones the catcher threw on, and
            // whether the lead runner made it. The rest went into a ball in play or a foul.
            var tries = 0, safe = 0, out = 0
            for i in 0..<games {
                let count = i % 2 == 0 ? 2 : 4
                let arena = BotArena<Baseball>(skills: Array(repeating: BotSkill(level: level), count: count),
                                               seed: UInt64(1000 + i))
                // Event by event, as `run` does, looking at each steal on the way.
                var went = Set<Int>(), thrown = Set<Int>()
                while arena.step(until: 3600) {
                    guard let steal = arena.state.steal else { continue }
                    went.insert(steal.pitch)
                    if let ends = steal.ends, steal.outAt != nil, !thrown.contains(steal.pitch),
                       let lead = (1...3).last(where: { steal.has($0) }) {
                        thrown.insert(steal.pitch)
                        if ends[lead] == 0 { out += 1 } else { safe += 1 }
                    }
                }
                tries += went.count
                runs += arena.state.runs.reduce(0, +)
                for s in arena.state.stats.values {
                    hits += s.hits
                    atBats += s.atBats
                }
                n += 1
                XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
            }
            print(String(format: "BALANCE running=%d stealing=%d skill=%.2f games=%d runs/game=%.2f avg=%.3f "
                         + "steal tries=%d thrown=%d safe=%d out=%d", B.baseRunning ? 1 : 0, B.baseStealing ? 1 : 0,
                         level, n, Double(runs) / Double(n), Double(hits) / Double(max(atBats, 1)), tries,
                         safe + out, safe, out))
        }
    }
}

private func run_with(_ run: Baseball.RunPlay, _ calls: [Baseball.RunCall]) -> Baseball.RunPlay {
    var r = run
    r.calls = calls
    return r
}

private func sampleRecord(_ kind: Baseball.HitKind) -> Baseball.HitRecord {
    Baseball.HitRecord(kind: kind, speed: 30, launch: 30, spray: 0, hang: 3, distance: 60, fielder: 7, fieldX: 0,
                       fieldY: 60, fieldTime: 3, runners: [0, -1, -1, 3], runs: 0)
}

private extension Baseball.State {
    func hasBase(_ base: Int) -> Bool { bases & (1 << (base - 1)) != 0 }
}
