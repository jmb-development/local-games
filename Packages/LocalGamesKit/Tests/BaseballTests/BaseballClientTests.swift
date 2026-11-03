import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// The phone side: timing from view arrival, the batter's own contact judgement matching the host's, the aim ring.
final class BaseballClientTests: XCTestCase {
    typealias B = Baseball

    func testSwingPowerGrowsWithLengthAndSpeed() {
        XCTAssertEqual(BaseballClient.swingPower(length: 20, duration: 0.5), 0)
        let short = BaseballClient.swingPower(length: 60, duration: 0.2)
        let long = BaseballClient.swingPower(length: 200, duration: 0.2)
        let quick = BaseballClient.swingPower(length: 200, duration: 0.08)
        XCTAssertLessThan(short, long)
        XCTAssertLessThan(long, quick)
        XCTAssertLessThanOrEqual(BaseballClient.swingPower(length: 900, duration: 0.01), 1)
    }

    func testRingClosesAndOpens() {
        XCTAssertEqual(BaseballClient.ringSize(elapsed: 0, period: 1), 1, accuracy: 1e-9)
        XCTAssertEqual(BaseballClient.ringSize(elapsed: 0.5, period: 1), 0, accuracy: 1e-9)
        XCTAssertEqual(BaseballClient.ringSize(elapsed: 1.25, period: 1), 0.5, accuracy: 1e-9)
        XCTAssertEqual(BaseballClient.ringAccuracy(elapsed: 0.5, period: 1), 1, accuracy: 1e-9)
    }

    /// Over a laggy call: the pitch reaches the batter's phone 0.15 s after the host released it, the batter swings
    /// on time by their own screen, and the host accepts it with exactly the contact the phone showed.
    func testBattersOwnJudgementIsAcceptedByTheHost() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 11)
        let batter = BaseballClient(me: sim[0])
        let pitcher = BaseballClient(me: sim[1])
        let clock = ManualClock()
        batter.receive(sim.publicView(), at: clock.now())
        pitcher.receive(sim.publicView(), at: clock.now())
        pitcher.resetAimIfNeeded()
        XCTAssertTrue(pitcher.isPitching)
        XCTAssertNil(pitcher.throwPitch(at: clock.now()), "no target yet")
        pitcher.pitchKind = .simmer
        pitcher.placeTarget(Vec2(0.2, 0.1), at: clock.now())
        _ = clock.advance(by: B.PitchKind.simmer.ringPeriod / 2)
        let throwAction = try XCTUnwrap(pitcher.throwPitch(at: clock.now()))
        guard case let .pitch(aim) = throwAction else { return XCTFail() }
        XCTAssertEqual(aim.accuracy, 1, accuracy: 0.01)
        try sim.send(throwAction, as: sim[1])

        // One-way latency.
        let latency = 0.15
        for _ in 0..<Int(latency * B.stepRate) { try sim.tick(B.dt) }
        _ = clock.advance(by: latency)
        batter.receive(sim.publicView(), at: clock.now())
        let pitch = try XCTUnwrap(sim.state.pitch)
        batter.batHeight = pitch.y + 0.05
        // Wait (host keeps ticking) until the ball reaches the plate on the batter's screen, then swing.
        while batter.pitchTime(at: clock.now()) < pitch.plateTime {
            try sim.tick(B.dt)
            _ = clock.advance(by: B.dt)
        }
        let swing = try XCTUnwrap(batter.swing(length: 150, duration: 0.12, at: clock.now()))
        let local = try XCTUnwrap(batter.myContact)
        XCTAssertNil(batter.swing(length: 150, duration: 0.12, at: clock.now()), "one swing per pitch")
        XCTAssertNil(batter.takeIfPassed(at: clock.now() + 5), "no take after a swing")
        // The swing travels back to the host.
        for _ in 0..<Int(latency * B.stepRate) { try sim.tick(B.dt) }
        try sim.send(swing, as: sim[0])
        XCTAssertEqual(try XCTUnwrap(sim.state.contactQuality), local.quality, accuracy: 1e-12)
        batter.receive(sim.publicView(), at: clock.now())
        XCTAssertEqual(sim.publicView().phase, .play)
        XCTAssertNotNil(batter.mySwingAt, "the swing still shows during the play")
        // Next pitch being aimed: the old swing is cleared, so the spoon follows the slider again.
        var guardSteps = 0
        while sim.publicView().phase == .play, guardSteps < 600 {
            try sim.tick(B.dt)
            guardSteps += 1
        }
        XCTAssertEqual(sim.publicView().phase, .aim, "one play with no outs yet: the next pitch is aimed")
        batter.receive(sim.publicView(), at: clock.now())
        XCTAssertNil(batter.mySwing)
        XCTAssertNil(batter.mySwingAt)
        XCTAssertNil(batter.myContact)
    }

    func testTakeIsSentOnceAfterThePitchPasses() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 12)
        let batter = BaseballClient(me: sim[0])
        try sim.send(.pitch(B.Aim(kind: .sizzler, x: 1.5, y: 1.5, accuracy: 1)), as: sim[1])
        batter.receive(sim.publicView(), at: 10)
        let pitch = try XCTUnwrap(sim.state.pitch)
        XCTAssertNil(batter.takeIfPassed(at: 10 + pitch.plateTime))
        let take = try XCTUnwrap(batter.takeIfPassed(at: 10 + pitch.plateTime + 0.35))
        XCTAssertNil(batter.takeIfPassed(at: 10 + pitch.plateTime + 0.5))
        for _ in 0..<Int((pitch.plateTime + 0.4) * B.stepRate) { try sim.tick(B.dt) }
        try sim.send(take, as: sim[0])
        XCTAssertEqual(sim.state.call, .ball)
        XCTAssertNil(BaseballClient(me: sim[1]).swing(length: 100, duration: 0.1, at: 0), "not my at-bat")
    }

    func testBatHeightIsClamped() {
        let client = BaseballClient(me: PlayerID("p1"))
        XCTAssertEqual(client.moveBat(from: 0, dy: -10_000, span: 200), B.batLimit)
        XCTAssertEqual(client.moveBat(from: 0, dy: 10_000, span: 200), -B.batLimit)
        XCTAssertEqual(client.moveBat(from: 0, dy: -50, span: 200), 0.25 * 2 * B.batLimit, accuracy: 1e-9)
    }

    func testSimulatorRoundTrip() throws {
        var sim = GameSimulator<B>(playerCount: 4, seed: 13)
        try sim.send(.pitch(B.Aim(kind: .swirl, x: 0, y: 0, accuracy: 0.7)), as: sim[1])
        for _ in 0..<90 { try sim.tick(B.dt) }
        XCTAssertEqual(try sim.codableRoundTrip(), sim.state)
    }
}
