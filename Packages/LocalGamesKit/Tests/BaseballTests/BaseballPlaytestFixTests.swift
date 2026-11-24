import XCTest
import GameCore
@testable import Baseball

/// The fielding and running rules John's playtest of Nov 21 asked for: the throw on from a bag (a person's own pick,
/// and a quick one at a runner going on), a fielder running the ball onto a near bag, no throw with nobody to get,
/// a quick pick-up after a bobble, a Back onto a bag only just rounded, auto base running, and the throw down on a
/// steal.
final class BaseballPlaytestFixTests: XCTestCase {
    typealias B = Baseball

    private func soloMatch(seed: UInt64 = 11) -> (state: B.State, me: PlayerID, bot: PlayerID) {
        var players = [PlayerInfo].sample(2)
        players[1].isBot = true
        let state = B.initialState(players: players, seed: seed, chase: true, running: true, flight: true)
        return (state, players[0].id, players[1].id)
    }

    private func tick(_ state: inout B.State, until done: (B.State) -> Bool, limit: Int = 900) throws {
        var steps = 0
        while !done(state), steps < limit {
            _ = try B.reduce(&state, .tick(elapsed: B.dt))
            steps += 1
        }
    }

    /// Fielding a scripted ball with `runners` on: the state once the chance is open (I run the fielder).
    private func fielding(_ ball: SpoonBallPractice.Ball, runners: Int, outs: Int = 0)
        throws -> (state: B.State, me: PlayerID) {
        var (state, me, _) = soloMatch()
        SpoonBallPractice.request(SpoonBallPractice(role: .field, ball: ball, outs: outs, runners: runners, balls: 0,
                                                    strikes: 0), for: me)
        try tick(&state) { $0.phase == .play && $0.chance != nil }
        XCTAssertEqual(state.phase, .play)
        return (state, me)
    }

    // MARK: The double play a person turns

