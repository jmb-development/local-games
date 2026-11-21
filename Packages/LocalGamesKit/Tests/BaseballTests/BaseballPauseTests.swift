import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// A match paused for a dropped phone: the host's clocks stop, and so does this phone's game time
/// (`SystemClock(timeline:)`, here read straight from a `MatchTimeline` over a hand-set clock). A wind-up doesn't
/// boil over and a pitch doesn't "pass" during the pause; after it, they carry on from where they stopped.
final class BaseballPauseTests: XCTestCase {
    typealias B = Baseball

    /// A raw clock set by hand, and the match's game time over it.
    final class Raw: @unchecked Sendable { var value: Double = 0 }

    func testAWindUpHeldThroughAPauseCarriesOnWhereItStopped() throws {
        let raw = Raw(), line = MatchTimeline(rawNow: { raw.value })
        var sim = GameSimulator<B>(playerCount: 2, seed: 4)
        let pitcher = BaseballClient(me: sim[1])
        pitcher.receive(sim.publicView(), at: line.now())
        pitcher.resetAimIfNeeded()
        pitcher.placeTarget(Vec2(0.3, 0.3), at: line.now())
        pitcher.pitchKind = .sizzler
        raw.value = 1
        pitcher.beginWindUp(at: line.now())
        let held = B.PitchKind.sizzler.chargeSeconds / 2
        raw.value = 1 + held
        let needle = try XCTUnwrap(pitcher.needle(at: line.now()))
        let phase = pitcher.phaseTime(at: line.now())

        // Paused 40 s halfway through the wind-up.
        line.pause()
        raw.value += 40
        XCTAssertNil(pitcher.throwIfBoiledOver(at: line.now()), "it didn't boil over while paused")
        line.resume()
        XCTAssertEqual(try XCTUnwrap(pitcher.needle(at: line.now())), needle, accuracy: 1e-9)
        XCTAssertEqual(pitcher.phaseTime(at: line.now()), phase, accuracy: 1e-9, "the aim countdown held too")
        raw.value += held + 0.2
        XCTAssertNotNil(pitcher.throwIfBoiledOver(at: line.now()), "and boils over when it would have")
    }

