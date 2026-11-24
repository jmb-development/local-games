import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// The fielding side after the Nov 23 evening playtest: throws end in the glove of the fielder covering the bag;
/// a throw is chosen first and timed second, one thing at a time; the computer picks a loose ball up and throws
/// briskly, keeps the play going after the first throw and traps a runner caught between bags; runners turn round
/// to run back; and a runner's lead is a couple of steps.
final class BaseballDefenseTests: XCTestCase {
    typealias B = Baseball

    // MARK: Helpers

    /// A live play at play-clock `now`: `bases` on at the pitch, a grounder fielded by `fielder` at `spot` at
    /// `glove` seconds, its throw choice open for the fielding side's player (a computer when `computerFields`).
    private func livePlay(bases: Int, fielder: Int = 4, spot: Vec2 = Vec2(-9, 31), glove: Double = 1.0,
                          now: Double, computerFields: Bool) -> (state: B.State, thrower: PlayerID, sim: Table) {
        var sim = Table(playerCount: 2, seed: 5)
        var state = B.initialState(players: sim.players, seed: 5, chase: true, running: true, flight: true)
        state.half = 0
        let thrower = state.teams[1][0]
        state.bots = computerFields ? Set(state.teams[1]) : []
        state.bases = bases
        state.outs = 0
        state.phase = .play
        state.phaseStep = 0
        state.step = Int((now / B.dt).rounded())
        var run = B.contactRun(bases: bases, hold: nil)
        run.ballFielder = fielder
        state.run = run
        let chance = B.FieldChance(fielder: fielder, x: spot.x, y: spot.y, time: glove, window: 0.3, hang: 0,
                                   dive: false)
        state.chance = chance
        state.ifFielded = B.HitRecord(kind: .groundOut, speed: 40, launch: -5, spray: -15, hang: 0, distance: 0,
                                      fielder: fielder, fieldX: spot.x, fieldY: spot.y, fieldTime: glove,
                                      runners: [1, bases & 1 != 0 ? 2 : -1, -1, -1], runs: 0)
        state.throwChoice = B.ThrowChoice(targets: [1], auto: 1, opens: glove + 0.33, window: B.liveThrowWindow,
                                          thrower: thrower)
        sim.overrideState(state)
        return (state, thrower, sim)
    }

    private func tick(_ sim: inout Table, until t: Double) throws {
        while B.phaseElapsed(sim.state) < t - 1e-9, sim.state.phase == .play { try sim.tick(B.dt) }
    }

    // MARK: 1. The throw ends in the cover's glove

    /// A live throw's arc ends in the glove of the fielder covering the bag, reached out toward the throw a step off
    /// the bag, never on the bag's middle; the scene is told to pull it into that fielder's mitt from late in the
    /// flight until the next throw; and the cover is on the bag (or met on the way and led) when it gets there.
    func testAThrowEndsInTheCoversGlove() throws {
        for (base, fielder, spot) in [(1, 4, Vec2(-9, 31)), (2, 5, Vec2(-22, 20)), (3, 3, Vec2(9, 33)),
                                      (2, 7, Vec2(0, 70))] {
            // (A person's throw the host makes for them: an ordinary good one, never a rolled wild one.)
            var (state, _, _) = livePlay(bases: 0b111, fielder: fielder, spot: spot, now: 1.4, computerFields: false)
            _ = B.resolveLiveThrow(&state, to: base, at: 1.4)
            let hit = try XCTUnwrap(state.hit)
            let plan = try XCTUnwrap(B.throwTimeline(hit))
            let covers = try XCTUnwrap(state.run?.covers)
            let cover = try XCTUnwrap(covers.cover(base)?.fielder)
            let landed = B.ballInPlay(hit, covers: covers, at: plan.arrive).position
            let body = B.fielderPosition(cover, hit: hit, covers: covers, at: plan.arrive)
            XCTAssertEqual((landed - body).length, B.gloveReach, accuracy: 0.05,
                           "into the glove of the fielder covering \(base), reached out")
            XCTAssertEqual(B.ballInPlay(hit, covers: covers, at: plan.arrive).height, B.gloveHeight, accuracy: 1e-9,
                           "up in the glove, not down on the base marker (\(base))")
            let toward = (plan.from - body).normalized
            XCTAssertGreaterThan(((landed - body).normalized).dot(toward), 0.9, "reached toward the throw")
            // On the bag when it is caught there (the call), having led a cover still on the way.
            let onBag = B.fielderPosition(cover, hit: hit, covers: covers, at: plan.caught)
            XCTAssertLessThan((onBag - B.coverSpot(base)).length, 0.05, "on the bag with it (\(base))")
            // The glove the scene pulls the ball into: nobody's in the hand, the cover's at the catch and after.
            XCTAssertNil(B.throwGlove(hit, covers: covers, at: plan.start + 0.02))
            let caught = try XCTUnwrap(B.throwGlove(hit, covers: covers, at: plan.arrive))
            XCTAssertEqual(caught.fielder, cover)
            XCTAssertEqual(caught.weight, 1, accuracy: 1e-9)
            XCTAssertEqual(B.throwGlove(hit, covers: covers, at: plan.caught + 0.5)?.weight, 1)
        }
    }

