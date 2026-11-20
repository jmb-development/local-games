import XCTest
import Foundation
import GameCore
import RealtimeKit
@testable import Baseball

/// The optional throw meter (`Baseball.throwMeter`, off for now): the needle, the host's verdict on a release
/// (deterministic: the same match and release give the same throw), what a slow or wide throw does, the phone's
/// hold, and the message (one optional field, left out without the meter, so the wire stays at version 3).
final class BaseballThrowMeterTests: XCTestCase {
    typealias B = Baseball

    func testTheMeterIsOffForNow() {
        XCTAssertFalse(B.throwMeter, "the owner turns it on after a playtest")
    }

    // MARK: The needle and the verdict

    func testTheNeedleRunsUpAndBack() {
        XCTAssertEqual(B.throwNeedle(held: 0), 0)
        XCTAssertEqual(B.throwNeedle(held: B.throwMeterSweep / 2), 0.5, accuracy: 1e-9)
        XCTAssertEqual(B.throwNeedle(held: B.throwMeterSweep), 1, accuracy: 1e-9)
        XCTAssertEqual(B.throwNeedle(held: 1.5 * B.throwMeterSweep), 0.5, accuracy: 1e-9)
        XCTAssertEqual(B.throwNeedle(held: 2 * B.throwMeterSweep), 0, accuracy: 1e-9)
        XCTAssertEqual(B.throwNeedle(held: -1), 0)
        // It passes through the green on the way up, for a child-sized moment.
        let into = B.throwMeterGreen.lowerBound * B.throwMeterSweep
        let outOf = B.throwMeterGreen.upperBound * B.throwMeterSweep
        XCTAssertGreaterThanOrEqual(outOf - into, 0.15)
        XCTAssertLessThanOrEqual(B.throwMeterSweep * 2, B.throwWindow + 0.01, "up and back inside the window")
    }

    func testTheVerdict() {
        for release in stride(from: B.throwMeterGreen.lowerBound, through: B.throwMeterGreen.upperBound, by: 0.01) {
            XCTAssertEqual(B.throwMiss(release: release), 0)
            XCTAssertEqual(B.judgeThrow(release: release, roll: 0), .strong, "in the green, whatever the roll")
        }
        XCTAssertEqual(B.throwMiss(release: 0), 1)
        XCTAssertEqual(B.throwMiss(release: B.throwMeterGreen.lowerBound - B.throwMeterSpan / 2), 0.5, accuracy: 1e-9)
        // Outside: slow, or wide on a low roll; the wide chance grows with the miss and is small.
        XCTAssertEqual(B.judgeThrow(release: 0, roll: B.wideThrowChance - 0.01), .wide)
        XCTAssertEqual(B.judgeThrow(release: 0, roll: B.wideThrowChance + 0.01), .slow)
        // A near miss (0.1 under the green, a little over a quarter of the span): wide less often.
        XCTAssertEqual(B.judgeThrow(release: 0.6, roll: B.wideThrowChance * 0.5), .slow, "a near miss is wide less often")
        XCTAssertEqual(B.judgeThrow(release: 0.6, roll: B.wideThrowChance * 0.2), .wide)
        XCTAssertLessThanOrEqual(B.wideThrowChance, 0.25)
        // With the host's RNG: the same seed gives the same verdict; a green release rolls nothing.
        var a = GameRNG(seed: 9), b = GameRNG(seed: 9)
        for release in [0.0, 0.2, 0.4, 0.95, 1] {
            XCTAssertEqual(B.judgeThrow(release: release, rng: &a), B.judgeThrow(release: release, rng: &b))
        }
        var c = GameRNG(seed: 9)
        let before = c
        XCTAssertEqual(B.judgeThrow(release: 0.8, rng: &c), .strong)
        XCTAssertEqual(c, before, "no roll for a release in the green")
        // Over many rolls, about the chance.
        var rng = GameRNG(seed: 4)
        let wide = (0..<4000).filter { _ in B.judgeThrow(release: 0, rng: &rng) == .wide }.count
        XCTAssertEqual(Double(wide) / 4000, B.wideThrowChance, accuracy: 0.03)
    }

    // MARK: What the throw does

    func testAGreenReleaseIsTodaysThrowAndASlowOneIsLater() {
        var slower = 0, tried = 0
        for (play, _) in BaseballThrowTests.settledThrows(limit: 200) {
            for base in play.choice.targets {
                let at = play.choice.opens + 0.5
                let plain = B.throwResult(play.record, chance: play.chance, choice: play.choice, to: base, at: at,
                                          bases: play.bases, outs: play.outs)
                let strong = B.throwResult(play.record, chance: play.chance, choice: play.choice, to: base, at: at,
                                           bases: play.bases, outs: play.outs, strength: .strong)
                XCTAssertEqual(strong, plain, "a strong throw is exactly the throw without the meter")
                let slow = B.throwResult(play.record, chance: play.chance, choice: play.choice, to: base, at: at,
                                         bases: play.bases, outs: play.outs, strength: .slow)
                XCTAssertEqual(try XCTUnwrap(slow.throwAt), try XCTUnwrap(plain.throwAt) + B.slowThrowSeconds,
                               accuracy: 0.011, "it leaves later, as drawn")
                tried += 1
                if slow.outs < plain.outs { slower += 1 }
            }
        }
        XCTAssertGreaterThan(tried, 200)
        XCTAssertGreaterThan(slower, 0, "a slow throw sometimes loses the race")
    }

