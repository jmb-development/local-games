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
