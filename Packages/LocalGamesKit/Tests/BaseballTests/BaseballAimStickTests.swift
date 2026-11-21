import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// The batter's floating aim stick (`SpoonBallAimStick`, `BaseballClient.aimStickMoved`): the stick from the thumb,
/// the spoon ring moving as fast as it is pushed and stopping where it is let go, kept in its range, and the
/// client's hooks (the ghost, the hint's count, a pause).
final class BaseballAimStickTests: XCTestCase {
    typealias B = Baseball
    typealias S = SpoonBallAimStick

    /// Runs the ring for `seconds` at `stick` in 1/60 s steps from `aim` and `velocity`.
    private func run(_ seconds: Double, stick: Vec2, from aim: Vec2 = .zero, velocity: Vec2 = .zero)
        -> (aim: Vec2, velocity: Vec2) {
        var state = (aim: aim, velocity: velocity)
        for _ in 0..<Int((seconds * 60).rounded()) {
            state = S.step(aim: state.aim, velocity: state.velocity, stick: stick, dt: 1.0 / 60)
        }
        return state
    }

    /// The stick from where the thumb landed: x right, y up (screen y runs down), a dead middle, full at the
    /// ring's edge and never more; the knob is drawn under the thumb but never past the ring.
    func testTheStickFromTheThumb() {
        let origin = Vec2(200, 250)
        XCTAssertEqual(S.radius, Double(SpoonBallLayout.padSide) / 2, "the resting stick fills the aim spot")
        XCTAssertEqual(S.deadZone, SpoonBallStick.deadZone, "the fielding stick's dead zone")
        XCTAssertEqual(S.vector(from: Vec2(0, 0), to: Vec2(30, -20)),
                       SpoonBallStick.vector(from: Vec2(0, 0), to: Vec2(30, -20), radius: S.radius), "its maths")
        XCTAssertEqual(S.vector(from: origin, to: origin), .zero)
        XCTAssertEqual(S.vector(from: origin, to: origin + Vec2(S.radius * S.deadZone * 0.9, 0)), .zero,
                       "a resting thumb never creeps the ring")
        let right = S.vector(from: origin, to: origin + Vec2(S.radius, 0))
        XCTAssertEqual(right.x, 1, accuracy: 1e-9)
        XCTAssertEqual(right.y, 0, accuracy: 1e-9)
        let up = S.vector(from: origin, to: origin + Vec2(0, -S.radius / 2))
        XCTAssertGreaterThan(up.y, 0, "up the screen is up the zone")
        XCTAssertLessThan(up.y, 0.5, "the dead middle comes off the push")
        let far = S.vector(from: origin, to: origin + Vec2(-3 * S.radius, 3 * S.radius))
        XCTAssertEqual(far.length, 1, accuracy: 1e-9, "never more than full")
        XCTAssertLessThan(far.x, 0)
        XCTAssertLessThan(far.y, 0)
        XCTAssertEqual(S.vector(from: origin, to: Vec2(.nan, 3)), .zero)
        XCTAssertEqual(S.knob(from: origin, to: origin + Vec2(10, 10)), origin + Vec2(10, 10))
        XCTAssertEqual(S.knob(from: origin, to: origin + Vec2(3 * S.radius, 0)).x, origin.x + S.radius, accuracy: 1e-9)
    }

