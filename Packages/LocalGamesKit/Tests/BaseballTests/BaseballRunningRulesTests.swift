import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// The live running rules, pure: a runner's leg (`LiveRunner`), Run and Back (`steered`, `applyCall`), the force,
/// what a throw gets on arrival (`outsAt`), the best throw, a catch (`catchFly`). The host, every phone and the
/// computers share these, so the same numbers give the same runners everywhere.
final class BaseballRunningRulesTests: XCTestCase {
    typealias B = Baseball

    private func run(bases: Int, hold: Double? = nil) -> B.RunPlay { B.contactRun(bases: bases, hold: hold) }

    private func runner(_ run: B.RunPlay, _ start: Int) -> B.LiveRunner { run.runners[run.index(start)!] }

    // MARK: A runner's leg

    func testRunnersBreakOnContactAndReachTheNextBaseOnTheOldClock() {
        let play = run(bases: 0b001)
        let batter = runner(play, 0), lead = runner(play, 1)
        XCTAssertEqual(batter.spot(at: 0.2), 0, "the batter finishes the swing")
        XCTAssertGreaterThan(lead.spot(at: 0.5), 1.25, "the forced runner breaks from the lead-off at once")
        XCTAssertEqual(batter.spot(at: B.runnerToFirst), 1, accuracy: 1e-9)
        XCTAssertEqual(lead.spot(at: B.runnerToFirst), 2, accuracy: 1e-9)
        XCTAssertFalse(batter.moving(at: B.runnerToFirst + 0.1), "and stops there")
        XCTAssertEqual(batter.advanced(to: 4).touched, 1)
        // Not forced: back onto the bag from the lead-off, never thrown at for it.
        let held = runner(run(bases: 0b010), 2)
        XCTAssertEqual(held.target, 2)
        XCTAssertTrue(held.onBag(at: 0.1))
        XCTAssertFalse(held.running(at: 0.1))
        XCTAssertEqual(B.liveTargets(run(bases: 0b010), at: 0.1), [1], "only first, for the batter")
    }

    func testAFlyKeepsTheRunnersOnTheirBags() {
        let play = run(bases: 0b011, hold: 3)
        XCTAssertEqual(runner(play, 1).target, 1)
        XCTAssertEqual(runner(play, 2).target, 2)
        XCTAssertEqual(runner(play, 0).target, 1, "the batter runs it out")
        XCTAssertNil(B.forcedTo(play, play.index(1)!), "no force while the ball is up")
    }

    func testALegTouchesEveryBaseOnTheWay() {
        var r = B.LiveRunner(start: 1, s: 1, target: 4, touched: 1)
        let at2 = r.nextTouch()
        XCTAssertEqual(at2?.base, 2)
        XCTAssertEqual(at2?.at ?? 0, B.runnerLegSeconds, accuracy: 1e-9)
        r = r.advanced(to: 2.5 * B.runnerLegSeconds)
        XCTAssertEqual(r.touched, 3)
        XCTAssertEqual(r.spot(at: 2.5 * B.runnerLegSeconds), 3.5, accuracy: 1e-9)
        r = r.advanced(to: 10)
        XCTAssertTrue(r.scored)
        XCTAssertFalse(r.inPlay)
    }

    // MARK: Run and Back

    func testRunSendsOneMoreBaseEveryTap() {
        var play = run(bases: 0)
        let t = B.runnerToFirst + 0.5
        let call = B.RunCall(pitch: 1, seq: 1, runners: B.RunCall.all, go: true, time: t)
        XCTAssertEqual(B.applyCall(&play, call, at: t), [0: 2], "from first: for second")
        XCTAssertEqual(B.applyCall(&play, call, at: t), [0: 3], "again: for third")
        XCTAssertEqual(B.applyCall(&play, call, at: t), [0: 4], "and home")
        XCTAssertEqual(B.applyCall(&play, call, at: t), [:], "no further than home")
    }

