import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Rules, validation and flow of Spoon Ball, driven step by step with `GameSimulator`.
final class BaseballGameTests: XCTestCase {
    typealias B = Baseball

    // MARK: Helpers

    /// Ticks `seconds` of host time.
    func run(_ sim: inout Table, _ seconds: Double) throws {
        for _ in 0..<Int((seconds * B.stepRate).rounded()) { try sim.tick(B.dt) }
    }

    /// Ticks until the phase is `phase` (at most `limit` seconds).
    func run(_ sim: inout Table, until phase: B.Phase, limit: Double = 30) throws {
        var steps = Int(limit * B.stepRate)
        while sim.state.phase != phase, steps > 0, !sim.state.finished {
            try sim.tick(B.dt)
            steps -= 1
        }
    }

    /// The current pitcher throws a perfectly accurate pitch at (x, y).
    @discardableResult
    func pitch(_ sim: inout Table, x: Double = 0, y: Double = 0, kind: B.PitchKind = .swirl) throws -> B.PitchRecord {
        let pitcher = try XCTUnwrap(sim.state.pitcher)
        try sim.send(.pitch(B.Aim(kind: kind, x: x, y: y, accuracy: 1)), as: pitcher)
        return try XCTUnwrap(sim.state.pitch)
    }

    // MARK: Info and setup

    func testInfo() {
        XCTAssertEqual(B.info.id, "baseball")
        XCTAssertEqual(B.info.title, "Spoon Ball")
        XCTAssertEqual(B.info.tickRate, 30)
        XCTAssertFalse(B.info.sendsViewsUnreliably, "views change only at events, so they go reliably")
        XCTAssertFalse(B.info.sendsActionsUnreliably)
        XCTAssertEqual(B.info.minPlayers, 2)
        XCTAssertEqual(B.info.maxPlayers, 4)
        XCTAssertFalse(GameCategory.allCases.map(\.symbol).contains(B.info.symbol))
        XCTAssertEqual(B.botSupport.opponents, 1...3)
    }

    func testTeamsAlternateSeats() {
        let sim = GameSimulator<B>(playerCount: 4, seed: 3)
        XCTAssertEqual(sim.state.teams, [[sim[0], sim[2]], [sim[1], sim[3]]])
        XCTAssertEqual(sim.state.batter, sim[0])
        XCTAssertEqual(sim.state.pitcher, sim[1])
        XCTAssertEqual(sim.state.phase, .aim)
        let three = GameSimulator<B>(playerCount: 3, seed: 3)
        XCTAssertEqual(three.state.teams, [[three[0], three[2]], [three[1]]])
    }

    func testViewHasNoPerTickFields() throws {
        var sim = Table(playerCount: 2, seed: 1)
        let before = try GameCoding.encode(sim.publicView())
        try run(&sim, 1)
        XCTAssertEqual(try GameCoding.encode(sim.publicView()), before, "the view must not change while nothing happens")
        XCTAssertLessThan(before.count, 400)
    }

    // MARK: Pitch, swing and take

    func testAccuratePitchLandsNearTheTargetAndWildOneDrifts() throws {
        var near = 0.0, far = 0.0
        for seed in 1...20 as ClosedRange<UInt64> {
            var a = Table(playerCount: 2, seed: seed)
            let p = try pitch(&a, x: 0.5, y: -0.5)
            near += hypot(p.x - 0.5, p.y + 0.5)
            var b = Table(playerCount: 2, seed: seed)
            try b.send(.pitch(B.Aim(kind: .sizzler, x: 0.5, y: -0.5, accuracy: 0)), as: b[1])
            let q = try XCTUnwrap(b.state.pitch)
            far += hypot(q.x - 0.5, q.y + 0.5)
        }
        XCTAssertLessThan(near / 20, 0.1)
        XCTAssertGreaterThan(far / 20, 0.8)
    }

    func testTakenStrikeAndBallAndWalk() throws {
        var sim = Table(playerCount: 2, seed: 5)
        var p = try pitch(&sim, x: 0, y: 0)
        try run(&sim, p.plateTime + 0.1)
        try sim.send(.take(p.number), as: sim[0])
        XCTAssertEqual(sim.state.call, .strike)
        XCTAssertEqual(sim.state.strikes, 1)
        try run(&sim, until: .aim)
        for i in 1...B.ballsForWalk {
            p = try pitch(&sim, x: 1.6, y: 1.6)
            XCTAssertFalse(p.isStrike)
            // No take: the host calls it after the grace period.
            try run(&sim, until: .play)
            XCTAssertEqual(sim.state.call, i < B.ballsForWalk ? .ball : .walk)
            try run(&sim, until: .aim)
        }
        XCTAssertEqual(sim.state.bases, 1, "the batter walked to first")
        XCTAssertEqual(sim.state.balls, 0)
        XCTAssertEqual(sim.state.strikes, 0)
    }

    func testStrikeoutMakesAnOut() throws {
        var sim = Table(playerCount: 2, seed: 5)
        for _ in 0..<B.strikesForOut {
            let p = try pitch(&sim, x: 0, y: 0)
            try run(&sim, 0.3)
            // Way too early: a whiff.
            try sim.send(.swing(B.Swing(pitch: p.number, time: 0.2, height: 0, power: 0.5)), as: sim[0])
            XCTAssertNil(sim.state.contactQuality)
            try run(&sim, until: .aim)
        }
        XCTAssertEqual(sim.state.outs, 1)
        XCTAssertEqual(sim.state.stats[sim[0]]?.strikeouts, 1)
        XCTAssertEqual(sim.state.stats[sim[1]]?.pitchingStrikeouts, 1)
    }

