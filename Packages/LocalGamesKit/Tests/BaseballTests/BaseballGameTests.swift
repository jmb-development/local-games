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

    func testContactIsPureAndWindowed() {
        let p = B.PitchRecord(number: 1, kind: .sizzler, x: 0, y: 0, aimX: 0, aimY: 0)
        func swing(_ dt: Double, _ dh: Double, power: Double = 0.5) -> B.Contact? {
            B.contact(pitch: p, swing: B.Swing(pitch: 1, time: p.plateTime + dt, height: dh, power: power))
        }
        XCTAssertEqual(swing(0, 0)?.quality ?? 0, 1, accuracy: 1e-9)
        XCTAssertNotNil(swing(0.15, 0))
        XCTAssertNil(swing(0.3, 0), "far too late")
        XCTAssertNil(swing(-0.3, 0), "far too early")
        XCTAssertNil(swing(0, 0.6), "spoon over the ball")
        XCTAssertNotNil(swing(0.18, 0, power: 0))
        XCTAssertNil(swing(0.18, 0, power: 1), "a big swing has a smaller window")
        XCTAssertGreaterThan(swing(0.02, 0.05)!.quality, swing(0.1, 0.25)!.quality)
        let wide = B.PitchRecord(number: 1, kind: .sizzler, x: 1.8, y: 0, aimX: 0, aimY: 0)
        XCTAssertNil(B.contact(pitch: wide, swing: B.Swing(pitch: 1, time: wide.plateTime, height: 0, power: 0.5)))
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

    func testSpoonRingReachIsAnOval() {
        let p = B.PitchRecord(number: 1, kind: .swirl, x: 0.2, y: 0.1, aimX: 0, aimY: 0)
        func hit(dx: Double, dy: Double, power: Double = 0.5) -> B.Contact? {
            B.contact(pitch: p, swing: B.Swing(pitch: 1, time: p.plateTime, height: p.y + dy, power: power, x: p.x + dx))
        }
        XCTAssertEqual(hit(dx: 0, dy: 0)?.quality ?? 0, 1, accuracy: 1e-9)
        XCTAssertNotNil(hit(dx: 0.8, dy: 0), "wide side to side")
        XCTAssertNil(hit(dx: 0, dy: 0.6), "shorter up and down")
        XCTAssertNil(hit(dx: 0.6, dy: 0.4), "outside the oval")
        XCTAssertNotNil(hit(dx: 0.8, dy: 0, power: 0))
        XCTAssertNil(hit(dx: 0.8, dy: 0, power: 1), "a full swing has a smaller ring")
        // Without a side position (an older phone) the spoon covers the plate.
        XCTAssertNotNil(B.contact(pitch: p, swing: B.Swing(pitch: 1, time: p.plateTime, height: p.y, power: 0.5)))
    }

    func testSwingReportSaysWhatHappened() {
        let p = B.PitchRecord(number: 1, kind: .swirl, x: 0, y: 0, aimX: 0, aimY: 0)
        func report(late: Double, x: Double = 0, y: Double = 0) -> B.SwingReport {
            B.swingReport(pitch: p, swing: B.Swing(pitch: 1, time: p.plateTime + late, height: y, power: 0.5, x: x))
        }
        let window = B.timingWindow(power: 0.5, flight: p.flight)
        XCTAssertEqual(report(late: 0).timing, .onTime)
        XCTAssertEqual(report(late: 0).spot, .onIt)
        XCTAssertEqual(report(late: 0).line, "On time, spoon on the ball")
        XCTAssertEqual(report(late: 0.4 * window).timing, .justLate)
        XCTAssertEqual(report(late: -0.8 * window).timing, .early)
        XCTAssertEqual(report(late: -3 * window).timing, .wayEarly)
        XCTAssertEqual(report(late: 0, y: -0.4).spot, .littleLow)
        XCTAssertEqual(report(late: 0, y: 0.9).spot, .high)
        XCTAssertEqual(report(late: 0, x: 1.2).spot, .right)
        XCTAssertEqual(report(late: 0.4 * window, y: -0.3).line, "Just late, spoon a bit low")
        XCTAssertFalse(report(late: 0, y: 0.9).hit)
    }

    /// A casual player (up to about a sixth of a second off, and a third of the zone off) connects most of the
    /// time on a slow pitch; on a perfect Sizzler the same player makes solid contact clearly less often, and a
    /// beginner misses it more.
    func testCasualPlayerConnectsOnSlowPitches() {
        var rng = GameRNG(seed: 8)
        func rates(_ kind: B.PitchKind, _ grade: B.PitchGrade, timing: Double, spot: Double) -> (Double, Double) {
            var hits = 0, solid = 0
            for _ in 0..<2000 {
                let x = Double.random(in: -0.8...0.8, using: &rng), y = Double.random(in: -0.8...0.8, using: &rng)
                let p = B.PitchRecord(number: 1, kind: kind, x: x, y: y, aimX: x, aimY: y, grade: grade)
                let swing = B.Swing(pitch: 1, time: p.plateTime + Double.random(in: -timing...timing, using: &rng),
                                    height: y + Double.random(in: -spot...spot, using: &rng),
                                    power: Double.random(in: 0.4...1, using: &rng),
                                    x: x + Double.random(in: -spot...spot, using: &rng))
                guard let c = B.contact(pitch: p, swing: swing) else { continue }
                hits += 1
                if c.quality >= 0.6 { solid += 1 }
            }
            return (Double(hits) / 2000, Double(solid) / 2000)
        }
        let slow = rates(.simmer, .good, timing: 0.15, spot: 0.35)
        let fast = rates(.sizzler, .perfect, timing: 0.15, spot: 0.35)
        let beginnerSlow = rates(.simmer, .good, timing: 0.25, spot: 0.5)
        let beginnerFast = rates(.sizzler, .perfect, timing: 0.25, spot: 0.5)
        print("Spoon Ball casual contact/solid: Simmer \(slow), perfect Sizzler \(fast); beginner \(beginnerSlow), \(beginnerFast)")
        XCTAssertGreaterThan(slow.0, 0.85)
        XCTAssertLessThan(fast.1, slow.1 - 0.1)
        XCTAssertGreaterThan(beginnerSlow.0, 0.6)
        XCTAssertLessThan(beginnerFast.0, beginnerSlow.0 - 0.1)
    }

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
        try run(&sim, p.plateTime + 0.2 - 0.5)
        // Stale: a moment long before the message could have been sent.
        try run(&sim, 1.2)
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

    func testRunLimitEndsTheHalf() throws {
        var sim = Table(playerCount: 2, seed: 4)
        var state = sim.state
        state.halfRuns = B.runLimit - 1
        state.runs = [B.runLimit - 1, 0]
        state.bases = 7
        state.balls = B.ballsForWalk - 1
        sim.overrideState(state)
        try pitch(&sim, x: 1.55, y: -1.55)
        try run(&sim, until: .play)
        XCTAssertEqual(sim.state.call, .walk)
        try run(&sim, until: .switchSides)
        XCTAssertEqual(sim.state.half, 1)
        XCTAssertEqual(sim.state.line, [B.runLimit])
        XCTAssertEqual(sim.state.bases, 0)
        XCTAssertEqual(sim.state.batter, sim[1])
        XCTAssertEqual(sim.state.pitcher, sim[0])
        // Extra runs past the limit don't count.
        XCTAssertEqual(B.score(&state, 3, battedIn: false).isEmpty, false)
        XCTAssertEqual(state.halfRuns, B.runLimit)
    }

    func testPitcherWhoWaitsTooLongThrowsAGentlePitch() throws {
        var sim = Table(playerCount: 2, seed: 4)
        try run(&sim, B.aimSeconds + 0.1)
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

    init(playerCount: Int, seed: UInt64) {
        players = .sample(playerCount)
        state = Baseball.initialState(players: players, seed: seed)
    }

    subscript(index: Int) -> PlayerID { players[index].id }
    var result: GameResult? { Baseball.result(state) }
    var isOver: Bool { result != nil }
    func publicView() -> Baseball.PublicView { Baseball.publicView(state) }

    mutating func send(_ action: Baseball.Action, as player: PlayerID) throws {
        _ = try Baseball.reduce(&state, .action(action, from: player))
    }
    mutating func tick(_ elapsed: Double) throws { _ = try Baseball.reduce(&state, .tick(elapsed: elapsed)) }
    mutating func playerLeft(_ player: PlayerID) throws { _ = try Baseball.reduce(&state, .playerLeft(player)) }
    mutating func overrideState(_ new: Baseball.State) { state = new }
    func codableRoundTrip() throws -> Baseball.State {
        try GameCoding.decode(Baseball.State.self, from: GameCoding.encode(state))
    }
}