    /// Velocity, not position: a full push crosses the ring's whole range in about 0.8 real seconds (quick to line
    /// up, still slow enough to stop where the thumb lets go; it was 0.94 s, which John still found a tad slow),
    /// gliding up to speed rather than jumping; a small push nudges finely; let go, the ring stops almost at once
    /// and stays there; pushed past the edge it stops at the edge.
    func testTheRingMovesAsFastAsTheStickIsPushed() {
        // Full right: from the left edge across to the right one.
        let start = Vec2(-B.batLimit, 0)
        let firstStep = S.step(aim: start, velocity: .zero, stick: Vec2(1, 0), dt: 1.0 / 60)
        XCTAssertGreaterThan(firstStep.velocity.x, 0)
        XCTAssertLessThan(firstStep.velocity.x, S.topSpeed / 2, "it glides up to speed, never jumps")
        XCTAssertEqual(2 * B.batLimit / S.topSpeed, 0.8, accuracy: 0.02, "about 0.8 s edge to edge")
        let crossed = run(0.9, stick: Vec2(1, 0), from: start)
        XCTAssertEqual(crossed.aim.x, B.batLimit, accuracy: 1e-9, "across the whole range in 0.9 s")
        let short = run(0.7, stick: Vec2(1, 0), from: start)
        XCTAssertLessThan(short.aim.x, B.batLimit, "not quicker: about 0.8 s edge to edge")
        XCTAssertEqual(crossed.velocity.x, 0, "stopped at the edge, not pressing on")
        // A small push is slow: well under a quarter of full speed.
        let nudge = run(0.5, stick: Vec2(0, 0.3))
        XCTAssertGreaterThan(nudge.aim.y, 0)
        XCTAssertLessThan(nudge.velocity.y, S.topSpeed / 4)
        // Let go at full speed: it stops within a few hundredths of the zone and stays there.
        let moving = run(0.4, stick: Vec2(0, -1))
        XCTAssertEqual(moving.velocity.y, -S.topSpeed, accuracy: 0.05)
        let stopped = run(0.2, stick: .zero, from: moving.aim, velocity: moving.velocity)
        XCTAssertEqual(stopped.velocity, .zero)
        XCTAssertEqual(stopped.aim.y, moving.aim.y, accuracy: S.topSpeed * S.stop * 1.1, "no drifting on")
        let later = run(1, stick: .zero, from: stopped.aim, velocity: stopped.velocity)
        XCTAssertEqual(later.aim, stopped.aim, "it stays where it was left")
        // Diagonal into a corner: clamped on both axes.
        let corner = run(2, stick: Vec2(-1, 1).normalized)
        XCTAssertEqual(corner.aim.x, -B.batLimit, accuracy: 1e-9)
        XCTAssertEqual(corner.aim.y, B.batLimit, accuracy: 1e-9)
        // Odd steps change nothing, and a stalled frame never throws the ring across the zone.
        XCTAssertEqual(S.step(aim: .zero, velocity: .zero, stick: Vec2(1, 0), dt: 0).aim, .zero)
        XCTAssertEqual(S.step(aim: .zero, velocity: .zero, stick: Vec2(1, 0), dt: -1).aim, .zero)
        XCTAssertEqual(S.step(aim: .zero, velocity: .zero, stick: Vec2(1, 0), dt: .nan).aim, .zero)
        let stall = S.step(aim: .zero, velocity: Vec2(S.topSpeed, 0), stick: Vec2(1, 0), dt: 2)
        XCTAssertLessThanOrEqual(stall.aim.x, S.topSpeed * S.longestStep + 1e-9)
    }

    /// The speed curve: nothing for no push, full speed for a full push, a half push about two fifths of it (more
    /// than the third it was, so mid pushes line up quicker), a tenth of a push still a fine nudge, and
    /// always the way the stick points.
    func testTheSpeedCurve() {
        XCTAssertEqual(S.speed(for: .zero), .zero)
        XCTAssertEqual(S.speed(for: Vec2(1, 0)).x, S.topSpeed, accuracy: 1e-9)
        let half = S.speed(for: Vec2(0, -0.5))
        XCTAssertEqual(half.x, 0, accuracy: 1e-12)
        XCTAssertLessThan(half.y, -0.36 * S.topSpeed)
        XCTAssertGreaterThan(half.y, -0.45 * S.topSpeed)
        XCTAssertLessThan(S.speed(for: Vec2(0.1, 0)).x, 0.25, "a tenth of a push is a fine nudge (zone units a second)")
        XCTAssertGreaterThan(S.speed(for: Vec2(0.5, 0)).x, 1.5, "a half push lines up quickly (was under 1)")
        XCTAssertEqual(S.speed(for: Vec2(5, 0)).x, S.topSpeed, accuracy: 1e-9, "never past full")
        XCTAssertEqual(S.speed(for: Vec2(.infinity, 0)), .zero)
    }

