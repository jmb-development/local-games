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

    /// The host judges a meter throw from the release (`resolveThrow`, as the host runs it with the meter on),
    /// deterministically: the same table and the same release give the same play. A release in the green is the
    /// throw without the meter, with no roll; one outside it leaves later, and a wide one is marked on the record.
    func testTheHostJudgesTheRelease() throws {
        var wides = 0
        for chase in [true, false] {
            for seeds in [1...800, 801...1600] as [ClosedRange<UInt64>] {
                let t = try spoonBallThrowing(chase: chase, seeds: seeds)
                let at = t.live + 0.4
                var start = t.sim
                while B.phaseElapsed(start.state) < at { try start.tick(B.dt) }
                func settle(_ release: Double?) -> (B.HitRecord?, B.State) {
                    var state = start.state
                    _ = B.resolveThrow(&state, to: 2, at: at, release: release)
                    return (state.hit, state)
                }
                let (plain, plainState) = settle(nil)
                let (green, greenState) = settle(0.8)
                XCTAssertNotNil(plain)
                XCTAssertEqual(green, plain, "steering \(chase)")
                XCTAssertEqual(greenState.rng, plainState.rng, "no roll in the green")
                XCTAssertNil(plain?.wide)
                for release in [0.0, 0.3, 1.0] {
                    let (a, aState) = settle(release)
                    let (b, bState) = settle(release)
                    XCTAssertEqual(a, b, "deterministic")
                    XCTAssertEqual(aState, bState)
                    XCTAssertEqual(try XCTUnwrap(a?.throwAt), try XCTUnwrap(plain?.throwAt) + B.slowThrowSeconds,
                                   accuracy: 0.011, "slow (or wide): leaves later")
                    if a?.wide == true {
                        wides += 1
                        XCTAssertEqual(a?.throwTo, 2)
                    }
                }
                // The host's own roll decides wide or slow: over many rolls a far-off release goes wide about
                // `wideThrowChance` of the time, and the record says which, the same as the verdict.
                var rolls = 0
                for k in 1...200 as ClosedRange<UInt64> {
                    var state = start.state
                    state.rng = GameRNG(seed: k)
                    var judge = state.rng
                    let verdict = B.judgeThrow(release: 0.0, rng: &judge)
                    _ = B.resolveThrow(&state, to: 2, at: at, release: 0.0)
                    let hit = try XCTUnwrap(state.hit)
                    XCTAssertEqual(hit.wide == true, verdict == .wide, "roll \(k)")
                    if verdict == .wide { wides += 1; rolls += 1 }
                }
                XCTAssertGreaterThan(rolls, 20)
                XCTAssertLessThan(rolls, 90)
            }
        }
        XCTAssertGreaterThan(wides, 0, "a wide throw is marked on the record")
    }

    /// With the meter off (`Baseball.throwMeter`, as shipped) the host ignores a release entirely: a throw that
    /// carries one (a phone built with the meter on, say), even one that makes no sense, or marked late, is exactly
    /// the throw without it, with no roll. With the meter on a release that makes no sense is turned away.
    func testWithTheMeterOffAReleaseChangesNothing() throws {
        XCTAssertFalse(B.throwMeter)
        for chase in [true, false] {
            let t = try spoonBallThrowing(chase: chase)
            let at = t.live + 0.4
            func settle(_ release: Double?) throws -> (B.HitRecord, B.State) {
                var sim = t.sim
                while B.phaseElapsed(sim.state) < at { try sim.tick(B.dt) }
                try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: 2, time: at, release: release)),
                             as: t.thrower)
                return (try XCTUnwrap(sim.state.hit), sim.state)
            }
            let (plain, plainState) = try settle(nil)
            for release in [0.0, 0.3, 0.8, 1.0, -0.1, 1.2, .nan, .infinity] {
                let (hit, state) = try settle(release)
                XCTAssertEqual(hit, plain, "release \(release), steering \(chase)")
                XCTAssertEqual(state.rng, plainState.rng, "no roll")
                XCTAssertNil(hit.wide)
            }
            var sim = t.sim
            while B.phaseElapsed(sim.state) < at { try sim.tick(B.dt) }
            var late = B.ThrowAttempt(pitch: sim.state.pitchNumber, base: 2, time: at, release: 0.1)
            late.late = true
            try sim.send(.throwTo(late), as: t.thrower)
            XCTAssertEqual(try XCTUnwrap(sim.state.hit), plain, "marked late: still ignored")
            // With the meter on, the host checks the release.
            var on = t.sim
            while B.phaseElapsed(on.state) < at { try on.tick(B.dt) }
            for bad in [-0.1, 1.2, .nan, .infinity] {
                let attempt = B.ThrowAttempt(pitch: on.state.pitchNumber, base: 2, time: at, release: bad)
                XCTAssertThrowsError(try B.validateThrow(on.state, attempt, from: t.thrower, meter: true), "\(bad)")
                XCTAssertNoThrow(try B.validateThrow(on.state, attempt, from: t.thrower, meter: false), "\(bad)")
            }
            XCTAssertNoThrow(try B.validateThrow(on.state, B.ThrowAttempt(pitch: on.state.pitchNumber, base: 2, time: at,
                                                                          release: 0.5), from: t.thrower, meter: true))
        }
    }

    // MARK: The phone

    func testThePhoneHoldsAndLetsGo() throws {
        for chase in [true, false] {
            let t = try spoonBallThrowing(chase: chase)
            let choice = try XCTUnwrap(t.sim.state.throwChoice)
            let open = t.live + 0.01
            var meter = SpoonBallThrowMeter()
            let base = try XCTUnwrap(choice.targets.first)
            let other = try XCTUnwrap(choice.targets.last)
            // The pad's guard holds the meter off too, steering or not.
            XCTAssertFalse(meter.press(base, client: t.phone, at: t.chance.time + 0.05), "the fresh-touch guard")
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
        // A hold that began too late for the needle to reach the green before the pick closes is sent marked late,
        // with its needle: the host judges it slow, never wide, however its roll would have gone.
        for chase in [true, false] {
            let t = try spoonBallThrowing(chase: chase)
            let choice = try XCTUnwrap(t.sim.state.throwChoice)
            let base = try XCTUnwrap(choice.targets.first)
            let lastCall = choice.lastPick - B.throwMeterLastCall
            let latest = lastCall - SpoonBallThrowMeter.secondsToGreen
            XCTAssertGreaterThan(latest, t.live, "a hold from the start always can reach the green")
            do {
                let early = try spoonBallThrowing(chase: chase)
                var inTime = SpoonBallThrowMeter()
                XCTAssertTrue(inTime.press(base, client: early.phone, at: latest - 0.01))
                XCTAssertTrue(inTime.reachesGreen)
                let sent = try XCTUnwrap(inTime.release(client: early.phone, at: latest + 0.1))
                guard case let .throwTo(attempt) = sent else { return XCTFail("\(sent)") }
                XCTAssertNil(attempt.late, "a hold that could reach the green is judged as usual")
            }
            var late = SpoonBallThrowMeter()
            XCTAssertTrue(late.press(base, client: t.phone, at: latest + 0.05))
            XCTAssertFalse(late.reachesGreen)
            let action = try XCTUnwrap(late.releaseIfDue(client: t.phone, at: lastCall + 0.001))
            guard case let .throwTo(attempt) = action else { return XCTFail("\(action)") }
            let release = try XCTUnwrap(attempt.release)
            XCTAssertLessThan(release, B.throwMeterGreen.lowerBound)
            XCTAssertEqual(attempt.late, true)
            XCTAssertEqual(attempt.base, base)
            XCTAssertTrue(B.isLateHold(release: release, time: attempt.time, choice: choice))
            // The host (as with the meter on): slow every time, never wide, and no roll.
            var start = t.sim
            while B.phaseElapsed(start.state) < attempt.time { try start.tick(B.dt) }
            var plainState = start.state
            _ = B.resolveThrow(&plainState, to: base, at: attempt.time)
            let plain = try XCTUnwrap(plainState.hit)
            for k in 1...100 as ClosedRange<UInt64> {
                var state = start.state
                state.rng = GameRNG(seed: k)
                let before = state.rng
                _ = B.resolveThrow(&state, to: base, at: attempt.time, release: release, late: true)
                let hit = try XCTUnwrap(state.hit)
                XCTAssertNil(hit.wide, "never wide")
                XCTAssertEqual(try XCTUnwrap(hit.throwAt), try XCTUnwrap(plain.throwAt) + B.slowThrowSeconds,
                               accuracy: 0.011, "slow")
                XCTAssertEqual(state.rng, before, "no roll")
            }
        }
        // Marked late but not one (the needle in the green, or a hold that could have reached it): judged as usual.
        do {
            let t = try spoonBallThrowing(chase: false)
            let choice = try XCTUnwrap(t.sim.state.throwChoice)
            XCTAssertFalse(B.isLateHold(release: 0.8, time: choice.lastPick - 0.1, choice: choice), "in the green")
            XCTAssertFalse(B.isLateHold(release: 0.2, time: choice.opens + 0.5, choice: choice), "early enough")
        }
        // A cancelled touch (the system took it) leaves no hold: the next touch-down starts afresh.
        do {
            let t = try spoonBallThrowing(chase: false)
            let choice = try XCTUnwrap(t.sim.state.throwChoice)
            let base = try XCTUnwrap(choice.targets.first)
            let live = t.live
            var meter = SpoonBallThrowMeter()
            XCTAssertTrue(meter.press(base, client: t.phone, at: live + 0.01))
            meter.cancel()
            XCTAssertFalse(meter.isHolding)
            XCTAssertNil(meter.release(client: t.phone, at: live + 0.3), "nothing thrown for a cancelled touch")
            XCTAssertNil(t.phone.myThrow)
            XCTAssertTrue(meter.press(base, client: t.phone, at: live + 0.4), "a fresh touch holds again")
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

    /// Two optional fields, `r` and `lt`, only with the meter: without it the throw encodes exactly as before, and
    /// a throw from an older phone (neither) decodes with no release.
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
        let late = B.ThrowAttempt(pitch: 3, base: 2, time: 1.23456, release: 0.3, late: true)
        let ljson = try XCTUnwrap(JSONSerialization.jsonObject(with: GameCoding.encoder.encode(late)) as? [String: Any])
        XCTAssertEqual(Set(ljson.keys), ["n", "b", "t", "r", "lt"])
        XCTAssertEqual(try GameCoding.decoder.decode(B.ThrowAttempt.self, from: GameCoding.encoder.encode(late)), late)
        XCTAssertEqual(B.info.wireVersion, 3)
        let action = B.Action.throwTo(metered)
        XCTAssertEqual(try GameCoding.decoder.decode(B.Action.self, from: GameCoding.encoder.encode(action)), action)
        // The play record: `wd` only on a wide throw, so every other play encodes exactly as before.
        let (play, _) = try XCTUnwrap(BaseballThrowTests.settledThrows(limit: 1).first)
        let base = try XCTUnwrap(play.choice.targets.first)
        let thrown = B.throwResult(play.record, chance: play.chance, choice: play.choice, to: base,
                                   at: play.choice.opens + 0.5, bases: play.bases, outs: play.outs)
        let wide = B.throwResult(play.record, chance: play.chance, choice: play.choice, to: base,
                                 at: play.choice.opens + 0.5, bases: play.bases, outs: play.outs, strength: .wide)
        let keys = { (hit: B.HitRecord) in
            Set(try XCTUnwrap(JSONSerialization.jsonObject(with: GameCoding.encoder.encode(hit)) as? [String: Any]).keys)
        }
        XCTAssertFalse(try keys(thrown).contains("wd"))
        XCTAssertTrue(try keys(wide).contains("wd"))
        XCTAssertEqual(try GameCoding.decoder.decode(B.HitRecord.self, from: GameCoding.encoder.encode(wide)), wide)
    }

    // MARK: Drawn

    /// A wide throw is drawn coming down off the bag, past it and to one side, clear of the fielder covering it,
    /// and then lying on the grass there, so everyone sees why the runner went on. Every other throw goes into the
    /// glove at the bag, as before.
    func testAWideThrowIsDrawnOffTheBag() throws {
        var checked = 0
        for (play, _) in BaseballThrowTests.settledThrows(limit: 60) {
            for base in play.choice.targets {
                let at = play.choice.opens + 0.5
                let thrown = B.throwResult(play.record, chance: play.chance, choice: play.choice, to: base, at: at,
                                           bases: play.bases, outs: play.outs)
                let wide = B.throwResult(play.record, chance: play.chance, choice: play.choice, to: base, at: at,
                                         bases: play.bases, outs: play.outs, strength: .wide)
                XCTAssertEqual(wide.wide, true)
                XCTAssertNil(thrown.wide)
                let plain = try XCTUnwrap(B.throwTimeline(thrown))
                XCTAssertNil(plain.miss)
                XCTAssertEqual(plain.target, B.basePosition(base))
                let plan = try XCTUnwrap(B.throwTimeline(wide))
                let miss = try XCTUnwrap(plan.miss)
                let bag = B.basePosition(base)
                XCTAssertEqual(miss.distance(to: bag), hypot(B.wideThrowPast, B.wideThrowAside), accuracy: 1e-9)
                XCTAssertGreaterThan(miss.distance(to: play.chance.point), bag.distance(to: play.chance.point),
                                     "past the bag, not short of it")
                // In the air to the miss, then down on the grass beside the bag.
                let landed = B.thrownBall(plan, chance: play.chance, choice: play.choice, at: plan.arrive)
                XCTAssertEqual(landed.position.distance(to: miss), 0, accuracy: 1e-9)
                let resting = B.thrownBall(plan, chance: play.chance, choice: play.choice,
                                           at: plan.arrive + B.wideThrowDrop + 0.5)
                XCTAssertEqual(resting.position.distance(to: miss), 0, accuracy: 1e-9)
                XCTAssertEqual(resting.height, B.wideThrowRest, accuracy: 1e-9)
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 40)
    }
}