    /// On a tag play the cover catches it, then reaches and sweeps the tag down: the sweep lands after the ball is
    /// in the glove on the bag, never before.
    func testTheTagSweepsAfterTheCatch() throws {
        var (state, _, _) = livePlay(bases: 0, fielder: 7, spot: Vec2(0, 70), now: 2.0, computerFields: false)
        var run = try XCTUnwrap(state.run)
        // The batter rounding first and sent for second, well short when the throw gets there.
        run.runners[0] = B.LiveRunner(start: 0, s: 1.2, at: 2.0, target: 2, touched: 1)
        state.run = run
        _ = B.resolveLiveThrow(&state, to: 2, at: 2.0)
        let hit = try XCTUnwrap(state.hit)
        let plan = try XCTUnwrap(B.throwTimeline(hit))
        run = try XCTUnwrap(state.run)
        run.events = [B.RunEvent(start: 0, base: 2, out: true, at: plan.caught, tag: true)]
        let cover = try XCTUnwrap(run.covers?.cover(2)?.fielder)
        let atCatch = B.bagWork(cover, run: run, hit: hit, at: plan.caught)?.tag ?? 0
        let swept = B.bagWork(cover, run: run, hit: hit, at: plan.caught + B.tagReach)?.tag ?? 0
        XCTAssertLessThan(atCatch, 0.05, "the glove isn't down yet as the ball arrives")
        XCTAssertEqual(swept, 1, accuracy: 1e-9, "then the tag goes on")
    }

    // MARK: 2. A tap on a base throws (no timing check, Nov 24)