    /// The teaching ghost pushes the resting stick the way its fingertip slides the ring (up-right first, then
    /// down-left, then back), never past full, and not at all once it has slid.
    func testTheGhostPushesTheRestingStickTheWayTheRingGoes() {
        let first = S.ghostPush(at: 0.25)
        XCTAssertGreaterThan(first.x, 0)
        XCTAssertGreaterThan(first.y, 0, "up-right to the first stop")
        let second = S.ghostPush(at: 0.8)
        XCTAssertLessThan(second.x, 0)
        XCTAssertLessThan(second.y, 0, "down-left to the second")
        let back = S.ghostPush(at: 1.35)
        XCTAssertGreaterThan(back.x, 0, "back to the middle")
        for k in 0...160 {
            XCTAssertLessThanOrEqual(S.ghostPush(at: Double(k) / 100).length, 1 + 1e-9)
        }
        XCTAssertEqual(S.ghostPush(at: SpoonBallAimDemo.ghostAimSeconds + 0.1), .zero, "the hold: no push")
        XCTAssertEqual(S.ghostPush(at: -1), .zero)
        // Its push would move the ring about as fast as the ghost does.
        let speed = S.speed(for: first).length
        let h = 0.01
        let ghost = (SpoonBallAimDemo.ghostAim(at: 0.25 + h)! - SpoonBallAimDemo.ghostAim(at: 0.25 - h)!) / (2 * h)
        XCTAssertEqual(speed, ghost.length, accuracy: 0.05)
    }

