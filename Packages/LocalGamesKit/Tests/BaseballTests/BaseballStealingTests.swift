import XCTest
import GameCore
import RealtimeKit
#if canImport(simd)
import simd
#endif
@testable import Baseball

/// Stealing (`Baseball.baseStealing`): the one running the runners sends them while the pitch is on its way; on a
/// pitch nobody puts in play the catcher throws to the lead runner's base (decided by the host, drawn on every
/// phone). How the race comes out on real pitching, and how computer runners steal, is in
/// `BaseballStealingBotTests` (slow tier).
final class BaseballStealingTests: XCTestCase {
    typealias B = Baseball

    /// Four players (two a side, so someone not batting runs the runners), stealing on, `bases` on, and a `kind`
    /// pitch on its way.
    private func pitched(bases: Int, outs: Int = 0, strikes: Int = 0, kind: B.PitchKind = .simmer, y: Double = 0,
                         seed: UInt64 = 4) throws -> Table {
        var sim = Table(playerCount: 4, seed: seed)
        sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: true, running: true, stealing: true))
        sim.state.bases = bases
        sim.state.outs = outs
        sim.state.strikes = strikes
        try sim.send(.pitch(B.Aim(kind: kind, x: 0, y: y, accuracy: 1)), as: try XCTUnwrap(sim.state.pitcher))
        return sim
    }

    private func steal(_ sim: inout Table, runners: Int, at time: Double) throws {
        while B.phaseElapsed(sim.state) < time, sim.state.phase == .pitch { try sim.tick(B.dt) }
        let by = try XCTUnwrap(sim.state.phase == .pitch ? B.stealBy(sim.state) : nil)
        try sim.send(.run(B.RunCall(pitch: sim.state.pitchNumber, seq: 1, runners: runners, go: true, time: time)),
                     as: by)
    }

    private func take(_ sim: inout Table) throws {
        let pitch = try XCTUnwrap(sim.state.pitch)
        while B.phaseElapsed(sim.state) < pitch.plateTime + 0.05, sim.state.phase == .pitch { try sim.tick(B.dt) }
        try sim.send(.take(pitch.number), as: try XCTUnwrap(sim.state.batter))
    }

    // MARK: The gate

    func testTheGateIsOnInEveryBuild() {
        XCTAssertEqual(B.baseStealingOn(testBuild: false), B.baseStealingInAppStoreBuilds, "App Store builds follow the gate")
        XCTAssertTrue(B.baseStealingOn(testBuild: true), "Xcode and Labs builds steal")
        XCTAssertTrue(B.rules(chase: true, running: true, stealing: true).contains("Steal"))
        XCTAssertFalse(B.rules(chase: true, running: true, stealing: false).contains("Steal"))
        XCTAssertFalse(B.rules(chase: true, running: false, stealing: true).contains("Steal"), "needs base running")
        // Base running off in the match: no stealing either, whatever the stealing gate says.
        var sim = Table(playerCount: 4, seed: 4)
        sim.overrideState(B.initialState(players: sim.players, seed: 4, chase: true, running: false, stealing: true))
        XCTAssertFalse(sim.state.stealOn)
    }

    // MARK: Stealing when I bat too

    /// One on one (the solo player against the computer) the batter runs their own runners, and with both thumbs on
    /// the swing during the pitch they could never steal (Nov 20: "I haven't figured out stealing at all"). They
    /// call it before the pitch instead: Steal while the pitcher gets ready (Stay calls it off), and the runner
    /// goes with the wind-up, the best jump there is. Only theirs to call, only with someone on base.
    func testABatterWhoRunsTheirOwnRunnersStealsBeforeThePitch() throws {
        var sim = Table(playerCount: 2, seed: 4)
        sim.overrideState(B.initialState(players: sim.players, seed: 4, chase: true, running: true, stealing: true))
        let batter = try XCTUnwrap(sim.state.batter), pitcher = try XCTUnwrap(sim.state.pitcher)
        XCTAssertEqual(sim.state.phase, .aim)
        let phone = BaseballClient(me: batter)
        phone.receive(sim.publicView(), at: 0)
        XCTAssertFalse(phone.armsSteal, "nobody on base: no Steal")
        sim.state.bases = 0b001
        XCTAssertEqual(B.stealArmBy(sim.state), batter)
        XCTAssertNil(B.stealBy(sim.state), "not during the pitch: the batter's thumbs are on the swing")
        phone.receive(sim.publicView(), at: 0.1)
        XCTAssertTrue(phone.armsSteal)
        XCTAssertFalse(phone.runsRunners, "the runner pad stays down: the batting controls are up")
        XCTAssertEqual(phone.stealArmButton().word, "Steal")
        let pitcherPhone = BaseballClient(me: pitcher)
        pitcherPhone.receive(sim.publicView(), at: 0.1)
        XCTAssertFalse(pitcherPhone.armsSteal)
        // Steal, Stay, Steal.
        let steal = try XCTUnwrap(phone.sendStealArm())
        XCTAssertThrowsError(try sim.send(steal, as: pitcher), "only the batter's to call")
        try sim.send(steal, as: batter)
        XCTAssertEqual(sim.publicView().stealArm, 1 << 1)
        phone.receive(sim.publicView(), at: 0.2)
        XCTAssertEqual(phone.stealArmButton().word, "Stay")
        XCTAssertTrue(phone.stealArmButton().urgent, "painted while it's on")
        try sim.send(try XCTUnwrap(phone.sendStealArm()), as: batter)
        XCTAssertNil(sim.publicView().stealArm)
        phone.receive(sim.publicView(), at: 0.3)
        XCTAssertEqual(phone.stealArmButton().word, "Steal")
        try sim.send(try XCTUnwrap(phone.sendStealArm()), as: batter)
        // The pitch: the runner leans and goes on the release, as a Go at the very start of the wind-up would.
        try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: 0, accuracy: 1)), as: pitcher)
        let made = try XCTUnwrap(sim.state.steal)
        XCTAssertEqual(made.runners, 1 << 1)
        XCTAssertEqual(made.time, 0)
        XCTAssertEqual(made.pitch, sim.state.pitchNumber)
        XCTAssertNotNil(made.release, "the catcher's release rolled, as for any steal")
        XCTAssertNil(sim.state.stealArm)
        XCTAssertNil(sim.publicView().stealArm)
        phone.receive(sim.publicView(), at: 0.4)
        XCTAssertFalse(phone.armsSteal)
        // Taken: the catcher throws, and it settles like any steal.
        try take(&sim)
        let ends = try XCTUnwrap(sim.state.steal?.ends)
        XCTAssertTrue([0, 2].contains(ends[1]), "\(ends)")
        // A computer batter never gets one (its runners steal as computers do); nor does a side of two's batter.
        var bot = Table(playerCount: 2, seed: 4)
        bot.overrideState(B.initialState(players: bot.players, seed: 4, chase: true, running: true, stealing: true))
        bot.state.bases = 0b001
        bot.state.bots = [try XCTUnwrap(bot.state.batter)]
        XCTAssertNil(B.stealArmBy(bot.state))
        var four = Table(playerCount: 4, seed: 4)
        four.overrideState(B.initialState(players: four.players, seed: 4, chase: true, running: true, stealing: true))
        four.state.bases = 0b001
        XCTAssertNil(B.stealArmBy(four.state), "their teammate steals during the pitch")
    }

    // MARK: The camera

    /// At the toy scale the low strike-zone camera stands in the catcher's place (the catcher put away, the ball
    /// not drawn past the plate), so a steal's throw cuts every phone to the diamond (`SpoonBallFraming.infield`):
    /// not before the latest swing could still be timed, as the catcher pops up and before the release, and held
    /// through the call. There the catcher is drawn, and so are the ball in the hands, the throw and the bag, on
    /// screen on every phone; the rig cuts rather than easing. A steal of home's tag at the plate is in the picture
    /// too. Today's shots show the catcher and the ball, and keep them.
    func testAtTheToyScaleAStealsThrowCutsToTheDiamond() throws {
        typealias F = SpoonBallFraming
        defer { SpoonBallToday.tearDown() }
        for toy in [true, false] {
            if toy { SpoonBallToyScale.setUp() } else { SpoonBallToday.setUp() }
            for (bases, runners) in [(0b001, 1 << 1), (0b100, 1 << 3)] {
                var sim = try pitched(bases: bases)
                let pitcher = try XCTUnwrap(sim.state.pitcher), batter = try XCTUnwrap(sim.state.batter)
                let watcher = try XCTUnwrap(sim.players.map(\.id).first { $0 != batter && $0 != pitcher })
                let phones = [batter, pitcher, watcher].map { BaseballClient(me: $0) }
                for phone in phones { phone.receive(sim.publicView(), at: 0) }
                try steal(&sim, runners: runners, at: 0.3)
                for phone in phones { phone.receive(sim.publicView(), at: 0.3) }
                let view = sim.publicView()
                let pitch = try XCTUnwrap(view.pitch)
                let t = try XCTUnwrap(B.stealThrow(try XCTUnwrap(view.steal), pitch: pitch))
                let cut = t.caught + F.stealCutDelay
                XCTAssertGreaterThan(F.stealCutDelay, B.timingWindow * 1.08 * 1.15, "past the latest swing")
                XCTAssertLessThan(cut, t.release, "before the throw")
                XCTAssertLessThanOrEqual(t.popUp, cut, "as the catcher is up")
                for phone in phones {
                    let close = F.shotKind(for: phone, at: t.caught)
                    XCTAssertNotEqual(close, .infield, "the pitch is watched as ever")
                    XCTAssertEqual(F.shotKind(for: phone, at: cut - 0.01), close)
                    XCTAssertEqual(F.shotKind(for: phone, at: cut) == .infield, toy, "the throw at toy \(toy)")
                }
                guard toy else { continue }
                // The call arrives (taken): still the diamond until the next pitch is aimed.
                try take(&sim)
                while sim.state.phase == .pitch { try sim.tick(B.dt) }
                for phone in phones {
                    phone.receive(sim.publicView(), at: t.arrive)
                    XCTAssertEqual(F.shotKind(for: phone, at: t.arrive + 0.2), .infield, "held through the call")
                }
                // The rig cuts there from the low camera (and round from the pitcher's view).
                for from in [F.ShotKind.batting, .plateSide, .moundSide, .moundThird] {
                    var rig = SpoonBallCamera(F.CameraAim(from))
                    rig.follow(F.CameraAim(.infield), dt: 1.0 / 60)
                    XCTAssertEqual(rig.eye, F.infield.eye, "cut from \(from)")
                }
                // Everything is drawn there, and on screen on every phone: the catcher, the ball in the hands, its
                // flight and the bag (home, for a steal of home).
                let eye = F.infield.eye
                XCTAssertFalse(F.hidesCatcher(eye: eye))
                var points = [F.catcherSpot, F.catcherSpot + [0, F.catcherHeight, 0], F.world(t.bag, height: F.boardTop)]
                var k = t.popUp
                while k <= t.arrive + 0.2 {
                    if let ball = B.stealBall(t, at: k) {
                        points.append(F.world(ball.position, height: F.boardTop + F.ballRadius
                                              + Float(ball.height) * F.flightHeightScale))
                    }
                    k += 0.05
                }
                for p in points {
                    XCTAssertTrue(F.drawsBall(at: p, eye: eye))
                    for (w, h) in [(Float(667), Float(375)), (852, 393), (844, 390)] {
                        let s = try XCTUnwrap(F.infield.project(p, width: w, height: h))
                        XCTAssertTrue(s.x > 0 && s.x < w && s.y > 0 && s.y < h, "\(p) on screen on \(w): \(s)")
                    }
                }
            }
        }
    }

    // MARK: Outcomes

    /// The race on a pitch nobody hits: a Go in the wind-up on a slow pitch makes second against an average
    /// throw; a late one on a quick pitch is thrown out there; a double steal is thrown at the lead runner (the one
    /// behind makes it); strike three for the third out ends it before the throw. The board shows each. The host
    /// rolls the catcher's release as the runners go, inside its spread.
    func testStealOutcomes() throws {
        // Safe: a Go at the first instant (it waits for the release) on a slow pitch, an average throw.
        var safe = try pitched(bases: 0b001, kind: .simmer, y: 1.6)
        try steal(&safe, runners: 1 << 1, at: 0)
        let rolled = try XCTUnwrap(safe.state.steal?.release)
        XCTAssertEqual(rolled, B.stealThrowRelease, accuracy: B.stealThrowSpread + 1e-9)
        safe.state.steal?.release = B.stealThrowRelease
        try take(&safe)
        let made = try XCTUnwrap(safe.state.steal?.ends)
        XCTAssertEqual(made[1], 2)
        XCTAssertEqual(safe.state.outs, 0)
        XCTAssertEqual(safe.state.bases, 0b010, "on second, nobody on first (a ball, not a walk)")
        // The call stays up until the throw is at the bag and a beat after, so every phone draws it through.
        let takenAt = try XCTUnwrap(safe.state.pitch).plateTime + 0.05
        let outAt = try XCTUnwrap(safe.state.steal?.outAt)
        XCTAssertGreaterThan(outAt, takenAt + B.callSeconds - 0.3, "the throw lands late in the call")
        XCTAssertGreaterThanOrEqual(takenAt + Double(safe.state.phaseSteps) * B.dt, outAt + B.stealTagSeconds - B.dt)

        // Out: off late on a quick pitch.
        var late = try pitched(bases: 0b001, kind: .sizzler, y: 1.6)
        let quick = try XCTUnwrap(late.state.pitch)
        try steal(&late, runners: 1 << 1, at: quick.plateTime - 0.1)
        try take(&late)
        XCTAssertEqual(try XCTUnwrap(late.state.steal?.ends)[1], 0)
        XCTAssertEqual(late.state.outs, 1)
        XCTAssertEqual(late.state.bases, 0)

        // A double steal: the throw goes to third, at the lead runner.
        var double = try pitched(bases: 0b011, kind: .simmer, y: 1.6)
        try steal(&double, runners: (1 << 1) | (1 << 2), at: 0)
        try take(&double)
        let both = try XCTUnwrap(double.state.steal)
        let pitch = try XCTUnwrap(double.state.pitch)
        XCTAssertEqual(B.stealThrow(both, pitch: pitch)?.base, 3)
        XCTAssertEqual(both.ends?[1], 2, "the trailing runner makes it")
        let lead = try XCTUnwrap(both.ends?[2])
        XCTAssertEqual(double.state.bases, 0b010 | (lead == 3 ? 0b100 : 0))
        XCTAssertEqual(double.state.outs, lead == 0 ? 1 : 0)

        // Strike three for the third out: no throw, nobody moves, the half is over.
        var third = try pitched(bases: 0b001, outs: 2, strikes: 2, kind: .simmer, y: 0)
        try steal(&third, runners: 1 << 1, at: 0)
        try take(&third)
        let none = try XCTUnwrap(third.state.steal)
        XCTAssertNil(none.outAt)
        XCTAssertEqual(none.ends?[1], 1)
        XCTAssertNil(B.stealThrow(none, pitch: try XCTUnwrap(third.state.pitch)), "nothing to draw")
    }

    /// Thrown out stealing for the third out on ball one ends the half in the middle of an at-bat: that batter's
    /// turn wasn't used, so they lead off their side's next half (not the teammate after them).
    func testAStealThatEndsTheHalfMidAtBatKeepsTheBatterUp() throws {
        var sim = try pitched(bases: 0b001, outs: 2, kind: .sizzler, y: 1.6)
        let half = sim.state.half
        let batter = try XCTUnwrap(sim.state.batter)
        let runner = try XCTUnwrap(B.stealBy(sim.state))
        XCTAssertNotEqual(batter, runner)
        XCTAssertEqual(B.present(sim.state.teams[half], sim.state).count, 2, "two a side")
        let quick = try XCTUnwrap(sim.state.pitch)
        try steal(&sim, runners: 1 << 1, at: quick.plateTime - 0.1)
        sim.state.steal?.release = B.stealThrowRelease
        try take(&sim)
        XCTAssertEqual(sim.state.call, .ball)
        XCTAssertEqual(sim.state.outs, 3, "caught stealing for the third out")
        XCTAssertFalse(sim.state.atBatOver)
        while sim.state.phase != .switchSides { try sim.tick(B.dt) }
        XCTAssertNotEqual(sim.state.half, half)
        // The other side's half, then this side again: the same batter leads off, from a fresh count.
        _ = B.endHalf(&sim.state)
        XCTAssertEqual(sim.state.half, half)
        XCTAssertEqual(sim.state.batter, batter, "the batter whose at-bat was cut short leads off")
        XCTAssertEqual(sim.state.balls, 0)
        // And on from there as ever: the teammate bats next.
        sim.state.atBatOver = true
        _ = B.afterPlay(&sim.state)
        XCTAssertEqual(sim.state.batter, runner)
    }

    /// Ball four with stealers going: a stealer the walk forces is given the base, however late they went (no
    /// throw at them); one it doesn't force still races the catcher's throw.
    func testBallFourGivesAForcedStealerTheBase() throws {
        /// A late Go on a quick pitch (thrown out on any other ball), then ball four.
        func ballFour(bases: Int, runners: Int) throws -> Table {
            var sim = try pitched(bases: bases, kind: .sizzler, y: 1.6)
            sim.state.balls = B.ballsForWalk - 1
            let quick = try XCTUnwrap(sim.state.pitch)
            try steal(&sim, runners: runners, at: quick.plateTime - 0.1)
            sim.state.steal?.release = B.stealThrowRelease - B.stealThrowSpread
            try take(&sim)
            XCTAssertEqual(sim.state.call, .walk)
            return sim
        }
        // On first: forced, so second is theirs and the batter takes first. Nothing to throw, nothing drawn.
        let first = try ballFour(bases: 0b001, runners: 1 << 1)
        let given = try XCTUnwrap(first.state.steal)
        XCTAssertEqual(given.ends?[1], 2)
        XCTAssertNil(given.outAt)
        XCTAssertNil(B.stealThrow(given, pitch: try XCTUnwrap(first.state.pitch)))
        XCTAssertEqual(first.state.outs, 0)
        XCTAssertEqual(first.state.bases, 0b011)
        // The same late Go on ball three is thrown out (so it is the walk that saves them).
        var three = try pitched(bases: 0b001, kind: .sizzler, y: 1.6)
        let quick = try XCTUnwrap(three.state.pitch)
        try steal(&three, runners: 1 << 1, at: quick.plateTime - 0.1)
        three.state.steal?.release = B.stealThrowRelease - B.stealThrowSpread
        try take(&three)
        XCTAssertEqual(three.state.steal?.ends?[1], 0)
        // On second alone: the walk doesn't force them, so they still race to third, and lose it.
        let second = try ballFour(bases: 0b010, runners: 1 << 2)
        XCTAssertEqual(second.state.steal?.ends?[2], 0)
        XCTAssertNotNil(second.state.steal?.outAt)
        XCTAssertEqual(second.state.outs, 1)
        XCTAssertEqual(second.state.bases, 0b001, "the batter on first")
        // First and third, both going: first is forced (given second); the throw goes home at the runner from third.
        let corners = try ballFour(bases: 0b101, runners: (1 << 1) | (1 << 3))
        let both = try XCTUnwrap(corners.state.steal)
        XCTAssertEqual(both.ends?[1], 2)
        XCTAssertEqual(both.ends?[3], 0)
        XCTAssertEqual(B.stealThrow(both, pitch: try XCTUnwrap(corners.state.pitch))?.base, 4)
        XCTAssertEqual(corners.state.outs, 1)
        XCTAssertEqual(corners.state.bases, 0b011)
        // The rule itself: forced when every base behind is taken.
        XCTAssertTrue(B.stealForced(1, bases: 0b001))
        XCTAssertTrue(B.stealForced(2, bases: 0b011))
        XCTAssertFalse(B.stealForced(2, bases: 0b010))
        XCTAssertTrue(B.stealForced(3, bases: 0b111))
        XCTAssertFalse(B.stealForced(3, bases: 0b101))
    }

    /// Ball four with the bases loaded and every runner stealing: the walk forces the run home, so it is batted in
    /// (an RBI for the batter), as it is with nobody stealing; the board ends the same either way. A steal of home
    /// the walk doesn't force is still no RBI.
    func testABasesLoadedWalkWithEveryoneStealingIsBattedIn() throws {
        func ballFour(stealing: Bool) throws -> Table {
            var sim = try pitched(bases: 0b111, kind: .sizzler, y: 1.6)
            sim.state.balls = B.ballsForWalk - 1
            if stealing {
                let quick = try XCTUnwrap(sim.state.pitch)
                try steal(&sim, runners: 0b1110, at: quick.plateTime - 0.1)
                XCTAssertEqual(sim.state.steal?.runners, 0b1110)
            }
            try take(&sim)
            XCTAssertEqual(sim.state.call, .walk)
            return sim
        }
        let plain = try ballFour(stealing: false)
        let stolen = try ballFour(stealing: true)
        for sim in [plain, stolen] {
            let batter = try XCTUnwrap(sim.state.batter)
            XCTAssertEqual(sim.state.runs[sim.state.half], 1)
            XCTAssertEqual(sim.state.halfRuns, 1)
            XCTAssertEqual(sim.state.bases, 0b111)
            XCTAssertEqual(sim.state.outs, 0)
            XCTAssertEqual(sim.state.stats[batter]?.runsBattedIn, 1, "forced home by the walk: batted in")
        }
        XCTAssertEqual(stolen.state.steal?.ends?[3], 4)
        XCTAssertNil(stolen.state.steal?.outAt, "nobody thrown at")
        // First and third, both going, on ball four: first is forced, third isn't, and the runner from third beats
        // a slow throw home: a stolen run, no RBI.
        var corners = try pitched(bases: 0b101, kind: .simmer, y: 1.6)
        corners.state.balls = B.ballsForWalk - 1
        try steal(&corners, runners: (1 << 1) | (1 << 3), at: 0)
        corners.state.steal?.release = 5
        try take(&corners)
        XCTAssertEqual(corners.state.call, .walk)
        let batter = try XCTUnwrap(corners.state.batter)
        XCTAssertEqual(corners.state.steal?.ends?[3], 4)
        XCTAssertEqual(corners.state.halfRuns, 1)
        XCTAssertEqual(corners.state.bases, 0b011)
        XCTAssertEqual(corners.state.stats[batter]?.runsBattedIn ?? 0, 0, "a steal of home is not batted in")
    }

    /// The race is decided on the time that goes on the wire (`Steal.outAt`, rounded to the millisecond), so a
    /// phone working it out again from the board always agrees with the host, right at the edge too.
    func testTheRaceIsDecidedOnTheTimeOnTheWire() {
        var checked = 0
        for kind in B.PitchKind.allCases {
            for grade in [B.PitchGrade.perfect, .good, .hanging, .wild] {
                let pitch = B.PitchRecord(number: 1, kind: kind, x: 0, y: 1.6, aimX: 0, aimY: 0, grade: grade)
                for step in 0...4000 {
                    var steal = B.Steal(pitch: 1, runners: 1 << 1, time: B.windup + Double(step) * 0.0001)
                    steal.release = B.stealThrowRelease + Double(step % 7 - 3) * 0.0137
                    let race = B.stealRace(steal, pitch: pitch, bases: 0b001, outs: 0, strikeout: false)
                    guard let outAt = race.outAt else { continue }
                    XCTAssertEqual(outAt, (outAt * 1000).rounded() / 1000)
                    let again = B.stealArrive(steal, base: 1) > outAt + B.runnerTie
                    XCTAssertEqual(race.ends[1] == 0, again, "\(kind) \(grade) go \(steal.time)")
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 40_000)
    }

    /// A steal is a Run at the pitch: hit into play, the stealer from second starts the live play where the steal
    /// had them (leaned out past their eighth of a lead-off, and on by their jump), already running for third, so
    /// the play picks up the runner the phones were drawing, with no step back.
    func testAStealerFromSecondStartsThePlayWhereTheStealHadThem() throws {
        XCTAssertGreaterThan(B.stealFrom(base: 2), 2 + B.leadOff(base: 2), "second leans out past the lead-off")
        for swing in [B.windup + 0.1, B.windup + 0.5, B.windup + 0.9] {
            var state = B.initialState(players: .sample(4), seed: 3, chase: true, running: true, stealing: true)
            state.bases = 0b010
            state.phase = .play
            state.run = B.contactRun(bases: 0b010, hold: nil)
            let steal = B.Steal(pitch: 1, runners: 1 << 2, time: 0)
            state.steal = steal
            _ = B.stealIntoPlay(&state, swing: B.Swing(pitch: 1, time: swing, height: 0, power: 1))
            let runner = try XCTUnwrap(state.run?.runners.first { $0.start == 2 })
            XCTAssertEqual(runner.spot(at: 0), B.stealSpot(steal, base: 2, at: swing).s, accuracy: 1e-3)
            XCTAssertEqual(runner.target, 3)
            XCTAssertGreaterThan(runner.spot(at: 0.5), runner.spot(at: 0), "already running")
            XCTAssertEqual(state.run?.steal, 1 << 2)
            XCTAssertNil(state.steal)
        }
    }

    /// A stealer from second never jumps: whenever the Go lands (early in the wind-up, late in it, after the
    /// release), lean-out and run together are never quicker than full stride and the forward lean comes on
    /// smoothly. A late Go hit into play picks the runner up where they were drawn, lean-out still to go and all.
    func testALateGoFromSecondNeverJumps() throws {
        let dt = 0.001
        for go in [0.0, 0.2, 0.3, 0.45, 0.6, 0.75, 0.8, 0.85, 1.0, 1.3] {
            let steal = B.Steal(pitch: 1, runners: 1 << 2, time: go)
            var last = B.stealSpot(steal, base: 2, at: go - 0.05).s
            var lastTilt = 0.0
            var worst = 0.0
            var t = go - 0.05 + dt
            while t < B.stealStart(steal) + 2 {
                let s = B.stealSpot(steal, base: 2, at: t).s
                let tilt = B.stealLean(steal, base: 2, at: t)
                XCTAssertGreaterThanOrEqual(s, last - 1e-12, "Go \(go) at \(t): never back")
                worst = max(worst, (s - last) / dt)
                XCTAssertLessThan(abs(tilt - lastTilt), 0.025, "Go \(go) at \(t): the lean comes on smoothly")
                last = s
                lastTilt = tilt
                t += dt
            }
            XCTAssertLessThanOrEqual(worst, B.runnerSpeed * 1.001, "Go \(go): never quicker than full stride")
            // Leaned all the way out by the end of the first strides, and on the race's clock from then.
            let done = max(B.stealStart(steal), go + 2 * B.stealGetaway)
            XCTAssertEqual(B.stealLeanOut(steal, at: done), 1, accuracy: 1e-9)
            XCTAssertEqual(B.stealSpot(steal, base: 2, at: B.stealArrive(steal, base: 2)).s, 3, accuracy: 1e-9)
        }
        // Hit into play a moment after a Go past the release: the play starts the runner where they were drawn.
        var rng = GameRNG(seed: 12)
        for seed in 1...600 as ClosedRange<UInt64> {
            var sim = Table(playerCount: 4, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: true, running: true, stealing: true,
                                             flight: true))
            sim.state.bases = 0b010
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: 0, accuracy: 1)), as: try XCTUnwrap(sim.state.pitcher))
            let p = try XCTUnwrap(sim.state.pitch)
            try steal(&sim, runners: 1 << 2, at: p.plateTime - 0.3)
            let going = try XCTUnwrap(sim.state.steal)
            while B.phaseElapsed(sim.state) < p.plateTime + 0.02 { try sim.tick(B.dt) }
            let swing = B.Swing(pitch: p.number, time: p.plateTime + Double.random(in: -0.05...0.05, using: &rng),
                                height: p.y + Double.random(in: -0.2...0.2, using: &rng),
                                power: Double.random(in: 0.3...1, using: &rng))
            try sim.send(.swing(swing), as: try XCTUnwrap(sim.state.batter))
            guard sim.state.phase == .play, let run = sim.state.run, run.steal != nil else { continue }
            let drawn = B.stealSpot(going, base: 2, at: swing.time).s
            let start = try XCTUnwrap(run.runners.first { $0.start == 2 })
            XCTAssertEqual(start.spot(at: 0), drawn, accuracy: 0.003, "no step at the crack of the spoon")
            return
        }
        XCTFail("no ball in play found")
    }

    /// A runner can only steal a base that is empty or whose runner is going too: the runner on first alone, with
    /// second taken, is refused by the host and the phone's button is off; All sends both.
    func testAStealIntoATakenBaseIsRefused() throws {
        var sim = try pitched(bases: 0b011)
        let by = try XCTUnwrap(B.stealBy(sim.state))
        let phone = BaseballClient(me: by)
        phone.receive(sim.publicView(), at: 0)
        phone.selectRunner(1)
        XCTAssertFalse(phone.runButton(go: true, at: 0.05).enabled, "second is taken")
        XCTAssertNil(phone.sendRun(go: true, at: 0.05))
        try steal(&sim, runners: 1 << 1, at: 0.05)
        XCTAssertNil(sim.state.steal, "the host turns it away")
        phone.selectRunner(1)
        XCTAssertNil(phone.runSelection, "All")
        while B.phaseElapsed(sim.state) < 0.1 { try sim.tick(B.dt) }
        XCTAssertTrue(phone.runButton(go: true, at: 0.1).enabled)
        let action = try XCTUnwrap(phone.sendRun(go: true, at: 0.1))
        try sim.send(action, as: by)
        XCTAssertEqual(sim.state.steal?.runners, (1 << 1) | (1 << 2))
        XCTAssertEqual(B.stealable(1 << 1, bases: 0b011), 0)
    }

    /// A steal and then the ball is put in play (real flight on): the stealers start the live play on their way,
    /// and when it settles nobody is lost and the runner who stole is at least on second (or out).
    func testAStealOnAPitchPutInPlay() throws {
        var rng = GameRNG(seed: 31)
        for seed in 1...600 as ClosedRange<UInt64> {
            var sim = Table(playerCount: 4, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: true, running: true, stealing: true,
                                             flight: true))
            sim.state.bases = 0b001
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: 0, accuracy: 1)), as: try XCTUnwrap(sim.state.pitcher))
            let p = try XCTUnwrap(sim.state.pitch)
            try steal(&sim, runners: 1 << 1, at: 0.1)
            while B.phaseElapsed(sim.state) < p.plateTime + 0.02 { try sim.tick(B.dt) }
            try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + Double.random(in: -0.05...0.05, using: &rng),
                                        height: p.y + Double.random(in: -0.2...0.2, using: &rng),
                                        power: Double.random(in: 0.3...1, using: &rng))),
                         as: try XCTUnwrap(sim.state.batter))
            guard sim.state.phase == .play, let run = sim.state.run, sim.state.hit?.kind != .homeRun,
                  sim.state.chance != nil || sim.state.hit != nil else { continue }
            XCTAssertEqual(run.steal, 1 << 1)
            XCTAssertGreaterThan(run.runners[1].spot(at: 0), B.stealFrom(base: 1) + 0.2, "already on the way")
            var steps = 0
            while !sim.state.runDone, sim.state.phase == .play, steps < 1200 {
                try sim.tick(B.dt)
                if let chance = sim.state.chance, B.phaseElapsed(sim.state) >= chance.time,
                   sim.state.throwChoice == nil {
                    try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)),
                                 as: chance.by ?? sim.state.teams[1 - sim.state.half][0])
                }
                steps += 1
            }
            XCTAssertTrue(sim.state.runDone)
            let hit = try XCTUnwrap(sim.state.hit)
            let ends = [hit.runners[0], hit.runners[1]]
            XCTAssertTrue(ends.allSatisfy { (0...4).contains($0) }, "\(hit.runners)")
            XCTAssertTrue(ends[1] == 0 || ends[1] >= 2, "the stealer: \(hit.runners)")
            if ends[0] != 0, ends[1] != 0, ends[0] < 4 { XCTAssertNotEqual(ends[0], ends[1], "\(hit.runners)") }
            return
        }
        XCTFail("no ball in play found")
    }

    /// A steal and then a foul pop-up (real flight on). Nobody catches it: a dead ball, so the stealer goes back
    /// to first, nobody is out, and the steal is over. Caught: the stealer was off the bag and heads back to it,
    /// raced like any runner caught off on a fly.
    func testAStealOnAFoulPop() throws {
        var rng = GameRNG(seed: 41)
        var missed = false, caught = false
        for seed in 1...6000 as ClosedRange<UInt64> where !(missed && caught) {
            var sim = Table(playerCount: 4, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: true, running: true, stealing: true,
                                             flight: true))
            sim.state.bases = 0b001
            let y = Double.random(in: -0.8...0.8, using: &rng)
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), as: try XCTUnwrap(sim.state.pitcher))
            let p = try XCTUnwrap(sim.state.pitch)
            try steal(&sim, runners: 1 << 1, at: 0.1)
            let early = Double.random(in: -0.15...0.15, using: &rng)
            while B.phaseElapsed(sim.state) < p.plateTime + max(early, 0) + 0.02 { try sim.tick(B.dt) }
            try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + early,
                                        height: p.y - Double.random(in: 0...0.35, using: &rng),
                                        power: Double.random(in: 0.2...1, using: &rng), x: p.x)),
                         as: try XCTUnwrap(sim.state.batter))
            guard let chance = sim.state.chance, chance.foul == true else { continue }
            let run = try XCTUnwrap(sim.state.run)
            XCTAssertEqual(run.steal, 1 << 1, "the stealer starts the play on the way")
            XCTAssertNil(sim.state.steal)
            XCTAssertFalse(run.runners[1].onBag(at: 0), "off the bag while the ball is up")
            if !missed {
                missed = true
                var dead = sim
                // Out of reach but for a dive nobody makes (a routine pop-up is caught by itself, `autoCatch`).
                dead.state.chance?.dive = true
                var steps = 0
                while dead.state.chance != nil, dead.state.phase == .play, steps < 900 {
                    try dead.tick(B.dt)
                    steps += 1
                }
                XCTAssertEqual(dead.state.call, .foul)
                XCTAssertNil(dead.state.run)
                XCTAssertEqual(dead.state.bases, 0b001, "back on first")
                XCTAssertEqual(dead.state.outs, 0)
            }
            if !caught, let by = chance.by ?? sim.state.teams[1 - sim.state.half].first {
                var held = sim
                while B.phaseElapsed(held.state) < chance.time { try held.tick(B.dt) }
                try held.send(.field(B.CatchAttempt(pitch: held.state.pitchNumber, time: chance.time)), as: by)
                guard held.state.ifFielded != nil || held.state.hit != nil else { continue }
                caught = true
                var steps = 0
                while !held.state.runDone, held.state.phase == .play, steps < 1200 {
                    try held.tick(B.dt)
                    if let choice = held.state.throwChoice, B.phaseElapsed(held.state) >= choice.opens + 0.05 {
                        try held.send(.throwTo(B.ThrowAttempt(pitch: held.state.pitchNumber, base: choice.auto,
                                                              time: B.phaseElapsed(held.state))), as: choice.thrower)
                    }
                    steps += 1
                }
                XCTAssertTrue(held.state.runDone)
                let hit = try XCTUnwrap(held.state.hit)
                XCTAssertEqual(hit.runners[0], 0, "caught: the batter is out")
                XCTAssertTrue([0, 1].contains(hit.runners[1]), "back to first, or doubled off: \(hit.runners)")
            }
        }
        XCTAssertTrue(missed, "no foul pop found")
        XCTAssertTrue(caught, "no caught foul pop found")
    }

    // MARK: Drawing

    /// The host's roll of the catcher's release, over many steals: always inside the spread, most near the average
    /// (the sum of two even rolls), the same steal on every phone (it is on the steal in the view).
    func testTheCatchersReleaseIsRolledAsTheRunnersGo() throws {
        var rolls: [Double] = []
        for seed in 1...200 as ClosedRange<UInt64> {
            var sim = try pitched(bases: 0b001, seed: seed)
            try steal(&sim, runners: 1 << 1, at: 0.1)
            let release = try XCTUnwrap(sim.state.steal?.release)
            XCTAssertEqual(sim.publicView().steal?.release, release)
            rolls.append(release)
        }
        let spread = B.stealThrowSpread
        XCTAssertTrue(rolls.allSatisfy { abs($0 - B.stealThrowRelease) <= spread + 1e-9 })
        let near = rolls.filter { abs($0 - B.stealThrowRelease) <= spread / 2 }.count
        XCTAssertGreaterThan(Double(near) / Double(rolls.count), 0.65, "most near the average (3 in 4 expected)")
        XCTAssertGreaterThan(Set(rolls).count, 100, "it varies")
        // Without the roll (the computer's read of the race): the average throw.
        XCTAssertEqual(B.stealRelease(B.Steal(pitch: 1, runners: 2, time: 0)), B.stealThrowRelease)
    }

    // MARK: Leaving on the release

    /// A Go during the wind-up waits for the pitcher to let go: the runner leans out from the lead-off (to
    /// `stealLead`) and leans forward, standing, until the release, then goes from a standing start. A Go after
    /// the release goes at once. The runner pad shows the wait: the runner marked waiting and "Leaning..." until
    /// the release, then running and "They're stealing!".
    func testAStealerWaitsForTheRelease() throws {
        var sim = try pitched(bases: 0b010)
        let by = try XCTUnwrap(B.stealBy(sim.state))
        let phone = BaseballClient(me: by)
        phone.receive(sim.publicView(), at: 0)
        XCTAssertEqual(phone.runnerHeadline(at: 0.05), "Tap Steal: they go on the pitch")
        // Nobody sent by the release: from then on a Go is a late jump (thrown out), and the pad says so.
        let idle = try pitched(bases: 0b010)
        let other = BaseballClient(me: by)
        other.receive(idle.publicView(), at: 0)
        XCTAssertEqual(other.runnerHeadline(at: B.windup - 0.05), "Tap Steal: they go on the pitch")
        XCTAssertEqual(other.runnerHeadline(at: B.windup + 0.05), "Too late to steal this one")
        try steal(&sim, runners: 1 << 2, at: 0.1)
        let steal = try XCTUnwrap(sim.state.steal)
        XCTAssertEqual(B.stealStart(steal), B.windup)
        // At the lead-off as the Go lands; leaned out (not running) through the wind-up; leaning forward.
        XCTAssertEqual(B.stealSpot(steal, base: 2, at: 0.1).s, 2 + B.standingLead(base: 2), accuracy: 1e-9)
        XCTAssertEqual(B.stealSpot(steal, base: 2, at: B.windup).s, B.stealFrom(base: 2), accuracy: 1e-9)
        XCTAssertEqual(B.stealFrom(base: 2), 2 + B.stealLead, accuracy: 1e-9)
        XCTAssertEqual(B.stealFrom(base: 1), 1 + B.leadOff(base: 1), accuracy: 1e-9, "first: the lead-off already")
        XCTAssertEqual(B.stealLean(steal, base: 2, at: B.windup - 0.1), 1, accuracy: 1e-9)
        XCTAssertEqual(B.stealLean(steal, base: 2, at: B.windup + 2 * B.stealGetaway), 0, accuracy: 1e-9)
        XCTAssertEqual(B.stealLean(steal, base: 1, at: 0.5), 0, "nobody on first is stealing")
        // Off on the release, from a standing start: slower than full stride at first, full stride after.
        let first = B.stealSpot(steal, base: 2, at: B.windup + 0.3).s - B.stealFrom(base: 2)
        XCTAssertGreaterThan(first, 0)
        XCTAssertLessThan(first, 0.3 * B.runnerSpeed / 2)
        let stride = B.windup + 2 * B.stealGetaway
        let later = B.stealSpot(steal, base: 2, at: stride + 0.2).s - B.stealSpot(steal, base: 2, at: stride + 0.1).s
        XCTAssertEqual(later, 0.1 * B.runnerSpeed, accuracy: 1e-9)
        XCTAssertEqual(B.stealSpot(steal, base: 2, at: B.stealArrive(steal, base: 2)).s, 3, accuracy: 1e-9)
        // The pad: waiting, then running.
        phone.receive(sim.publicView(), at: 0.1)
        XCTAssertEqual(phone.runnerHeadline(at: 0.3), "Leaning\u{2026} they go on the pitch!")
        XCTAssertEqual(phone.runnerPicks(at: 0.3).first { $0.start == 2 }?.mark, .waiting)
        XCTAssertEqual(phone.runnerHeadline(at: B.windup + 0.05), "They're stealing!")
        XCTAssertEqual(phone.runnerPicks(at: B.windup + 0.05).first { $0.start == 2 }?.mark, .running)
        // A Go after the release goes at once, and is a later jump than any Go in the wind-up, all of which are
        // the same jump.
        let late = B.Steal(pitch: 1, runners: 1 << 1, time: 1.0)
        XCTAssertEqual(B.stealStart(late), 1.0)
        XCTAssertFalse(B.stealWaiting(late, at: 1.0))
        let early = B.Steal(pitch: 1, runners: 1 << 1, time: 0)
        XCTAssertGreaterThan(B.stealArrive(late, base: 1), B.stealArrive(early, base: 1))
        XCTAssertEqual(B.stealArrive(early, base: 1),
                       B.stealArrive(B.Steal(pitch: 1, runners: 1 << 1, time: 0.7), base: 1), accuracy: 1e-9)
    }

    /// Every phone draws the same throw from the pitch and the steal: the pitch into the mitt, the catcher up out
    /// of the crouch with it, the throw on an arc into the glove of the fielder covering the bag (there before the
    /// ball), and the stealer sliding in when safe (tagged standing when not).
    func testTheCatchersThrowIsDrawn() throws {
        let pitch = B.PitchRecord(number: 1, kind: .simmer, x: 0, y: 3, aimX: 0, aimY: 0)
        var steal = B.Steal(pitch: 1, runners: 1 << 1, time: 0)
        // Before it is decided: the throw is planned already (so the cover sets off), the outcome not yet known.
        let planned = try XCTUnwrap(B.stealThrow(steal, pitch: pitch))
        XCTAssertNil(planned.out)
        let race = B.stealRace(steal, pitch: pitch, bases: 0b001, outs: 0, strikeout: false)
        XCTAssertEqual(planned.arrive, try XCTUnwrap(race.outAt), accuracy: 0.01)
        steal.ends = race.ends
        steal.outAt = race.outAt
        let t = try XCTUnwrap(B.stealThrow(steal, pitch: pitch))
        XCTAssertEqual(t.base, 2)
        XCTAssertEqual(t.coverer, 4, "the short-stop covers second")
        XCTAssertEqual(t.out, race.ends[1] == 0)
        // The ball: the pitch until the pop-up, in the catcher's hands (where it is drawn, `stealHand`) a while
        // before the release, at the bag as it arrives, held there.
        XCTAssertNil(B.stealBall(t, at: t.popUp - 0.01))
        let popped = try XCTUnwrap(B.stealBall(t, at: t.popUp))
        XCTAssertEqual(popped.mitt, 1, accuracy: 1e-9)
        let held = try XCTUnwrap(B.stealBall(t, at: t.release - 0.2))
        XCTAssertEqual(held.mitt, 0, accuracy: 1e-9, "in the hands well before the throw")
        let hand = try XCTUnwrap(B.stealBall(t, at: t.release))
        XCTAssertEqual(hand.mitt, 0, accuracy: 1e-9)
        XCTAssertEqual((hand.position - B.stealHand.position).length, 0, accuracy: 1e-6)
        XCTAssertEqual(hand.height, B.stealHand.height, accuracy: 1e-6)
        let mid = try XCTUnwrap(B.stealBall(t, at: (t.release + t.arrive) / 2))
        XCTAssertGreaterThan(mid.height, B.stealHand.height, "an arc")
        XCTAssertGreaterThan(mid.position.y, B.stealHand.position.y)
        let there = try XCTUnwrap(B.stealBall(t, at: t.arrive))
        XCTAssertEqual((there.position - B.basePosition(2)).length, 0, accuracy: 1e-6)
        XCTAssertEqual((try XCTUnwrap(B.stealBall(t, at: t.arrive + 1)).position - B.basePosition(2)).length, 0,
                       accuracy: 1e-6)
        // The catcher's snap throw (`stealThrowSpeed`), off the release rolled for this steal.
        XCTAssertEqual(t.release, pitch.plateTime + B.stealThrowRelease, accuracy: 1e-9)
        XCTAssertEqual(t.arrive - t.release, B.stealThrowFlight(to: 2), accuracy: 0.01)
        var quick = B.Steal(pitch: 1, runners: 1 << 1, time: 0)
        quick.release = B.stealThrowRelease - B.stealThrowSpread
        XCTAssertEqual(try XCTUnwrap(B.stealThrow(quick, pitch: pitch)).release, t.release - B.stealThrowSpread,
                       accuracy: 1e-9)
        // The catcher pops up; the cover is on the bag before the ball; nobody else moves.
        XCTAssertFalse(B.stealCatcherUp(t, at: t.popUp - 0.01))
        XCTAssertTrue(B.stealCatcherUp(t, at: t.popUp))
        XCTAssertEqual((try XCTUnwrap(B.stealFielderSpot(4, steal: steal, throw: t, at: -1)) - B.fielderHomes[4]).length,
                       0, accuracy: 1e-6)
        XCTAssertEqual((try XCTUnwrap(B.stealFielderSpot(4, steal: steal, throw: t, at: t.arrive - 0.1))
                        - B.coverSpot(2)).length, 0, accuracy: 1e-6)
        XCTAssertNil(B.stealFielderSpot(3, steal: steal, throw: t, at: t.arrive))
        // Stealing third and home: the third baseman covers third; the catcher takes it at the plate.
        let third = try XCTUnwrap(B.stealThrow(B.Steal(pitch: 1, runners: 1 << 2, time: 0), pitch: pitch))
        XCTAssertEqual(third.base, 3)
        XCTAssertEqual(third.coverer, 5)
        let home = try XCTUnwrap(B.stealThrow(B.Steal(pitch: 1, runners: 1 << 3, time: 0), pitch: pitch))
        XCTAssertEqual(home.coverer, 1)
        XCTAssertEqual((home.bag - B.basePosition(0)).length, 0, accuracy: 1e-6)
        // The slide: down on the bag when safe, then back up; none when tagged out.
        var safe = B.Steal(pitch: 1, runners: 1 << 1, time: 0)
        safe.ends = [-1, 2, -1, -1]
        safe.outAt = 3
        let reach = B.stealArrive(safe, base: 1)
        XCTAssertEqual(B.stealSlide(safe, base: 1, at: reach - 0.6), 0, "running")
        XCTAssertEqual(B.stealSlide(safe, base: 1, at: reach), 1, accuracy: 1e-9, "down on the bag")
        XCTAssertEqual(B.stealSlide(safe, base: 1, at: reach + 2), 0, "back up")
        var out = safe
        out.ends = [-1, 0, -1, -1]
        out.outAt = reach - 0.3
        XCTAssertEqual(B.stealSlide(out, base: 1, at: reach), 0, "tagged standing")
    }

    /// The throw is drawn from where the catcher is drawn, at every size of the people: the popped-up catcher
    /// stands at its crouch spot (`SpoonBallFraming.catcherSpot`, nearer the plate than the rules' spot when the
    /// people are small), the ball comes out of the mitt into its hands (within `BallWatch.holdDistance` of the
    /// glove, whichever side it wears it) and is held there a while, and it leaves them on the throw, so the
    /// catcher's arm comes through (`BallWatch` sees a throw) right as the ball goes, and not before.
    func testTheCatchersThrowStartsInItsHands() throws {
        let pitch = B.PitchRecord(number: 1, kind: .simmer, x: 0, y: 3, aimX: 0, aimY: 0)
        defer { SpoonBallProportions.trying = nil }
        for scale: Float in [1, 0.7, 0.4] {
            SpoonBallProportions.trying = scale
            for runners in [1 << 1, 1 << 2, 1 << 3] {
                for release in [B.stealThrowRelease - B.stealThrowSpread, B.stealThrowRelease,
                                B.stealThrowRelease + B.stealThrowSpread] {
                    var steal = B.Steal(pitch: 1, runners: runners, time: 0)
                    steal.release = release
                    let t = try XCTUnwrap(B.stealThrow(steal, pitch: pitch))
                    // The popped-up catcher as the scene places it: its spot (`catcherDrawn` at home), its crouch's
                    // size, facing the pitcher.
                    let home = SpoonBallFraming.world(B.fielderHomes[1], height: SpoonBallFraming.boardTop)
                    let feet = SpoonBallFigure.catcherDrawn(home, away: 0)
                    XCTAssertEqual(simd_distance(feet, SpoonBallFraming.catcherSpot), 0, accuracy: 1e-4)
                    let place = SpoonBallFigure.Placement(feet: feet, yaw: SpoonBallFigure.catcherYaw,
                                                          scale: SpoonBallFigure.catcherScale(away: 0))
                    /// The drawn ball (as `BaseballWorld3D` draws a ball in play), and how far from the glove.
                    func ball(at time: Double) -> SIMD3<Float>? {
                        guard let b = B.stealBall(t, at: time) else { return nil }
                        let w = SpoonBallFraming.world(SpoonBallFraming.drawnSpot(b.position), height: 0)
                        return SIMD3(w.x, SpoonBallFraming.boardTop + SpoonBallFraming.ballRadius
                                     + SpoonBallFraming.drawnHeight(b.height), w.z)
                    }
                    for side in [SpoonBallFigure.Side.left, .right] {
                        let glove = place.world(SpoonBallFigure.gloveTarget(ball: .zero, weight: 0, side: side))
                        let inHand = try XCTUnwrap(ball(at: t.release))
                        XCTAssertLessThan(simd_distance(inHand, glove), SpoonBallFigure.BallWatch.holdDistance * 0.5,
                                          "scale \(scale): the ball is in the catcher's hands")
                        // The catcher's arm, frame by frame: no throw while it holds the ball, a throw as it goes.
                        var watch = SpoonBallFigure.BallWatch()
                        var time = t.popUp
                        var thrownAt: Double?
                        let frame = 1.0 / 60
                        while time < t.arrive {
                            let distance = ball(at: time).map { simd_distance($0, glove) }
                            if watch.update(distance: distance, delta: Float(frame)) != nil, thrownAt == nil {
                                thrownAt = time
                            }
                            time += frame
                        }
                        let fired = try XCTUnwrap(thrownAt, "scale \(scale), to \(t.base): the arm comes through")
                        XCTAssertGreaterThanOrEqual(fired, t.release - 1e-9, "not before the ball goes")
                        XCTAssertLessThan(fired, t.release + 0.2, "as it goes")
                    }
                }
            }
        }
    }

    /// The fielder covering a steal never jumps: on its way to the bag while the pitch is on its way; walking back
    /// from wherever it got to when nothing is thrown (ball four forcing everyone, or strike three for the third
    /// out); and when the ball is hit it carries on from where it was and eases onto the play. On a steal of home
    /// the catcher doesn't leave: it takes the pitch in the crouch (so the pitch goes into the big mitt) and only
    /// then pops up.
    func testTheCoverNeverJumps() throws {
        let pitch = B.PitchRecord(number: 1, kind: .simmer, x: 0, y: 3, aimX: 0, aimY: 0)
        var steal = B.Steal(pitch: 1, runners: 1 << 1, time: 0.3)
        let planned = try XCTUnwrap(B.stealThrow(steal, pitch: pitch))
        // No throw (settled with nobody thrown at): back from where it was, no jump.
        steal.ends = [-1, 2, -1, -1]
        steal.outAt = nil
        XCTAssertNil(B.stealThrow(steal, pitch: pitch))
        var last = try XCTUnwrap(B.stealCoverSpot(4, steal: steal, pitch: pitch, at: 0))
        var time = 0.0
        while time < planned.caught + 3 {
            time += 1.0 / 60
            let p = try XCTUnwrap(B.stealCoverSpot(4, steal: steal, pitch: pitch, at: time))
            XCTAssertLessThan((p - last).length, 0.5, "at \(time)")
            last = p
        }
        XCTAssertEqual((last - B.fielderHomes[4]).length, 0, accuracy: 1e-9, "back on its spot")
        XCTAssertGreaterThan((try XCTUnwrap(B.stealCoverSpot(4, steal: steal, pitch: pitch, at: planned.caught))
                              - B.fielderHomes[4]).length, 1, "it had set off")
        XCTAssertNil(B.stealCoverSpot(3, steal: steal, pitch: pitch, at: 2), "nobody else moves")
        // Hit while it runs over: on from where it was, onto the play over `stealCoverCarry`.
        let going = B.Steal(pitch: 1, runners: 1 << 1, time: 0.3)
        let swing = pitch.plateTime
        let there = try XCTUnwrap(B.stealFielderSpot(4, steal: going, throw: planned, at: swing))
        let carry = try XCTUnwrap(B.stealCoverOffset(4, steal: going, pitch: pitch, swingTime: swing, playTime: 0))
        XCTAssertEqual((B.fielderHomes[4] + carry - there).length, 0, accuracy: 1e-9, "where it was")
        var previous = carry
        var t = 0.0
        while t < B.stealCoverCarry {
            t += 1.0 / 60
            let now = B.stealCoverOffset(4, steal: going, pitch: pitch, swingTime: swing, playTime: t) ?? Vec2(0, 0)
            XCTAssertLessThan((now - previous).length, 0.5)
            previous = now
        }
        XCTAssertNil(B.stealCoverOffset(4, steal: going, pitch: pitch, swingTime: swing, playTime: B.stealCoverCarry))
        XCTAssertNil(B.stealCoverOffset(3, steal: going, pitch: pitch, swingTime: swing, playTime: 0))
        // A steal of home: the catcher covers, and stays crouched behind the plate for the pitch.
        let home = B.Steal(pitch: 1, runners: 1 << 3, time: 0.3)
        let tag = try XCTUnwrap(B.stealThrow(home, pitch: pitch))
        XCTAssertEqual(tag.coverer, 1)
        for at in stride(from: 0.0, through: tag.arrive + 1, by: 0.05) {
            XCTAssertNil(B.stealCoverSpot(1, steal: home, pitch: pitch, at: at), "the catcher stays at \(at)")
        }
        XCTAssertFalse(B.stealCatcherUp(tag, at: tag.caught), "crouched, the mitt out, as the pitch arrives")
        XCTAssertNil(B.stealBall(tag, at: tag.caught), "the pitch goes into the mitt")
        XCTAssertEqual(tag.arrive - tag.release, B.stealHomeTag, accuracy: 0.002, "then the tag")
    }

    /// The fielder covering a steal on the phones once the ball is hit: the host has cleared the steal, but every
    /// phone kept it for that pitch, so the cover is drawn on from where it was (`stealCoverOffset`).
    func testThePhonesCarryTheCoverIntoThePlay() throws {
        var rng = GameRNG(seed: 77)
        for seed in 1...600 as ClosedRange<UInt64> {
            var sim = Table(playerCount: 4, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: true, running: true, stealing: true,
                                             flight: true))
            sim.state.bases = 0b001
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: 0, accuracy: 1)), as: try XCTUnwrap(sim.state.pitcher))
            let p = try XCTUnwrap(sim.state.pitch)
            let phone = BaseballClient(me: sim.players[0].id)
            phone.receive(sim.publicView(), at: 0)
            try steal(&sim, runners: 1 << 1, at: 0.1)
            let going = try XCTUnwrap(sim.state.steal)
            while B.phaseElapsed(sim.state) < p.plateTime + 0.02 { try sim.tick(B.dt) }
            phone.receive(sim.publicView(), at: B.phaseElapsed(sim.state))
            let swing = B.Swing(pitch: p.number, time: p.plateTime + Double.random(in: -0.05...0.05, using: &rng),
                                height: p.y + Double.random(in: -0.2...0.2, using: &rng),
                                power: Double.random(in: 0.3...1, using: &rng))
            try sim.send(.swing(swing), as: try XCTUnwrap(sim.state.batter))
            guard sim.state.phase == .play, sim.state.run?.steal != nil else { continue }
            XCTAssertNil(sim.publicView().steal, "the host has cleared it")
            phone.receive(sim.publicView(), at: 5)
            let thrown = try XCTUnwrap(B.stealThrow(going, pitch: p))
            let there = try XCTUnwrap(B.stealFielderSpot(thrown.coverer, steal: going, throw: thrown, at: swing.time))
            let carry = try XCTUnwrap(phone.stealCoverOffset(thrown.coverer, at: 5))
            XCTAssertEqual((B.fielderHomes[thrown.coverer] + carry - there).length, 0, accuracy: 1e-6)
            XCTAssertNil(phone.stealCoverOffset(thrown.coverer, at: 5 + B.stealCoverCarry + 0.1))
            return
        }
        XCTFail("no ball in play found")
    }

    /// A home run hit while runners are stealing: there is no running play (everyone scores), and the steal ends
    /// there all the same. The host clears it (so no phone draws the catcher popping up to throw, or a throw), the
    /// rules are the home run's (every runner and the batter score), the fielder who was covering carries on into
    /// the play from where it was, and a stealer's trot never pulls them back behind where they had got to.
    func testAHomeRunEndsTheStealCleanly() throws {
        var rng = GameRNG(seed: 91)
        for seed in 1...4000 as ClosedRange<UInt64> {
            var sim = Table(playerCount: 4, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: true, running: true, stealing: true,
                                             flight: seed % 2 == 0))
            sim.state.bases = 0b001
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: 0.6, accuracy: 1)), as: try XCTUnwrap(sim.state.pitcher))
            let p = try XCTUnwrap(sim.state.pitch)
            let phone = BaseballClient(me: sim.players[0].id)
            phone.receive(sim.publicView(), at: 0)
            try steal(&sim, runners: 1 << 1, at: 0.1)
            let going = try XCTUnwrap(sim.state.steal)
            while B.phaseElapsed(sim.state) < p.plateTime + 0.02 { try sim.tick(B.dt) }
            phone.receive(sim.publicView(), at: B.phaseElapsed(sim.state))
            let runsBefore = sim.state.runs[sim.state.half]
            let swing = B.Swing(pitch: p.number, time: p.plateTime + Double.random(in: -0.03...0.03, using: &rng),
                                height: p.y + Double.random(in: -0.1...0.1, using: &rng),
                                power: Double.random(in: 0.85...1, using: &rng))
            try sim.send(.swing(swing), as: try XCTUnwrap(sim.state.batter))
            guard sim.state.phase == .play, let hit = sim.state.hit, hit.kind == .homeRun else { continue }
            XCTAssertNil(sim.state.run, "a home run has no running play")
            XCTAssertNil(sim.state.steal, "the steal is over")
            let inPlay = sim.publicView()
            XCTAssertNil(inPlay.steal, "no phone draws a throw for it")
            // The runs go on as the ball clears the wall.
            while sim.state.homeRunScoresAt != nil, sim.state.phase == .play { try sim.tick(B.dt) }
            XCTAssertEqual(sim.state.runs[sim.state.half] - runsBefore, 2, "the runner and the batter score")
            XCTAssertEqual(sim.state.bases, 0)
            XCTAssertEqual(sim.state.outs, 0)
            // Played out to the end: nothing is thrown, nobody is out, and the next pitch starts afresh.
            while sim.state.phase == .play {
                try sim.tick(B.dt)
                XCTAssertNil(sim.state.steal)
            }
            XCTAssertEqual(sim.state.outs, 0)
            XCTAssertEqual(sim.state.runs[sim.state.half] - runsBefore, 2)
            // The phones: the cover carries on from where it was as the spoon met the ball, onto the play.
            phone.receive(inPlay, at: 5)
            let thrown = try XCTUnwrap(B.stealThrow(going, pitch: p))
            let there = try XCTUnwrap(B.stealFielderSpot(thrown.coverer, steal: going, throw: thrown, at: swing.time))
            let carry = try XCTUnwrap(phone.stealCoverOffset(thrown.coverer, at: 5), "the cover carries on")
            XCTAssertEqual((B.fielderHomes[thrown.coverer] + carry - there).length, 0, accuracy: 1e-6)
            XCTAssertNil(phone.stealCoverOffset(thrown.coverer, at: 5 + B.stealCoverCarry + 0.1))
            // The stealer trots on from where they were, never back to the bag.
            let floor = try XCTUnwrap(phone.stealTrotFloor(start: 1))
            XCTAssertEqual(floor, B.stealSpot(going, base: 1, at: swing.time).s, accuracy: 1e-9)
            XCTAssertGreaterThan(floor, B.stealFrom(base: 1), "they were on their way")
            XCTAssertNil(phone.stealTrotFloor(start: 0), "the batter wasn't stealing")
            XCTAssertNil(phone.stealTrotFloor(start: 2))
            return
        }
        XCTFail("no home run found")
    }
}
