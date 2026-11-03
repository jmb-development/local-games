import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// The phone side: timing from view arrival, the batter's own contact judgement matching the host's, the aim ring.
final class BaseballClientTests: XCTestCase {
    typealias B = Baseball

    func testSwingPowerGrowsWithHoldAndLevelsOff() {
        XCTAssertEqual(BaseballClient.swingPower(held: 0), BaseballClient.minimumPower, accuracy: 1e-9)
        let short = BaseballClient.swingPower(held: 0.15)
        let long = BaseballClient.swingPower(held: 0.4)
        XCTAssertLessThan(short, long)
        XCTAssertEqual(BaseballClient.swingPower(held: BaseballClient.chargeSeconds), 1, accuracy: 1e-9)
        XCTAssertEqual(BaseballClient.swingPower(held: 5), 1, accuracy: 1e-9)
    }

    func testGaugeClimbsAndGrades() {
        for kind in B.PitchKind.allCases {
            XCTAssertEqual(B.gaugeNeedle(held: 0, kind: kind), 0)
            XCTAssertEqual(B.gaugeNeedle(held: kind.chargeSeconds, kind: kind), 1, accuracy: 1e-9)
            XCTAssertLessThan(B.gaugeNeedle(held: kind.chargeSeconds / 2, kind: kind), 0.5, "slow first, fast late")
            XCTAssertEqual(B.pitchGrade(release: kind.sweetSpot, kind: kind), .perfect)
            XCTAssertEqual(B.pitchGrade(release: kind.sweetSpot + kind.goodBand - 0.01, kind: kind), .good)
            XCTAssertEqual(B.pitchGrade(release: kind.sweetSpot - kind.goodBand - 0.01, kind: kind), .hanging)
            XCTAssertEqual(B.pitchGrade(release: 1, kind: kind), .wild)
            XCTAssertEqual(B.pitchExecution(release: kind.sweetSpot, kind: kind), 1)
            XCTAssertLessThan(B.pitchExecution(release: 0.1, kind: kind), 0.3)
        }
        XCTAssertLessThan(B.PitchKind.sizzler.perfectBand, B.PitchKind.simmer.perfectBand, "fast pitches are harder")
    }

    /// Holding the wind-up to the top boils over into a wild pitch on its own.
    func testWindUpBoilsOver() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 4)
        let pitcher = BaseballClient(me: sim[1])
        pitcher.receive(sim.publicView(), at: 0)
        pitcher.resetAimIfNeeded()
        pitcher.beginWindUp(at: 0)
        XCTAssertNil(pitcher.windStart, "no wind-up before a target")
        pitcher.placeTarget(Vec2(0.3, 0.3), at: 0)
        pitcher.pitchKind = .sizzler
        pitcher.beginWindUp(at: 1)
        XCTAssertNil(pitcher.throwIfBoiledOver(at: 1.5))
        let action = try XCTUnwrap(pitcher.throwIfBoiledOver(at: 1 + B.PitchKind.sizzler.chargeSeconds + 0.2))
        try sim.send(action, as: sim[1])
        XCTAssertEqual(sim.state.pitch?.grade, .wild)
        XCTAssertNil(pitcher.throwPitch(at: 3), "thrown once")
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
        pitcher.beginWindUp(at: clock.now())
        // Hold until the needle reaches the Perfect band's centre.
        let kind = B.PitchKind.simmer
        _ = clock.advance(by: kind.chargeSeconds * pow(kind.sweetSpot, 1 / 1.5))
        let throwAction = try XCTUnwrap(pitcher.throwPitch(at: clock.now()))
        guard case let .pitch(aim) = throwAction else { return XCTFail() }
        XCTAssertEqual(aim.release ?? 0, kind.sweetSpot, accuracy: 0.01)
        XCTAssertEqual(aim.accuracy, 1, accuracy: 0.01)
        try sim.send(throwAction, as: sim[1])

        // One-way latency.
        let latency = 0.15
        for _ in 0..<Int(latency * B.stepRate) { try sim.tick(B.dt) }
        _ = clock.advance(by: latency)
        batter.receive(sim.publicView(), at: clock.now())
        let pitch = try XCTUnwrap(sim.state.pitch)
        XCTAssertEqual(pitch.grade, .perfect)
        batter.batHeight = pitch.y + 0.05
        batter.batX = pitch.x - 0.1
        // Load the swing during the flight, then let go as the ball reaches the plate on the batter's screen.
        batter.beginCharge(at: clock.now())
        while batter.pitchTime(at: clock.now()) < pitch.plateTime {
            try sim.tick(B.dt)
            _ = clock.advance(by: B.dt)
        }
        XCTAssertEqual(try XCTUnwrap(batter.chargePower(at: clock.now())), 1, accuracy: 1e-9)
        let swing = try XCTUnwrap(batter.releaseSwing(at: clock.now()))
        let local = try XCTUnwrap(batter.myContact)
        XCTAssertEqual(batter.myReport?.spot, .onIt)
        XCTAssertNil(batter.swing(power: 0.5, at: clock.now()), "one swing per pitch")
        XCTAssertNil(batter.releaseSwing(at: clock.now()), "nothing loaded")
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
        XCTAssertNil(BaseballClient(me: sim[1]).swing(power: 0.5, at: 0), "not my at-bat")
    }

    func testBatHeightIsClamped() {
        let client = BaseballClient(me: PlayerID("p1"))
        XCTAssertEqual(client.moveBat(from: 0, dy: -10_000, span: 200), B.batLimit)
        XCTAssertEqual(client.moveBat(from: 0, dy: 10_000, span: 200), -B.batLimit)
        XCTAssertEqual(client.moveBat(from: 0, dy: -50, span: 200), 0.25 * 2 * B.batLimit, accuracy: 1e-9)
        client.moveReticle(from: .zero, dx: 50, dy: -50, span: 200)
        XCTAssertEqual(client.batX, 0.25 * 2 * B.batLimit, accuracy: 1e-9)
        XCTAssertEqual(client.batHeight, 0.25 * 2 * B.batLimit, accuracy: 1e-9)
        client.moveReticle(from: .zero, dx: -9_000, dy: 9_000, span: 200)
        XCTAssertEqual(client.batX, -B.batLimit)
        XCTAssertEqual(client.batHeight, -B.batLimit)
    }

    /// Loading during the wind-up is fine; letting go before the pitch is thrown just drops the load.
    func testReleaseBeforeThePitchDropsTheLoad() throws {
        let sim = GameSimulator<B>(playerCount: 2, seed: 9)
        let batter = BaseballClient(me: sim[0])
        batter.receive(sim.publicView(), at: 0)
        batter.beginCharge(at: 0)
        XCTAssertNotNil(batter.chargePower(at: 0.2))
        XCTAssertNil(batter.releaseSwing(at: 0.3))
        XCTAssertNil(batter.chargeStart)
        XCTAssertNil(batter.mySwing)
    }

    func testSimulatorRoundTrip() throws {
        var sim = GameSimulator<B>(playerCount: 4, seed: 13)
        try sim.send(.pitch(B.Aim(kind: .swirl, x: 0, y: 0, accuracy: 0.7)), as: sim[1])
        for _ in 0..<90 { try sim.tick(B.dt) }
        XCTAssertEqual(try sim.codableRoundTrip(), sim.state)
    }
}