    func testBackGoesToTheLastBaseTouchedAndRunGoesOnAgain() {
        var play = run(bases: 0)
        let go = B.RunCall(pitch: 1, seq: 1, runners: 1, go: true, time: 0)
        let back = B.RunCall(pitch: 1, seq: 2, runners: 1, go: false, time: 0)
        _ = B.applyCall(&play, go, at: B.runnerToFirst + 0.2)
        let t = B.runnerToFirst + 1
        let halfway = runner(play, 0).advanced(to: t).spot(at: t)
        XCTAssertGreaterThan(halfway, 1.2)
        XCTAssertEqual(B.applyCall(&play, back, at: t), [0: 1], "back to first")
        let r = runner(play, 0)
        XCTAssertEqual(r.spot(at: t), halfway, accuracy: 1e-3, "from where they are, no jump")
        XCTAssertLessThan(r.spot(at: t + 0.3), halfway, "and running back")
        XCTAssertEqual(B.applyCall(&play, back, at: t + 0.3), [:], "already going back")
        XCTAssertEqual(B.applyCall(&play, go, at: t + 0.4), [0: 2], "on again: the next base ahead")
        XCTAssertGreaterThan(runner(play, 0).spot(at: t + 0.7), runner(play, 0).spot(at: t + 0.4))
        // Standing on a base, Back does nothing.
        var still = run(bases: 0)
        XCTAssertEqual(B.applyCall(&still, back, at: B.runnerToFirst + 1), [:])
    }

    func testTheBatterNeverHeadsHome() {
        var play = run(bases: 0)
        let back = B.RunCall(pitch: 1, seq: 1, runners: 1, go: false, time: 0)
        XCTAssertEqual(B.applyCall(&play, back, at: 1), [:])
    }

    func testSendForOneBase() {
        var play = run(bases: 0)
        let t = B.runnerToFirst + 0.2
        let to3 = B.RunCall(pitch: 1, seq: 1, runners: 1, go: true, time: t, to: 3)
        XCTAssertEqual(B.applyCall(&play, to3, at: t), [0: 3])
    }

    func testNobodyPassesAndNobodySharesABase() {
        var play = run(bases: 0b001)
        let t = 1.0
        let batter = B.RunCall(pitch: 1, seq: 1, runners: 1, go: true, time: t)
        XCTAssertEqual(B.applyCall(&play, batter, at: t), [:], "second is the lead runner's")
        let leadBack = B.RunCall(pitch: 1, seq: 2, runners: 1 << 1, go: false, time: t)
        XCTAssertEqual(B.applyCall(&play, leadBack, at: t), [:], "forced: first is the batter's")
        // All: the lead runner first, so the batter can follow.
        let all = B.RunCall(pitch: 1, seq: 3, runners: B.RunCall.all, go: true, time: t)
        XCTAssertEqual(B.applyCall(&play, all, at: t), [1: 3, 0: 2])
        // All back: the trailing runner first, so the lead runner can come back too.
        let allBack = B.RunCall(pitch: 1, seq: 4, runners: B.RunCall.all, go: false, time: t + 0.5)
        let moved = B.applyCall(&play, allBack, at: t + 0.5)
        XCTAssertEqual(moved[0], nil, "the batter hasn't got to first yet: Back does nothing for them")
        XCTAssertEqual(moved[1], nil, "and the lead runner can't back into the batter's base")
        // Home holds everyone.
        var home = B.RunPlay(by: nil, bases: 0b100, outs: 0, hold: nil)
        home.runners = [B.LiveRunner(start: 0, s: 3.2, target: 4, touched: 3),
                        B.LiveRunner(start: 3, s: 3.6, target: 4, touched: 3)]
        XCTAssertEqual(B.steered(home, 0, go: true, to: nil, at: 0), nil, "already going home")
    }

    func testThePhonesOwnCallsDrawAtOnce() {
        var view = Baseball.PublicView(phase: .play, inning: 1, half: 0, outs: 0, balls: 0, strikes: 0, bases: 0b001,
                                       runs: [0, 0], line: [], teams: [[], []], batter: nil, pitcher: nil,
                                       pitchNumber: 1, pitch: nil, call: .inPlay, hit: nil, swing: nil, contact: nil,
                                       chance: nil, throwChoice: nil, phaseSeconds: 0, finished: false)
        view.run = run(bases: 0b001)
        let call = B.RunCall(pitch: 1, seq: 1, runners: B.RunCall.all, go: true, time: 1)
        let mine = B.runnerSpots(view, extra: [call], at: 1.5)!
        let host = B.runnerSpots(view, at: 1.5)!
        XCTAssertEqual(mine.first { $0.start == 1 }?.target, 3)
        XCTAssertEqual(host.first { $0.start == 1 }?.target, 2)
        XCTAssertEqual(mine.first { $0.start == 1 }!.s, host.first { $0.start == 1 }!.s, accuracy: 1e-9,
                       "same spot the moment it is made")
    }