    func testSquareContactPutsTheBallInPlay() throws {
        var inPlay = 0
        for seed in 1...20 as ClosedRange<UInt64> {
            var sim = Table(playerCount: 2, seed: seed)
            let p = try pitch(&sim, x: 0, y: 0.2)
            try run(&sim, p.plateTime + 0.1)
            try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime, height: p.y, power: 0.7)), as: sim[0])
            XCTAssertGreaterThan(sim.state.contactQuality ?? 0, 0.95)
            if sim.state.call == .inPlay { inPlay += 1 }
            XCTAssertEqual(sim.state.phase, .play)
        }
        XCTAssertGreaterThan(inPlay, 15, "a perfect swing should rarely go foul")
    }

    func testContactIsPureAndGradedByTiming() {
        let p = B.PitchRecord(number: 1, kind: .sizzler, x: 0, y: 0, aimX: 0, aimY: 0)
        let window = B.timingWindow(flight: p.flight, difficulty: .easy)
        func swing(_ dt: Double) -> B.Contact? {
            B.contact(pitch: p, swing: B.Swing(pitch: 1, time: p.plateTime + dt), difficulty: .easy)
        }
        XCTAssertEqual(swing(0)?.quality ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(swing(0)?.grade, .perfect)
        XCTAssertEqual(swing(0.2 * window)?.grade, .perfect)
        XCTAssertEqual(swing(0.5 * window)?.grade, .good)
        XCTAssertEqual(swing(-0.5 * window)?.grade, .good)
        XCTAssertEqual(swing(0.8 * window)?.grade, .late)
        XCTAssertEqual(swing(-0.8 * window)?.grade, .early)
        XCTAssertNil(swing(1.1 * window), "too late")
        XCTAssertNil(swing(-1.1 * window), "too early")
        // Quality falls steadily away from the moment, and the grades are clearly apart.
        var last = 2.0
        for k in 0...10 {
            let q = swing(Double(k) / 10 * window)!.quality
            XCTAssertLessThan(q, last)
            last = q
        }
        XCTAssertGreaterThan(swing(0.29 * window)!.quality, 0.9)
        XCTAssertLessThanOrEqual(swing(0.66 * window)!.quality, 0.5 + 1e-9)
        // A slow pitch gives a wider window than a fast one.
        XCTAssertGreaterThan(B.timingWindow(flight: B.PitchKind.simmer.flight, difficulty: .easy), B.timingWindow(flight: B.PitchKind.sizzler.flight, difficulty: .easy))
    }

    /// The ball has to cross inside the spoon ring: aimed right at it is Perfect, a little off is weaker and only
    /// Good, past the ring's edge is a miss however good the timing.
    func testTheSpoonRingMustMeetTheBall() throws {
        let p = B.PitchRecord(number: 1, kind: .swirl, x: 0.4, y: -0.3, aimX: 0, aimY: 0)
        func swing(x: Double, y: Double, power: Double = 0.5) -> B.Contact? {
            B.contact(pitch: p, swing: B.Swing(pitch: 1, time: p.plateTime, height: y, power: power, x: x), difficulty: .easy)
        }
        let onIt = try XCTUnwrap(swing(x: 0.4, y: -0.3))
        XCTAssertEqual(onIt.grade, .perfect)
        XCTAssertEqual(onIt.quality, 1, accuracy: 1e-9)
        XCTAssertEqual(onIt.spot, 0, accuracy: 1e-9)
        // Half a ring off: still a hit, weaker and only Good.
        let off = try XCTUnwrap(swing(x: 0.4, y: -0.3 + 0.5 * B.reachHeight))
        XCTAssertEqual(off.spot, 0.5, accuracy: 1e-9)
        XCTAssertEqual(off.grade, .good)
        XCTAssertLessThan(off.quality, onIt.quality - 0.1)
        // Inside the Perfect spot it is still Perfect.
        XCTAssertEqual(swing(x: 0.4 + 0.4 * B.reachWidth, y: -0.3)?.grade, .perfect)
        // Past the edge: a miss, up, down or sideways.
        XCTAssertNil(swing(x: 0.4, y: -0.3 + 1.05 * B.reachHeight))
        XCTAssertNil(swing(x: 0.4, y: -0.3 - 1.05 * B.reachHeight))
        XCTAssertNil(swing(x: 0.4 + 1.05 * B.reachWidth, y: -0.3))
        // A ring left in the middle misses this pitch: the ring covers only part of the zone, so it has to be aimed.
        XCTAssertNil(swing(x: 0, y: 0))
    }

    /// Power trades distance for room: a fully loaded swing hits harder, but its ring is smaller and its timing
    /// window narrower; a light one reaches further from the ring's middle and forgives more. Continuous: every
    /// step up in power moves all three the same way.
    func testPowerTradesDistanceForReachAndTiming() throws {
        let soft = B.minimumSwingPower, medium = B.mediumSwingPower, big = 1.0
        XCTAssertGreaterThan(B.reachScale(power: soft), B.reachScale(power: medium))
        XCTAssertGreaterThan(B.reachScale(power: medium), B.reachScale(power: big))
        XCTAssertEqual(B.reachScale(power: medium), 1, accuracy: 1e-9)
        XCTAssertGreaterThan(B.timingWindow(flight: 1, power: soft, difficulty: .easy), B.timingWindow(flight: 1, power: big, difficulty: .easy))
        XCTAssertEqual(B.timingWindow(flight: 1, power: medium, difficulty: .easy), B.timingWindow(flight: 1, difficulty: .easy), accuracy: 1e-12)
        let p = B.PitchRecord(number: 1, kind: .swirl, x: 0, y: 0, aimX: 0, aimY: 0)
        // A ring 0.9 of a half-power width off to the side: a tap reaches, a full load doesn't.
        let side = 0.9 * B.reachWidth
        XCTAssertNotNil(B.contact(pitch: p, swing: B.Swing(pitch: 1, time: p.plateTime, height: 0, power: soft, x: side), difficulty: .easy))
        XCTAssertNil(B.contact(pitch: p, swing: B.Swing(pitch: 1, time: p.plateTime, height: 0, power: big, x: side), difficulty: .easy))
        // A touch late: inside a tap's window, outside a full load's.
        let late = 0.95 * B.timingWindow(flight: p.flight, difficulty: .easy)
        XCTAssertNotNil(B.contact(pitch: p, swing: B.Swing(pitch: 1, time: p.plateTime + late, height: 0, power: soft, x: 0), difficulty: .easy))
        XCTAssertNil(B.contact(pitch: p, swing: B.Swing(pitch: 1, time: p.plateTime + late, height: 0, power: big, x: 0), difficulty: .easy))
        // Square contact: more power sends it faster, all the way up.
        func speed(_ power: Double) throws -> Double {
            let c = try XCTUnwrap(B.contact(pitch: p, swing: B.Swing(pitch: 1, time: p.plateTime, height: 0, power: power, x: 0), difficulty: .easy))
            return B.ballPreview(c, pitch: p, difficulty: .easy).speed
        }
        XCTAssertGreaterThan(try speed(big), try speed(medium) * 1.15)
        XCTAssertGreaterThan(try speed(medium), try speed(soft) * 1.1)
        var last = (speed: 0.0, reach: Double.infinity, window: Double.infinity)
        for k in 0...10 {
            let power = Double(k) / 10
            let now = (try speed(power), B.reachScale(power: power), B.timingWindow(flight: 1, power: power, difficulty: .easy))
            XCTAssertGreaterThan(now.0, last.speed)
            XCTAssertLessThan(now.1, last.reach)
            XCTAssertLessThan(now.2, last.window)
            last = now
        }
    }

    /// A home run needs a good swing, not just a loaded one: a fully loaded swing that is mistimed or off the
    /// middle of the spoon comes off no harder than a half-power one (`powerTransfer`) and falls short of the
    /// fence at its very best angle, on every pitch (getting well under the ball softens it too, `glancing`); Good timing near the middle reaches it only at a good angle;
    /// a Perfect swing clears it at an ordinary line-drive angle, harder the more it is loaded.
    func testAHomeRunNeedsAGoodSwing() throws {
        func ball(_ kind: B.PitchKind, quality: Double, power: Double, launch: Double) -> B.BattedBall {
            let p = B.PitchRecord(number: 1, kind: kind, x: 0, y: 0, aimX: 0, aimY: 0)
            let c = B.Contact(quality: quality, timing: 0, grade: .good, spot: 0, under: 0, side: 0, power: power,
                              height: 0)
            var b = B.ballPreview(c, pitch: p, difficulty: .easy)
            b.launch = launch
            return b
        }
        func clears(_ b: B.BattedBall) -> Bool { B.carry(speed: b.speed, launch: b.launch) >= B.fenceDistance }
        func flies(_ b: B.BattedBall) -> Bool {
            B.BallFlight(B.BallLaunch(speed: b.speed, launch: b.launch, spray: 0)).homeRun
        }
        XCTAssertEqual(B.powerTransfer(quality: B.powerTransferFrom), 0)
        XCTAssertEqual(B.powerTransfer(quality: B.powerTransferFull), 1)
        XCTAssertEqual(ball(.swirl, quality: 1, power: 1, launch: 0).speed, B.maxExitSpeed * B.powerBoost(1),
                       accuracy: 1e-9, "a perfect swing is as hard as ever")
        XCTAssertEqual(B.glancing(under: -B.glancingFrom), 1, "the middle of the spoon costs nothing")
        XCTAssertEqual(B.glancing(under: -1), 1 - B.glancingCost, accuracy: 1e-12)
        // A mistimed big swing over the ball still beats it into the ground hard (never a home run).
        let pitch = B.PitchRecord(number: 1, kind: .swirl, x: 0, y: 0, aimX: 0, aimY: 0)
        func topped(_ power: Double) -> B.BattedBall {
            B.ballPreview(B.Contact(quality: 0.45, timing: 0, grade: .late, spot: 0.5, under: 0.5, side: 0,
                                    power: power, height: 0), pitch: pitch, difficulty: .easy)
        }
        XCTAssertLessThan(topped(1).launch, B.liftedFrom)
        XCTAssertEqual(topped(1).speed, topped(B.mediumSwingPower).speed * B.powerBoost(1), accuracy: 1e-9)
        for kind in B.PitchKind.allCases {
            // A loaded swing at an Early or Late quality (0.45), at the best angle: short of the fence.
            let mistimed = ball(kind, quality: 0.45, power: 1, launch: 40)
            XCTAssertFalse(clears(mistimed), "\(kind)")
            XCTAssertFalse(flies(mistimed), "\(kind)")
            XCTAssertEqual(mistimed.speed, ball(kind, quality: 0.45, power: B.mediumSwingPower, launch: 40).speed,
                           accuracy: 1e-9, "no harder than half power")
            // A loaded Perfect swing: gone on a line drive (20 degrees) as well as a fly.
            XCTAssertTrue(clears(ball(kind, quality: 1, power: 1, launch: 20)), "\(kind)")
            XCTAssertTrue(flies(ball(kind, quality: 1, power: 1, launch: 30)), "\(kind)")
            // Good contact on a loaded swing reaches the fence at a good angle, not on a low line.
            XCTAssertTrue(clears(ball(kind, quality: 0.85, power: 1, launch: 38)), "\(kind)")
            XCTAssertFalse(clears(ball(kind, quality: 0.85, power: 1, launch: 12)), "\(kind)")
        }
    }

    /// Hold and release: the power rises quickly while the thumb is down and is full after `swingChargeSeconds`;
    /// a quick tap still swings, at the least power; and `swingHold` is the hold that loads a given power.
    func testHoldingLoadsTheSwing() {
        XCTAssertEqual(B.swingPower(held: 0), B.minimumSwingPower)
        XCTAssertEqual(B.swingPower(held: -1), B.minimumSwingPower)
        XCTAssertEqual(B.swingPower(held: 0.05), 0.285, accuracy: 0.01, "a quick tap: a light swing")
        XCTAssertEqual(B.swingPower(held: B.swingChargeSeconds), 1)
        XCTAssertEqual(B.swingPower(held: 5), 1, "held as long as you like, it stays full")
        XCTAssertGreaterThan(B.swingPower(held: B.swingChargeSeconds / 2), 0.75, "it rises quickly, then levels off")
        var last = 0.0
        for k in 0...12 {
            let power = B.swingPower(held: Double(k) * 0.05)
            XCTAssertGreaterThan(power, last)
            XCTAssertTrue((0...1).contains(power))
            last = power
        }
        for power in [B.minimumSwingPower, 0.25, 0.5, 0.8, 0.95, 1] {
            XCTAssertEqual(B.swingPower(held: B.swingHold(power: power)), power, accuracy: 0.002)
        }
        XCTAssertEqual(B.swingHold(power: 0), 0, "nothing lighter than a tap")
        XCTAssertEqual(B.swingHold(power: 1), B.swingChargeSeconds, accuracy: 1e-9)
    }

    /// A swing without a ring (a phone that only tapped) counts as aimed right at the ball, at its power.
    func testATapWithoutARingIsAimedAtTheBall() {
        let p = B.PitchRecord(number: 1, kind: .simmer, x: -0.7, y: 0.6, aimX: 0, aimY: 0)
        let tap = B.contact(pitch: p, swing: B.Swing(pitch: 1, time: p.plateTime + 0.03), difficulty: .easy)
        let aimed = B.contact(pitch: p, swing: B.Swing(pitch: 1, time: p.plateTime + 0.03, height: 0.6, power: 0.5, x: -0.7), difficulty: .easy)
        XCTAssertNotNil(tap)
        XCTAssertEqual(tap, aimed)
    }

    /// Where the spoon meets the ball lifts it or tops it: under the ball flies, over it skims the ground.
    func testSpoonUnderTheBallLiftsItAndOverItTopsIt() throws {
        let p = B.PitchRecord(number: 1, kind: .swirl, x: 0, y: 0, aimX: 0, aimY: 0)
        func launch(_ y: Double) throws -> Double {
            let c = try XCTUnwrap(B.contact(pitch: p, swing: B.Swing(pitch: 1, time: p.plateTime, height: y, power: 0.5, x: 0), difficulty: .easy))
            return B.ballPreview(c, pitch: p, difficulty: .easy).launch
        }
        XCTAssertGreaterThan(try launch(-0.4), try launch(0) + 10, "spoon under the ball: in the air")
        XCTAssertLessThan(try launch(0.4), try launch(0) - 10, "spoon over the ball: on the ground")
        XCTAssertLessThan(try launch(0.4), 6, "a grounder")
    }

    /// The report says what to fix: the timing, or where to aim.
    func testSwingReportSaysWhereToAim() {
        let p = B.PitchRecord(number: 1, kind: .swirl, x: 0, y: 0, aimX: 0, aimY: 0)
        func report(x: Double, y: Double, late: Double = 0) -> B.SwingReport {
            B.swingReport(pitch: p, swing: B.Swing(pitch: 1, time: p.plateTime + late, height: y, power: 0.5, x: x), difficulty: .easy)
        }
        XCTAssertEqual(report(x: 0, y: 1.2).line, "Missed: aim lower")
        XCTAssertEqual(report(x: 0, y: -1.2).line, "Missed: aim higher")
        XCTAssertEqual(report(x: 1.3, y: 0).line, "Missed: aim left")
        XCTAssertEqual(report(x: -1.3, y: 0).line, "Missed: aim right")
        XCTAssertEqual(report(x: 0, y: 0.45).line, "Good, aim lower")
        XCTAssertNil(report(x: 0.1, y: 0.1).aim, "close enough says nothing about aim")
        XCTAssertEqual(report(x: 0, y: 1.2, late: 3 * B.timingWindow(flight: p.flight, difficulty: .easy)).line, "Missed: way late",
                       "way off in time: the timing is the problem")
        XCTAssertTrue(report(x: 0, y: 1.2).outsideRing)
        XCTAssertFalse(report(x: 0, y: 1.2).hit)
    }

    /// A ring left in the middle at medium power still meets some pitches near the middle of the zone, so a
    /// beginner is not shut out, but aiming is what makes a hitter and is the only way to reach the corners.
    func testABeginnerCanStillPlay() {
        var rng = GameRNG(seed: 21)
        var middle = 0, corners = 0, aimedCorners = 0
        for _ in 0..<2000 {
            let x = Double.random(in: -0.6...0.6, using: &rng), y = Double.random(in: -0.6...0.6, using: &rng)
            let late = Double.random(in: -0.1...0.1, using: &rng)
            let p = B.PitchRecord(number: 1, kind: .simmer, x: x, y: y, aimX: x, aimY: y, grade: .good)
            if B.contact(pitch: p, swing: B.Swing(pitch: 1, time: p.plateTime + late, height: 0, power: 0.5, x: 0), difficulty: .easy) != nil {
                middle += 1
            }
            let cx = (x >= 0 ? 1.0 : -1.0) * 1.0, cy = (y >= 0 ? 1.0 : -1.0) * 1.0
            let corner = B.PitchRecord(number: 1, kind: .simmer, x: cx, y: cy, aimX: cx, aimY: cy, grade: .good)
            if B.contact(pitch: corner, swing: B.Swing(pitch: 1, time: corner.plateTime + late, height: 0, power: 0.5, x: 0), difficulty: .easy) != nil {
                corners += 1
            }
            if B.contact(pitch: corner, swing: B.Swing(pitch: 1, time: corner.plateTime + late, height: cy, power: 0.5, x: cx), difficulty: .easy) != nil {
                aimedCorners += 1
            }
        }
        // The ring covers about a quarter of the zone: unaimed, it meets some pitches round the middle, not most.
        XCTAssertGreaterThan(Double(middle) / 2000, 0.3)
        XCTAssertLessThan(Double(middle) / 2000, 0.7)
        XCTAssertEqual(corners, 0, "a corner is out of reach of a ring left in the middle")
        XCTAssertGreaterThan(Double(aimedCorners) / 2000, 0.9)
    }

    func testSwingReportSaysWhatHappened() {
        let p = B.PitchRecord(number: 1, kind: .swirl, x: 0, y: 0, aimX: 0, aimY: 0)
        let window = B.timingWindow(flight: p.flight, difficulty: .easy)
        func report(late: Double) -> B.SwingReport {
            B.swingReport(pitch: p, swing: B.Swing(pitch: 1, time: p.plateTime + late), difficulty: .easy)
        }
        XCTAssertEqual(report(late: 0).timing, .onTime)
        XCTAssertEqual(report(late: 0).line, "Perfect timing")
        XCTAssertEqual(report(late: 0.5 * window).timing, .justLate)
        XCTAssertEqual(report(late: 0.5 * window).line, "Good, a touch late")
        XCTAssertEqual(report(late: -0.5 * window).line, "Good, a touch early")
        XCTAssertEqual(report(late: -0.8 * window).line, "A bit early")
        XCTAssertEqual(report(late: -1.3 * window).timing, .early)
        XCTAssertEqual(report(late: -1.3 * window).line, "Missed: early")
        XCTAssertEqual(report(late: 3 * window).line, "Missed: way late")
        XCTAssertFalse(report(late: 3 * window).hit)
        XCTAssertTrue(report(late: 0.9 * window).hit)
    }

    /// A casual player (up to about a sixth of a second off) connects nearly every time on a slow pitch; on a
    /// perfect Sizzler the same player makes solid contact clearly less often, and a beginner misses it more.
    func testCasualPlayerConnectsOnSlowPitches() {
        var rng = GameRNG(seed: 8)
        func rates(_ kind: B.PitchKind, _ grade: B.PitchGrade, timing: Double) -> (Double, Double) {
            var hits = 0, solid = 0
            for _ in 0..<2000 {
                let x = Double.random(in: -0.8...0.8, using: &rng), y = Double.random(in: -0.8...0.8, using: &rng)
                let p = B.PitchRecord(number: 1, kind: kind, x: x, y: y, aimX: x, aimY: y, grade: grade)
                let swing = B.Swing(pitch: 1, time: p.plateTime + Double.random(in: -timing...timing, using: &rng))
                guard let c = B.contact(pitch: p, swing: swing, difficulty: .easy) else { continue }
                hits += 1
                if c.quality >= 0.6 { solid += 1 }
            }
            return (Double(hits) / 2000, Double(solid) / 2000)
        }
        let slow = rates(.simmer, .good, timing: 0.15)
        let fast = rates(.sizzler, .perfect, timing: 0.15)
        let beginnerSlow = rates(.simmer, .good, timing: 0.25)
        let beginnerFast = rates(.sizzler, .perfect, timing: 0.25)
        print("Spoon Ball casual contact/solid: Simmer \(slow), perfect Sizzler \(fast); beginner \(beginnerSlow), \(beginnerFast)")
        XCTAssertGreaterThan(slow.0, 0.85)
        XCTAssertLessThan(fast.1, slow.1 - 0.1)
        XCTAssertGreaterThan(beginnerSlow.0, 0.6)
        XCTAssertLessThan(beginnerFast.0, beginnerSlow.0 - 0.08)
    }

    /// High pitches are lifted, low ones driven into the ground; early pulls to left field, late pushes to right.
    func testWhereTheBallGoesFollowsTheSwing() {
        func preview(y: Double, late: Double) -> B.BattedBall {
            let p = B.PitchRecord(number: 1, kind: .swirl, x: 0, y: y, aimX: 0, aimY: y)
            let window = B.timingWindow(flight: p.flight, difficulty: .easy)
            let c = B.contact(pitch: p, swing: B.Swing(pitch: 1, time: p.plateTime + late * window), difficulty: .easy)!
            return B.ballPreview(c, pitch: p, difficulty: .easy)
        }
        XCTAssertGreaterThan(preview(y: 0.8, late: 0).launch, preview(y: -0.8, late: 0).launch + 15)
        XCTAssertLessThan(preview(y: -0.8, late: 0).launch, 6, "a low pitch hit square is a grounder")
        XCTAssertLessThan(preview(y: 0, late: -0.5).spray, -15)
        XCTAssertGreaterThan(preview(y: 0, late: 0.5).spray, 15)
        XCTAssertEqual(preview(y: 0, late: 0).spray, 0, accuracy: 1e-9)
        XCTAssertTrue(preview(y: 0, late: 0.97).isFoul, "the very edge of the window goes foul")
        XCTAssertGreaterThan(preview(y: 0, late: 0).speed, preview(y: 0, late: 0.8).speed + 15)
    }

    // MARK: Fielding chances

    /// A pitch and a well-timed swing that puts a ball where a fielder can get to it. `running`: base running on
    /// (the live play); off, the play is settled at the tap, the contract these chance tests check.
    func contestedPlay(running: Bool = false) throws -> (Table, B.FieldChance) {
        guard let found = try findContestedPlay(seeds: 1...200, running: running) else {
            XCTFail("no fielding chance found")
            throw GameError("none")
        }
        return found
    }

    func findContestedPlay(seeds: ClosedRange<UInt64>, running: Bool = false) throws -> (Table, B.FieldChance)? {
        for seed in seeds {
            for (y, late) in [(-0.4, 0.0), (0.0, 0.0), (0.3, 0.06), (-0.2, -0.05)] {
                var sim = Table(playerCount: 2, seed: seed)
                sim.state.runOn = running
                sim.state.stealOn = running && sim.state.stealOn
                let p = try pitch(&sim, x: 0, y: y)
                try run(&sim, p.plateTime + abs(late) + 0.05)
                try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + late)), as: sim[0])
                if let chance = sim.state.chance { return (sim, chance) }
            }
        }
        return nil
    }

    func testFieldingChanceWaitsForTheTapAndACatchIsAnOut() throws {
        let found = try contestedPlay()
        var sim = found.0
        let chance = found.1
        let view = sim.publicView()
        XCTAssertEqual(view.phase, .play)
        XCTAssertEqual(view.call, .inPlay)
        XCTAssertNil(view.hit, "nothing is settled until the tap")
        XCTAssertEqual(view.chance, chance)
        XCTAssertNotNil(sim.state.ifFielded)
        XCTAssertNotNil(sim.state.ifMissed)
        XCTAssertGreaterThan(chance.window, 0.05)
        let outs = sim.state.outs
        let start = sim.state.phaseStep
        try run(&sim, chance.time)
        // The batter can't field, and a tap from the future is impossible.
        XCTAssertThrowsError(try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: sim[0]))
        XCTAssertThrowsError(try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time + 1)), as: sim[1]))
        XCTAssertThrowsError(try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber + 1, time: chance.time)), as: sim[1]))
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time + chance.window * 0.5)), as: sim[1])
        let hit = try XCTUnwrap(sim.state.hit)
        XCTAssertEqual(hit.fielded, true)
        XCTAssertEqual(hit.chance, chance)
        XCTAssertNil(sim.state.chance)
        XCTAssertNil(sim.publicView().chance)
        XCTAssertEqual(sim.publicView().hit, hit)
        XCTAssertFalse(hit.kind.isHit, "\(hit.kind)")
        XCTAssertGreaterThan(sim.state.outs, outs)
        XCTAssertEqual(sim.state.phaseStep, start, "the play keeps its clock: the ball doesn't jump")
        XCTAssertThrowsError(try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: sim[1]),
                             "one tap per play")
        try run(&sim, until: .aim)
        XCTAssertEqual(sim.state.phase, .aim)
    }

    /// With base running on the same tap is the catch, and the play goes on live: the ball is in the fielder's
    /// hand (a throw to pick), and the board takes the out when the play is over.
    func testWithRunningACatchKeepsThePlayLiveUntilItIsOver() throws {
        let found = try contestedPlay(running: true)
        var sim = found.0
        let chance = found.1
        let outs = sim.state.outs
        try run(&sim, chance.time)
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time + chance.window * 0.5)),
                     as: sim[1])
        XCTAssertNil(sim.state.hit, "not on the board yet")
        XCTAssertEqual(sim.state.chance, chance, "the ball where the fielder caught it")
        XCTAssertNotNil(sim.state.throwChoice)
        XCTAssertEqual(sim.state.outs, outs)
        var steps = 0
        while sim.state.run?.done == nil, sim.state.phase == .play, steps < 900 { try sim.tick(B.dt); steps += 1 }
        let hit = try XCTUnwrap(sim.state.hit)
        XCTAssertEqual(hit.fielded, true)
        if chance.hang > 0 {
            XCTAssertFalse(hit.kind.isHit, "\(hit.kind)")
            XCTAssertGreaterThan(sim.state.outs, outs)
        }
    }

    func testUntappedOrMistimedChanceIsAHit() throws {
        let first = try contestedPlay()
        var quiet = first.0
        let chance = first.1
        let outs = quiet.state.outs
        // A quick ball waits in the glove for the try until `catchLate`.
        try run(&quiet, chance.time + B.catchLate(chance, window: chance.window) + B.fieldGrace + 0.1)
        let dropped = try XCTUnwrap(quiet.state.hit)
        XCTAssertEqual(dropped.fielded, false)
        XCTAssertEqual(quiet.state.outs, outs, "a dropped ball is no out")
        XCTAssertTrue(dropped.kind.isHit, "\(dropped.kind)")

        let second = try contestedPlay()
        var early = second.0
        let earlyChance = second.1
        try run(&early, 0.3)
        XCTAssertGreaterThan(earlyChance.time, earlyChance.window + 0.05)
        try early.send(.field(B.CatchAttempt(pitch: early.state.pitchNumber, time: 0.05)), as: early[1])
        XCTAssertEqual(early.state.hit?.fielded, false, "a tap well before the ball arrives misses at once")
    }

    /// Both endings of a chance draw exactly what every phone drew while it was open, up to the glove.
    func testBothEndingsMatchTheOpenChanceUpToTheGlove() throws {
        var found = 0
        for seed in 1...60 as ClosedRange<UInt64> {
            guard let play = try findContestedPlay(seeds: seed...seed) else { continue }
            let (sim, chance) = play
            found += 1
            for ending in [sim.state.ifFielded, sim.state.ifMissed] {
                var hit = try XCTUnwrap(ending)
                hit.chance = chance
                var t = 0.0
                while t <= chance.time {
                    let a = B.ballInPlay(hit, at: t), b = B.ballToGlove(chance, at: t)
                    XCTAssertEqual((a.position - b.position).length, 0, accuracy: 1e-9)
                    XCTAssertEqual(a.height, b.height, accuracy: 1e-9)
                    t += 0.05
                }
                // Just after the glove it carries on from about the same spot.
                let after = B.ballInPlay(hit, at: chance.time + 0.02).position
                XCTAssertLessThan((after - chance.point).length, 2.5, "\(hit.kind)")
                XCTAssertGreaterThan(hit.duration, chance.time + chance.window + B.fieldGrace)
            }
            if found >= 8 { break }
        }
        XCTAssertGreaterThan(found, 3)
    }

    // MARK: Wind-up grades

    func testWindUpGradesShapeThePitch() throws {
        var perfectMiss = 0.0, wildMiss = 0.0, hangingFromMiddle = 0.0, aimFromMiddle = 0.0
        for seed in 1...30 as ClosedRange<UInt64> {
            let kind = B.PitchKind.swirl
            func throwIt(_ release: Double) throws -> B.PitchRecord {
                var sim = Table(playerCount: 2, seed: seed)
                try sim.send(.pitch(BaseballClient.aim(kind: kind, target: Vec2(0.9, -0.9), release: release)),
                             as: sim[1])
                return try XCTUnwrap(sim.state.pitch)
            }
            let perfect = try throwIt(kind.sweetSpot)
            XCTAssertEqual(perfect.grade, .perfect)
            XCTAssertLessThan(perfect.plateTime, B.windup + kind.flight, "a perfect pitch is quicker")
            perfectMiss += hypot(perfect.x - 0.9, perfect.y + 0.9)
            let wild = try throwIt(1)
            XCTAssertEqual(wild.grade, .wild)
            wildMiss += hypot(wild.x - 0.9, wild.y + 0.9)
            let hanging = try throwIt(0.2)
            XCTAssertEqual(hanging.grade, .hanging)
            XCTAssertGreaterThan(hanging.plateTime, B.windup + kind.flight, "a hanging pitch is slow")
            hangingFromMiddle += hypot(hanging.x, hanging.y)
            aimFromMiddle += hypot(0.9, 0.9)
        }
        XCTAssertLessThan(perfectMiss / 30, 0.08)
        XCTAssertGreaterThan(wildMiss / 30, 0.9)
        XCTAssertLessThan(hangingFromMiddle, aimFromMiddle * 0.75, "a hanging pitch drifts toward the middle")
    }

    func testWindUpValidation() throws {
        var sim = Table(playerCount: 2, seed: 1)
        XCTAssertThrowsError(try sim.send(.pitch(B.Aim(kind: .swirl, x: 0, y: 0, accuracy: 1, release: 1.5)), as: sim[1]))
        XCTAssertThrowsError(try sim.send(.pitch(B.Aim(kind: .swirl, x: 0, y: 0, accuracy: 1, release: .nan)), as: sim[1]))
        XCTAssertEqual(sim.state.phase, .aim)
    }

    /// The breaking pitches bend more off a perfect wind-up and hardly at all when hanging.
    func testBreakFollowsTheGrade() {
        func bend(_ grade: B.PitchGrade) -> Double {
            let p = B.PitchRecord(number: 1, kind: .swirl, x: 0.5, y: 0, aimX: 0.5, aimY: 0, grade: grade)
            return abs(B.pitchPoint(p, at: B.windup + p.flight / 2).x - 0.5 * 0.5 - B.releasePoint.x * 0.5)
        }
        XCTAssertGreaterThan(bend(.perfect), bend(.good))
        XCTAssertGreaterThan(bend(.good), bend(.hanging))
    }

    // MARK: Spoon ring

    // MARK: Validation

    func testSwingValidationRejectsImpossibleTiming() throws {
        var sim = Table(playerCount: 2, seed: 2)
        let p = try pitch(&sim)
        try run(&sim, 0.5)
        // Claims a moment the host hasn't reached yet (the pitch reached the phone after the host released it).
        XCTAssertThrowsError(try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime, height: 0, power: 0.5)),
                                          as: sim[0]))
        XCTAssertThrowsError(try sim.send(.swing(B.Swing(pitch: p.number, time: -0.1, height: 0, power: 0.5)),
                                          as: sim[0]))
        XCTAssertThrowsError(try sim.send(.swing(B.Swing(pitch: p.number, time: .nan, height: 0, power: 0.5)),
                                          as: sim[0]))
        XCTAssertThrowsError(try sim.send(.swing(B.Swing(pitch: p.number, time: 0.3, height: 0, power: 1.5)),
                                          as: sim[0]))
        XCTAssertThrowsError(try sim.send(.swing(B.Swing(pitch: p.number, time: 0.3, height: 9, power: 0.5)),
                                          as: sim[0]))
        XCTAssertThrowsError(try sim.send(.swing(B.Swing(pitch: p.number, time: 0.3, height: 0, power: 0.5, x: 7)),
                                          as: sim[0]))
        // Taking before the ball could have arrived is impossible too.
        XCTAssertThrowsError(try sim.send(.take(p.number), as: sim[0]))
        XCTAssertEqual(sim.state.phase, .pitch, "rejections change nothing")
        try run(&sim, p.plateTime + 0.3 - 0.5)
        // Stale: a moment long before the message could have been sent.
        XCTAssertThrowsError(try sim.send(.swing(B.Swing(pitch: p.number, time: 0.05, height: 0, power: 0.5)),
                                          as: sim[0]))
        // A plausible one is fine.
        try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + 0.05, height: 0, power: 0.5)), as: sim[0])
        XCTAssertEqual(sim.state.phase, .play)
    }

    func testIllegalActions() throws {
        var sim = Table(playerCount: 2, seed: 2)
        let aim = B.Aim(kind: .sizzler, x: 0, y: 0, accuracy: 0.5)
        // Batter can't pitch, pitcher can't swing or take.
        XCTAssertThrowsError(try sim.send(.pitch(aim), as: sim[0]))
        XCTAssertThrowsError(try sim.send(.swing(B.Swing(pitch: 0, time: 0, height: 0, power: 0.5)), as: sim[0]),
                             "no pitch yet")
        // Off-the-table aims.
        XCTAssertThrowsError(try sim.send(.pitch(B.Aim(kind: .swirl, x: 5, y: 0, accuracy: 0.5)), as: sim[1]))
        XCTAssertThrowsError(try sim.send(.pitch(B.Aim(kind: .swirl, x: 0, y: .infinity, accuracy: 0.5)), as: sim[1]))
        XCTAssertThrowsError(try sim.send(.pitch(B.Aim(kind: .swirl, x: 0, y: 0, accuracy: 2)), as: sim[1]))
        let p = try pitch(&sim)
        try run(&sim, 2)
        XCTAssertThrowsError(try sim.send(.swing(B.Swing(pitch: p.number, time: 0.5, height: 0, power: 0.5)), as: sim[1]),
                             "the pitcher isn't batting")
        XCTAssertThrowsError(try sim.send(.take(p.number), as: sim[1]))
        XCTAssertThrowsError(try sim.send(.pitch(aim), as: sim[1]), "pitching out of turn (ball already in flight)")
        XCTAssertThrowsError(try sim.send(.swing(B.Swing(pitch: p.number + 1, time: 0.5, height: 0, power: 0.5)),
                                          as: sim[0]), "wrong pitch")
        XCTAssertThrowsError(try sim.send(.take(p.number), as: PlayerID("stranger")))
        try sim.send(.take(p.number), as: sim[0])
        XCTAssertThrowsError(try sim.send(.take(p.number), as: sim[0]), "already resolved")
        XCTAssertThrowsError(try sim.send(.pitch(aim), as: sim[1]), "wait for the call to clear")
    }

    // MARK: Leaving

    func testBatterLeavingMidPitchVoidsItAndTheNextTeammateBats() throws {
        var sim = Table(playerCount: 4, seed: 9)
        let p = try pitch(&sim)
        try run(&sim, 0.4)
        try sim.playerLeft(sim[0])
        XCTAssertEqual(sim.state.phase, .aim)
        XCTAssertEqual(sim.state.batter, sim[2])
        XCTAssertNil(sim.state.pitch)
        XCTAssertGreaterThan(sim.state.pitchNumber, p.number)
        XCTAssertThrowsError(try sim.send(.swing(B.Swing(pitch: p.number, time: 0.3, height: 0, power: 0.5)),
                                          as: sim[2]), "the old pitch is void")
        XCTAssertThrowsError(try sim.send(.take(p.number), as: sim[0]), "departed players can't act")
        // The pitcher leaving hands the ball to the teammate.
        try sim.playerLeft(sim[1])
        XCTAssertEqual(sim.state.pitcher, sim[3])
        let q = try pitch(&sim)
        XCTAssertEqual(q.number, sim.state.pitchNumber)
        XCTAssertNil(sim.result)
    }

    func testWholeTeamLeavingForfeits() throws {
        var sim = Table(playerCount: 2, seed: 9)
        try pitch(&sim)
        try sim.playerLeft(sim[0])
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.winners, [sim[1]])
        XCTAssertEqual(result.standings.last?.detail, "Left the game")
        XCTAssertThrowsError(try sim.send(.take(1), as: sim[1]))
        try sim.playerLeft(sim[0])   // twice is harmless
    }

    // MARK: Flow to a result

    /// Every batter strikes out looking: the game is 0-0 through regulation and extra innings, ending in a tie
    /// after `maxInnings`, with sides switching every three outs.
    func testScorelessGameEndsTiedAfterExtraInnings() throws {
        var sim = Table(playerCount: 2, seed: 4)
        var halves = Set<String>()
        var guardSteps = 0
        while !sim.isOver, guardSteps < 400 {
            guardSteps += 1
            try run(&sim, until: .aim)
            guard !sim.isOver else { break }
            halves.insert("\(sim.state.inning)-\(sim.state.half)")
            XCTAssertEqual(sim.state.batter, sim.state.teams[sim.state.half][0])
            XCTAssertEqual(sim.state.pitcher, sim.state.teams[1 - sim.state.half][0])
            let p = try pitch(&sim, x: 0, y: 0)
            try run(&sim, until: .play)
            XCTAssertTrue(p.isStrike)
        }
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(halves.count, 2 * B.maxInnings)
        XCTAssertEqual(result.winners.count, 2, "a tie")
        XCTAssertEqual(sim.state.line, Array(repeating: 0, count: 2 * B.maxInnings))
        XCTAssertEqual(try sim.codableRoundTrip(), sim.state)
        XCTAssertThrowsError(try sim.send(.take(1), as: sim[0]))
    }

    func testHomeTeamAheadSkipsTheLastBottomHalfAndWalkOffEndsAtOnce() throws {
        var sim = Table(playerCount: 2, seed: 4)
        sim = try fastForward(sim, toInning: 3, half: 0, runs: [0, 2])
        // Three strikeouts in the top of the 3rd: the home team leads, so no bottom half.
        for _ in 0..<(B.outsPerHalf * B.strikesForOut) {
            try run(&sim, until: .aim)
            if sim.isOver { break }
            try pitch(&sim)
            try run(&sim, until: .play)
        }
        try run(&sim, 5)
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.winners, [sim[1]])
        XCTAssertEqual(result.headline, "The Basils win 2 to 0")
        XCTAssertEqual(sim.state.line.count, 5)

        // Bottom of the 3rd, tied, bases loaded: a walk forces in the winning run and ends it.
        var walkOff = Table(playerCount: 2, seed: 4)
        walkOff = try fastForward(walkOff, toInning: 3, half: 1, runs: [1, 1], bases: 7, balls: B.ballsForWalk - 1)
        try pitch(&walkOff, x: 1.55, y: 1.55)
        try run(&walkOff, until: .play)
        XCTAssertEqual(walkOff.state.call, .walk)
        XCTAssertEqual(walkOff.state.runs, [1, 2])
        try run(&walkOff, 3)
        XCTAssertEqual(try XCTUnwrap(walkOff.result).winners, [walkOff[1]])
    }

    /// Builds a state at the start of the given half-inning by encoding/decoding a modified state.
    func fastForward(_ sim: Table, toInning inning: Int, half: Int, runs: [Int], bases: Int = 0,
                     balls: Int = 0) throws -> Table {
        var copy = sim
        var state = copy.state
        state.inning = inning
        state.half = half
        state.runs = runs
        state.line = Array(repeating: 0, count: 2 * (inning - 1) + half)
        state.bases = bases
        state.balls = balls
        state.batter = state.teams[half][0]
        state.pitcher = state.teams[1 - half][0]
        copy.overrideState(state)
        return copy
    }

    /// Three strikeouts in a row (the half's three outs), or until the game is over.
    func strikeOutTheSide(_ sim: inout Table) throws {
        for _ in 0..<(B.outsPerHalf * B.strikesForOut) {
            try run(&sim, until: .aim)
            if sim.isOver { return }
            try pitch(&sim)
            try run(&sim, until: .play)
        }
        try run(&sim, 3)
    }

    /// Only three outs switch sides: a team can score any number of runs in a half (no cap).
    func testOnlyThreeOutsEndTheHalf() throws {
        var sim = Table(playerCount: 2, seed: 4)
        var state = sim.state
        state.halfRuns = 6
        state.runs = [6, 0]
        state.bases = 7
        state.balls = B.ballsForWalk - 1
        sim.overrideState(state)
        try pitch(&sim, x: 1.55, y: -1.55)
        try run(&sim, until: .play)
        XCTAssertEqual(sim.state.call, .walk)
        XCTAssertEqual(sim.state.runs, [7, 0], "the seventh run counts")
        try run(&sim, until: .aim)
        XCTAssertEqual(sim.state.half, 0, "still the top half: nobody is out")
        XCTAssertEqual(sim.state.bases, 7)
        // Every run counts.
        XCTAssertFalse(B.score(&state, 3, battedIn: false).isEmpty)
        XCTAssertEqual(state.halfRuns, 9)
        // A 9-run lead after a whole inning is not enough for the mercy rule.
        var close = try fastForward(Table(playerCount: 2, seed: 4), toInning: 1, half: 1, runs: [B.mercyRuns - 1, 0])
        try strikeOutTheSide(&close)
        XCTAssertFalse(close.isOver)
        XCTAssertEqual(close.state.inning, 2)
    }

    /// The mercy rule: a visiting team 10 ahead in the top half still lets the home team bat; after that whole
    /// inning it is over, and the result and the announcement say why.
    func testMercyRuleEndsTheGameOnceTheTrailingTeamHasBatted() throws {
        var sim = try fastForward(Table(playerCount: 2, seed: 4), toInning: 1, half: 0, runs: [B.mercyRuns + 2, 0])
        try strikeOutTheSide(&sim)
        XCTAssertFalse(sim.isOver, "the home team gets its turn")
        XCTAssertEqual(sim.state.half, 1)
        try strikeOutTheSide(&sim)
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(sim.state.ending, .mercy)
        XCTAssertEqual(sim.state.inning, 1)
        XCTAssertEqual(result.winners, [sim[0]])
        XCTAssertEqual(result.headline, "Mercy rule: the Tomatoes win 12 to 0")
        XCTAssertTrue(sim.effects.contains(.announce("Mercy rule. The Tomatoes are 12 runs ahead")))
        XCTAssertEqual(try sim.codableRoundTrip(), sim.state)

        // The home team 10 ahead after the top half: no need to bat.
        var home = try fastForward(Table(playerCount: 2, seed: 4), toInning: 2, half: 0, runs: [1, B.mercyRuns + 1])
        try strikeOutTheSide(&home)
        XCTAssertEqual(home.state.ending, .mercy)
        XCTAssertEqual(try XCTUnwrap(home.result).winners, [home[1]])
        XCTAssertEqual(home.state.line.count, 3, "the bottom of the 2nd is never played")
    }

    /// The home team going 10 ahead in the bottom half ends the game at once, like a walk-off.
    func testMercyRuleEndsTheBottomHalfTheMomentTheHomeTeamIsTenAhead() throws {
        var sim = try fastForward(Table(playerCount: 2, seed: 4), toInning: 1, half: 1, runs: [0, B.mercyRuns - 1],
                                  bases: 7, balls: B.ballsForWalk - 1)
        try pitch(&sim, x: 1.55, y: 1.55)
        try run(&sim, until: .play)
        XCTAssertEqual(sim.state.call, .walk)
        XCTAssertEqual(sim.state.runs, [0, B.mercyRuns])
        try run(&sim, 3)
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(sim.state.ending, .mercy)
        XCTAssertEqual(result.winners, [sim[1]])
        XCTAssertTrue(result.headline.hasPrefix("Mercy rule"))
        XCTAssertEqual(sim.state.line, [0, 1], "the half is closed on the line score")
    }

    func testPitcherWhoWaitsTooLongThrowsAGentlePitch() throws {
        var sim = Table(playerCount: 2, seed: 4)
        try run(&sim, B.aimGameSeconds + 0.1)
        XCTAssertEqual(sim.state.phase, .pitch)
        XCTAssertEqual(sim.state.pitch?.kind, .simmer)
    }

    /// A wait on a person counts real seconds, not the game's slowed ones: the host gives the pitcher `aimSeconds`
    /// of their own time (`aimGameSeconds` on the game clock, which runs at `pace`), and the phone's aim clock
    /// (`BaseballClient.aimClock`, on its match clock at the host's pace) shows the same 12 seconds counting down a
    /// real second a second.
    func testThePitchersAimClockCountsRealSeconds() throws {
        var sim = Table(playerCount: 2, seed: 4)
        XCTAssertEqual(sim.state.phase, .aim)
        let view = sim.publicView()
        XCTAssertEqual(view.phaseSeconds, B.aimSeconds * B.pace, accuracy: B.dt)
        let rate = B.clockRate(view)
        XCTAssertEqual(rate, B.pace)
        let phone = BaseballClient(me: sim[1])
        phone.receive(view, at: 100)
        let start = phone.aimClock(total: view.phaseSeconds, at: 100)
        XCTAssertEqual(start.total, B.aimSeconds, accuracy: 0.02)
        XCTAssertEqual(start.left, B.aimSeconds, accuracy: 0.02)
        // Five real seconds later (five times the rate on the phone's match clock), seven are left.
        let later = phone.aimClock(total: view.phaseSeconds, at: 100 + 5 * rate)
        XCTAssertEqual(later.left, B.aimSeconds - 5, accuracy: 0.02)
        XCTAssertEqual(phone.aimClock(total: view.phaseSeconds, at: 100 + 20 * rate).left, 0)
        // The host throws the gentle pitch when the person's 12 seconds are up, not 12 game seconds (16 real).
        try run(&sim, B.aimGameSeconds - 0.1)
        XCTAssertEqual(sim.state.phase, .aim)
        try run(&sim, 0.2)
        XCTAssertEqual(sim.state.phase, .pitch)
        XCTAssertEqual(sim.state.pitch?.kind, .simmer)
    }

    func testCodableRoundTripMidPlay() throws {
        var sim = Table(playerCount: 3, seed: 8)
        let p = try pitch(&sim)
        try run(&sim, p.plateTime + 0.05)
        try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime, height: p.y, power: 0.9)), as: sim[0])
        XCTAssertEqual(try sim.codableRoundTrip(), sim.state)
        let view = sim.publicView()
        XCTAssertEqual(try GameCoding.decode(B.PublicView.self, from: GameCoding.encode(view)), view)
    }
}

