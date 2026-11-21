import XCTest
import Foundation
import GameCore
import RealtimeKit
@testable import Baseball

/// The two ways to pitch (`SpoonBallPitchMode`): hold and let go (`SpoonBallHoldPitch`) and draw the pitch
/// (`SpoonBallDrawPitch`), the pitching aim stick, and the defaults that follow Easy and Pro. Both modes end in the
/// same `.pitch(Aim)` the host has always judged.
final class BaseballPitchModesTests: XCTestCase {
    typealias B = Baseball
    typealias D = SpoonBallDrawPitch
    typealias H = SpoonBallHoldPitch

    // MARK: Defaults and the phone setting

    func testTheDefaultsFollowEasyAndPro() {
        XCTAssertEqual(SpoonBallPitchMode.defaultMode(for: .easy), .hold)
        XCTAssertEqual(SpoonBallPitchMode.defaultMode(for: .pro), .draw)
        XCTAssertEqual(SpoonBallPitchMode(stored: nil, level: .easy), .hold)
        XCTAssertEqual(SpoonBallPitchMode(stored: nil, level: .pro), .draw)
        XCTAssertEqual(SpoonBallPitchMode(stored: "nonsense", level: .pro), .draw, "an unknown pick is the default")
        XCTAssertEqual(SpoonBallPitchMode(stored: "draw", level: .easy), .draw, "a pick sticks")
        XCTAssertEqual(SpoonBallPitchMode(stored: "hold", level: .pro), .hold)
        XCTAssertNotEqual(SpoonBallPitchMode.storageKey(for: .easy), SpoonBallPitchMode.storageKey(for: .pro),
                          "one pick per level, so each level keeps its own default")
    }

    /// The lobby row every player sees: its default follows the level the host picked, and it never touches the
    /// host's settings (no new lobby setting, nothing on the wire).
    func testThePhoneSettingFollowsTheHostsLevel() throws {
        let easy = try XCTUnwrap(B.phoneSettings(lobby: [:]).first)
        XCTAssertEqual(B.phoneSettings(lobby: [:]).count, 1)
        XCTAssertEqual(easy.setting.defaultChoice, SpoonBallPitchMode.hold.rawValue)
        XCTAssertEqual(easy.storageKey, SpoonBallPitchMode.storageKey(for: .easy))
        let pro = try XCTUnwrap(B.phoneSettings(lobby: ["difficulty": "pro"]).first)
        XCTAssertEqual(pro.setting.defaultChoice, SpoonBallPitchMode.draw.rawValue)
        XCTAssertEqual(pro.storageKey, SpoonBallPitchMode.storageKey(for: .pro))
        XCTAssertEqual(Set(pro.setting.choices.map(\.id)), Set(SpoonBallPitchMode.allCases.map(\.rawValue)))
        XCTAssertEqual(pro.value(stored: nil), "draw")
        XCTAssertEqual(pro.value(stored: "hold"), "hold")
        XCTAssertEqual(pro.value(stored: "sideways"), "draw")
        XCTAssertEqual(B.settings.map(\.id), ["difficulty"], "the host's settings are as they were")
        // The catalog's type-erased game hands the same rows to the lobby.
        let game = AnyGame(B.self)
        XCTAssertEqual(game.phoneSettings(lobby: ["difficulty": "pro"]), [pro])
    }

    // MARK: Hold and let go

    /// Letting go in the gold is Perfect (accuracy 1), in the blue Good (0.55 up), early Hanging and late Wild,
    /// each worse the further from the gold; holding to the top throws by itself.
    func testHoldTimingBecomesAccuracy() {
        for kind in B.PitchKind.allCases {
            let perfect = H.perfectHold(kind), good = H.goodHold(kind)
            XCTAssertLessThan(good.lowerBound, perfect.lowerBound)
            XCTAssertGreaterThan(good.upperBound, perfect.upperBound)
            XCTAssertLessThan(good.upperBound, H.boilsOverAfter(kind))
            func grade(_ held: Double) -> (B.PitchGrade, Double) {
                let r = H.needle(held: held, kind: kind)
                return (B.pitchGrade(release: r, kind: kind), B.pitchExecution(release: r, kind: kind))
            }
            let middle = (perfect.lowerBound + perfect.upperBound) / 2
            XCTAssertEqual(grade(middle).0, .perfect, "\(kind)")
            XCTAssertEqual(grade(middle).1, 1, "\(kind)")
            let earlyGood = (good.lowerBound + perfect.lowerBound) / 2
            XCTAssertEqual(grade(earlyGood).0, .good, "\(kind)")
            XCTAssertGreaterThanOrEqual(grade(earlyGood).1, 0.55)
            XCTAssertLessThan(grade(earlyGood).1, 1)
            let lateGood = (good.upperBound + perfect.upperBound) / 2
            XCTAssertEqual(grade(lateGood).0, .good, "\(kind)")
            XCTAssertEqual(grade(good.lowerBound - 0.08).0, .hanging, "\(kind) let go early")
            XCTAssertLessThan(grade(good.lowerBound - 0.08).1, 0.55)
            XCTAssertEqual(grade(good.upperBound + 0.04).0, .wild, "\(kind) held too long")
            XCTAssertLessThan(grade(good.upperBound + 0.04).1, 0.55)
            // Further from the gold is never better.
            var last = 1.0
            for held in stride(from: middle, through: 0, by: -0.02) {
                let a = grade(held).1
                XCTAssertLessThanOrEqual(a, last + 1e-9)
                last = a
            }
            XCTAssertEqual(H.seconds(toReach: kind.sweetSpot, kind: kind),
                           kind.chargeSeconds * pow(kind.sweetSpot, 1 / 1.5), accuracy: 1e-12)
        }
    }