    /// The client: a thumb landing on the stick ends the ghost and counts toward the "Push to aim" hint once a
    /// pitch; stepping moves the ring the way it is pushed; let go, the ring stays where it was left for the next
    /// pitch; idle steps change nothing; a pause lets the stick go at once. The swing then carries the ring.
    func testTheClientMovesTheRingOnTheStick() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 4)
        let batter = BaseballClient(me: sim[0])
        batter.receive(sim.publicView(), at: 0)
        XCTAssertTrue(batter.isBatting)
        XCTAssertNotNil(batter.ghostStart, "the teaching ghost is waiting to play")
        XCTAssertFalse(batter.ghostDone)

        // Idle: nothing moves.
        batter.stepAimStick(at: 0.1)
        batter.stepAimStick(at: 0.5)
        XCTAssertEqual(batter.batAim, .zero)
        XCTAssertNil(batter.aimStick)

        // The thumb lands and pushes right and up.
        batter.aimStickMoved(Vec2(1, 0), at: 1)
        XCTAssertTrue(batter.ghostDone, "a touch ends the ghost")
        XCTAssertTrue(batter.aimTouching)
        XCTAssertEqual(batter.padPitches, 1, "counts toward the hint")
        XCTAssertEqual(batter.aimStick, Vec2(1, 0))
        var t = 1.0
        while t < 1.3 {
            t += 1.0 / 60
            batter.stepAimStick(at: t)
        }
        XCTAssertGreaterThan(batter.batAim.x, 0.5)
        XCTAssertEqual(batter.batAim.y, 0, accuracy: 1e-12)
        batter.aimStickMoved(Vec2(0, 0.9), at: t)
        while t < 1.6 {
            t += 1.0 / 60
            batter.stepAimStick(at: t)
        }
        XCTAssertGreaterThan(batter.batAim.y, 0.4, "and up")

        // Let go: it stops where it is and stays.
        batter.aimStickReleased(at: t)
        XCTAssertNil(batter.aimStick)
        XCTAssertFalse(batter.aimTouching)
        batter.stepAimStick(at: t + 0.1)
        let left = batter.batAim
        batter.stepAimStick(at: t + 2)
        XCTAssertEqual(batter.batAim, left, "stays where it was left")
        XCTAssertLessThanOrEqual(abs(left.x), B.batLimit)
        XCTAssertLessThanOrEqual(abs(left.y), B.batLimit)

        // A long gap between steps never throws the ring (a stalled frame is at most one short step).
        batter.aimStickMoved(Vec2(-1, 0), at: t + 10)
        batter.stepAimStick(at: t + 20)
        XCTAssertGreaterThan(batter.batAim.x, left.x - S.topSpeed * S.longestStep - 1e-9)

        // A pause lets it go at once: nothing moves on.
        batter.releaseHeldInputs(at: t + 20)
        XCTAssertNil(batter.aimStick)
        XCTAssertFalse(batter.aimTouching)
        let paused = batter.batAim
        batter.stepAimStick(at: t + 21)
        XCTAssertEqual(batter.batAim, paused)

        // The swing carries the ring where the stick left it (the host's swing is unchanged: only the input is new).
        try sim.send(.pitch(B.Aim(kind: .simmer, x: 0.4, y: -0.3, accuracy: 1)), as: sim[1])
        batter.receive(sim.publicView(), at: 30)
        let pitch = try XCTUnwrap(sim.state.pitch)
        let release = 30 + pitch.plateTime
        batter.beginCharge(at: release - 0.2)
        let action = try XCTUnwrap(batter.releaseSwing(at: release))
        guard case let .swing(swing) = action else { return XCTFail("a swing: \(action)") }
        XCTAssertEqual(try XCTUnwrap(swing.x), paused.x, accuracy: 1e-3)
        XCTAssertEqual(swing.height, paused.y, accuracy: 1e-3)
    }

    /// The stick is the thumb's: it runs in real seconds whatever the game's pace. The client steps on the match
    /// clock, which runs at the host's pace (`Baseball.clockRate`, 0.75), so 0.3 s of it is 0.4 real seconds of
    /// push, and the ring moves exactly as `SpoonBallAimStick.step` moves it over those real seconds. The pitcher's
    /// aim stick does the same.
    func testTheStickRunsInRealSecondsWhateverThePace() throws {
        let sim = GameSimulator<B>(playerCount: 2, seed: 4)
        let view = sim.publicView()
        let rate = B.clockRate(view)
        XCTAssertEqual(rate, B.pace, accuracy: 1e-9, "the host plays at the game's pace")
        XCTAssertLessThan(rate, 1)
        let batter = BaseballClient(me: sim[0])
        batter.receive(view, at: 0)
        batter.aimStickMoved(Vec2(1, 0), at: 1)
        var expected = (aim: Vec2.zero, velocity: Vec2.zero)
        var t = 1.0
        for _ in 0..<15 {
            t += 0.02
            batter.stepAimStick(at: t)
            expected = S.step(aim: expected.aim, velocity: expected.velocity, stick: Vec2(1, 0), dt: 0.02 / rate)
        }
        XCTAssertEqual(batter.batAim.x, expected.aim.x, accuracy: 1e-12)
        XCTAssertEqual(S.realSeconds(0.3, view: view), 0.4, accuracy: 1e-9)
        // Further than the paced clock alone would take it.
        var paced = (aim: Vec2.zero, velocity: Vec2.zero)
        for _ in 0..<15 { paced = S.step(aim: paced.aim, velocity: paced.velocity, stick: Vec2(1, 0), dt: 0.02) }
        XCTAssertGreaterThan(batter.batAim.x, paced.aim.x * 1.2)

        // The pitcher's stick too.
        let pitcher = BaseballClient(me: try XCTUnwrap(view.pitcher))
        pitcher.receive(view, at: 0)
        pitcher.startAiming()
        pitcher.pitchStickMoved(Vec2(1, 0), mirrored: false, at: 0)
        var target = (aim: Vec2.zero, velocity: Vec2.zero)
        for k in 1...10 {
            pitcher.stepPitchAim(at: Double(k) * 0.02)
            target = S.step(aim: target.aim, velocity: target.velocity, stick: Vec2(1, 0), dt: 0.02 / rate,
                            limit: B.aimLimit)
        }
        XCTAssertEqual(try XCTUnwrap(pitcher.aimTarget).x, target.aim.x, accuracy: 1e-12)
    }
}
