import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// A match paused for a dropped phone: the host's clocks stop, so this phone's local times carry on by the paused
/// span (`BaseballClient.shiftLocalTimes`) instead of a wind-up boiling over or a pitch "passing" during the pause.
final class BaseballPauseTests: XCTestCase {
    typealias B = Baseball

    func testAWindUpHeldThroughAPauseCarriesOnWhereItStopped() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 4)
        let pitcher = BaseballClient(me: sim[1])
        pitcher.receive(sim.publicView(), at: 0)
        pitcher.resetAimIfNeeded()
        pitcher.placeTarget(Vec2(0.3, 0.3), at: 0)
        pitcher.pitchKind = .sizzler
        pitcher.beginWindUp(at: 1)
        let held = B.PitchKind.sizzler.chargeSeconds / 2
        let needle = try XCTUnwrap(pitcher.needle(at: 1 + held))
        let phase = pitcher.phaseTime(at: 1 + held)

        // Paused 40 s halfway through the wind-up.
        pitcher.shiftLocalTimes(by: 40)
        XCTAssertNil(pitcher.throwIfBoiledOver(at: 41 + held), "it didn't boil over while paused")
        XCTAssertEqual(try XCTUnwrap(pitcher.needle(at: 41 + held)), needle, accuracy: 1e-9)
        XCTAssertEqual(pitcher.phaseTime(at: 41 + held), phase, accuracy: 1e-9, "the aim countdown held too")
        XCTAssertNotNil(pitcher.throwIfBoiledOver(at: 41 + B.PitchKind.sizzler.chargeSeconds + 0.2))
    }

    func testAPitchOnItsWayDoesNotPassDuringAPause() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 5)
        let pitcher = BaseballClient(me: sim[1])
        let batter = BaseballClient(me: sim[0])
        pitcher.receive(sim.publicView(), at: 0)
        batter.receive(sim.publicView(), at: 0)
        pitcher.resetAimIfNeeded()
        pitcher.placeTarget(Vec2(0, 0), at: 0)
        pitcher.beginWindUp(at: 0)
        try sim.send(XCTUnwrap(pitcher.throwPitch(at: 0.5)), as: sim[1])
        batter.receive(sim.publicView(), at: 1)
        let plate = try XCTUnwrap(sim.publicView().pitch?.plateTime)
        XCTAssertNil(batter.takeIfPassed(at: 1 + plate / 2))

        batter.shiftLocalTimes(by: 60)
        XCTAssertEqual(batter.pitchTime(at: 61 + plate / 2), plate / 2, accuracy: 1e-9)
        XCTAssertNil(batter.takeIfPassed(at: 61 + plate / 2), "the pitch is still on its way after the pause")
        XCTAssertNotNil(batter.takeIfPassed(at: 61 + plate + 0.4), "and passes when it would have")
    }

    func testNoPauseChangesNothing() {
        let client = BaseballClient(me: PlayerID("p0"))
        client.shiftLocalTimes(by: 0)
        client.shiftLocalTimes(by: -3)
        XCTAssertEqual(client.pitchArrival, 0)
        XCTAssertEqual(client.phaseArrival, 0)
    }
}