    /// When the match pauses, a held wind-up is let go without anything being sent (a swing is one tap now, and the
    /// swing picked stays picked): the host takes no input meanwhile, so nothing may count here that never counts there.
    func testThePauseLetsGoOfHeldInputsWithoutSending() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 4)
        let pitcher = BaseballClient(me: sim[1])
        let batter = BaseballClient(me: sim[0])
        pitcher.receive(sim.publicView(), at: 0)
        batter.receive(sim.publicView(), at: 0)
        pitcher.resetAimIfNeeded()
        pitcher.placeTarget(Vec2(0.2, 0.1), at: 0)
        pitcher.beginWindUp(at: 1)
        XCTAssertNotNil(pitcher.windStart)

        batter.pressSwing(.power)
        pitcher.releaseHeldInputs(at: 1.2)
        batter.releaseHeldInputs(at: 1.2)
        XCTAssertNil(pitcher.windStart)
        XCTAssertNil(pitcher.throwPitch(at: 1.5), "no pitch from a wind-up let go by the pause")
        XCTAssertNil(pitcher.throwIfBoiledOver(at: 10), "and it can't boil over")
        XCTAssertEqual(batter.shownSwing, .swing)
        XCTAssertNil(batter.pressedSwing, "a thumb held on Power is let go")
        XCTAssertFalse(batter.chaseHeld)
        XCTAssertNil(batter.chaseUp(now: 2), "no catch or mark from a chase let go by the pause")

        // After the pause a fresh press works as usual.
        pitcher.beginWindUp(at: 3)
        XCTAssertNotNil(pitcher.throwPitch(at: 3.5))
    }

    /// A pitch let go just as the match paused may never reach the host (it takes no input while paused), and play
    /// resumes in the same aim: the pause clears this phone's one-pitch-an-aim mark, so the pitcher can wind up,
    /// nudge and throw again instead of waiting out the clock. A pitch that did reach the host still can't be
    /// followed by a second: the host has moved on from the aim and refuses it.
    func testAPitchTheHostNeverHadCanBeThrownAgainAfterAPause() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 4)
        let pitcher = BaseballClient(me: sim[1])
        pitcher.receive(sim.publicView(), at: 0)
        pitcher.resetAimIfNeeded()
        pitcher.placeTarget(Vec2(0.2, 0.1), at: 0)
        pitcher.beginWindUp(at: 1)
        XCTAssertNotNil(pitcher.throwPitch(at: 1.5), "let go as the pause begins: lost, the host never has it")
        XCTAssertTrue(pitcher.pitchSent)
        pitcher.beginWindUp(at: 1.6)
        XCTAssertNil(pitcher.windStart, "one pitch an aim, as far as this phone knows")

        pitcher.releaseHeldInputs(at: 1.7)
        // Play resumes in the same aim (the same view, the same pitch number).
        XCTAssertEqual(sim.state.phase, .aim)
        pitcher.receive(sim.publicView(), at: 1.7)
        pitcher.resetAimIfNeeded()
        XCTAssertFalse(pitcher.pitchSent)
        pitcher.nudgeTarget(Vec2(0.1, 0), mirrored: false, at: 1.8)
        XCTAssertEqual(try XCTUnwrap(pitcher.aimTarget).x, 0.3, accuracy: 1e-9, "the target moves again")
        pitcher.beginWindUp(at: 2)
        XCTAssertNotNil(pitcher.windStart, "and winds up again")
        let pitch = try XCTUnwrap(pitcher.throwPitch(at: 2.5))
        try sim.send(pitch, as: sim[1])
        XCTAssertEqual(sim.state.phase, .pitch, "the host takes it")

        // That one reached the host. Another pause before its view arrives frees this phone again, but the host
        // refuses a second pitch, and once the view comes nothing more winds up.
        pitcher.releaseHeldInputs(at: 2.6)
        let second = try XCTUnwrap(pitcher.accessiblePitch())
        XCTAssertThrowsError(try sim.send(second, as: sim[1]))
        pitcher.receive(sim.publicView(), at: 2.7)
        pitcher.resetAimIfNeeded()
        pitcher.beginWindUp(at: 2.8)
        XCTAssertNil(pitcher.windStart)
        XCTAssertNil(pitcher.accessiblePitch())
    }

    /// The now-batting card (and the inning and home run cards, timed the same way) stays where it was through a
    /// pause and runs out when it would have, since the cards are timed on the same game time.
    func testAMomentCardHoldsThroughAPause() throws {
        let raw = Raw(), line = MatchTimeline(rawNow: { raw.value })
        let sim = GameSimulator<B>(playerCount: 2, seed: 5)
        let client = BaseballClient(me: sim[1])
        raw.value = 10
        client.receive(sim.publicView(), at: line.now())
        raw.value = 10 + SpoonBallMoments.nowBattingSeconds / 2
        let before = try XCTUnwrap(client.moment(at: line.now()))

        line.pause()
        raw.value += 45
        let during = try XCTUnwrap(client.moment(at: line.now()), "still up after 45 s paused")
        XCTAssertEqual(during.age, before.age, accuracy: 1e-9)
        line.resume()
        XCTAssertEqual(try XCTUnwrap(client.moment(at: line.now())).age, before.age, accuracy: 1e-9)
        raw.value += SpoonBallMoments.nowBattingSeconds / 2 + 0.1
        XCTAssertNil(client.moment(at: line.now()), "and gone when it would have been")
    }

    /// The throw pad's fresh-touch guard (0.3 s after the pad came up, `throwChoiceAt`) counts game time, so a
    /// pause just after the pad came up doesn't use it up: the pad is still waiting after a 45 s pause and goes live
    /// when it would have.
    func testTheThrowPadsGuardHoldsThroughAPause() throws {
        let t = try spoonBallThrowing(chase: true)
        let shown = try XCTUnwrap(t.phone.throwChoiceAt)
        let raw = Raw(), line = MatchTimeline(rawNow: { raw.value })
        raw.value = shown + 0.1                     // game time = raw time until the pause
        XCTAssertFalse(t.phone.canThrow(at: line.now(), checkMash: false))
        line.pause()
        raw.value += 45
        XCTAssertFalse(t.phone.canThrow(at: raw.value, checkMash: false), "on the wall clock the pick would be over")
        line.resume()
        XCTAssertFalse(t.phone.canThrow(at: line.now(), checkMash: false), "still inside the guard after the pause")
        raw.value += t.live + 0.01 - line.now()
        XCTAssertTrue(t.phone.canThrow(at: line.now(), checkMash: false), "live when it would have been")
    }

    func testAPitchOnItsWayDoesNotPassDuringAPause() throws {
        let raw = Raw(), line = MatchTimeline(rawNow: { raw.value })
        var sim = GameSimulator<B>(playerCount: 2, seed: 5)
        let pitcher = BaseballClient(me: sim[1])
        let batter = BaseballClient(me: sim[0])
        pitcher.receive(sim.publicView(), at: 0)
        batter.receive(sim.publicView(), at: 0)
        pitcher.resetAimIfNeeded()
        pitcher.placeTarget(Vec2(0, 0), at: 0)
        pitcher.beginWindUp(at: 0)
        try sim.send(XCTUnwrap(pitcher.throwPitch(at: 0.5)), as: sim[1])
        raw.value = 1
        batter.receive(sim.publicView(), at: line.now())
        let plate = try XCTUnwrap(sim.publicView().pitch?.plateTime)
        raw.value = 1 + plate / 2
        XCTAssertNil(batter.takeIfPassed(at: line.now()))

        line.pause()
        raw.value += 60
        XCTAssertNil(batter.takeIfPassed(at: line.now()), "nothing passes while paused")
        line.resume()
        XCTAssertEqual(batter.pitchTime(at: line.now()), plate / 2, accuracy: 1e-9)
        XCTAssertNil(batter.takeIfPassed(at: line.now()), "the pitch is still on its way after the pause")
        raw.value += plate / 2 + 0.4
        XCTAssertNotNil(batter.takeIfPassed(at: line.now()), "and passes when it would have")
    }
}