    func testAWideThrowGetsNobodyAndTheRunnerTakesABase() {
        let chance = B.FieldChance(fielder: 4, x: -8, y: 34, time: 0.9, window: B.grounderWindow, hang: 0, dive: false)
        func ground(_ targets: [Int]) -> B.ThrowChoice {
            B.ThrowChoice(targets: targets, auto: 1, opens: 1, window: B.throwWindow, thrower: PlayerID("p2"))
        }
        // Runner on first, wide to second: the runner goes on to third, the batter is safe at first.
        XCTAssertEqual(B.wideThrowPlay(chance: chance, choice: ground([1, 2]), to: 2, bases: 1, outs: 0).runners,
                       [1, 3, -1, -1])
        // Wide to first: the batter takes second, pushing the runner from first (forced to second) on to third.
        XCTAssertEqual(B.wideThrowPlay(chance: chance, choice: ground([1, 2]), to: 1, bases: 1, outs: 0).runners,
                       [2, 3, -1, -1])
        // Bases loaded, wide to third: everyone forced moves up (the runner from third scores), and the runner
        // thrown at goes on home too.
        let loaded = B.wideThrowPlay(chance: chance, choice: ground([1, 2, 3, 4]), to: 3, bases: 7, outs: 1)
        XCTAssertEqual(loaded.kind, .fieldersChoice)
        XCTAssertEqual(loaded.runners, [1, 2, 4, 4])
        // Wide to home: the run is in, nobody else moves further.
        XCTAssertEqual(B.wideThrowPlay(chance: chance, choice: ground([1, 2, 3, 4]), to: 4, bases: 7, outs: 1).runners,
                       [1, 2, 3, 4])
        // A tag-up thrown wide home: the catch is an out, the run scores, the others move up on the throw.
        let deep = B.FieldChance(fielder: 7, x: 0, y: 70, time: 2.4, window: B.flyWindow, hang: 2.4, dive: false)
        let tag = B.ThrowChoice(targets: [2, 4], auto: 2, opens: 2.5, window: B.throwWindow, thrower: PlayerID("p2"))
        let home = B.wideThrowPlay(chance: deep, choice: tag, to: 4, bases: 7, outs: 0)
        XCTAssertEqual(home.kind, .flyOut)
        XCTAssertEqual(home.runners, [0, 2, 3, 4])
        // To the cut-off at second, wide: the runner from second takes third.
        XCTAssertEqual(B.wideThrowPlay(chance: deep, choice: tag, to: 2, bases: 6, outs: 0).runners, [0, -1, 3, 4])
        // Never an out at the base thrown to, on any real play.
        for (play, _) in BaseballThrowTests.settledThrows(limit: 300) {
            for base in play.choice.targets {
                let wide = B.throwResult(play.record, chance: play.chance, choice: play.choice, to: base,
                                         at: play.choice.opens + 0.5, bases: play.bases, outs: play.outs,
                                         strength: .wide)
                XCTAssertEqual(wide.outs, play.choice.isTagUp ? 1 : 0)
                XCTAssertTrue(wide.runners.allSatisfy { (-1...4).contains($0) })
                var on: [Int] = []
                for end in wide.runners where (1...3).contains(end) {
                    XCTAssertFalse(on.contains(end), "two runners on \(end)")
                    on.append(end)
                }
            }
        }
    }

    // MARK: The host

