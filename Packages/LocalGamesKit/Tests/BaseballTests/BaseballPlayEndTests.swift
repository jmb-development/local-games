import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// From John's playtest of Nov 21 (the evening match): no throw to an empty base after a bobble, the play over
/// promptly once nobody can go anywhere, a shorter home run, the put-out runner fading rather than vanishing, a
/// double whose batter is then thrown out still called a double, a beat for the third out, and the play line's
/// words (a fielder taking the bag himself, no dive on a ball hit right at him).
final class BaseballPlayEndTests: XCTestCase {
    typealias B = Baseball

    private func tick(_ state: inout B.State, until done: (B.State) -> Bool, limit: Int = 900) throws {
        var steps = 0
        while !done(state), steps < limit {
            _ = try B.reduce(&state, .tick(elapsed: B.dt))
            steps += 1
        }
    }

    /// A loose ball picked up at `spot` (`at` play seconds) with the batter still on his way to first and too far
    /// along for any throw to get him, as in plays #15 and #18 (a shortstop's bobble).
    private func pickedUp(at spot: Vec2, time t: Double, thrower: Int = 0)
        -> (state: B.State, players: [PlayerInfo], chance: B.FieldChance) {
        var players = [PlayerInfo].sample(2)
        players[1].isBot = true
        var state = B.initialState(players: players, seed: 3, chase: true, running: true, flight: true)
        state.phase = .play
        state.bases = 0
        state.phaseSteps = Int(B.liveLongest * B.stepRate)
        let chance = B.FieldChance(fielder: 4, x: spot.x, y: spot.y, time: t, window: 0, hang: 0, dive: false)
        state.ifFielded = B.HitRecord(kind: .single, speed: 40, launch: -5, spray: -20, hang: 0, distance: 30,
                                      fielder: 4, fieldX: spot.x, fieldY: spot.y, fieldTime: t,
                                      runners: [1, -1, -1, -1], runs: 0)
        var run = B.contactRun(bases: 0, hold: nil)
        run.ballFielder = 4
        state.run = run
        state.step = state.phaseStep + Int((t * B.stepRate).rounded())
        B.openLiveThrow(&state, chance: chance, thrower: players[thrower].id, lag: 0.5)
        return (state, players, chance)
    }

    // MARK: Nobody to get

    /// An infielder who picks the ball up with nobody to get keeps it (it was thrown to an empty second, and
    /// John's Run then sent the batter into it), and the play is over a beat after the batter is on first.
    func testAnInfielderWithNobodyToGetKeepsTheBall() throws {
        var (state, _, chance) = pickedUp(at: Vec2(-11.3, 30.6), time: B.runnerToFirst - 0.6)
        XCTAssertFalse(B.throwInUseful(from: chance.point))
        XCTAssertNil(B.bestLiveThrow(try XCTUnwrap(state.run), from: chance.point,
                                     leaves: B.liveRelease(chance), fielder: 4), "nobody a throw would get")
        try tick(&state) { $0.run?.done != nil }
        XCTAssertNil(state.hit?.throwTo, "no throw")
        let done = try XCTUnwrap(state.run?.done)
        XCTAssertLessThanOrEqual(done, B.runnerToFirst + B.quietEndBeat + 0.1, "over a beat after the batter is on")
        XCTAssertEqual(state.hit?.runners.first, 1)
    }

    /// The same with a computer fielder: it waits rather than throw to nobody.
    func testAComputerInfielderDoesNotThrowToNobody() throws {
        var (state, players, _) = pickedUp(at: Vec2(-11.3, 30.6), time: B.runnerToFirst - 0.6, thrower: 1)
        let bot = players[1].id
        state.bots.insert(bot)
        var brain = BaseballBot(me: bot, skill: BotSkill(level: 0.8), seed: 3)
        var now = 0.0
        var steps = 0
        while state.run?.done == nil, steps < 900 {
            let ctx = BotContext<B>(me: bot, players: players, publicView: B.publicView(state), privateView: .init(),
                                    localState: NoLocalState(), skill: BotSkill(level: 0.8), now: now)
            for action in brain.act(ctx).actions {
                if case .throwTo = action { XCTFail("threw to \(action)") }
                _ = try? B.reduce(&state, .action(action, from: bot))
            }
            _ = try B.reduce(&state, .tick(elapsed: B.dt))
            now += B.dt
            steps += 1
        }
        XCTAssertNotNil(state.run?.done)
    }

