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
        // The gold comes round in real seconds: on the match clock, at the game's pace.
        let rate = B.clockRate(sim.publicView())
        let action = try XCTUnwrap(pitcher.throwPitch(at: 1 + kind.chargeSeconds * pow(kind.sweetSpot, 1 / 1.5) * rate))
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
        // Held for the gold in real seconds, which on the match clock is that at the game's pace.
        _ = clock.advance(by: kind.chargeSeconds * pow(kind.sweetSpot, 1 / 1.5) * B.clockRate(sim.publicView()))
        let throwAction = try XCTUnwrap(pitcher.throwPitch(at: clock.now()))
        guard case let .pitch(aim) = throwAction else { return XCTFail() }
        XCTAssertEqual(aim.release ?? 0, kind.sweetSpot, accuracy: 0.01)
        try sim.send(throwAction, as: sim[1])

        // One-way latency.
        let latency = 0.15
        for _ in 0..<Int(latency * B.stepRate) { try sim.tick(B.dt) }
        _ = clock.advance(by: latency)
        batter.receive(sim.publicView(), at: clock.now())
        // A third phone watching gets the pitch at the same moment.
        let watcher = BaseballClient(me: sim[1])
        watcher.receive(sim.publicView(), at: clock.now())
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
        // Everyone else's play starts when it arrives, so fielders and runners keep their whole window; the drawn
        // ball eases from where this phone had the pitch onto the hit (`playStartOnPitchClock` places it).
        let watcherArrival = clock.now()
        watcher.receive(sim.publicView(), at: watcherArrival)
        XCTAssertEqual(watcher.playArrival, watcherArrival)
        XCTAssertEqual(watcher.playViewDelay, 0)
        XCTAssertEqual(watcher.playTime(at: clock.now()), 0, accuracy: 1e-9)
        let swingTime = try XCTUnwrap(sim.publicView().swing?.time)
        XCTAssertGreaterThan(watcher.playStartOnPitchClock, swingTime, "the play reached the watcher after the swing")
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

    /// The left thumb moves the spoon ring relative to where it was (clamped to its range); one tap swings at once
    /// (timed by the tap) with the swing picked, carrying the ring; and the host recomputes exactly the contact the
    /// phone showed.
    func testOneTapSwingsWithTheSwingPicked() throws {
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
        XCTAssertEqual(batter.shownSwing, .swing, "Swing to begin with")
        XCTAssertNil(batter.swing(at: 0.5), "nothing to swing at during the aim")
        XCTAssertNil(batter.swing(kind: .power, at: 0.5), "nor with Power")

        // A thumb held on Power while the pitcher aims: the spoon shows its bowl, and goes back once it lifts.
        batter.pressSwing(.power)
        XCTAssertEqual(batter.shownSwing, .power)
        batter.pressSwing(nil)
        XCTAssertEqual(batter.shownSwing, .swing, "nothing is picked ahead: the disc pressed is the swing")
        try sim.send(.pitch(B.Aim(kind: .simmer, x: 0.5, y: -0.5, accuracy: 1)), as: sim[1])
        batter.receive(sim.publicView(), at: 1)
        let pitch = try XCTUnwrap(sim.state.pitch)
        batter.setAim(Vec2(pitch.x + 0.1, pitch.y - 0.1))
        for _ in 0..<Int((pitch.plateTime + 0.05) * B.stepRate) { try sim.tick(B.dt) }
        let at = 1 + pitch.plateTime
        // One tap on Power is the power swing, timed by that tap.
        let action = try XCTUnwrap(batter.swing(kind: .power, at: at))
        guard case let .swing(swing) = action else { return XCTFail() }
        XCTAssertEqual(swing.kind, .power)
        XCTAssertEqual(swing.power, 1, "the power an older host judges it by")
        XCTAssertEqual(swing.time, pitch.plateTime, accuracy: 1e-3, "timed by the tap")
        XCTAssertEqual(try XCTUnwrap(swing.x), pitch.x + 0.1, accuracy: 1e-3)
        XCTAssertEqual(swing.height, pitch.y - 0.1, accuracy: 1e-3)
        XCTAssertNil(batter.swing(at: at + 0.1), "one swing per pitch")
        XCTAssertEqual(batter.shownSwing, .power, "the spoon stays the swing made")
        let local = try XCTUnwrap(batter.myContact)
        XCTAssertEqual(local.kind, .power)
        try sim.send(action, as: sim[0])
        XCTAssertEqual(try XCTUnwrap(sim.state.contactQuality), local.quality, accuracy: 1e-12)
        XCTAssertEqual(sim.state.swing, swing)
    }

    /// A person's tap is judged `swingLead` on from the moment the thumb went down, on the batter's phone before it
    /// is sent, so the host judges the very same swing (and an older host would too: the wire carries the time). A
    /// tap that typical early bias puts just outside Perfect is Perfect with the lead.
    func testATapIsJudgedWithTheBattersLead() throws {
        let lead = 0.04   // the plumbing still works for a measured lead
        var sim = GameSimulator<B>(playerCount: 2, seed: 4)
        let batter = BaseballClient(me: sim[0])
        batter.receive(sim.publicView(), at: 0)
        try sim.send(.pitch(B.Aim(kind: .swirl, x: 0, y: 0, accuracy: 1)), as: sim[1])
        batter.receive(sim.publicView(), at: 1)
        let pitch = try XCTUnwrap(sim.state.pitch)
        batter.setAim(Vec2(pitch.x, pitch.y))
        for _ in 0..<Int((pitch.plateTime + 0.02) * B.stepRate) { try sim.tick(B.dt) }
        // 65 ms early: John's mean in the 21 November playtest.
        let tap = 1 + pitch.plateTime - 0.065
        let unled = B.Swing(pitch: pitch.number, time: pitch.plateTime - 0.065, height: pitch.y, x: pitch.x,
                            kind: .swing)
        XCTAssertNotEqual(B.contact(pitch: pitch, swing: unled, difficulty: sim.state.difficulty)?.grade, .perfect,
                          "without the lead the bias is not Perfect")
        guard case let .swing(swing)? = batter.swing(kind: .swing, at: tap, lead: lead) else {
            return XCTFail()
        }
        XCTAssertEqual(swing.time, pitch.plateTime - 0.065 + lead, accuracy: 1e-9, "the lead is in the time sent")
        let local = try XCTUnwrap(batter.myContact)
        XCTAssertEqual(local.grade, .perfect)
        try sim.send(.swing(swing), as: sim[0])
        XCTAssertEqual(try XCTUnwrap(sim.state.contactQuality), local.quality, accuracy: 1e-12, "the host agrees")
    }

    /// The touch's own time takes back SwiftUI's delivery delay, never more than `maxTouchAge`, never forward.
    func testTouchAgeIsClamped() {
        let now = Date(timeIntervalSinceReferenceDate: 1000)
        typealias T = SpoonBallSwingTiming
        XCTAssertEqual(T.touchAge(now.addingTimeInterval(-0.012), now: now), 0.012, accuracy: 1e-9)
        XCTAssertEqual(T.touchAge(now.addingTimeInterval(-3), now: now), T.maxTouchAge, "a strange stamp moves it little")
        XCTAssertEqual(T.touchAge(now.addingTimeInterval(0.5), now: now), 0, "never later than the callback")
        XCTAssertEqual(T.touchAge(now, now: now), 0)
    }

    /// One tap per swing, the button pressed is the swing: Swing and Power each swing at once. Toggle bunt squares
    /// round and a second tap pulls back; while it is on, neither swing takes a tap (both are greyed out). Only the
    /// batter can, and it stays on from pitch to pitch in the at-bat; the next at-bat starts with it off.
    func testEachButtonIsItsOwnSwingAndToggleBuntGreysThemOut() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 4)
        let batter = BaseballClient(me: sim[0])
        let pitcher = BaseballClient(me: sim[1])
        batter.receive(sim.publicView(), at: 0)
        pitcher.receive(sim.publicView(), at: 0)
        pitcher.toggleBunt()
        XCTAssertFalse(pitcher.isSquared || pitcher.buntOn, "only the batter squares round")
        batter.toggleBunt()
        XCTAssertTrue(batter.isSquared && batter.buntOn, "squared round")
        XCTAssertEqual(batter.shownSwing, .bunt, "the spoon shows the bunt at once")
        batter.toggleBunt()
        XCTAssertFalse(batter.isSquared || batter.buntOn, "a second tap pulls back")
        XCTAssertEqual(batter.shownSwing, .swing)

        // Off: Swing and Power each swing that swing.
        for kind in [B.SwingKind.swing, .power] {
            var game = GameSimulator<B>(playerCount: 2, seed: 4)
            let me = BaseballClient(me: game[0])
            me.receive(game.publicView(), at: 0)
            try game.send(.pitch(B.Aim(kind: .sizzler, x: 0, y: 0, accuracy: 1)), as: game[1])
            me.receive(game.publicView(), at: 1)
            let pitch = try XCTUnwrap(game.state.pitch)
            XCTAssertTrue(me.swingsLive)
            guard case let .swing(swing)? = me.swing(kind: kind, at: 1 + pitch.plateTime) else { return XCTFail() }
            XCTAssertEqual(swing.kind, kind)
        }

        // On: through the pitch neither swing takes a tap, and the bunt (or a take) goes by itself.
        try sim.send(.pitch(B.Aim(kind: .sizzler, x: 1.5, y: 1.5, accuracy: 1)), as: sim[1])
        batter.toggleBunt()
        batter.receive(sim.publicView(), at: 1)
        let pitch = try XCTUnwrap(sim.state.pitch)
        XCTAssertTrue(batter.canSwing, "a pitch to swing at")
        XCTAssertFalse(batter.swingsLive, "greyed out")
        XCTAssertNil(batter.swing(at: 1 + pitch.plateTime - 0.02))
        XCTAssertNil(batter.swing(kind: .power, at: 1 + pitch.plateTime - 0.01))
        XCTAssertTrue(batter.isSquared, "still squared")
        batter.setAim(Vec2(-1.2, -1.2))
        XCTAssertEqual(batter.takeIfPassed(at: 1 + pitch.plateTime + 0.01), .take(pitch.number), "pulled back")

        // It stays on for the at-bat: every pitch taken (wide ones) until the walk, then the next at-bat starts off.
        // (Each pitch is let go by: the host calls it once it has passed.)
        var now = 1.0
        var pitches = 0
        while true {
            while sim.publicView().phase != .aim { try sim.tick(B.dt) }
            now += 5
            batter.receive(sim.publicView(), at: now)
            let view = sim.publicView()
            if view.balls == 0, view.strikes == 0 { break }
            XCTAssertTrue(batter.buntOn, "still on at \(view.balls)-\(view.strikes)")
            pitches += 1
            XCTAssertLessThan(pitches, 8, "a walk comes")
            try sim.send(.pitch(B.Aim(kind: .sizzler, x: 1.5, y: 1.5, accuracy: 1)), as: sim[1])
            batter.receive(sim.publicView(), at: now)
            XCTAssertFalse(batter.swingsLive)
        }
        XCTAssertGreaterThan(pitches, 0, "not vacuous")
        XCTAssertFalse(batter.buntOn, "a new at-bat starts with bunt off")
        XCTAssertEqual(batter.shownSwing, .swing)
    }

    /// Squared to bunt, the bunt goes by itself the moment the ball reaches the spoon (timed at the plate) when
    /// the ball's middle is in the level spoon; off it, the spoon comes back and it is a take, there and then. The
    /// host agrees on the contact, and a bunt comes off soft and in front of the plate.
    func testASquaredBuntGoesByItselfOrPullsBack() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 4)
        let batter = BaseballClient(me: sim[0])
        batter.receive(sim.publicView(), at: 0)
        batter.toggleBunt()
        try sim.send(.pitch(B.Aim(kind: .simmer, x: 0.2, y: -0.2, accuracy: 1)), as: sim[1])
        batter.receive(sim.publicView(), at: 1)
        let pitch = try XCTUnwrap(sim.state.pitch)
        batter.setAim(Vec2(pitch.x, pitch.y))
        XCTAssertNil(batter.takeIfPassed(at: 1 + pitch.plateTime - 0.05), "not before the ball gets there")
        for _ in 0..<Int((pitch.plateTime + 0.05) * B.stepRate) { try sim.tick(B.dt) }
        let action = try XCTUnwrap(batter.takeIfPassed(at: 1 + pitch.plateTime + 0.01))
        guard case let .swing(bunt) = action else { return XCTFail("a bunt: \(action)") }
        XCTAssertEqual(bunt.kind, .bunt)
        XCTAssertEqual(bunt.time, pitch.plateTime, accuracy: 1e-3, "timed at the plate")
        XCTAssertEqual(try XCTUnwrap(batter.mySwingAt), 1 + pitch.plateTime, accuracy: 1e-3)
        let local = try XCTUnwrap(batter.myContact)
        XCTAssertEqual(local.kind, .bunt)
        let preview = try XCTUnwrap(batter.myPreview)
        XCTAssertLessThan(preview.speed, 30, "soft")
        XCTAssertLessThan(preview.launch, B.airborneLaunch, "on the ground")
        try sim.send(action, as: sim[0])
        XCTAssertEqual(try XCTUnwrap(sim.state.contactQuality), local.quality, accuracy: 1e-12)

        // The spoon well off the ball: pulled back, a take.
        var other = GameSimulator<B>(playerCount: 2, seed: 4)
        let squared = BaseballClient(me: other[0])
        squared.receive(other.publicView(), at: 0)
        squared.toggleBunt()
        try other.send(.pitch(B.Aim(kind: .simmer, x: 0.6, y: 0.6, accuracy: 1)), as: other[1])
        squared.receive(other.publicView(), at: 1)
        let high = try XCTUnwrap(other.state.pitch)
        squared.setAim(Vec2(high.x - 1.4, high.y - 1))
        let take = try XCTUnwrap(squared.takeIfPassed(at: 1 + high.plateTime + 0.01))
        XCTAssertEqual(take, .take(high.number))
        XCTAssertNil(squared.mySwing)
    }

    /// A fielder over a laggy call taps when the ball reaches the glove on their own screen; the host, which has
    /// run ahead, accepts it and agrees it was a catch. (A ball that takes a try: a dive. A routine one is caught
    /// by itself, `Baseball.catchesItself`.)
    func testFielderJudgesTheCatchOnTheirOwnPhone() throws {
        var found: (GameSimulator<B>, B.FieldChance)?
        search: for seed in 1...300 as ClosedRange<UInt64> {
            for y in [-0.4, 0.0, 0.3] {
                for off in [0.0, -0.04, 0.04, -0.08, 0.08] {
                    var sim = GameSimulator<B>(playerCount: 2, seed: seed)
                    try sim.send(.pitch(B.Aim(kind: .swirl, x: 0, y: y, accuracy: 1)), as: sim[1])
                    let pitch = try XCTUnwrap(sim.state.pitch)
                    for _ in 0..<Int((pitch.plateTime + 0.1) * B.stepRate) { try sim.tick(B.dt) }
                    try sim.send(.swing(B.Swing(pitch: pitch.number, time: pitch.plateTime + off)), as: sim[0])
                    if let chance = sim.publicView().chance, B.diveIsTheTry(chance, route: []) {
                        found = (sim, chance)
                        break search
                    }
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
        // Caught: with base running the ball is in the fielder's hand (the live play goes on), the throw to pick.
        XCTAssertEqual(sim.state.runCatcher, sim[1])
        XCTAssertNotNil(sim.state.throwChoice)
        chance = try XCTUnwrap(sim.state.chance)
        if chance.hang > 0 { XCTAssertEqual(sim.state.run?.caught, true) }
        // The play keeps the same key on the fielder's phone, so its clock carries on.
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
    // MARK: The aim pad, the hint, the ghost and the demo

    /// The aim pad maps a touch straight onto the ring's range: its middle is the middle of the zone, its corners
    /// the corners of the range, up on the pad is up on the zone; touches off the pad are clamped; and
    /// `padPoint` is its inverse.
    func testTheAimPadMapsPointsToTheZoneAndBack() {
        let side = Double(SpoonBallLayout.padSide), limit = B.batLimit
        XCTAssertEqual(BaseballClient.aimPoint(x: side / 2, y: side / 2, side: side), .zero)
        XCTAssertEqual(BaseballClient.aimPoint(x: 0, y: 0, side: side), Vec2(-limit, limit), "top-left: left and high")
        XCTAssertEqual(BaseballClient.aimPoint(x: side, y: 0, side: side), Vec2(limit, limit))
        XCTAssertEqual(BaseballClient.aimPoint(x: 0, y: side, side: side), Vec2(-limit, -limit))
        XCTAssertEqual(BaseballClient.aimPoint(x: side, y: side, side: side), Vec2(limit, -limit))
        XCTAssertEqual(BaseballClient.aimPoint(x: -40, y: 900, side: side), Vec2(-limit, -limit), "clamped to the ring's range")
        XCTAssertEqual(BaseballClient.aimPoint(x: 500, y: -3, side: side), Vec2(limit, limit))
        // A quarter of the pad is a quarter of the range.
        let quarter = BaseballClient.aimPoint(x: side * 0.75, y: side * 0.25, side: side)
        XCTAssertEqual(quarter.x, limit / 2, accuracy: 1e-9)
        XCTAssertEqual(quarter.y, limit / 2, accuracy: 1e-9)
        // And back: every pad point round-trips, and a ring beyond the range is drawn at the pad's edge.
        for x in stride(from: 0.0, through: side, by: 13) {
            for y in stride(from: 0.0, through: side, by: 13) {
                let back = SpoonBallLayout.padPoint(BaseballClient.aimPoint(x: x, y: y, side: side), side: side)
                XCTAssertEqual(back.x, x, accuracy: 1e-9)
                XCTAssertEqual(back.y, y, accuracy: 1e-9)
            }
        }
        let edge = SpoonBallLayout.padPoint(Vec2(9, -9), side: side)
        XCTAssertEqual(edge.x, side)
        XCTAssertEqual(edge.y, side)
        // The client takes the pad's point as its aim.
        let sim = GameSimulator<B>(playerCount: 2, seed: 4)
        let batter = BaseballClient(me: sim[0])
        batter.receive(sim.publicView(), at: 0)
        batter.setAim(BaseballClient.aimPoint(x: side, y: side / 2, side: side))
        XCTAssertEqual(batter.batAim, Vec2(limit, 0))
    }

    /// "Drag to aim" stays up for my first three pitches, or until I have used the pad on two of them.
    func testTheAimHintGoesAwayOnceThePadIsUsed() throws {
        func facePitch(_ sim: inout GameSimulator<B>, _ client: BaseballClient, at now: Double) throws {
            var steps = 0
            while sim.publicView().phase != .aim, steps < 2000 {
                try sim.tick(B.dt)
                steps += 1
            }
            client.receive(sim.publicView(), at: now)
            guard sim.publicView().batter == client.me, let pitcher = sim.publicView().pitcher else { return }
            // Well outside: a ball every time, so the same batter stays up for a few pitches.
            try sim.send(.pitch(B.Aim(kind: .sizzler, x: 1.5, y: 1.5, accuracy: 1)), as: pitcher)
            client.receive(sim.publicView(), at: now + 1)
            let pitch = try XCTUnwrap(sim.state.pitch)
            for _ in 0..<Int((pitch.plateTime + 0.4) * B.stepRate) { try sim.tick(B.dt) }
            try sim.send(.take(pitch.number), as: client.me)
            client.receive(sim.publicView(), at: now + 3)
        }
        // Never touching the pad: three pitches of hint.
        var sim = GameSimulator<B>(playerCount: 2, seed: 12)
        let idle = BaseballClient(me: sim[0])
        idle.receive(sim.publicView(), at: 0)
        XCTAssertTrue(idle.showsAimHint)
        XCTAssertEqual(idle.pitchesFaced, 0)
        for k in 1...3 {
            XCTAssertTrue(idle.showsAimHint, "before pitch \(k)")
            try facePitch(&sim, idle, at: Double(k) * 10)
            XCTAssertEqual(idle.pitchesFaced, k)
        }
        XCTAssertFalse(idle.showsAimHint, "three pitches faced")
        // Using the pad on two pitches: gone after the second.
        sim = GameSimulator<B>(playerCount: 2, seed: 12)
        let keen = BaseballClient(me: sim[0])
        keen.receive(sim.publicView(), at: 0)
        keen.aimTouching = true
        keen.aimTouching = false
        keen.aimTouching = true
        keen.aimTouching = false
        XCTAssertEqual(keen.padPitches, 1, "two touches on one pitch count once")
        XCTAssertTrue(keen.showsAimHint)
        try facePitch(&sim, keen, at: 10)
        keen.aimTouching = true
        XCTAssertEqual(keen.padPitches, 2)
        XCTAssertFalse(keen.showsAimHint)
        // The pitcher never sees it.
        let pitcher = BaseballClient(me: sim[1])
        pitcher.receive(GameSimulator<B>(playerCount: 2, seed: 12).publicView(), at: 0)
        XCTAssertFalse(pitcher.showsAimHint)
    }

    /// Before my first pitch a ghost fingertip drives my real aim round the pad and back to the middle, then a
    /// ghost hold shows on the Swing disc (it never starts a real load); a touch ends it at once and leaves the
    /// ring where it is; if the pitch comes first the aim eases back to the middle; it plays once a match.
    func testTheFirstPitchGhostDrivesTheAim() throws {
        typealias D = SpoonBallAimDemo
        XCTAssertEqual(try XCTUnwrap(D.ghostAim(at: 0)), .zero)
        XCTAssertNil(D.ghostAim(at: D.ghostAimSeconds))
        XCTAssertNil(D.ghostAim(at: -0.1))
        let end = try XCTUnwrap(D.ghostAim(at: D.ghostAimSeconds - 1e-6))
        XCTAssertEqual(end.length, 0, accuracy: 1e-3, "it ends at the middle")
        let upperRight = try XCTUnwrap(D.ghostAim(at: 0.5)), lowerLeft = try XCTUnwrap(D.ghostAim(at: 1.1))
        XCTAssertTrue(upperRight.x > 0.5 && upperRight.y > 0.4)
        XCTAssertTrue(lowerLeft.x < -0.5 && lowerLeft.y < -0.4)
        var last = Vec2.zero
        for k in 1..<160 {
            let p = try XCTUnwrap(D.ghostAim(at: Double(k) / 100))
            XCTAssertLessThan((p - last).length, 0.06, "a glide, never a jump")
            XCTAssertTrue(abs(p.x) <= 1 && abs(p.y) <= 1, "inside the strike zone")
            last = p
        }
        XCTAssertNil(D.ghostHold(at: 1.0))
        let held = try XCTUnwrap(D.ghostHold(at: D.ghostAimSeconds + D.ghostHoldSeconds / 2))
        XCTAssertTrue(held > 0 && held <= 1, "part way through the hold")
        XCTAssertNil(D.ghostHold(at: D.ghostSeconds))

        var sim = GameSimulator<B>(playerCount: 2, seed: 4)
        let batter = BaseballClient(me: sim[0]), pitcher = BaseballClient(me: sim[1])
        batter.receive(sim.publicView(), at: 10)
        pitcher.receive(sim.publicView(), at: 10)
        XCTAssertNil(pitcher.ghostStart, "only the batter gets it")
        XCTAssertTrue(batter.showsFirstPitchGhost(at: 10.2))
        XCTAssertTrue(batter.stepGhost(at: 10.5))
        XCTAssertEqual(batter.batAim, upperRight, "the ghost moves the real ring")
        XCTAssertNil(batter.mySwing, "and never swings")
        XCTAssertTrue(batter.showsFirstPitchGhost(at: 10 + D.ghostAimSeconds + 0.3), "the ghost hold")
        XCTAssertFalse(batter.showsFirstPitchGhost(at: 10 + D.ghostSeconds + 0.01))
        // A touch ends it, and the ring stays put.
        batter.cancelGhost()
        XCTAssertFalse(batter.showsFirstPitchGhost(at: 10.6))
        XCTAssertFalse(batter.stepGhost(at: 10.6))
        XCTAssertEqual(batter.batAim, upperRight)

        // The pitch thrown mid-ghost: the aim eases back to the middle, and the ghost does not come back.
        let other = BaseballClient(me: sim[0])
        other.receive(sim.publicView(), at: 20)
        other.stepGhost(at: 20.5)
        XCTAssertEqual(other.batAim, upperRight)
        try sim.send(.pitch(B.Aim(kind: .swirl, x: 0, y: 0, accuracy: 1)), as: sim[1])
        other.receive(sim.publicView(), at: 20.5)
        XCTAssertFalse(other.showsFirstPitchGhost(at: 20.5))
        XCTAssertTrue(other.stepGhost(at: 20.5 + D.ghostEaseSeconds / 2))
        XCTAssertLessThan(other.batAim.length, upperRight.length)
        XCTAssertTrue(other.stepGhost(at: 20.5 + D.ghostEaseSeconds + 0.01))
        XCTAssertEqual(other.batAim, .zero)
        XCTAssertFalse(other.stepGhost(at: 21), "then it leaves the aim alone")
        XCTAssertTrue(other.ghostDone)
    }

    /// The screenshot demo's four steps, played as its driver plays them (set the aim, pick the swing, tap): a
    /// clean Swing, an early Power swing that still meets the ball, a bunt on the ball (no tap: it goes by itself)
    /// and a Swing left off-centre that misses.
    func testTheDemoStepsPlayOutAgainstAPitch() throws {
        typealias D = SpoonBallAimDemo
        XCTAssertEqual(D.steps.count, 4)
        XCTAssertEqual(D.step(forPitch: 5), D.steps[1])
        let pitches = [B.PitchRecord(number: 1, kind: .swirl, x: 0.2, y: -0.3, aimX: 0, aimY: 0, grade: .good),
                       B.PitchRecord(number: 1, kind: .sizzler, x: -0.6, y: 0.5, aimX: 0, aimY: 0, grade: .perfect),
                       B.PitchRecord(number: 1, kind: .simmer, x: 0.9, y: 0.9, aimX: 0, aimY: 0)]
        for pitch in pitches {
            for (index, step) in D.steps.enumerated() {
                // The aim phase: nothing for half a second, a glide to the spot with the pad lit, then the pick.
                let start = Vec2(0.1, -0.2)
                var pose = D.pose(step: step, from: start, phase: .aim, phaseTime: 0.3, pitch: nil, pitchTime: 0)
                XCTAssertEqual(pose.aim, start)
                XCTAssertFalse(pose.touching || pose.tap)
                XCTAssertNil(pose.choose)
                pose = D.pose(step: step, from: start, phase: .aim, phaseTime: 1.0, pitch: nil, pitchTime: 0)
                XCTAssertTrue(pose.touching, "the pad lights while the ring glides")
                pose = D.pose(step: step, from: start, phase: .aim, phaseTime: 6, pitch: nil, pitchTime: 0)
                XCTAssertEqual(pose.aim, step.spot)
                XCTAssertEqual(pose.choose, step.kind, "the swing is picked while the pitcher takes their time")
                XCTAssertFalse(pose.touching || pose.tap)

                // The pitch: follow it in, tap at the step's moment (a bunt never taps: it goes at the plate).
                var swing: B.Swing?
                var aim = step.spot
                var t = 0.0
                while t < pitch.plateTime + 0.2, swing == nil {
                    pose = D.pose(step: step, from: step.spot, phase: .pitch, phaseTime: 6 + t, pitch: pitch, pitchTime: t)
                    aim = pose.aim
                    if pose.tap { swing = B.Swing(pitch: pitch.number, time: t, height: aim.y, x: aim.x, kind: step.kind) }
                    if step.kind == .bunt, t >= pitch.plateTime {
                        swing = B.Swing(pitch: pitch.number, time: pitch.plateTime, height: aim.y, x: aim.x, kind: .bunt)
                    }
                    t += 0.02
                }
                let sent = try XCTUnwrap(swing, "step \(index) swings")
                if step.kind != .bunt {
                    XCTAssertEqual(sent.time, pitch.plateTime + step.tapOffset, accuracy: 0.021)
                }
                XCTAssertEqual(aim, D.finalAim(step: step, crossing: Vec2(pitch.x, pitch.y)))
                XCTAssertTrue(abs(aim.x) <= B.batLimit && abs(aim.y) <= B.batLimit)
                let contact = B.contact(pitch: pitch, swing: sent, difficulty: .easy)
                switch index {
                case 0:
                    XCTAssertEqual(try XCTUnwrap(contact).spot, 0, accuracy: 1e-9, "on the middle of the spoon")
                    XCTAssertNotEqual(contact?.grade, .early)
                    XCTAssertNotEqual(contact?.grade, .late)
                case 1:
                    XCTAssertEqual(sent.kind, .power)
                    XCTAssertNotNil(contact, "an early Power swing still meets the ball")
                    XCTAssertLessThan(sent.time, pitch.plateTime)
                case 2:
                    XCTAssertEqual(contact?.kind, .bunt, "the bunt meets the ball")
                default:
                    XCTAssertNil(contact, "left off-centre: swing and a miss")
                }
            }
        }
        // After the swing the hands are off.
        let after = D.pose(step: D.steps[0], from: .zero, phase: .play, phaseTime: 0, pitch: pitches[0], pitchTime: 3)
        XCTAssertFalse(after.touching || after.tap)
        XCTAssertNil(after.choose)
    }
}
