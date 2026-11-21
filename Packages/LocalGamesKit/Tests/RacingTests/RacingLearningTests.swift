import XCTest
import GameCore
import RealtimeKit
@testable import Racing

/// Learning a person's pace: the lap-pace tracker, the bots' pace calibration, and bots aiming at a known pace.
final class RacingLearningTests: XCTestCase {
    /// Runs `arena` to the end, feeding every public view to `watcher`.
    @MainActor static func run(_ arena: BotArena<Racing>, watching watcher: inout RacingHabitWatcher, limit: TimeInterval = 400) {
        watcher.observe(arena.publicView())
        while !arena.isOver, arena.now < limit, arena.step(until: limit) {
            watcher.observe(arena.publicView())
        }
        watcher.observe(arena.publicView())
    }

    /// Solo races on every classic circuit: the tracker measures one pace per lap, the paces match the host's own
    /// lap records, and `RacingBot.paceBySkill` (the calibration bots and adaptive difficulty use) matches what the
    /// bots really do.
    @MainActor func testPaceTrackerMeasuresLapsAndCalibrationHolds() async throws {
        var measured: [Double] = []
        for level in [0, 0.25, 0.5, 0.75, 1.0] {
            var paces: [Double] = []
            for info in RaceTracks.all {
                let seed = RacingBotTests.seed(forTrack: info.id)
                let arena = BotArena<Racing>(skills: [BotSkill(level: level)], seed: seed)
                var watcher = RacingHabitWatcher(player: arena.ids[0])
                Self.run(arena, watching: &watcher)
                XCTAssertTrue(arena.isOver)
                let h = watcher.observed
                let laps = Double(arena.state.laps)
                XCTAssertEqual(h.evidence, laps, accuracy: 1e-9, "one pace per lap")
                let bucket = RaceDifficultyBucket(info.stats)
                XCTAssertEqual(h.pace(bucket).weight, laps, accuracy: 1e-9)
                let pace = try XCTUnwrap(h.overall.raw)
                // The host's total race time gives the same average pace (the first lap includes the standing start).
                let total = try XCTUnwrap(arena.state.racers[0].finishTime)
                XCTAssertEqual(pace, laps * RaceLine.line(info.id).idealLapTime / total, accuracy: 0.08)
                paces.append(pace)
            }
            measured.append(paces.reduce(0, +) / Double(paces.count))
        }
        print("Racing bot pace by skill: " + measured.map { String(format: "%.3f", $0) }.joined(separator: ", "))
        for (m, table) in zip(measured, RacingBot.paceBySkill) {
            XCTAssertEqual(m, table, accuracy: 0.06, "re-measure RacingBot.paceBySkill: \(measured)")
        }
        for k in 1..<measured.count { XCTAssertGreaterThan(measured[k], measured[k - 1]) }
    }

    func testPaceToLevelRoundTrip() {
        for level in stride(from: 0.0, through: 1.0, by: 0.1) {
            XCTAssertEqual(RacingBot.level(forPace: RacingBot.typicalPace(level: level)), level, accuracy: 1e-9)
        }
        XCTAssertEqual(RacingBot.level(forPace: 0.1), 0)
        XCTAssertEqual(RacingBot.level(forPace: 1.5), 1)
    }

    /// Expected pace leans on the person's laps on this kind of circuit, falls back to all their laps, and starts at
    /// a casual default.
    func testExpectedPaceSmoothing() {
        var h = RacingHabits()
        XCTAssertEqual(h.expectedPace(.tricky), RacingHabits.priorPace, accuracy: 1e-9)
        for _ in 0..<12 { h.paceEasy.record(0.9) }
        XCTAssertGreaterThan(h.expectedPace(.easy), 0.86)
        // No tricky laps yet: their overall pace, a little below because of the prior.
        XCTAssertGreaterThan(h.expectedPace(.tricky), 0.8)
        for _ in 0..<12 { h.paceTricky.record(0.6) }
        XCTAssertLessThan(h.expectedPace(.tricky), 0.68)
        XCTAssertNotNil(Racing.suggestedLevel(for: h))
        XCTAssertNil(Racing.suggestedLevel(for: RacingHabits()))
    }

    /// The pace scale: 1 without knowledge, below 1 for a strong bot facing a slow person, above 1 for a weak bot
    /// facing a fast one, and only as far as the laps seen make it sure.
    func testPaceScaleFollowsTheKnownPace() {
        let person = PlayerID("p")
        XCTAssertEqual(RacingBot.paceScale(skill: .expert, known: [:], bucket: .easy), 1)
        var slow = RacingHabits()
        for _ in 0..<20 { slow.paceEasy.record(0.55) }
        let expertVsSlow = RacingBot.paceScale(skill: .expert, known: [person: slow], bucket: .easy)
        XCTAssertLessThan(expertVsSlow, 0.95)
        XCTAssertGreaterThanOrEqual(expertVsSlow, 0.9)
        var fast = RacingHabits()
        for _ in 0..<20 { fast.paceEasy.record(0.9) }
        XCTAssertGreaterThan(RacingBot.paceScale(skill: .easy, known: [person: fast], bucket: .easy), 1.05)
        var oneLap = RacingHabits()
        oneLap.paceEasy.record(0.55)
        let unsure = RacingBot.paceScale(skill: .expert, known: [person: oneLap], bucket: .easy)
        XCTAssertGreaterThan(unsure, expertVsSlow)
        XCTAssertLessThan(unsure, 1)
    }

    /// Against a person known to be slow, an expert who knows it finishes closer behind its usual time (it eases
    /// off toward their pace) than one that doesn't; the race is deterministic.
    @MainActor func testKnownSlowPersonMakesTheExpertEaseOff() async throws {
        var slow = RacingHabits()
        for _ in 0..<20 { slow.paceEasy.record(0.5); slow.paceMedium.record(0.5); slow.paceTricky.record(0.5) }
        func expertTime(known: [PlayerID: RacingHabits]?) throws -> Double {
            var players = [PlayerInfo].sample(2)
            players[1].isBot = true
            let bot = Racing.makeBot(me: players[1].id, players: players, skill: .expert, seed: 9,
                                     habits: known.map { _ in [players[0].id: slow] } ?? [:])
            let arena = BotArena<Racing>(players: players, seats: [players[0].id: .idle, players[1].id: .custom(bot)],
                                         seed: RacingBotTests.seed(forTrack: .classic(0)))
            arena.run(timeLimit: 400)
            return try XCTUnwrap(arena.state.racers[1].finishTime)
        }
        let unknowing = try expertTime(known: nil), knowing = try expertTime(known: [:])
        XCTAssertGreaterThan(knowing, unknowing * 1.03, "knowing \(knowing) vs not \(unknowing)")
    }

    func testInsightMentionsPaceOnceThereAreLaps() {
        var a = RacingHabits()
        XCTAssertNil(Racing.habitInsight(before: RacingHabits(), after: a))
        for _ in 0..<3 { a.paceEasy.record(0.7) }
        XCTAssertEqual(Racing.habitInsight(before: RacingHabits(), after: a),
                       "The computer is learning your pace and will race close to it.")
        var b = a
        for _ in 0..<6 { b.paceEasy.record(0.85) }
        XCTAssertEqual(Racing.habitInsight(before: a, after: b), "You're getting quicker. The computer will push harder.")
        XCTAssertNil(Racing.habitInsight(before: b, after: b))
    }
}