    /// The host judges a meter throw from the release it receives, deterministically: the same table and the
    /// same release give the same play. A release in the green is the throw the pad sends without the meter, and
    /// a bad release is turned away.
    func testTheHostJudgesTheRelease() throws {
        for chase in [true, false] {
            let t = try spoonBallThrowing(chase: chase)
            let choice = try XCTUnwrap(t.sim.state.throwChoice)
            let at = max(choice.opens, t.chance.time + BaseballClient.throwAfterCatch) + 0.4
            func settle(_ release: Double?) throws -> (B.HitRecord, B.State) {
                var sim = t.sim
                while B.phaseElapsed(sim.state) < at { try sim.tick(B.dt) }
                try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: 2, time: at, release: release)),
                             as: t.thrower)
                return (try XCTUnwrap(sim.state.hit), sim.state)
            }
            let (plain, plainState) = try settle(nil)
            let (green, greenState) = try settle(0.8)
            XCTAssertEqual(green, plain, "steering \(chase)")
            XCTAssertEqual(greenState.rng, plainState.rng, "no roll in the green")
            for release in [0.0, 0.3, 1.0] {
                let (a, aState) = try settle(release)
                let (b, bState) = try settle(release)
                XCTAssertEqual(a, b, "deterministic")
                XCTAssertEqual(aState, bState)
                XCTAssertEqual(try XCTUnwrap(a.throwAt), try XCTUnwrap(plain.throwAt) + B.slowThrowSeconds,
                               accuracy: 0.011, "slow (or wide): leaves later")
            }
            var sim = t.sim
            while B.phaseElapsed(sim.state) < at { try sim.tick(B.dt) }
            for bad in [-0.1, 1.2, .nan, .infinity] {
                XCTAssertThrowsError(try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: 2, time: at,
                                                                          release: bad)), as: t.thrower))
            }
            XCTAssertNotNil(sim.state.throwChoice, "nothing settled by a bad release")
        }
    }

    // MARK: The phone

    func testThePhoneHoldsAndLetsGo() throws {
        for chase in [true, false] {
            let t = try spoonBallThrowing(chase: chase)
            let choice = try XCTUnwrap(t.sim.state.throwChoice)
            let open = max(choice.opens, t.chance.time + BaseballClient.throwAfterCatch) + 0.01
            var meter = SpoonBallThrowMeter()
            let base = try XCTUnwrap(choice.targets.first)
            let other = try XCTUnwrap(choice.targets.last)
            if chase {
                XCTAssertFalse(meter.press(base, client: t.phone, at: t.chance.time + 0.05), "the fresh-touch guard")
            }
            XCTAssertFalse(meter.press(9, client: t.phone, at: open), "not a base")
            if let quiet = SpoonBallThrowPad.bases.first(where: { !choice.targets.contains($0) }) {
                XCTAssertFalse(meter.press(quiet, client: t.phone, at: open), "no play there")
            }
            XCTAssertTrue(meter.press(base, client: t.phone, at: open))
            XCTAssertFalse(meter.press(other, client: t.phone, at: open + 0.1), "one thumb at a time")
            let hold = 0.75 * B.throwMeterSweep
            XCTAssertEqual(try XCTUnwrap(meter.needle(at: open + hold)), 0.75, accuracy: 1e-9)
            XCTAssertNil(meter.releaseIfDue(client: t.phone, at: open + hold), "not yet due")
            let action = try XCTUnwrap(meter.release(client: t.phone, at: open + hold))
            guard case let .throwTo(attempt) = action else { return XCTFail("\(action)") }
            XCTAssertEqual(attempt.base, base)
            XCTAssertEqual(try XCTUnwrap(attempt.release), 0.75, accuracy: 1e-3)
            XCTAssertFalse(meter.isHolding)
            XCTAssertNil(meter.release(client: t.phone, at: open + hold + 0.1))
        }
        // A thumb still down at the end of the pick: the meter lets go for it, in time.
        let t = try spoonBallThrowing(chase: true)
        let choice = try XCTUnwrap(t.sim.state.throwChoice)
        var meter = SpoonBallThrowMeter()
        XCTAssertTrue(meter.press(try XCTUnwrap(choice.targets.first), client: t.phone, at: choice.opens + 0.3))
        XCTAssertNil(meter.releaseIfDue(client: t.phone, at: choice.lastPick - 0.2))
        let action = try XCTUnwrap(meter.releaseIfDue(client: t.phone, at: choice.lastPick - 0.04))
        guard case let .throwTo(attempt) = action else { return XCTFail("\(action)") }
        XCTAssertLessThanOrEqual(attempt.time, choice.closes)
        XCTAssertNotNil(attempt.release)
        var sim = t.sim
        while B.phaseElapsed(sim.state) < attempt.time { try sim.tick(B.dt) }
        XCTAssertNoThrow(try sim.send(action, as: t.thrower), "the host takes it")
    }

    // MARK: The message

    /// One optional field, `r`, only with the meter: without it the throw encodes exactly as before, and a throw
    /// from an older phone (no `r`) decodes with no release.
    func testTheWireShape() throws {
        let plain = B.ThrowAttempt(pitch: 3, base: 2, time: 1.23456)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: GameCoding.encoder.encode(plain)) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["n", "b", "t"])
        let metered = B.ThrowAttempt(pitch: 3, base: 2, time: 1.23456, release: 0.81234)
        let mjson = try XCTUnwrap(JSONSerialization.jsonObject(with: GameCoding.encoder.encode(metered)) as? [String: Any])
        XCTAssertEqual(Set(mjson.keys), ["n", "b", "t", "r"])
        XCTAssertEqual(try XCTUnwrap(mjson["r"] as? Double), 0.812, accuracy: 1e-9, "rounded like the time")
        let old = Data(#"{"n":3,"b":2,"t":1.235}"#.utf8)
        let decoded = try GameCoding.decoder.decode(B.ThrowAttempt.self, from: old)
        XCTAssertNil(decoded.release)
        XCTAssertEqual(decoded, plain)
        XCTAssertEqual(try GameCoding.decoder.decode(B.ThrowAttempt.self, from: GameCoding.encoder.encode(metered)), metered)
        XCTAssertEqual(B.info.wireVersion, 3)
        let action = B.Action.throwTo(metered)
        XCTAssertEqual(try GameCoding.decoder.decode(B.Action.self, from: GameCoding.encoder.encode(action)), action)
    }
}