    // MARK: The throw's call

    func testAForceIsOutUntilTheRunnerGetsThere() {
        let play = run(bases: 0b001)
        let i = play.index(1)!
        XCTAssertEqual(B.forcedTo(play, i), 2)
        XCTAssertEqual(B.outsAt(play, base: 2, at: 2), [i], "short of second")
        let later = B.RunPlay(by: nil, bases: 0b001, outs: 0, hold: nil)
        var there = play
        there.runners = play.runners(at: B.runnerToFirst + 0.1)
        _ = later
        XCTAssertEqual(B.outsAt(there, base: 2, at: B.runnerToFirst + 0.1), [], "on the bag: safe")
        // The batter out (a caught fly, say): no force any more.
        var noForce = play
        noForce.runners[0].out = 1
        XCTAssertNil(B.forcedTo(noForce, i))
    }

    func testARunnerOnTheWayIsTaggedAndOneStandingIsNot() {
        var play = B.RunPlay(by: nil, bases: 0b010, outs: 0, hold: nil)
        play.runners = [B.LiveRunner(start: 0, s: 1, target: 1, touched: 1),
                        B.LiveRunner(start: 2, s: 2.5, target: 3, touched: 2)]
        XCTAssertEqual(B.outsAt(play, base: 3, at: 0), [1], "on the way to third")
        XCTAssertEqual(B.outsAt(play, base: 3, at: B.runnerLegSeconds), [], "there by then")
        XCTAssertEqual(B.outsAt(play, base: 1, at: 0), [], "standing on first")
        XCTAssertEqual(B.outsAt(play, base: 2, at: 0), [], "gone from second: nothing there")
    }

    func testACatchSendsTheEarlyRunnerBackAndTheyCanBeDoubledOff() {
        var play = run(bases: 0b001, hold: 3)
        // Off early at 0.5.
        let go = B.RunCall(pitch: 1, seq: 1, runners: 1 << 1, go: true, time: 0.5)
        XCTAssertEqual(B.applyCall(&play, go, at: 0.5), [1: 2])
        B.catchFly(&play, at: 3)
        let r = runner(play, 1)
        XCTAssertNotNil(runner(play, 0).out, "the batter out on the catch")
        XCTAssertEqual(r.retouch, true)
        XCTAssertEqual(r.target, 1, "heading back")
        XCTAssertTrue(B.liveTargets(play, at: 3.3).contains(1), "their bag is a base to throw to")
        let back = r.leaves + r.timeTo(1)
        // Doubling off is a tag: out only if still short of the bag once the tag is on (`tagSeconds`).
        XCTAssertEqual(B.outsOnArrival(play, base: 1, at: back - B.tagSeconds - 0.1), 1, "beaten back: doubled off")
        XCTAssertEqual(B.outsOnArrival(play, base: 1, at: back - B.tagSeconds + 0.1), 0, "sliding in under the tag")
        XCTAssertEqual(B.outsOnArrival(play, base: 1, at: back + 0.1), 0, "back in time: safe")
        // Sent on before they are back: first, then on.
        var again = play
        _ = B.applyCall(&again, go, at: 3.2)
        XCTAssertEqual(runner(again, 1).target, 1)
        XCTAssertEqual(runner(again, 1).then, 2)
        let touched = runner(again, 1).advanced(to: back + 0.01)
        XCTAssertNil(touched.retouch, "touched it")
        XCTAssertEqual(touched.target, 2, "and off for second")
        // A runner on their bag at the catch is free to go at once.
        var onBag = run(bases: 0b100, hold: 2)
        B.catchFly(&onBag, at: 2)
        XCTAssertNil(runner(onBag, 3).retouch)
        let tag = B.RunCall(pitch: 1, seq: 1, runners: 1 << 3, go: true, time: 2.2)
        XCTAssertEqual(B.applyCall(&onBag, tag, at: 2.2), [3: 4])
    }