    /// The hold mode's pitch, as the client sends it, is valid and the host judges it as the meter showed.
    func testAHeldPitchIsOneTheHostAccepts() throws {
        for kind in B.PitchKind.allCases {
            for (held, expected) in [((H.perfectHold(kind).lowerBound + H.perfectHold(kind).upperBound) / 2,
                                      B.PitchGrade.perfect),
                                     (0.05, .hanging), (H.goodHold(kind).upperBound + 0.05, .wild)] {
                var sim = GameSimulator<B>(playerCount: 2, seed: 7)
                let pitcher = try XCTUnwrap(sim.publicView().pitcher)
                let aim = H.aim(kind: kind, target: Vec2(0.4, -0.3), held: held)
                XCTAssertTrue((0...1).contains(aim.accuracy))
                try sim.send(.pitch(aim), as: pitcher)
                XCTAssertEqual(sim.state.pitch?.grade, expected, "\(kind) held \(held)")
                XCTAssertEqual(sim.state.pitch?.aimX, 0.4)
            }
        }
    }

    /// Through the client: the target starts down the middle, the stick moves it, the Throw hold winds up and
    /// letting go in the gold throws a Perfect pitch at the target.
    func testHoldModeThroughTheClient() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 5)
        let pitcher = BaseballClient(me: sim[1])
        pitcher.receive(sim.publicView(), at: 0)
        pitcher.resetAimIfNeeded()
        XCTAssertNil(pitcher.aimTarget)
        pitcher.startAiming()
        XCTAssertEqual(pitcher.aimTarget, .zero, "the target starts down the middle, so the preview shows")
        pitcher.pitchStickMoved(Vec2(1, 0), mirrored: false, at: 0)
        for k in 1...15 { pitcher.stepPitchAim(at: Double(k) * 0.02) }
        pitcher.pitchStickReleased(at: 0.3)
        let moved = try XCTUnwrap(pitcher.aimTarget)
        XCTAssertGreaterThan(moved.x, 0.3, "pushed right, it moved right")
        XCTAssertEqual(moved.y, 0, accuracy: 1e-9)
        pitcher.pitchKind = .swirl
        pitcher.beginWindUp(at: 1)
        let held = (H.perfectHold(.swirl).lowerBound + H.perfectHold(.swirl).upperBound) / 2
        let action = try XCTUnwrap(pitcher.throwPitch(at: 1 + held * B.clockRate(sim.publicView())))
        guard case let .pitch(aim) = action else { return XCTFail() }
        XCTAssertEqual(aim.x, B.round(moved.x, 2), accuracy: 1e-9)
        try sim.send(action, as: sim[1])
        XCTAssertEqual(sim.state.pitch?.grade, .perfect)
    }

    /// The phone's match clock runs at the game's pace (`Baseball.clockRate`), but a hold and a stroke are a
    /// person's own timing: the same real hold lands the needle in the same place, and the same stroke drawn at the
    /// same real speed grades the same, at the slowed pace (0.75) and at full speed (1).
    func testHoldAndStrokeCountRealSecondsAtAnyPace() throws {
        let sim = GameSimulator<B>(playerCount: 2, seed: 5)
        let slowed = sim.publicView()
        var full = slowed
        full.pace = nil
        XCTAssertEqual(B.clockRate(slowed), B.pace)
        XCTAssertEqual(B.clockRate(full), 1)
        func aiming(_ view: B.PublicView, _ kind: B.PitchKind) -> BaseballClient {
            let pitcher = BaseballClient(me: sim[1])
            pitcher.receive(view, at: 0)
            pitcher.resetAimIfNeeded()
            pitcher.startAiming()
            pitcher.pitchKind = kind
            return pitcher
        }
        for kind in B.PitchKind.allCases {
            // Hold: the same real seconds, however many match-clock seconds that is.
            let perfect = (H.perfectHold(kind).lowerBound + H.perfectHold(kind).upperBound) / 2
            for held in [0.2, perfect, H.goodHold(kind).upperBound + 0.05] {
                var releases: [Double] = []
                for view in [slowed, full] {
                    let rate = B.clockRate(view)
                    let pitcher = aiming(view, kind)
                    pitcher.beginWindUp(at: 1)
                    XCTAssertEqual(try XCTUnwrap(pitcher.heldSeconds(at: 1 + held * rate)), held, accuracy: 1e-9)
                    XCTAssertEqual(try XCTUnwrap(pitcher.needle(at: 1 + held * rate)), H.needle(held: held, kind: kind),
                                   accuracy: 1e-9)
                    guard case let .pitch(aim) = try XCTUnwrap(pitcher.throwPitch(at: 1 + held * rate)) else {
                        return XCTFail()
                    }
                    releases.append(try XCTUnwrap(aim.release))
                }
                XCTAssertEqual(releases[0], releases[1], accuracy: 1e-9, "\(kind) held \(held) real seconds")
            }
            let boil = H.boilsOverAfter(kind)
            for view in [slowed, full] {
                let rate = B.clockRate(view)
                let pitcher = aiming(view, kind)
                pitcher.beginWindUp(at: 1)
                XCTAssertNil(pitcher.throwIfBoiledOver(at: 1 + (boil - 0.05) * rate), "\(kind) not yet at \(rate)")
                XCTAssertNotNil(pitcher.throwIfBoiledOver(at: 1 + (boil + 0.05) * rate), "\(kind) boils at \(rate)")
            }

            // Draw: the same stroke at the same real speed (slow, on pace, quick) grades the same at either pace,
            // scored directly and through the client.
            for real in [D.tempo(kind).lowerBound * 0.6, pace(kind), D.tempo(kind).upperBound * 1.4] {
                for level in SpoonBallDifficulty.allCases {
                    let reference = try XCTUnwrap(D.score(stroke(kind, seconds: real), kind: kind, level: level))
                    for view in [slowed, full] {
                        let rate = B.clockRate(view)
                        // On the phone, `real` seconds of drawing take `real * rate` on the match clock.
                        let timed = stroke(kind, seconds: real * rate)
                        let score = try XCTUnwrap(D.score(timed, kind: kind, level: level, clockRate: rate))
                        XCTAssertEqual(score.grade, reference.grade, "\(kind) \(real)s on \(level) at \(rate)")
                        XCTAssertEqual(score.quality, reference.quality, accuracy: 1e-9)
                        guard level == view.level else { continue }
                        let thrown = try XCTUnwrap(aiming(view, kind).throwDrawn(timed, mirrored: false, at: 1))
                        XCTAssertEqual(thrown.score.grade, reference.grade, "\(kind) \(real)s drawn at \(rate)")
                        XCTAssertEqual(thrown.score.quality, reference.quality, accuracy: 1e-9)
                    }
                }
            }
        }
        // Read on the match clock as if it were real time, the stroke on pace would look a quarter slower: the
        // rate is what keeps a quick Sizzler quick.
        let quick = stroke(.sizzler, seconds: D.tempo(.sizzler).lowerBound * B.pace)
        let asReal = try XCTUnwrap(D.score(quick, kind: .sizzler, level: .pro, clockRate: B.pace))
        let asGame = try XCTUnwrap(D.score(quick, kind: .sizzler, level: .pro))
        XCTAssertNotEqual(asReal.quality, asGame.quality, accuracy: 1e-6)
    }

    // MARK: The pitching aim stick

    /// The stick moves the target as fast as it is pushed, stops when let go, never past the aim range, and only
    /// for the pitcher while aiming; a new pitch starts again from the middle.
    func testThePitchingStickMovesTheTarget() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 9)
        let pitcher = BaseballClient(me: sim[1])
        let batter = BaseballClient(me: sim[0])
        pitcher.receive(sim.publicView(), at: 0)
        batter.receive(sim.publicView(), at: 0)
        pitcher.resetAimIfNeeded()
        batter.resetAimIfNeeded()
        batter.startAiming()
        batter.pitchStickMoved(Vec2(1, 1), mirrored: false, at: 0)
        XCTAssertNil(batter.aimTarget, "the batter has no pitch to aim")
        XCTAssertNil(batter.pitchStick)

        pitcher.pitchStickMoved(Vec2(0, 1), mirrored: false, at: 0)
        for k in 1...300 { pitcher.stepPitchAim(at: Double(k) * 0.02) }
        let top = try XCTUnwrap(pitcher.aimTarget)
        XCTAssertEqual(top.y, B.aimLimit, accuracy: 1e-9, "held up, it stops at the top of the range")
        pitcher.pitchStickReleased(at: 6)
        for k in 1...20 { pitcher.stepPitchAim(at: 6 + Double(k) * 0.02) }
        XCTAssertEqual(pitcher.aimTarget, top, "let go, it stays put")
        pitcher.nudgeTarget(Vec2(-0.25, -0.25), mirrored: false, at: 7)
        XCTAssertEqual(pitcher.aimTarget?.x ?? 0, -0.25, accuracy: 1e-9)
        XCTAssertEqual(pitcher.aimTarget?.y ?? 0, B.aimLimit - 0.25, accuracy: 1e-9)
        pitcher.nudgeTarget(Vec2(0.25, 0), mirrored: true, at: 7.5)
        XCTAssertEqual(pitcher.aimTarget?.x ?? 0, -0.5, accuracy: 1e-9, "mirrored, the screen's right is the zone's -x")

        // A pause lets the stick go.
        pitcher.pitchStickMoved(Vec2(1, 0), mirrored: false, at: 8)
        XCTAssertNotNil(pitcher.pitchStick)
        pitcher.releaseHeldInputs(at: 8.1)
        XCTAssertNil(pitcher.pitchStick)

        // Once thrown, the stick does nothing.
        try sim.send(.pitch(B.Aim(kind: .swirl, x: 0, y: 0, accuracy: 1)), as: sim[1])
        pitcher.receive(sim.publicView(), at: 9)
        let before = pitcher.aimTarget
        pitcher.pitchStickMoved(Vec2(1, 0), mirrored: false, at: 9)
        pitcher.stepPitchAim(at: 9.02)
        XCTAssertNil(pitcher.pitchStick)
        XCTAssertEqual(pitcher.aimTarget, before)
    }

    // MARK: Draw the pitch

    /// A stroke along `kind`'s guide: scaled about its start by `scale`, moved by `shift` (guide units), wobbled
    /// sideways by up to `wobble`, taking `seconds`.
    private func stroke(_ kind: B.PitchKind, seconds: Double, scale: Double = 1, shift: Vec2 = .zero,
                        wobble: Double = 0, reversed: Bool = false, along path: [Vec2]? = nil) -> [D.Sample] {
        var points = path ?? D.guide(kind)
        if reversed { points.reverse() }
        let start = points[0]
        let n = points.count
        return points.enumerated().map { i, p in
            let t = Double(i) / Double(n - 1)
            let w = wobble * sin(t * 9.3) * sin(t * 3.1 + 0.4)
            let q = start + (p - start) * scale + shift + Vec2(w, -0.6 * w)
            return D.Sample(q, time: 10 + seconds * t)
        }
    }

    /// The middle of each pitch's pace.
    private func pace(_ kind: B.PitchKind) -> Double { (D.tempo(kind).lowerBound + D.tempo(kind).upperBound) / 2 }

    /// The guide traced at the pitch's pace is Perfect at both levels, on the target, with nothing to nudge.
    func testATracedShapeIsPerfect() throws {
        for level in SpoonBallDifficulty.allCases {
            for kind in B.PitchKind.allCases {
                let score = try XCTUnwrap(D.score(stroke(kind, seconds: pace(kind)), kind: kind, level: level))
                XCTAssertEqual(score.grade, .perfect, "\(kind) on \(level): \(score)")
                XCTAssertEqual(score.accuracy, 1)
                XCTAssertTrue(score.hitTarget)
                XCTAssertEqual(score.nudge, .zero)
                XCTAssertGreaterThan(score.quality, 0.95)
            }
        }
    }

    /// A kid's stroke, a bit wobbly, a bit small and not quite on the start, is still Good or better on Pro.
    func testAWobblyRightStrokeIsStillGood() throws {
        for kind in B.PitchKind.allCases {
            let s = stroke(kind, seconds: pace(kind) * 1.2, scale: 0.85, shift: Vec2(0.06, -0.05), wobble: 0.07)
            let score = try XCTUnwrap(D.score(s, kind: kind, level: .pro))
            XCTAssertTrue(score.grade == .good || score.grade == .perfect, "\(kind): \(score)")
            let easy = try XCTUnwrap(D.score(s, kind: kind, level: .easy))
            XCTAssertGreaterThanOrEqual(easy.quality, score.quality, "Easy is never stricter")
        }
    }

    /// The wrong shape never passes for the right one: a straight flick for the Swirl or the Simmer, a curl for
    /// the Sizzler, or the shape drawn backwards, misses the Good band on Pro, however quick and on target.
    func testTheWrongShapeIsNotGood() throws {
        for kind in [B.PitchKind.swirl, .simmer] {
            // A straight line from the guide's start to its end.
            let path = (0..<20).map { D.start(kind) + (D.target(kind) - D.start(kind)) * (Double($0) / 19) }
            let score = try XCTUnwrap(D.score(stroke(kind, seconds: pace(kind), along: path), kind: kind, level: .pro))
            XCTAssertFalse(score.grade == .good || score.grade == .perfect, "a line for the \(kind): \(score)")
            let easy = try XCTUnwrap(D.score(stroke(kind, seconds: pace(kind), along: path), kind: kind, level: .easy))
            XCTAssertNotEqual(easy.grade, .perfect, "not even on Easy")
        }
        let curl = try XCTUnwrap(D.score(stroke(.sizzler, seconds: 0.2, along: D.guide(.swirl)), kind: .sizzler,
                                         level: .pro))
        XCTAssertFalse(curl.grade == .good || curl.grade == .perfect, "a curl for the Sizzler: \(curl)")
        for kind in B.PitchKind.allCases {
            let back = try XCTUnwrap(D.score(stroke(kind, seconds: pace(kind), reversed: true), kind: kind, level: .pro))
            XCTAssertFalse(back.grade == .good || back.grade == .perfect, "\(kind) backwards: \(back)")
        }
    }

    /// Pace and length: a slow, dragged Sizzler or one cut short hangs (under-powered); a rushed Simmer or one
    /// flung far past the ring goes wild (over-powered).
    func testPaceAndLengthPickTheMissesSide() throws {
        let slow = try XCTUnwrap(D.score(stroke(.sizzler, seconds: 1.4), kind: .sizzler, level: .pro))
        XCTAssertLessThan(slow.power, 0)
        XCTAssertLessThan(slow.speed, 0.5)
        XCTAssertEqual(slow.grade, .hanging, "\(slow)")
        let short = try XCTUnwrap(D.score(stroke(.sizzler, seconds: 0.12, scale: 0.3), kind: .sizzler, level: .pro))
        XCTAssertLessThan(short.power, 0)
        XCTAssertFalse(short.hitTarget)
        let rushed = try XCTUnwrap(D.score(stroke(.simmer, seconds: 0.06), kind: .simmer, level: .pro))
        XCTAssertGreaterThan(rushed.power, 0)
        XCTAssertEqual(rushed.grade, .wild, "\(rushed)")
        let flung = try XCTUnwrap(D.score(stroke(.sizzler, seconds: 0.2, scale: 2.6), kind: .sizzler, level: .pro))
        XCTAssertGreaterThan(flung.power, 0)
        XCTAssertEqual(flung.grade, .wild, "\(flung)")
    }

    /// A tap, or a smudge too short to be a stroke, throws nothing.
    func testATapThrowsNothing() {
        XCTAssertNil(D.score([], kind: .swirl, level: .pro))
        XCTAssertNil(D.score([D.Sample(Vec2(0, 0), time: 1)], kind: .swirl, level: .pro))
        XCTAssertNil(D.score([D.Sample(Vec2(0, 0), time: 1), D.Sample(Vec2(0.1, 0.1), time: 1.1)], kind: .swirl,
                             level: .pro))
        XCTAssertNil(D.score([D.Sample(Vec2(.nan, 0), time: 1), D.Sample(Vec2(0.1, 0.1), time: 1.1)], kind: .swirl,
                             level: .pro))
    }

    /// Finishing off the ring nudges the pitch that way a little (left and right swapped for the camera behind
    /// the mound), never past the aim range; finishing on it nudges nothing.
    func testTheFinishNudgesThePitch() throws {
        let right = try XCTUnwrap(D.score(stroke(.sizzler, seconds: 0.15, shift: Vec2(0.5, 0)), kind: .sizzler,
                                          level: .pro))
        XCTAssertGreaterThan(right.nudge.x, 0)
        XCTAssertLessThanOrEqual(right.nudge.length, D.largestNudge + 1e-9)
        XCTAssertGreaterThan(D.aim(kind: .sizzler, target: .zero, score: right, mirrored: false).x, 0)
        XCTAssertLessThan(D.aim(kind: .sizzler, target: .zero, score: right, mirrored: true).x, 0)
        let corner = D.aim(kind: .sizzler, target: Vec2(B.aimLimit, B.aimLimit), score: right, mirrored: false)
        XCTAssertLessThanOrEqual(abs(corner.x), B.aimLimit)
        XCTAssertLessThanOrEqual(abs(corner.y), B.aimLimit)
    }

    /// Whatever is drawn (huge, tiny, far off, scribbled, instant or slow), a stroke that counts throws a pitch
    /// the host accepts, judged as the stroke's score says, at the aim (nudged at most `largestNudge`).
    func testEveryDrawnPitchIsOneTheHostAccepts() throws {
        var rng = GameRNG(seed: 3)
        for trial in 0..<60 {
            let kind = B.PitchKind.allCases[trial % 3]
            let level: SpoonBallDifficulty = trial % 2 == 0 ? .easy : .pro
            let sim = GameSimulator<B>(playerCount: 2, seed: UInt64(trial + 1))
            let pitcherID = try XCTUnwrap(sim.publicView().pitcher)
            let spot = Vec2(Double.random(in: -2...2, using: &rng), Double.random(in: -2...2, using: &rng))
            // A fresh pitcher for each stroke: one pitch goes out per aim.
            func aiming() -> BaseballClient {
                let pitcher = BaseballClient(me: pitcherID)
                pitcher.receive(sim.publicView(), at: 0)
                pitcher.resetAimIfNeeded()
                pitcher.startAiming()
                pitcher.placeTarget(spot, at: 0)
                pitcher.pitchKind = kind
                return pitcher
            }
            let n = Int.random(in: 3...40, using: &rng)
            var t = 0.0
            let samples: [D.Sample] = (0..<n).map { _ in
                t += Double.random(in: 0...0.2, using: &rng)
                return D.Sample(Vec2(Double.random(in: -4...4, using: &rng), Double.random(in: -4...4, using: &rng)),
                                time: t)
            }
            let shaped = stroke(kind, seconds: Double.random(in: 0.02...2, using: &rng),
                                scale: Double.random(in: 0.2...3, using: &rng),
                                shift: Vec2(Double.random(in: -1...1, using: &rng), Double.random(in: -1...1, using: &rng)),
                                wobble: Double.random(in: 0...0.4, using: &rng))
            for s in [samples, shaped] {
                let pitcher = aiming()
                guard let thrown = pitcher.throwDrawn(s, mirrored: trial % 4 < 2, at: 1) else {
                    XCTAssertNil(D.score(s, kind: kind, level: level))
                    continue
                }
                guard case let .pitch(aim) = thrown.action else { return XCTFail() }
                XCTAssertLessThanOrEqual(abs(aim.x), B.aimLimit)
                XCTAssertLessThanOrEqual(abs(aim.y), B.aimLimit)
                XCTAssertTrue((0...1).contains(aim.accuracy))
                XCTAssertTrue((0...1).contains(aim.release ?? -1))
                let target = try XCTUnwrap(pitcher.aimTarget)
                XCTAssertLessThanOrEqual(Vec2(aim.x - target.x, aim.y - target.y).length, D.largestNudge + 0.011)
                var copy = sim
                try copy.send(thrown.action, as: pitcherID)
                XCTAssertEqual(copy.state.pitch?.grade, thrown.score.grade)
            }
        }
    }

    /// Not mine, mid wind-up or a tap: nothing is thrown. And one pitch an aim: once one went out (let go, drawn
    /// or VoiceOver's Throw), nothing more winds up or throws until the next pitch.
    func testOnlyMyStrokeThrows() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 5)
        let pitcher = BaseballClient(me: sim[1])
        let batter = BaseballClient(me: sim[0])
        pitcher.receive(sim.publicView(), at: 0)
        batter.receive(sim.publicView(), at: 0)
        pitcher.resetAimIfNeeded()
        let good = stroke(.swirl, seconds: 0.4)
        XCTAssertNil(batter.throwDrawn(good, mirrored: true, at: 1))
        XCTAssertNil(batter.accessiblePitch())
        XCTAssertNil(pitcher.throwDrawn([D.Sample(.zero, time: 0)], mirrored: true, at: 1))
        pitcher.startAiming()
        pitcher.beginWindUp(at: 1)
        XCTAssertNil(pitcher.throwDrawn(good, mirrored: true, at: 1.1), "not while a hold is winding up")
        XCTAssertNotNil(pitcher.throwPitch(at: 1.2))
        XCTAssertTrue(pitcher.pitchSent)
        XCTAssertNil(pitcher.throwDrawn(good, mirrored: true, at: 1.3), "the hold's pitch already went")
        XCTAssertNil(pitcher.accessiblePitch())
        pitcher.beginWindUp(at: 1.4)
        XCTAssertNil(pitcher.windStart)

        // Drawn first, the same.
        let drawer = BaseballClient(me: sim[1])
        drawer.receive(sim.publicView(), at: 0)
        drawer.resetAimIfNeeded()
        drawer.startAiming()
        let drawn = try XCTUnwrap(drawer.throwDrawn(good, mirrored: true, at: 1))
        XCTAssertNil(drawer.throwDrawn(good, mirrored: true, at: 1.5))
        drawer.beginWindUp(at: 1.6)
        XCTAssertNil(drawer.windStart)

        // The next pitch is a fresh aim.
        let first = sim.publicView().pitchNumber
        try sim.send(drawn.action, as: sim[1])
        let pitch = try XCTUnwrap(sim.publicView().pitch)
        while B.phaseElapsed(sim.state) < pitch.plateTime + 0.35 { try sim.tick(B.dt) }
        try sim.send(.take(pitch.number), as: sim[0])
        for _ in 0..<3000 where !(sim.publicView().phase == .aim && sim.publicView().pitchNumber != first) {
            try sim.tick(B.dt)
        }
        XCTAssertEqual(sim.publicView().phase, .aim)
        XCTAssertEqual(sim.publicView().pitcher, sim[1])
        drawer.receive(sim.publicView(), at: 40)
        drawer.resetAimIfNeeded()
        XCTAssertFalse(drawer.pitchSent)
        XCTAssertNotNil(drawer.accessiblePitch(), "VoiceOver's Throw, once")
        XCTAssertNil(drawer.accessiblePitch())
    }

    /// Held to the top with the thumb still down, the wind-up boils over and throws by itself; the thumb jiggling
    /// before it lifts can't wind up a second pitch.
    func testABoilOverThrowsOnce() throws {
        let sim = GameSimulator<B>(playerCount: 2, seed: 6)
        let pitcher = BaseballClient(me: sim[1])
        pitcher.receive(sim.publicView(), at: 0)
        pitcher.resetAimIfNeeded()
        pitcher.startAiming()
        pitcher.pitchKind = .sizzler
        pitcher.beginWindUp(at: 1)
        let rate = B.clockRate(sim.publicView())
        XCTAssertNotNil(pitcher.throwIfBoiledOver(at: 1 + (H.boilsOverAfter(.sizzler) + 0.01) * rate))
        pitcher.beginWindUp(at: 2.2)
        XCTAssertNil(pitcher.windStart)
        XCTAssertNil(pitcher.throwPitch(at: 2.5))
        XCTAssertNil(pitcher.throwIfBoiledOver(at: 5))
    }

    /// Switching to draw mid-hold (the "..." menu) lets the wind-up go unthrown: it can't boil over into a pitch
    /// the player never threw, nothing is sent, and the stroke that follows isn't refused for a wind-up that is
    /// still going.
    func testAModeChangeLetsAWindUpGoUnthrown() throws {
        let sim = GameSimulator<B>(playerCount: 2, seed: 6)
        let pitcher = BaseballClient(me: sim[1])
        pitcher.receive(sim.publicView(), at: 0)
        pitcher.resetAimIfNeeded()
        pitcher.startAiming()
        pitcher.pitchKind = .sizzler
        XCTAssertFalse(pitcher.cancelWindUp(), "nothing to let go")
        pitcher.beginWindUp(at: 1)
        XCTAssertTrue(pitcher.cancelWindUp())
        XCTAssertNil(pitcher.windStart)
        XCTAssertFalse(pitcher.pitchSent)
        XCTAssertNil(pitcher.throwIfBoiledOver(at: 1 + 10 * H.boilsOverAfter(.sizzler)), "it never boils over")
        XCTAssertNil(pitcher.throwPitch(at: 20), "and the lift throws nothing")
        let good = stroke(.sizzler, seconds: pace(.sizzler) * B.clockRate(sim.publicView()))
        XCTAssertNotNil(pitcher.throwDrawn(good, mirrored: true, at: 21), "a stroke now throws")
    }

    /// Near an edge the guide is laid slid in from under the thumb (`anchor(for:kind:in:)`), but the stroke is
    /// measured from where the thumb landed: the shape traced from the thumb is Perfect, on the ring and nudges
    /// nothing, however far the guide slid, on the 667 and 852 phones' drawing halves.
    func testATraceUnderASlidGuideIsPerfect() throws {
        let surfaces = [CGRect(x: 6, y: 6, width: 321, height: 284), CGRect(x: 6, y: 6, width: 414, height: 302)]
        for surface in surfaces {
            for kind in B.PitchKind.allCases {
                for touch in [CGPoint(x: surface.maxX - 4, y: surface.maxY - 4), CGPoint(x: surface.minX + 4, y: surface.minY + 4),
                              CGPoint(x: surface.maxX - 10, y: surface.midY), CGPoint(x: surface.midX, y: surface.midY)] {
                    let anchor = D.anchor(for: touch, kind: kind, in: surface)
                    // The guide's shape, drawn from where the thumb landed, at the pitch's pace.
                    let guide = D.guide(kind)
                    let samples = guide.enumerated().map { i, g -> D.Sample in
                        let p = D.point(g, anchor: touch, kind: kind)
                        let t = pace(kind) * Double(i) / Double(guide.count - 1)
                        return D.Sample(D.unit(p, touchStart: touch, anchor: anchor, kind: kind), time: 10 + t)
                    }
                    for level in SpoonBallDifficulty.allCases {
                        let score = try XCTUnwrap(D.score(samples, kind: kind, level: level))
                        XCTAssertEqual(score.grade, .perfect, "\(kind) at \(touch), slid to \(anchor): \(score)")
                        XCTAssertTrue(score.hitTarget, "\(kind) at \(touch)")
                        XCTAssertEqual(score.nudge, .zero, "\(kind) at \(touch)")
                    }
                }
            }
        }
        // And the slide is real near the corner, so the test means something.
        let corner = CGPoint(x: 323, y: 286)
        XCTAssertGreaterThan(abs(D.anchor(for: corner, kind: .simmer, in: surfaces[0]).x - corner.x), 20)
    }

    /// What is drawn is what is scored: the guide and ring drawn while the thumb is down (`drawnGuide`) start under
    /// the thumb, and tracing them exactly is Perfect, ends on the ring's centre and nudges nothing, near an edge
    /// too. Traced where the slid guide used to be drawn (at the anchor), the same stroke ends off the ring by the
    /// whole slide.
    func testTheDrawnGuideIsTheOneScored() throws {
        let surfaces = [CGRect(x: 6, y: 6, width: 321, height: 284), CGRect(x: 6, y: 6, width: 414, height: 302)]
        var slid = 0
        for surface in surfaces {
            for kind in B.PitchKind.allCases {
                for touch in [CGPoint(x: surface.maxX - 4, y: surface.maxY - 4),
                              CGPoint(x: surface.minX + 4, y: surface.minY + 4),
                              CGPoint(x: surface.maxX - 10, y: surface.midY), CGPoint(x: surface.midX, y: surface.midY)] {
                    let anchor = D.anchor(for: touch, kind: kind, in: surface)
                    let drawn = D.drawnGuide(kind, touchStart: touch, anchor: anchor)
                    XCTAssertEqual(drawn.count, D.guidePoints)
                    XCTAssertEqual(drawn[0].x, touch.x, accuracy: 1e-9, "\(kind): the guide starts under the thumb")
                    XCTAssertEqual(drawn[0].y, touch.y, accuracy: 1e-9)
                    // The ring drawn at the guide's end is the ring scored.
                    let ring = D.unit(drawn[drawn.count - 1], touchStart: touch, anchor: anchor, kind: kind)
                    XCTAssertEqual(ring.x, D.target(kind).x, accuracy: 1e-9)
                    XCTAssertEqual(ring.y, D.target(kind).y, accuracy: 1e-9)
                    func traced(_ points: [CGPoint]) -> [D.Sample] {
                        points.enumerated().map { i, p in
                            D.Sample(D.unit(p, touchStart: touch, anchor: anchor, kind: kind),
                                     time: 10 + pace(kind) * Double(i) / Double(points.count - 1))
                        }
                    }
                    for level in SpoonBallDifficulty.allCases {
                        let score = try XCTUnwrap(D.score(traced(drawn), kind: kind, level: level))
                        XCTAssertEqual(score.grade, .perfect, "\(kind) at \(touch) on \(level): \(score)")
                        XCTAssertTrue(score.hitTarget)
                        XCTAssertEqual(score.miss.length, 0, accuracy: 1e-9)
                        XCTAssertEqual(score.nudge, .zero)
                    }
                    // The old drawing, at the slid anchor: its end misses the scored ring by the slide.
                    let old = D.guide(kind).map { D.point($0, anchor: anchor, kind: kind) }
                    let slide = Double(hypot(anchor.x - touch.x, anchor.y - touch.y))
                    let oldScore = try XCTUnwrap(D.score(traced(old), kind: kind, level: .pro))
                    XCTAssertEqual(oldScore.miss.length, slide / Double(D.drawScale), accuracy: 1e-9)
                    if slide > 1 { slid += 1 }
                }
            }
        }
        XCTAssertGreaterThan(slid, 4, "some guides slid, so the test means something")
    }

    /// The guide laid under a thumb near an edge slides in to stay on the drawing surface, and a point and its
    /// guide units round-trip.
    func testTheGuideStaysOnTheSurface() {
        let surface = CGRect(x: 333, y: 60, width: 334, height: 315)
        for kind in B.PitchKind.allCases {
            for touch in [CGPoint(x: 660, y: 370), CGPoint(x: 340, y: 65), CGPoint(x: 500, y: 200)] {
                let anchor = D.anchor(for: touch, kind: kind, in: surface)
                let box = D.footprint(kind, anchor: anchor)
                XCTAssertTrue(surface.insetBy(dx: -0.01, dy: -0.01).contains(box), "\(kind) at \(touch): \(box)")
                let p = CGPoint(x: 512, y: 230)
                let back = D.point(D.unit(p, anchor: anchor, kind: kind), anchor: anchor, kind: kind)
                XCTAssertEqual(back.x, p.x, accuracy: 1e-9)
                XCTAssertEqual(back.y, p.y, accuracy: 1e-9)
            }
            XCTAssertEqual(D.anchor(for: CGPoint(x: 500, y: 300), kind: kind, in: surface).x, 500,
                           "\(kind): in the open it starts under the thumb")
        }
    }
}