    /// John in Practice: a grounder to third with runners on first and second, he threw to second and then had no
    /// way to throw on to first. Now the pick opens again for the fielder on the bag (on his phone, the bag the ball
    /// is on idle), and a pick of first on it turns two on an ordinary batter.
    func testAPersonTurnsTwoFromThird() throws {
        var (state, me) = try fielding(.grounderThird, runners: 0b011)
        let chance = try XCTUnwrap(state.chance)
        XCTAssertEqual(chance.fielder, 5)
        try tick(&state) { B.phaseElapsed($0) >= chance.time }
        _ = try B.reduce(&state, .action(.field(B.CatchAttempt(pitch: state.pitchNumber, time: chance.time)), from: me))
        let choice = try XCTUnwrap(state.throwChoice)
        XCTAssertEqual(choice.thrower, me)
        try tick(&state) { B.phaseElapsed($0) >= choice.opens }
        _ = try B.reduce(&state, .action(.throwTo(B.ThrowAttempt(pitch: state.pitchNumber, base: 2,
                                                                 time: B.phaseElapsed(state))), from: me))
        XCTAssertEqual(state.hit?.throwTo, 2)
        XCTAssertNil(state.throwChoice)
        // Caught at second (the runner from first forced out there): the pick is mine again, for the throw on.
        try tick(&state) { $0.run?.relayPick != nil || $0.run?.done != nil }
        let relay = try XCTUnwrap(state.run?.relayPick, "the pick opens again for the fielder on the bag")
        XCTAssertEqual(relay.thrower, me)
        XCTAssertNil(state.chance)
        let view = B.publicView(state)
        XCTAssertEqual(B.relayPickBase(view), 2, "the view says where the ball is, for the camera and the pad")
        XCTAssertNil(view.throwChoice, "not the first throw's pick: the camera frames this only if it means to")
        XCTAssertEqual(B.openPick(view), relay)
        XCTAssertTrue(relay.targets.contains(1), "first is lit: the batter is still on the way")
        XCTAssertTrue(relay.targets.contains(relay.auto), "the star is a throw that gets someone")
        let phone = BaseballClient(me: me)
        phone.receive(view, at: 0)
        XCTAssertTrue(phone.showsThrowPad)
        XCTAssertEqual(phone.throwPadLook(2, at: 10), .idle, "not to the bag the ball is on")
        XCTAssertEqual(phone.recommendedThrow, relay.auto)
        // A tap on first at once.
        _ = try B.reduce(&state, .action(.throwTo(B.ThrowAttempt(pitch: state.pitchNumber, base: 1,
                                                                 time: B.phaseElapsed(state))), from: me))
        XCTAssertEqual(state.hit?.relayTo, 1)
        let plan = try XCTUnwrap(state.hit.flatMap(B.throwTimeline))
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(plan.relayStart), plan.caught + B.personTurn - 0.011,
                                    "the pivot on the bag")
        try tick(&state) { $0.run?.done != nil }
        let outs = state.run?.runners.filter { $0.out != nil }.map(\.start).sorted()
        XCTAssertEqual(outs, [0, 1], "the runner from first at second, the batter at first: two")
        XCTAssertEqual(state.hit?.kind, .doublePlay)
    }

    /// No pick for a computer's throw: its own throw on, as before.
    func testAComputerThrowGetsNoPick() throws {
        var (state, _) = try fielding(.grounderThird, runners: 0b011)
        state.bots.formUnion(state.teams[1 - state.half])
        var sawRelayPick = false
        try tick(&state) { s in
            if s.run?.relayPick != nil { sawRelayPick = true }
            return s.run?.done != nil
        }
        XCTAssertFalse(sawRelayPick)
    }

    // MARK: A quick throw at a runner going on

    /// The throw on at a runner trying for an extra base (a tag play) goes after `quickTurn`, not the double play's
    /// full pivot, and the runner judges against it.
    func testTheThrowOnAtARunnerGoingOnIsQuick() {
        XCTAssertLessThan(B.quickTurn, B.relayTurn(realFlight: true))
        XCTAssertLessThanOrEqual(B.personTurn, B.quickTurn)
        var run = B.contactRun(bases: 0, hold: nil)
        run.ballFielder = 0
        // The batter rounding first for second: not forced there.
        XCTAssertFalse(B.forcedAt(run, base: 2))
        XCTAssertTrue(B.forcedAt(run, base: 1), "the batter is forced to first")
    }

    // MARK: Running it onto the bag

    /// A first baseman fielding a grounder a few steps off the bag runs it there rather than lob it to the pitcher
    /// still running over: on the bag well before the pitcher would be, drawn carrying it, no throw pose.
    func testTheFirstBasemanTakesItUnassisted() throws {
        var state = B.initialState(players: [PlayerInfo].sample(2), seed: 3, chase: true, running: true, flight: true)
        state.phase = .play
        state.bases = 0
        let chance = B.FieldChance(fielder: 2, x: 17, y: 20, time: 0.6, window: 0.5, hang: 0, dive: false)
        state.chance = chance
        state.ifFielded = B.HitRecord(kind: .groundOut, speed: 40, launch: -5, spray: 30, hang: 0, distance: 25,
                                      fielder: 2, fieldX: 17, fieldY: 20, fieldTime: 0.6, runners: [0, -1, -1, -1],
                                      runs: 0)
        var run = B.contactRun(bases: 0, hold: nil)
        run.ballFielder = 2
        state.run = run
        state.step = state.phaseStep + Int((B.liveRelease(chance) + 0.01) * B.stepRate)
        state.throwChoice = B.ThrowChoice(targets: [1], auto: 1, opens: 0.85, window: B.liveThrowWindow,
                                          thrower: state.players[0])
        _ = B.resolveLiveThrow(&state, to: 1, at: B.liveRelease(chance))
        let hit = try XCTUnwrap(state.hit)
        XCTAssertEqual(hit.carried, true)
        let plan = try XCTUnwrap(B.throwTimeline(hit))
        let pitcherOn = try XCTUnwrap(run.covers?.onBag(1))
        XCTAssertLessThan(plan.caught, pitcherOn - 1, "on the bag long before the pitcher")
        XCTAssertLessThan(plan.caught, B.runnerToFirst, "and before the batter")
        let covers = try XCTUnwrap(run.covers)
        let mid = (plan.start + plan.arrive) / 2
        let ball = B.ballInPlay(hit, covers: covers, at: mid)
        let fielder = B.fielderPosition(2, hit: hit, covers: covers, at: mid)
        XCTAssertLessThan((ball.position - fielder).length, 1e-6, "in the glove as they run")
        XCTAssertNil(B.throwPose(2, hit: hit, covers: covers, at: mid), "no throw")
        XCTAssertLessThan((B.fielderPosition(2, hit: hit, covers: covers, at: plan.arrive + 0.1)
                           - B.coverSpot(1)).length, 1e-6)
        // The pick counts the run: first is where an out is.
        XCTAssertEqual(B.bestLiveThrow(run, from: chance.point, leaves: B.liveRelease(chance), fielder: 2), 1)
    }

    // MARK: Nobody to get

    /// A fly caught with the bases empty: no pad, no throw, and the play is over soon after the catch (it was a
    /// pointless throw to second and the tag-up's whole beat).
    func testAFlyCaughtWithTheBasesEmptyEndsWithoutAThrow() throws {
        var (state, me) = try fielding(.deepFly, runners: 0)
        let chance = try XCTUnwrap(state.chance)
        try tick(&state) { B.phaseElapsed($0) >= chance.time }
        _ = try B.reduce(&state, .action(.field(B.CatchAttempt(pitch: state.pitchNumber, time: chance.time)), from: me))
        XCTAssertNotNil(state.throwChoice)
        let phone = BaseballClient(me: me)
        phone.receive(B.publicView(state), at: 0)
        XCTAssertFalse(phone.showsThrowPad)
        try tick(&state) { $0.run?.done != nil }
        XCTAssertNil(state.hit?.throwTo, "no throw")
        let done = try XCTUnwrap(state.run?.done)
        XCTAssertLessThan(done - chance.time, B.tagUpBeat, "over promptly")
    }

    // MARK: A bobble

    /// A bobbled ball is picked up in a beat (the bend and the pick-up), not left lying for two and a half seconds.
    func testABobbleIsPickedUpInABeat() {
        XCTAssertLessThanOrEqual(B.fumbleRecover, B.computerFumbleRecover)
        XCTAssertLessThan(B.fumbleRecover, 2.5, "it was 2.5 s")
        let chance = B.FieldChance(fielder: 0, x: 0, y: 21, time: 0.65, window: 0.26, hang: 0, dive: false)
        var hit = B.HitRecord(kind: .single, speed: 40, launch: -12, spray: 0, hang: 0, distance: 21, fielder: 0,
                              fieldX: 0.5, fieldY: 21.5, fieldTime: 0.9, runners: [1, -1, -1, -1], runs: 0)
        hit.chance = chance
        hit.fielded = false
        XCTAssertEqual(B.livePickup(hit), chance.time + B.computerFumbleRecover, accuracy: 1e-9, "a computer scrambles")
        XCTAssertLessThan(B.computerFumbleRecover, 2.5)
        hit.quickPickup = true
        XCTAssertEqual(B.livePickup(hit), chance.time + B.fumbleRecover, accuracy: 1e-9, "a person's side: a beat")
        XCTAssertNotNil(B.bobble(hit))
        var run = B.contactRun(bases: 0, hold: nil)
        run.done = 4
        hit.runners = [2, -1, -1, -1]
        hit.kind = .double
        XCTAssertEqual(B.playWords(hit, run: run)?.title, "Bobbled!", "not a double")
    }

    /// A base taken on a throw is said as that, and not counted in the hit.
    func testABaseTakenOnTheThrowIsSaidSo() {
        XCTAssertEqual(B.liveKind(.double, ends: [1, -1, -1, -1], caught: false), .single)
        var run = B.contactRun(bases: 0, hold: nil)
        run.done = 5
        run.batterBase = 1
        let hit = B.HitRecord(kind: .single, speed: 40, launch: 10, spray: 0, hang: 1, distance: 60, fielder: 7,
                              fieldX: 0, fieldY: 60, fieldTime: 2, runners: [2, -1, -1, -1], runs: 0)
        let words = B.playWords(hit, run: run)
        XCTAssertEqual(words?.title, "Single")
        XCTAssertEqual(words?.sub, "To \(B.baseName(2)) on the throw")
    }

    // MARK: Back onto a bag only just rounded

    /// Safe at second, rounding it for third, then Back: they are on the bag again at once, never tagged out on the
    /// way back by a throw they had beaten. Nobody is called safe at a bag they are rounding.
    func testBackOntoABagJustRoundedIsSafe() throws {
        var run = B.contactRun(bases: 0, hold: nil)
        run.ballFielder = 6
        // The batter touched second and is rounding it for third.
        var r = run.runners[0]
        r.s = 2
        r.at = 5.5
        r.touched = 2
        r.target = 3
        r.pace = nil
        r.depart = nil
        run.runners[0] = r
        let t = 5.5 + 0.25 / B.runnerSpeed
        let back = try XCTUnwrap(B.steered(run, 0, go: false, to: nil, at: t))
        XCTAssertEqual(back.target, 2)
        XCTAssertEqual(back.s, 2, accuracy: 1e-9, "back on the bag now")
        XCTAssertTrue(back.onBag(at: t))
        // Further past: they have to run back.
        let far = 5.5 + 0.6 / B.runnerSpeed
        let longWay = try XCTUnwrap(B.steered(run, 0, go: false, to: nil, at: far))
        XCTAssertGreaterThan(longWay.s, 2.5)
    }

    // MARK: Auto base running

    /// A person's runners run themselves: on a clean hit deep in the gap the batter goes on for second with nobody
    /// pressing anything; a Run or Back for them takes them off auto for the rest of the play.
    func testAutoRunnersTakeTheExtraBaseAndATapOverrides() throws {
        var players = [PlayerInfo].sample(2)
        players[1].isBot = true
        var state = B.initialState(players: players, seed: 5)
        state.realFlightOn = true
        state.chaseOn = true
        XCTAssertTrue(state.autoRunOn, "on by default")
        let me = players[0].id
        // I bat (the person's side bats first in a 1-v-1 against the computer? make sure).
        if state.batter != me {
            state.half = state.teams.firstIndex { $0.contains(me) } ?? 0
            state.batter = me
            state.pitcher = players[1].id
            state.fieldBy = B.chooseFieldBy(state)
        }
        SpoonBallPractice.request(SpoonBallPractice(role: .bat, ball: .gapLeft, outs: 0, runners: 0, balls: 0,
                                                    strikes: 0), for: me)
        try tick(&state) { $0.practiceBall != nil }
        _ = try B.reduce(&state, .action(.pitch(.init(kind: .simmer, x: 0, y: 0, accuracy: 1)), from: players[1].id))
        try tick(&state) { $0.phase == .play }
        let run = try XCTUnwrap(state.run)
        XCTAssertEqual(run.by, me)
        XCTAssertEqual(run.autoOn, true)
        XCTAssertTrue(run.onAuto(0))
        try tick(&state) { s in (s.run?.runners.first { $0.start == 0 }?.goal ?? 0) >= 2 || s.run?.done != nil }
        XCTAssertGreaterThanOrEqual(state.run?.runners.first { $0.start == 0 }?.goal ?? 0, 2,
                                    "the batter goes on for second by themselves")
        // A Back for the batter: off auto for the rest of the play.
        let n = state.pitchNumber
        _ = try? B.reduce(&state, .action(.run(B.RunCall(pitch: n, seq: 1, runner: 0, go: false,
                                                          time: B.phaseElapsed(state))), from: me))
        XCTAssertFalse(state.run?.onAuto(0) ?? true)
    }

    // MARK: Defending a steal

    /// The throw down leaves on the tap: a tap as the catcher gets the ball is the quickest throw there is (and
    /// beats the computer's average), and a later tap's throw leaves just that much later (no timing window to hit).
    func testTheThrowDownLeavesOnTheTap() {
        XCTAssertEqual(B.stealTapRelease(after: 0), B.stealTapBest)
        XCTAssertLessThan(B.stealTapBest, B.stealThrowRelease, "a quick tap beats the computer's average")
        for after in [0.05, 0.2, 0.4] {
            XCTAssertEqual(B.stealTapRelease(after: after) - B.stealTapRelease(after: 0), after, accuracy: 1e-9)
        }
    }

    /// A person fielding against a steal: the steal names them, one tap on Throw! sets the release, and the race is
    /// run with it; with no tap the throw goes by itself.
    func testAPersonThrowsDownOnASteal() throws {
        var players = [PlayerInfo].sample(2)
        players[1].isBot = true
        var state = B.initialState(players: players, seed: 21, chase: true, running: true, flight: true)
        let me = players[0].id, bot = players[1].id
        // I field: the computer bats with a runner on first.
        if state.pitcher != me {
            state.half = state.teams.firstIndex { $0.contains(bot) } ?? 1
            state.batter = bot
            state.pitcher = me
            state.fieldBy = B.chooseFieldBy(state)
        }
        state.bases = 0b001
        _ = try B.reduce(&state, .action(.pitch(.init(kind: .simmer, x: 1.6, y: 1.6, accuracy: 1)), from: me))
        let pitch = try XCTUnwrap(state.pitch)
        B.startSteal(&state, runners: 1 << 1, pitch: pitch.number, at: 0.1)
        XCTAssertEqual(state.steal?.catcher, me)
        let phone = BaseballClient(me: me)
        phone.receive(B.publicView(state), at: 0)
        XCTAssertTrue(phone.stealThrowIsMine)
        XCTAssertTrue(phone.stealIsOn)
        XCTAssertNil(phone.throwOnSteal(at: 0.2), "not yet: the ball is still on its way")
        XCTAssertFalse(phone.stealThrowLive(at: pitch.plateTime - 0.05), "lit only once the catcher has it")
        try tick(&state) { B.phaseElapsed($0) >= pitch.plateTime }
        let tap = pitch.plateTime
        XCTAssertTrue(phone.stealThrowLive(at: tap))
        let action = try XCTUnwrap(phone.throwOnSteal(at: tap))
        XCTAssertFalse(phone.stealThrowIsMine, "one tap")
        _ = try B.reduce(&state, .action(action, from: me))
        XCTAssertEqual(state.steal?.release ?? 0, B.stealTapBest, accuracy: 1e-9)
        XCTAssertEqual(state.steal?.tap ?? 0, tap, accuracy: 0.002)
        try tick(&state) { $0.steal?.ends != nil || $0.phase != .pitch }
        let steal = try XCTUnwrap(state.steal)
        let outAt = try XCTUnwrap(steal.outAt)
        XCTAssertEqual(outAt, pitch.plateTime + B.stealTapBest + B.stealThrowFlight(to: 2), accuracy: 0.002,
                       "the race run with my release")
    }
}