/// A bare host for rule tests: the reducer driven directly, with a settable state so tests can start from any
/// situation (late innings, bases loaded). `BaseballBotTests` covers the full session path through `BotArena`.
struct Table {
    var state: Baseball.State
    let players: [PlayerInfo]
    /// Every effect the reducer has given, in order (haptics and the like).
    private(set) var effects: [GameEffect] = []

    init(playerCount: Int, seed: UInt64) {
        players = .sample(playerCount)
        state = Baseball.initialState(players: players, seed: seed)
    }

    subscript(index: Int) -> PlayerID { players[index].id }
    var result: GameResult? { Baseball.result(state) }
    var isOver: Bool { result != nil }
    func publicView() -> Baseball.PublicView { Baseball.publicView(state) }

    mutating func send(_ action: Baseball.Action, as player: PlayerID) throws {
        effects += try Baseball.reduce(&state, .action(action, from: player))
    }
    mutating func tick(_ elapsed: Double) throws { effects += try Baseball.reduce(&state, .tick(elapsed: elapsed)) }
    mutating func playerLeft(_ player: PlayerID) throws { effects += try Baseball.reduce(&state, .playerLeft(player)) }
    mutating func overrideState(_ new: Baseball.State) { state = new }
    func codableRoundTrip() throws -> Baseball.State {
        try GameCoding.decode(Baseball.State.self, from: GameCoding.encode(state))
    }
}