    /// A person's tap on the pad is the throw: one message, thrown at once (the ball leaves on the tap, after the
    /// glove to hand), and a good throw whenever the tap comes: never slow, never wild, on either level. No meter
    /// comes up and the host never waits for a second press.
    func testATapOnABaseThrowsAtOnceAndWell() throws {
        for difficulty in [SpoonBallDifficulty.easy, .pro] {
            for delay in [0.0, 0.3, 0.9] {
                var (_, thrower, sim) = livePlay(bases: 0, now: 1.4, computerFields: false)
                sim.state.difficulty = difficulty
                let choice = try XCTUnwrap(sim.state.throwChoice)
                let chance = try XCTUnwrap(sim.state.chance)
                let tapAt = max(B.phaseElapsed(sim.state), choice.opens) + delay
                try tick(&sim, until: tapAt)
                let phone = BaseballClient(me: thrower)
                phone.receive(B.publicView(sim.state), at: 100)
                var action: B.Action?
                for k in 0..<12 where action == nil {
                    let now = 100 + BaseballClient.throwAfterChoice + Double(k) * 0.3
                    action = phone.pressThrowPad(1, at: now, touchBegan: now)
                }
                guard case let .throwTo(attempt)? = action else { return XCTFail("the pad throws (\(difficulty))") }
                XCTAssertEqual(attempt.base, 1)
                let sent = B.phaseElapsed(sim.state)
                try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: 1, time: sent)), as: thrower)
                let hit = try XCTUnwrap(sim.state.hit)
                XCTAssertEqual(hit.throwTo, 1, "thrown on the tap (\(difficulty), \(delay))")
                XCTAssertNil(hit.throwGrade, "a good throw (\(difficulty), \(delay))")
                XCTAssertNil(hit.slow)
                XCTAssertNil(hit.wide)
                let leaves = try XCTUnwrap(hit.throwAt)
                XCTAssertEqual(leaves, max(sent + B.tapRelease, chance.time + B.throwRelease), accuracy: 0.011,
                               "leaves on the tap, never held")
            }
        }
    }

    // MARK: 3. The computer collects the ball and throws briskly

    /// A computer side's loose ball is picked up within 0.8 s of the miss, and an infielder's throw is away within
    /// 1.7 s of it (it was 1.9 s, and 2.8 s to the throw).
    func testTheComputerPicksUpAndThrowsBriskly() {
        XCTAssertLessThanOrEqual(B.computerFumbleRecover, 0.8)
        XCTAssertGreaterThanOrEqual(B.computerFumbleRecover, 0.6)
        let chance = B.FieldChance(fielder: 4, x: -9, y: 31, time: 1.0, window: 0.3, hang: 0, dive: false)
        var hit = B.HitRecord(kind: .single, speed: 40, launch: -5, spray: -15, hang: 0, distance: 0, fielder: 4,
                              fieldX: -9.5, fieldY: 31.5, fieldTime: 1.2, runners: [1, -1, -1, -1], runs: 0)
        hit.chance = chance
        hit.fielded = false
        let pickup = B.livePickup(hit)
        XCTAssertLessThanOrEqual(pickup - chance.time, 0.8, "picked up")
        let spot = B.FieldChance(fielder: 4, x: hit.fieldX, y: hit.fieldY, time: pickup, window: 0, hang: 0, dive: false)
        // (The grip on it stays 0.6 s, `regrip`: shorter lit the bases before the camera had pulled out from under
        // the throw pad, `BaseballFollowCameraTests` seed 604.)
        XCTAssertLessThanOrEqual(B.liveRelease(spot) - chance.time, 1.7, "and thrown")
    }

    // MARK: 4. The computer keeps the play going

    /// After the first throw and the throw on, the computer still throws at a runner it can get (a runner from
    /// second going for third): a third throw, from the bag the ball is on.
    func testTheComputerKeepsThePlayGoingAfterTheThrowOn() throws {
        var (state, _, _) = livePlay(bases: 0b011, now: 1.4, computerFields: true)
        _ = B.resolveLiveThrow(&state, to: 2, at: 1.4)
        var run = try XCTUnwrap(state.run)
        var hit = try XCTUnwrap(state.hit)
        let first = try XCTUnwrap(B.throwTimeline(hit))
        hit.relayTo = 1
        hit.relayAt = first.caught + 0.5
        hit.relayFlight = 0.7
        state.hit = hit
        let relay = try XCTUnwrap(B.throwTimeline(hit).flatMap { $0.relayCaught })
        run.throwsMade = 2
        run.judged = 2
        let now = relay + B.quickTurn + 0.05
        // Everyone settled: the batter on first, the runner from first out at second; the runner from second off
        // for third, half way there.
        for i in run.runners.indices {
            switch run.runners[i].start {
            case 0: run.runners[i] = B.LiveRunner(start: 0, s: 1, at: relay, target: 1, touched: 1)
            case 1:
                run.runners[i] = B.LiveRunner(start: 1, s: 1.7, at: first.caught, target: 2, touched: 1)
                run.runners[i].out = first.caught
            default: run.runners[i] = B.LiveRunner(start: 2, s: 2.45, at: now, target: 3, touched: 2)
            }
        }
        state.run = run
        state.step = Int((now / B.dt).rounded(.up))
        _ = B.stepLive(&state)
        let after = try XCTUnwrap(state.hit)
        XCTAssertEqual(after.onward?.first?.to, 3, "a third throw, to third")
        XCTAssertFalse(try XCTUnwrap(state.run).ballIn, "the play can still go on")
        let plan = try XCTUnwrap(B.throwTimeline(after))
        XCTAssertEqual(plan.legs.count, 3)
        XCTAssertEqual(plan.legs[2].fromBase, 1, "from the bag the ball was on")
    }

    /// A computer runner reads a wild throw: the ball is loose for `wideRecover`, so the next base is there to be
    /// taken; and a runner may still be sent on after the throw on (the ball is no longer in after two throws).
    func testARunnerCanGoOnAfterAWildOrALaterThrow() throws {
        var (state, _, _) = livePlay(bases: 0, now: 1.4, computerFields: true)
        _ = B.resolveLiveThrow(&state, to: 1, at: 1.4)
        let good = try XCTUnwrap(state.hit)
        var wild = good
        wild.wide = true
        let run = try XCTUnwrap(state.run)
        let t = 2.0
        let calm = try XCTUnwrap(B.liveBall(chance: nil, choice: nil, hit: good, run: run, at: t))
        let loose = try XCTUnwrap(B.liveBall(chance: nil, choice: nil, hit: wild, run: run, at: t))
        XCTAssertEqual(loose.leaves - calm.leaves, B.wideRecover, accuracy: 1e-6, "the ball is loose")
        var later = run
        later.throwsMade = 2
        XCTAssertFalse(later.ballIn, "two throws no longer end the play")
    }

    // MARK: 5. Trapped between bags

    /// A person's runner who rounded first and went back is beaten back there by the throw, well short: they are
    /// caught in a rundown (the fielders run at them and throw it about), not just tagged or left alone.
    func testARunnerCaughtGoingBackIsTrappedInARundown() throws {
        var (state, _, _) = livePlay(bases: 0, fielder: 3, spot: Vec2(10, 30), now: 3.0, computerFields: false)
        var run = try XCTUnwrap(state.run)
        // Rounded first, sent for second, and back again: well short of first when the throw gets there.
        run.runners[0] = B.LiveRunner(start: 0, s: 1.6, at: 3.0, target: 1, touched: 1)
        run.autoOn = nil
        state.run = run
        _ = B.resolveLiveThrow(&state, to: 1, at: 3.0)
        let hit = try XCTUnwrap(state.hit)
        let plan = try XCTUnwrap(B.throwTimeline(hit))
        run = try XCTUnwrap(state.run)
        B.judgeArrival(&run, base: 1, at: plan.caught, hit: hit)
        let rd = try XCTUnwrap(run.rundown, "a rundown")
        XCTAssertEqual(rd.low, 1)
        XCTAssertEqual(rd.holder, 1, "the ball is at first, the end they were going back to")
        let r = try XCTUnwrap(run.runners.first { $0.start == 0 })
        XCTAssertNil(r.out, "not out on the spot")
        XCTAssertEqual(r.target, 2, "they turn for second")
        // The fielder with the ball runs at them.
        let holder = rd.raw(1, at: plan.caught + 1)
        XCTAssertGreaterThan(holder, 1.05, "chased off the bag")
    }

    // MARK: 6. Runners turn round

    /// A runner going back faces the bag they run to (in a rundown too), not the next base; going on, standing on
    /// a lead or barely moving, they face ahead.
    func testARunnerFacesTheWayTheyRun() {
        for s in [1.5, 2.3, 3.6] {
            let back = B.basePath(floor(s)) - B.basePath(s)
            let on = B.basePath(ceil(s)) - B.basePath(s)
            XCTAssertGreaterThan(B.runnerFacing(s: s, pace: -0.45).dot(back.normalized), 0.99, "back at \(s)")
            XCTAssertGreaterThan(B.runnerFacing(s: s, pace: 0.45).dot(on.normalized), 0.99, "on at \(s)")
            XCTAssertGreaterThan(B.runnerFacing(s: s, pace: -0.05).dot(on.normalized), 0.99, "a shuffle faces ahead")
        }
    }

    // MARK: 7. The lead

    /// A runner stands a few toy steps off the bag before the pitch (it was a quarter of the way, 6.75 field units),
    /// shuffles out a little with the pitch, and leans out a bit more to steal; steals race as before.
    func testTheLeadIsACoupleOfSteps() {
        for base in 1...3 {
            let standing = B.standingLead(base: base) * B.baseDistance
            XCTAssertLessThanOrEqual(standing, 0.65 * 6.75, "well short of the old quarter-base lead at \(base)")
            XCTAssertGreaterThan(B.stealFrom(base: base) - Double(base), B.standingLead(base: base), "more to steal")
            XCTAssertGreaterThan(standing, 1)
            XCTAssertLessThan(B.leadOff(base: base), 0.25)
            XCTAssertEqual(B.pitchLead(base: base, pitchTime: nil, plateTime: 2), B.standingLead(base: base))
            XCTAssertEqual(B.pitchLead(base: base, pitchTime: B.windup, plateTime: 2), B.standingLead(base: base),
                           accuracy: 1e-9)
            XCTAssertEqual(B.pitchLead(base: base, pitchTime: 2, plateTime: 2), B.leadOff(base: base), accuracy: 1e-9)
            XCTAssertGreaterThan(B.stealFrom(base: base) - Double(base), B.leadOff(base: base) - 1e-9,
                                 "a bit more on a steal")
        }
        // The steal race is unchanged: the getaway is quicker by what the shorter lean adds.
        let steal = B.Steal(pitch: 1, runners: 0b10, time: 0.2)
        let before = B.stealStart(steal) + 0.77 + (2 - 1.25) / B.runnerSpeed   // the old race, from a 0.25 lean
        XCTAssertEqual(B.stealArrive(steal, base: 1), before, accuracy: 1e-9)
        // The first baseman holds a runner on at the bag (second open), and is at his spot as the pitch arrives.
        XCTAssertLessThan((B.holdSpot - B.basePosition(1)).length, 1.2, "on the bag")
        XCTAssertEqual(B.fielderBeforePlay(2, bases: 0b001, pitchTime: nil, plateTime: nil), B.holdSpot)
        XCTAssertEqual(B.fielderBeforePlay(2, bases: 0b001, pitchTime: 2, plateTime: 2), B.fielderHomes[2])
        XCTAssertEqual(B.fielderBeforePlay(2, bases: 0b011, pitchTime: nil, plateTime: nil), B.fielderHomes[2],
                       "second taken: nobody to hold")
        XCTAssertLessThanOrEqual(B.standingLead(base: 1) * B.baseDistance, 2.7, "a couple of steps at first")
        // Drawn before the pitch: at the standing lead.
        var players = [PlayerInfo].sample(2)
        players[0].isBot = false
        var state = B.initialState(players: players, seed: 1, chase: true, running: true, flight: true)
        state.bases = 0b001
        state.phase = .aim
        let phone = BaseballClient(me: players[0].id)
        phone.receive(B.publicView(state), at: 10)
        let drawn = phone.drawnRunners(at: 10.2)
        XCTAssertEqual(drawn.first { $0.start == 1 }?.s ?? 0, 1 + B.standingLead(base: 1), accuracy: 1e-9)
    }
}
