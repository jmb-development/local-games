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

    /// The pitcher's target moves the same on every phone: a push, a change of push and a let-go end in the same place
    /// stepped by the 20 ms loop, at 60 or 120 frames a second, or by the loop and the frames together.
    func testTheTargetMovesTheSameAtAnyFrameRate() throws {
        let sim = GameSimulator<B>(playerCount: 2, seed: 4)
        let view = sim.publicView()
        // The stick at `t`: hard right, then up and a little left, then let go.
        let pushes: [(at: Double, stick: Vec2?)] = [(0, Vec2(1, 0)), (0.24, Vec2(-0.3, 0.7)), (0.48, nil)]
        func path(_ rates: [Double]) throws -> [Vec2] {
            let pitcher = BaseballClient(me: try XCTUnwrap(view.pitcher))
            pitcher.receive(view, at: 0)
            pitcher.startAiming()
            let end = 0.72
            let steps = Set(rates.flatMap { rate in (1...Int((end * rate).rounded())).map { Double($0) / rate } })
            var spots: [Vec2] = []
            for push in pushes {
                if let stick = push.stick {
                    pitcher.pitchStickMoved(stick, mirrored: false, at: push.at)
                } else {
                    pitcher.pitchStickReleased(at: push.at)
                }
                let next = pushes.first { $0.at > push.at }?.at ?? end
                for t in steps.sorted() where t > push.at && t < next { pitcher.stepPitchAim(at: t) }
                pitcher.stepPitchAim(at: next)
                spots.append(try XCTUnwrap(pitcher.aimTarget))
            }
            return spots
        }
        let loop = try path([50])
        XCTAssertGreaterThan(loop[0].x, 0.5)
        for rates in [[60.0], [120], [50, 60], [50, 120]] {
            for (a, b) in zip(try path(rates), loop) {
                XCTAssertEqual(a.x, b.x, accuracy: 0.003, "\(rates)")
                XCTAssertEqual(a.y, b.y, accuracy: 0.003, "\(rates)")
            }
        }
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

    /// The batter's stick is a position stick: the stick's middle is the zone's middle, a full push the zone's
    /// edge and a little more, whichever way, never further; the spoon eases there quickly (two thirds of the way
    /// in `followSeconds`, all but there in a fifth of a second), never overshooting, so a small correction is a
    /// small move (John's video: the speed stick overshot and wandered off the zone).
    func testTheBatterStickPointsAtASpotInTheZone() {
        XCTAssertEqual(S.spot(for: .zero), .zero, "a centred stick is the zone's middle")
        XCTAssertEqual(S.spot(for: Vec2(1, 0)).x, S.spotReach, accuracy: 1e-12)
        XCTAssertGreaterThan(S.spotReach, 1, "a full push reaches just past the zone's edge")
        XCTAssertLessThan(S.spotReach, 1.25, "but never far off it")
        XCTAssertEqual(S.spot(for: Vec2(3, 4)).length, S.spotReach, accuracy: 1e-12, "never past a full push")
        XCTAssertEqual(S.spot(for: Vec2(0, -0.5)).y, -0.5 * S.spotReach, accuracy: 1e-12, "a half push, half way")
        XCTAssertEqual(S.spot(for: Vec2(.nan, 0)), .zero)
        // Eased: most of the way quickly, and never past the target.
        var aim = Vec2.zero
        let target = Vec2(0.3, -0.2)
        var t = 0.0
        while t < 0.2 {
            aim = S.follow(aim: aim, toward: target, dt: 1.0 / 60)
            XCTAssertLessThanOrEqual(aim.x, target.x + 1e-12, "no overshoot")
            t += 1.0 / 60
        }
        XCTAssertLessThan((aim - target).length, 0.01, "all but there within a fifth of a second")
        let first = S.follow(aim: .zero, toward: Vec2(1, 0), dt: S.followSeconds)
        XCTAssertEqual(first.x, 1 - exp(-1), accuracy: 1e-9)
        XCTAssertEqual(S.follow(aim: aim, toward: Vec2(1, 1), dt: 0), aim)
        XCTAssertEqual(S.follow(aim: aim, toward: Vec2(1, 1), dt: .nan), aim)
    }

    /// The teaching ghost leans the resting stick where its fingertip has the spoon (up-right first, then
    /// down-left, then back to the middle), never past full, and not at all once it has slid.
    func testTheGhostPushesTheRestingStickWhereTheRingIs() {
        let first = S.ghostPush(at: 0.5)
        XCTAssertGreaterThan(first.x, 0)
        XCTAssertGreaterThan(first.y, 0, "up-right at the first stop")
        let second = S.ghostPush(at: 1.1)
        XCTAssertLessThan(second.x, 0)
        XCTAssertLessThan(second.y, 0, "down-left at the second")
        for k in 0...160 {
            XCTAssertLessThanOrEqual(S.ghostPush(at: Double(k) / 100).length, 1 + 1e-9)
            // The stick drawn is the spot the ghost has the spoon at.
            if let aim = SpoonBallAimDemo.ghostAim(at: Double(k) / 100), aim.length < S.spotReach {
                XCTAssertEqual((S.spot(for: S.ghostPush(at: Double(k) / 100)) - aim).length, 0, accuracy: 1e-9)
            }
        }
        XCTAssertEqual(S.ghostPush(at: SpoonBallAimDemo.ghostAimSeconds + 0.1), .zero, "the press: no push")
        XCTAssertEqual(S.ghostPush(at: -1), .zero)
    }

    /// The client: a thumb landing on the stick ends the ghost and counts toward the "Aim" hint once a pitch; the
    /// spoon goes where the stick points; let go, it stays put; a pause lets the stick go at once. The swing
    /// carries the spoon where it was, and from the swing it is frozen. Each new pitch starts it in the middle
    /// again (John's video: the next pitch began with the spoon on the plate, where the last swing left it).
    func testTheClientMovesTheSpoonWhereTheStickPoints() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 4)
        let batter = BaseballClient(me: sim[0])
        batter.receive(sim.publicView(), at: 0)
        XCTAssertTrue(batter.isBatting)
        XCTAssertNotNil(batter.ghostStart, "the teaching ghost is waiting to play")

        // Idle: nothing moves.
        batter.stepAimStick(at: 0.1)
        batter.stepAimStick(at: 0.5)
        XCTAssertEqual(batter.batAim, .zero)

        // The thumb lands and pushes right: the spoon goes to the zone's right edge and a little past, no further.
        batter.aimStickMoved(Vec2(1, 0), at: 1)
        XCTAssertTrue(batter.ghostDone, "a touch ends the ghost")
        XCTAssertTrue(batter.aimTouching)
        XCTAssertEqual(batter.padPitches, 1, "counts toward the hint")
        var t = 1.0
        while t < 1.5 {
            t += 1.0 / 60
            batter.stepAimStick(at: t)
        }
        XCTAssertEqual(batter.batAim.x, S.spotReach, accuracy: 1e-9)
        XCTAssertEqual(batter.batAim.y, 0, accuracy: 1e-12)
        // A small move back is a small move.
        batter.aimStickMoved(Vec2(0.8, 0.2), at: t)
        while t < 2 {
            t += 1.0 / 60
            batter.stepAimStick(at: t)
        }
        XCTAssertEqual(batter.batAim.x, 0.8 * S.spotReach, accuracy: 1e-9)
        XCTAssertEqual(batter.batAim.y, 0.2 * S.spotReach, accuracy: 1e-9)

        // Let go: it stays put.
        batter.aimStickReleased(at: t)
        XCTAssertNil(batter.aimStick)
        XCTAssertFalse(batter.aimTouching)
        let left = batter.batAim
        batter.stepAimStick(at: t + 2)
        XCTAssertEqual(batter.batAim, left, "stays where it was left")

        // A pause lets it go at once.
        batter.aimStickMoved(Vec2(-1, 0), at: t + 3)
        batter.releaseHeldInputs(at: t + 3)
        XCTAssertNil(batter.aimStick)
        let paused = batter.batAim
        batter.stepAimStick(at: t + 4)
        XCTAssertEqual(batter.batAim, paused)

        // The swing carries the spoon where it is; from then on it is frozen, whatever the thumb does.
        try sim.send(.pitch(B.Aim(kind: .simmer, x: 0.4, y: -0.3, accuracy: 1)), as: sim[1])
        batter.receive(sim.publicView(), at: 30)
        let pitch = try XCTUnwrap(sim.state.pitch)
        let release = 30 + pitch.plateTime
        guard case let .swing(swing)? = batter.swing(at: release) else { return XCTFail("a swing") }
        XCTAssertEqual(try XCTUnwrap(swing.x), paused.x, accuracy: 1e-3)
        XCTAssertEqual(swing.height, paused.y, accuracy: 1e-3)
        batter.aimStickMoved(Vec2(0, -1), at: release + 0.1)
        batter.stepAimStick(at: release + 0.2)
        batter.stepAimStick(at: release + 0.5)
        XCTAssertEqual(batter.batAim, paused, "frozen from the swing")
        batter.aimStickReleased(at: release + 0.5)

        // Play on to the next pitch (the host takes it for a silent batter): the spoon starts it in the middle again.
        for _ in 0..<(60 * 20) where sim.state.phase != .aim {
            try sim.tick(1.0 / 30)
        }
        XCTAssertEqual(sim.state.phase, .aim)
        batter.receive(sim.publicView(), at: release + 30)
        XCTAssertEqual(batter.batAim, .zero, "back in the middle for the next pitch")
    }

    /// The stick is the thumb's: it runs in real seconds whatever the game's pace. The client steps on the match
    /// clock, which runs at the host's pace (`Baseball.clockRate`, 0.75), so 0.3 s of it is 0.4 real seconds, and
    /// the spoon eases exactly as `SpoonBallAimStick.follow` eases it over those real seconds. The pitcher's aim
    /// stick does the same with its speed (`step`).
    func testTheStickRunsInRealSecondsWhateverThePace() throws {
        let sim = GameSimulator<B>(playerCount: 2, seed: 4)
        let view = sim.publicView()
        let rate = B.clockRate(view)
        XCTAssertEqual(rate, B.pace, accuracy: 1e-9, "the host plays at the game's pace")
        XCTAssertLessThan(rate, 1)
        let batter = BaseballClient(me: sim[0])
        batter.receive(view, at: 0)
        batter.aimStickMoved(Vec2(1, 0), at: 1)
        var expected = Vec2.zero
        var t = 1.0
        for _ in 0..<3 {
            t += 0.02
            batter.stepAimStick(at: t)
            expected = S.follow(aim: expected, toward: S.spot(for: Vec2(1, 0)), dt: 0.02 / rate)
        }
        XCTAssertEqual(batter.batAim.x, expected.x, accuracy: 1e-12)
        XCTAssertEqual(S.realSeconds(0.3, view: view), 0.4, accuracy: 1e-9)
        // Further than the paced clock alone would take it.
        var paced = Vec2.zero
        for _ in 0..<3 { paced = S.follow(aim: paced, toward: S.spot(for: Vec2(1, 0)), dt: 0.02) }
        XCTAssertGreaterThan(batter.batAim.x, paced.x * 1.05)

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