    /// From the outfield a ball with nobody to get is still thrown in (to second), so nobody takes another base
    /// on a ball left in the hand out there.
    func testAnOutfielderStillThrowsItIn() throws {
        var (state, _, chance) = pickedUp(at: Vec2(-26.3, 57.1), time: 1.0)
        XCTAssertTrue(B.throwInUseful(from: chance.point))
        try tick(&state) { $0.hit?.throwTo != nil || $0.run?.done != nil }
        XCTAssertEqual(state.hit?.throwTo, 2)
    }

    // MARK: The home run

    /// The home run's play is shorter (it ran about ten seconds seen after the runs went on) and the scene can
    /// still draw the trot (`Follower.trot`).
    func testAHomeRunIsShorter() {
        XCTAssertLessThan(B.homeRunLength, 6.5)
        XCTAssertLessThan(B.trotJog, Follower.trot.top)
        XCTAssertGreaterThanOrEqual(Follower.runner.top, B.runnerSpeed, "the drawn runners keep up with the rules' ones")
    }

    // MARK: The put-out runner

    /// A runner put out is drawn on, then fades over `outFadeSeconds`: never gone the instant he is out.
    func testAPutOutRunnerFades() {
        XCTAssertEqual(B.outFade(nil), 1)
        XCTAssertEqual(B.outFade(0), 1)
        XCTAssertEqual(B.outFade(B.outFadeHold), 1, accuracy: 1e-9)
        let half = B.outFade(B.outFadeHold + B.outFadeSeconds / 2)
        XCTAssertGreaterThan(half, 0.2)
        XCTAssertLessThan(half, 0.8)
        XCTAssertEqual(B.outFade(B.outFadeHold + B.outFadeSeconds), 0, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(B.outFadeHold + B.outFadeSeconds, 1.0, "gone well within the play's settle")
    }

    // MARK: Naming the play

    /// A double whose batter is then thrown out going for third is a double (it was logged a ground out).
    func testADoubleThenOutAtThirdIsADouble() {
        XCTAssertEqual(B.liveKind(.double, ends: [0, -1, -1, -1], caught: false, batterReached: 2), .double)
        XCTAssertEqual(B.liveKind(.single, ends: [0, -1, -1, -1], caught: false, batterReached: 1), .single)
        XCTAssertEqual(B.liveKind(.single, ends: [0, -1, -1, -1], caught: false, batterReached: 0), .groundOut,
                       "out before first: a ground out")
        XCTAssertEqual(B.liveKind(.groundOut, ends: [0, -1, -1, -1], caught: false, batterReached: 1), .groundOut)
        XCTAssertEqual(B.liveKind(.double, ends: [0, 0, -1, -1], caught: false, batterReached: 2), .doublePlay)
    }

    /// The third out stays up a beat longer before the inning card.
    func testTheThirdOutHasABeat() {
        XCTAssertGreaterThan(B.sideRetiredSettle, B.liveSettle)
    }

    // MARK: Words

    /// A fielder running the ball to the bag himself is said as that.
    func testTakingTheBagIsSaidSo() {
        XCTAssertEqual(SpoonBallFieldingWait.takesTheBag(fielder: 2, base: 1).words { _ in "" }, "1B takes the bag")
    }

    /// The dive is drawn only when the run comes up short: a fielder steered right to the ball takes it standing
    /// (play #13: a liner at the third baseman, drawn as a dive).
    func testNoDiveOnABallRightAtTheFielder() {
        let chance = B.FieldChance(fielder: 5, x: -17.1, y: 33.4, time: 0.79, window: 0.18, hang: 0.79, dive: true)
        XCTAssertTrue(B.drawsDive(chance, route: []), "an unsteered dive chance dives")
        let there = [B.ChaseMark(pitch: 1, seq: 1, time: 0, target: Vec2(-17.1, 33.4))]
        XCTAssertTrue(B.chaseReaches(route: there, chance: chance))
        XCTAssertFalse(B.drawsDive(chance, route: there))
        var plain = chance
        plain.dive = false
        XCTAssertFalse(B.drawsDive(plain, route: []))
    }
}
