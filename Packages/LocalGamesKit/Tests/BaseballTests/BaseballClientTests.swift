import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// The phone side: timing from view arrival, the batter's and fielder's own judgement matching the host's, the
/// one-gesture pitching.
final class BaseballClientTests: XCTestCase {
    typealias B = Baseball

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

    /// One gesture: the thumb going down on the pad aims there and starts the wind-up; it may slide to adjust;
    /// letting go throws at the last spot.
    func testPressAimAndReleaseThrows() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 5)
        let pitcher = BaseballClient(me: sim[1])
        let batter = BaseballClient(me: sim[0])
        pitcher.receive(sim.publicView(), at: 0)
        batter.receive(sim.publicView(), at: 0)
        pitcher.resetAimIfNeeded()
        batter.pressAim(Vec2(0.5, 0.5), at: 0)
        XCTAssertNil(batter.windStart, "the batter can't pitch")
        pitcher.pitchKind = .simmer
        pitcher.pressAim(Vec2(-0.4, 0.2), at: 1)
        XCTAssertEqual(pitcher.windStart, 1)
        pitcher.placeTarget(Vec2(-0.6, -0.5), at: 1.1)
        XCTAssertEqual(pitcher.windStart, 1, "sliding doesn't restart the wind-up")
        let kind = B.PitchKind.simmer
        let action = try XCTUnwrap(pitcher.throwPitch(at: 1 + kind.chargeSeconds * pow(kind.sweetSpot, 1 / 1.5)))
        guard case let .pitch(aim) = action else { return XCTFail() }
        XCTAssertEqual(aim.x, -0.6, accuracy: 1e-9)
        XCTAssertEqual(aim.y, -0.5, accuracy: 1e-9)
        try sim.send(action, as: sim[1])
        XCTAssertEqual(sim.state.pitch?.grade, .perfect)
    }

    /// Over a laggy call: the pitch reaches the batter's phone 0.15 s after the host released it, the batter taps
    /// on time by their own screen, and the host accepts it with exactly the contact the phone showed. The play
    /// that comes back is timed from the batter's own swing.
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
        XCTAssertNil(batter.swing(at: clock.now()), "nothing to swing at during the aim")
        pitcher.pitchKind = .simmer
        pitcher.pressAim(Vec2(0.2, 0.1), at: clock.now())
        let kind = B.PitchKind.simmer
        _ = clock.advance(by: kind.chargeSeconds * pow(kind.sweetSpot, 1 / 1.5))
        let throwAction = try XCTUnwrap(pitcher.throwPitch(at: clock.now()))
        guard case let .pitch(aim) = throwAction else { return XCTFail() }
        XCTAssertEqual(aim.release ?? 0, kind.sweetSpot, accuracy: 0.01)
        try sim.send(throwAction, as: sim[1])

        // One-way latency.
        let latency = 0.15
        for _ in 0..<Int(latency * B.stepRate) { try sim.tick(B.dt) }
        _ = clock.advance(by: latency)
        batter.receive(sim.publicView(), at: clock.now())
        let pitch = try XCTUnwrap(sim.state.pitch)
        XCTAssertEqual(pitch.grade, .perfect)
        XCTAssertTrue(batter.canSwing)
        // The timing frame closes on the zone exactly as the ball crosses it on the batter's screen.
        while batter.pitchTime(at: clock.now()) < pitch.plateTime {
            try sim.tick(B.dt)
            _ = clock.advance(by: B.dt)
        }
        XCTAssertEqual(B.ringClosure(pitch, at: batter.pitchTime(at: clock.now())), 1, accuracy: B.dt / pitch.flight + 1e-9)
        let swingAt = clock.now()
        let swing = try XCTUnwrap(batter.swing(at: swingAt))
        let local = try XCTUnwrap(batter.myContact)
        XCTAssertNotNil(batter.myPreview)
        XCTAssertEqual(batter.myReport?.hit, true)
        XCTAssertFalse(batter.canSwing)
        XCTAssertNil(batter.swing(at: clock.now()), "one swing per pitch")
        XCTAssertNil(batter.takeIfPassed(at: clock.now() + 5), "no take after a swing")
        // The swing travels back to the host.
        for _ in 0..<Int(latency * B.stepRate) { try sim.tick(B.dt) }
        _ = clock.advance(by: latency)
        try sim.send(swing, as: sim[0])
        XCTAssertEqual(try XCTUnwrap(sim.state.contactQuality), local.quality, accuracy: 1e-12)
        _ = clock.advance(by: latency)
        batter.receive(sim.publicView(), at: clock.now())
        XCTAssertEqual(sim.publicView().phase, .play)
        XCTAssertEqual(batter.playArrival, swingAt, "the batter's play starts at their swing")
        XCTAssertNotNil(batter.mySwingAt, "the swing still shows during the play")
        // Next pitch being aimed: the old swing is cleared.
        var guardSteps = 0
        while sim.publicView().phase == .play, guardSteps < 600 {
            try sim.tick(B.dt)
            guardSteps += 1
        }
        batter.receive(sim.publicView(), at: clock.now())
        XCTAssertNil(batter.mySwing)
        XCTAssertNil(batter.mySwingAt)
        XCTAssertNil(batter.myContact)
    }

    /// The left thumb moves the spoon ring relative to where it was (clamped to its range); the right thumb goes
    /// down to load the swing and its release swings with the power loaded and the release's own timing; and the
    /// host recomputes exactly the contact the phone showed.
    func testTheSwingCarriesTheRingAndTheLoadedPower() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 4)
        let batter = BaseballClient(me: sim[0])
        batter.receive(sim.publicView(), at: 0)
        // A drag of half the span moves the ring half its range; it stays clamped.
        batter.moveAim(from: .zero, dx: 60, dy: -60, span: 240)
        XCTAssertEqual(batter.batAim.x, 0.8, accuracy: 1e-9)
        XCTAssertEqual(batter.batAim.y, 0.8, accuracy: 1e-9, "dragging up raises the ring")
        batter.moveAim(from: batter.batAim, dx: 900, dy: 0, span: 240)
        XCTAssertEqual(batter.batAim.x, B.batLimit, "clamped")
        batter.setAim(.zero)
        XCTAssertNil(batter.chargePower(at: 0.5))
        XCTAssertEqual(batter.livePower(at: 0.5), B.minimumSwingPower, "thumb up: the ring shows a tap's size")

        try sim.send(.pitch(B.Aim(kind: .simmer, x: 0.5, y: -0.5, accuracy: 1)), as: sim[1])
        batter.receive(sim.publicView(), at: 1)
        let pitch = try XCTUnwrap(sim.state.pitch)
        batter.setAim(Vec2(pitch.x + 0.1, pitch.y - 0.1))
        for _ in 0..<Int((pitch.plateTime + 0.05) * B.stepRate) { try sim.tick(B.dt) }
        // Thumb down 0.24 s before the ball crosses, up as it crosses.
        let release = 1 + pitch.plateTime
        batter.beginCharge(at: release - 0.24)
        XCTAssertEqual(try XCTUnwrap(batter.chargePower(at: release - 0.24)), B.minimumSwingPower)
        XCTAssertEqual(batter.livePower(at: release - 0.14), B.swingPower(held: 0.1), accuracy: 0.0011, "the ring shrinks as it loads")
        batter.beginCharge(at: release - 0.1)
        XCTAssertEqual(try XCTUnwrap(batter.chargeStart), release - 0.24, accuracy: 1e-9, "one hold at a time")
        let action = try XCTUnwrap(batter.releaseSwing(at: release))
        guard case let .swing(swing) = action else { return XCTFail() }
        XCTAssertEqual(swing.power, B.swingPower(held: 0.24), accuracy: 0.0011)
        XCTAssertGreaterThan(swing.power, 0.65)
        XCTAssertEqual(swing.time, pitch.plateTime, accuracy: 1e-3, "timed by the release, not the press")
        XCTAssertEqual(try XCTUnwrap(swing.x), pitch.x + 0.1, accuracy: 1e-3)
        XCTAssertEqual(swing.height, pitch.y - 0.1, accuracy: 1e-3)
        XCTAssertNil(batter.chargeStart)
        XCTAssertNil(batter.releaseSwing(at: release + 0.1), "one swing per pitch")
        batter.beginCharge(at: release + 0.1)
        XCTAssertNil(batter.chargeStart, "nothing to load once I have swung")
        let local = try XCTUnwrap(batter.myContact)
        XCTAssertEqual(local.power, swing.power)
        try sim.send(action, as: sim[0])
        XCTAssertEqual(try XCTUnwrap(sim.state.contactQuality), local.quality, accuracy: 1e-12)
        XCTAssertEqual(sim.state.swing, swing)
    }

    /// A quick tap still swings (lightly); a hold begun while the pitcher is still aiming carries into the pitch
    /// at full power; a release with no pitch on its way just drops the load; and VoiceOver's action swings at
    /// half power with no hold.
    func testTapsEarlyHoldsAndTheAccessibleSwing() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 4)
        let batter = BaseballClient(me: sim[0])
        let pitcher = BaseballClient(me: sim[1])
        batter.receive(sim.publicView(), at: 0)
        pitcher.receive(sim.publicView(), at: 0)
        pitcher.beginCharge(at: 0)
        XCTAssertNil(pitcher.chargeStart, "only the batter loads a swing")
        // No pitch yet: a press and release does nothing.
        batter.beginCharge(at: 0.2)
        XCTAssertNotNil(batter.chargeStart)
        XCTAssertNil(batter.releaseSwing(at: 0.3))
        XCTAssertNil(batter.chargeStart)
        XCTAssertNil(batter.mySwing)
        // Held from before the throw: full power by the time the ball arrives.
        batter.beginCharge(at: 0.6)
        try sim.send(.pitch(B.Aim(kind: .swirl, x: 0, y: 0, accuracy: 1)), as: sim[1])
        batter.receive(sim.publicView(), at: 1)
        XCTAssertNotNil(batter.chargeStart, "the hold carries from the aim into the pitch")
        var pitch = try XCTUnwrap(sim.state.pitch)
        for _ in 0..<Int((pitch.plateTime + 0.05) * B.stepRate) { try sim.tick(B.dt) }
        guard case let .swing(full)? = batter.releaseSwing(at: 1 + pitch.plateTime) else { return XCTFail() }
        XCTAssertEqual(full.power, 1)
        try sim.send(.swing(full), as: sim[0])

        // Next pitch: a quick tap.
        var guardSteps = 0
        while sim.publicView().phase != .aim, guardSteps < 900 {
            try sim.tick(B.dt)
            guardSteps += 1
        }
        guard sim.publicView().batter == sim[0] else { return }
        batter.receive(sim.publicView(), at: 20)
        XCTAssertNil(batter.chargeStart)
        try sim.send(.pitch(B.Aim(kind: .swirl, x: 0, y: 0, accuracy: 1)), as: sim.publicView().pitcher ?? sim[1])
        batter.receive(sim.publicView(), at: 21)
        pitch = try XCTUnwrap(sim.state.pitch)
        batter.setAim(Vec2(pitch.x, pitch.y))
        let at = 21 + pitch.plateTime
        batter.beginCharge(at: at - 0.04)
        guard case let .swing(tap)? = batter.releaseSwing(at: at) else { return XCTFail() }
        XCTAssertLessThan(tap.power, 0.3, "a tap is a light swing")
        XCTAssertGreaterThanOrEqual(tap.power, B.minimumSwingPower)
        XCTAssertNotNil(batter.myContact, "and it still meets the ball")

        // VoiceOver's swing needs no hold.
        let other = BaseballClient(me: sim[0])
        other.receive(sim.publicView(), at: 21)
        guard case let .swing(spoken)? = other.swing(at: at) else { return XCTFail() }
        XCTAssertEqual(spoken.power, B.mediumSwingPower)
    }

    /// A hold kept right through the pitch is dropped when the pitch is taken, so the next press starts afresh.
    func testAHoldThatNeverLetsGoIsDroppedWithTheTake() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 12)
        let batter = BaseballClient(me: sim[0])
        batter.receive(sim.publicView(), at: 9)
        try sim.send(.pitch(B.Aim(kind: .sizzler, x: 1.5, y: 1.5, accuracy: 1)), as: sim[1])
        batter.receive(sim.publicView(), at: 10)
        let pitch = try XCTUnwrap(sim.state.pitch)
        batter.beginCharge(at: 10.2)
        XCTAssertNotNil(batter.takeIfPassed(at: 10 + pitch.plateTime + 0.35))
        XCTAssertNil(batter.chargeStart)
        XCTAssertNil(batter.releaseSwing(at: 10 + pitch.plateTime + 0.5))
        batter.beginCharge(at: 10 + pitch.plateTime + 0.6)
        XCTAssertNil(batter.chargeStart, "nothing to load at a pitch already taken")
    }

    /// A fielder over a laggy call taps when the ball reaches the glove on their own screen; the host, which has
    /// run ahead, accepts it and agrees it was a catch.
    func testFielderJudgesTheCatchOnTheirOwnPhone() throws {
        var found: (GameSimulator<B>, B.FieldChance)?
        search: for seed in 1...300 as ClosedRange<UInt64> {
            for y in [-0.4, 0.0, 0.3] {
                var sim = GameSimulator<B>(playerCount: 2, seed: seed)
                try sim.send(.pitch(B.Aim(kind: .swirl, x: 0, y: y, accuracy: 1)), as: sim[1])
                let pitch = try XCTUnwrap(sim.state.pitch)
                for _ in 0..<Int((pitch.plateTime + 0.1) * B.stepRate) { try sim.tick(B.dt) }
                try sim.send(.swing(B.Swing(pitch: pitch.number, time: pitch.plateTime)), as: sim[0])
                if let chance = sim.publicView().chance {
                    found = (sim, chance)
                    break search
                }
            }
        }
        guard let pair = found else { return XCTFail("no fielding chance") }
        var sim = pair.0
        var chance = pair.1
        let fielder = BaseballClient(me: sim[1])
        let batter = BaseballClient(me: sim[0])
        XCTAssertNil(batter.field(at: 0), "the batting side can't field")
        let latency = 0.15
        for _ in 0..<Int(latency * B.stepRate) { try sim.tick(B.dt) }
        fielder.receive(sim.publicView(), at: 100)
        XCTAssertTrue(fielder.canField)
        let tap = 100 + chance.time + chance.window * 0.4
        let action = try XCTUnwrap(fielder.field(at: tap))
        XCTAssertEqual(fielder.myCatchMade, true)
        XCTAssertFalse(fielder.canField, "one tap per play")
        XCTAssertNil(fielder.field(at: tap + 0.05))
        // The host has run on by the time the tap arrives (one more trip over the call).
        let hostElapsed = latency + (tap - 100) + latency
        while Double(sim.state.step - sim.state.phaseStep) * B.dt < hostElapsed { try sim.tick(B.dt) }
        if sim.state.chance == nil { return XCTFail("the host stopped waiting before the tap arrived") }
        try sim.send(action, as: sim[1])
        XCTAssertEqual(sim.state.hit?.fielded, true)
        chance = try XCTUnwrap(sim.state.hit?.chance)
        // The settled play keeps the same key on the fielder's phone, so its clock carries on.
        fielder.receive(sim.publicView(), at: tap + latency)
        XCTAssertEqual(fielder.playArrival, 100)
        XCTAssertEqual(fielder.myCatch?.pitch, sim.state.pitchNumber, "the tap is remembered until the next play")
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
        XCTAssertNil(batter.swing(at: 10 + pitch.plateTime + 0.5), "no swing after the take")
        for _ in 0..<Int((pitch.plateTime + 0.4) * B.stepRate) { try sim.tick(B.dt) }
        try sim.send(take, as: sim[0])
        XCTAssertEqual(sim.state.call, .ball)
        XCTAssertNil(BaseballClient(me: sim[1]).swing(at: 0), "not my at-bat")
    }

    func testSimulatorRoundTrip() throws {
        var sim = GameSimulator<B>(playerCount: 4, seed: 13)
        try sim.send(.pitch(B.Aim(kind: .swirl, x: 0, y: 0, accuracy: 0.7)), as: sim[1])
        for _ in 0..<90 { try sim.tick(B.dt) }
        XCTAssertEqual(try sim.codableRoundTrip(), sim.state)
    }
}