    func testTheBestThrowGetsTheMostOutsAndOtherwiseNone() {
        let play = run(bases: 0b001)
        let from = B.basePosition(2) + Vec2(-4, -8)
        // Early: second beats the runner from first, and the lead runner's base wins a tie.
        XCTAssertEqual(B.bestLiveThrow(play, from: from, leaves: 1), 2)
        // Too late for anyone.
        XCTAssertNil(B.bestLiveThrow(play, from: from, leaves: B.runnerToFirst + 0.5))
        XCTAssertEqual(B.liveTargets(play, at: 1), [1, 2])
    }

    func testTheBallTellsTheComputersWhenItCanBeThrown() {
        let play = run(bases: 0)
        var hit = B.HitRecord(kind: .single, speed: 60, launch: 10, spray: 0, hang: 0, distance: 60, fielder: 7,
                              fieldX: 0, fieldY: 70, fieldTime: 4, runners: [1, -1, -1, -1], runs: 0)
        let ball = B.liveBall(chance: nil, choice: nil, hit: hit, run: play, at: 1)
        // An outfielder (centre field) has it away at the release (the rules table's, no real flight), never held.
        XCTAssertEqual(ball?.leaves ?? 0, 4 + B.rulesTableOutfieldRelease, accuracy: 1e-9)
        XCTAssertEqual(ball?.from, Vec2(0, 70))
        // A margin: plenty to get to second on a ball that deep.
        let margin = B.liveRunMargin(play, ball: ball!, runner: 0, to: 2, at: 1)
        XCTAssertNotNil(margin)
        hit.fieldTime = 1.2
        let quick = B.liveBall(chance: nil, choice: nil, hit: hit, run: play, at: 1)!
        XCTAssertLessThan(B.liveRunMargin(play, ball: quick, runner: 0, to: 2, at: 1)!, margin!)
        // A fly in the air: nothing to go on yet.
        let fly = B.FieldChance(fielder: 7, x: 0, y: 70, time: 3, window: 0.3, hang: 3, dive: false)
        XCTAssertNil(B.liveBall(chance: fly, choice: nil, hit: nil, run: run(bases: 0, hold: 3), at: 1))
    }

    // MARK: What it is called

    func testWhatALivePlayIsCalled() {
        XCTAssertEqual(B.liveKind(.single, ends: [2, -1, -1, -1], caught: false), .double)
        XCTAssertEqual(B.liveKind(.single, ends: [3, 4, -1, -1], caught: false), .triple)
        XCTAssertEqual(B.liveKind(.single, ends: [1, 0, -1, -1], caught: false), .single)
        XCTAssertEqual(B.liveKind(.groundOut, ends: [0, 2, -1, -1], caught: false), .groundOut)
        XCTAssertEqual(B.liveKind(.groundOut, ends: [1, 0, -1, -1], caught: false), .forceOut)
        XCTAssertEqual(B.liveKind(.groundOut, ends: [0, 0, -1, -1], caught: false), .doublePlay)
        XCTAssertEqual(B.liveKind(.flyOut, ends: [0, 0, -1, -1], caught: true), .doublePlay)
        XCTAssertEqual(B.liveKind(.flyOut, ends: [0, -1, -1, 4], caught: true), .flyOut)
    }

    func testTheCallWordsComeFromTheLivePlaysOwnCalls() {
        var play = run(bases: 0b001)
        let hit = B.HitRecord(kind: .single, speed: 60, launch: 10, spray: 0, hang: 0, distance: 60, fielder: 7,
                              fieldX: 0, fieldY: 70, fieldTime: 4, runners: [1, 2, -1, -1], runs: 0)
        XCTAssertNil(B.throwCallText(hit, run: play), "nothing made yet")
        play.events = [B.RunEvent(start: 1, base: 2, out: false, at: 3)]
        XCTAssertEqual(B.throwCallText(hit, run: play), "Safe at second")
        play.events?.append(B.RunEvent(start: 0, base: 1, out: true, at: 4))
        XCTAssertEqual(B.throwCallText(hit, run: play), "Out at first")
    }
}
