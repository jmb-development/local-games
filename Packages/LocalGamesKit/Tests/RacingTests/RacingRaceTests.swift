import XCTest
import GameCore
import RealtimeKit
@testable import Racing

final class RacingRaceTests: XCTestCase {
    // MARK: Lap counting

    /// Teleports racer 0 along the centreline in `stride`-unit steps (negative = backwards) and counts laps.
    private func drive(_ s: inout Racing.State, from start: Double, distance: Double, stride: Double) -> [GameEffect] {
        let track = RaceTracks.track(s.trackID)
        var effects: [GameEffect] = []
        var d = start
        let steps = Int(abs(distance) / abs(stride))
        for _ in 0..<steps {
            d += stride
            s.raceSteps += 1
            let pose = track.pose(atDistance: d, lateralOffset: 20)
            s.racers[0].car.position = pose.position
            s.racers[0].car.heading = pose.heading
            RaceSimulation.countLaps(&s, track: track, effects: &effects)
        }
        return effects
    }

    func testForwardLapsCountThroughAllCheckpoints() {
        for trackID in 0..<RaceTracks.count {
            var s = makeState(players: 1, trackID: .classic(trackID))
            let track = RaceTracks.track(trackID)
            let start = -RaceGrid.firstRow
            _ = drive(&s, from: start, distance: RaceGrid.firstRow + 5, stride: 5)
            XCTAssertEqual(s.racers[0].lap, 0, "crossing the line from the grid is not a lap")
            _ = drive(&s, from: 5, distance: track.length * 0.55, stride: 6)
            XCTAssertEqual(s.racers[0].nextCheckpoint, 3)
            XCTAssertEqual(s.racers[0].lap, 0)
            let effects = drive(&s, from: 5 + track.length * 0.55, distance: track.length * 0.45 + 10, stride: 6)
            XCTAssertEqual(s.racers[0].lap, 1, RaceTracks.info(trackID).name)
            XCTAssertEqual(s.racers[0].nextCheckpoint, 1)
            XCTAssertNotNil(s.racers[0].bestLap)
            XCTAssertTrue(effects.contains(.haptic(.light, players: [s.racers[0].id])))
        }
    }

    func testDrivingBackwardsNeverScores() {
        var s = makeState(players: 1, trackID: 1)
        let track = RaceTracks.track(1)
        // Two full laps backwards from the grid, across the line both ways.
        _ = drive(&s, from: -RaceGrid.firstRow, distance: track.length * 2, stride: -6)
        XCTAssertEqual(s.racers[0].lap, 0)
        XCTAssertEqual(s.racers[0].nextCheckpoint, 1)
        // Wiggle back and forth over the finish line.
        for _ in 0..<5 {
            _ = drive(&s, from: -30, distance: 60, stride: 6)
            _ = drive(&s, from: 30, distance: 60, stride: -6)
        }
        XCTAssertEqual(s.racers[0].lap, 0)
    }

    func testShortcutAcrossTheInfieldDoesNotCount() {
        var s = makeState(players: 1, trackID: 0)
        let track = RaceTracks.track(0)
        _ = drive(&s, from: 0, distance: track.length * 0.3, stride: 6)   // passes checkpoint 1 only
        XCTAssertEqual(s.racers[0].nextCheckpoint, 2)
        // Teleport (as if cutting across) to just before the line, then cross it.
        let near = track.length * 0.97
        s.racers[0].segment = track.closestPoint(to: track.point(atDistance: near)).segmentIndex
        s.racers[0].progress = 0.97
        _ = drive(&s, from: near, distance: track.length * 0.06, stride: 6)
        XCTAssertEqual(s.racers[0].lap, 0, "skipped checkpoints 2 and 3")
    }

    func testRaceScoreRanksDistanceAndNeverOvershootsTheNextCheckpoint() {
        var r = makeState(players: 1).racers[0]
        r.progress = 0.98
        XCTAssertEqual(r.raceScore, -0.02, accuracy: 1e-9, "behind the line on the grid")
        r.progress = 0.2
        XCTAssertEqual(r.raceScore, 0.2, accuracy: 1e-9)
        r.progress = 0.4   // checkpoint 1 (0.25) not passed: capped
        XCTAssertEqual(r.raceScore, 0.25, accuracy: 1e-9)
        r.nextCheckpoint = 4
        r.lap = 2
        r.progress = 0.9
        XCTAssertEqual(r.raceScore, 2.9, accuracy: 1e-9)
    }

    // MARK: Whole races

    func testFullRacesFinishForSeveralSeedsAndPlayerCounts() throws {
        for (trackID, players) in [(0, 2), (1, 3), (2, 6), (1, 1)] as [(RaceTrackID, Int)] {
            var sim = GameSimulator<Racing>.quickRace(playerCount: players, seed: seed(forTrack: trackID))
            XCTAssertEqual(sim.publicView().trackID, trackID)
            try sim.skipCountdown()
            try sim.autodrive(maxSteps: 30 * 240)
            let name = "\(RaceTracks.info(trackID).name) × \(players)"
            let result = try XCTUnwrap(sim.result, name)
            XCTAssertEqual(result.standings.count, players, name)
            XCTAssertEqual(result.standings.map(\.rank), Array(1...players), name)
            XCTAssertEqual(sim.publicView().phase, .finished)
            XCTAssertNil(sim.scheduledTick, "a tick-rate game never needs scheduled ticks")
            XCTAssertFalse(sim.effects.contains { if case .scheduleTick = $0 { return true }; return false })
            try sim.fireScheduledTick()   // no-op
            XCTAssertNotNil(sim.result)
            // The autopilot gets everyone round: all finished, in finish-time order.
            let times = result.standings.map { sim.racer($0.playerID).finishTime }
            XCTAssertFalse(times.contains(nil), name)
            XCTAssertEqual(times.compactMap { $0 }, times.compactMap { $0 }.sorted(), name)
            XCTAssertTrue(result.standings.allSatisfy { $0.detail?.contains(".") == true }, name)
            for racer in sim.state.racers {
                XCTAssertEqual(racer.lap, sim.state.laps)
                XCTAssertNotNil(racer.bestLap)
                XCTAssertLessThanOrEqual(racer.bestLap!, racer.finishTime! / Double(sim.state.laps) + 1e-9)
            }
            if players == 1 {
                XCTAssertTrue(result.headline.hasPrefix("Time trial: "), result.headline)
            } else {
                let winner = sim.players.first { $0.id == result.winners.first }!
                XCTAssertEqual(result.headline, "\(winner.name) wins")
                XCTAssertTrue(sim.effects.contains { if case let .announce(t) = $0 { return t.contains("finishes 1st") }; return false })
            }
            // Laps take a sensible amount of time (not instant, not forever).
            let best = sim.state.racers.compactMap(\.finishTime).min()!
            XCTAssertGreaterThan(best, 30, name)
            XCTAssertLessThan(best, 150, name)
        }
    }

    func testStragglersGetTwentySecondsThenRankByLapsAndProgress() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 4, seed: seed(forTrack: 0))
        let fast = sim[0], slow = sim[1], idle = sim[2], back = sim[3]
        try sim.skipCountdown()
        // Only the fast car and the slow car drive; the slow one stops after a while.
        let track = RaceTracks.track(sim.state.trackID)
        var firstFinishStep: Int?
        for step in 0..<(30 * 200) {
            if sim.isOver { break }
            for car in sim.publicView().cars {
                switch car.id {
                case fast:
                    let (s, t) = autopilot(car, track: track)
                    try sim.send(.input(steer: s, throttle: t), as: car.id)
                case slow where step < 30 * 25:
                    let (s, t) = autopilot(car, track: track)
                    try sim.send(.input(steer: s, throttle: t * 0.6), as: car.id)
                case back:
                    try sim.send(.input(steer: 0, throttle: -1), as: car.id)
                default:
                    break
                }
            }
            try sim.step()
            if firstFinishStep == nil, sim.racer(fast).finishTime != nil {
                firstFinishStep = sim.state.raceSteps
                XCTAssertEqual(sim.publicView().closing, 20)
                XCTAssertNil(sim.result, "others still have time")
            }
        }
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(sim.state.raceSteps, firstFinishStep! + Racing.closingSteps, "ends 20 s after the first finisher")
        XCTAssertEqual(result.standings.map(\.playerID), [fast, slow, idle, back])
        XCTAssertEqual(result.standings.map(\.rank), [1, 2, 3, 4])
        XCTAssertEqual(result.standings[0].detail, RaceFormat.time(sim.racer(fast).finishTime!))
        XCTAssertTrue(result.standings[1].detail!.hasPrefix("DNF — lap "))
        XCTAssertEqual(result.headline, "Ava wins")
        XCTAssertTrue(sim.effects.contains(.announce("Time's up")))
    }

    func testPlacesFollowTheRaceOrder() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 3, seed: seed(forTrack: 2))
        try sim.skipCountdown()
        try sim.autodrive([sim[2]], maxSteps: 30 * 6)   // only the back-row car drives
        XCTAssertEqual(sim.publicView().car(sim[2])?.place, 1)
        XCTAssertEqual(sim.privateView(for: sim[2]).place, 1)
        XCTAssertEqual(sim.publicView().car(sim[0])?.place, 2)
    }

    // MARK: Players leaving

    func testLeavingDuringCountdownKeepsTheRaceGoing() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 3, seed: 2)
        try sim.step(10)
        try sim.playerLeft(sim[1])
        XCTAssertNil(sim.result)
        XCTAssertEqual(sim.publicView().cars.map(\.id), [sim[0], sim[2]], "the car is removed")
        XCTAssertTrue(sim.effects.contains(.announce("Ben left the race")))
        try sim.skipCountdown()
        XCTAssertEqual(sim.publicView().phase, .racing)
        try sim.autodrive(maxSteps: 30 * 200)
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.standings.count, 3)
        XCTAssertEqual(result.standings.last?.playerID, sim[1])
        XCTAssertEqual(result.standings.last?.detail, "Left the race")
    }

    func testLastPlayerStandingWinsImmediately() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 2, seed: 2)
        try sim.skipCountdown()
        try sim.autodrive(maxSteps: 60)
        try sim.playerLeft(sim[0])
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.winners, [sim[1]])
        XCTAssertEqual(result.headline, "Ben wins — everyone else left")
        XCTAssertEqual(result.standings.map(\.rank), [1, 2])
        // Further input is harmless.
        XCTAssertNoThrow(try sim.playerLeft(sim[1]))
        XCTAssertNoThrow(try sim.tick(1))
    }

    func testLeavingAfterSomeoneFinishedEndsWhenTheRestAreDone() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 3, seed: seed(forTrack: 0))
        try sim.skipCountdown()
        // Everyone drives until the first car finishes.
        try sim.autodrive(until: { $0.cars.contains { $0.isFinished } })
        let winner = try XCTUnwrap(sim.state.racers.first { $0.finishTime != nil }).id
        XCTAssertNil(sim.result)
        // The winner goes home: they keep their win; the race continues for the other two.
        try sim.playerLeft(winner)
        XCTAssertNil(sim.result)
        XCTAssertFalse(sim.publicView().cars.contains { $0.id == winner })
        let others = sim.ids.filter { $0 != winner }
        // One of the remaining two leaves: the last one is still racing alone, so the race ends now.
        try sim.playerLeft(others[0])
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.standings.map(\.playerID), [winner, others[1], others[0]])
        XCTAssertEqual(result.standings.map(\.rank), [1, 2, 3])
    }

    func testRemainingFinishersEndTheRaceWhenAStragglerLeaves() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 3, seed: seed(forTrack: 1))
        try sim.skipCountdown()
        try sim.autodrive([sim[0], sim[1]], maxSteps: 30 * 200, until: { v in
            v.cars.filter(\.isFinished).count == 2
        })
        XCTAssertNil(sim.result, "the third car still has time")
        try sim.playerLeft(sim[2])
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.standings.count, 3)
        XCTAssertEqual(result.standings.last?.detail, "Left the race")
    }

    func testSoloPlayerLeaving() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 1, seed: 2)
        try sim.skipCountdown()
        try sim.playerLeft(sim[0])
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.headline, "Race abandoned")
        XCTAssertEqual(result.standings.first?.detail, "Left the race")
        XCTAssertTrue(sim.publicView().cars.isEmpty)
    }

    func testUnknownOrRepeatedLeaveIsIgnored() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 3, seed: 2)
        try sim.playerLeft(PlayerID("ghost"))
        try sim.playerLeft(sim[0])
        let effects = sim.effects.count
        try sim.playerLeft(sim[0])
        XCTAssertEqual(sim.effects.count, effects)
        XCTAssertNil(sim.result)
    }

    func testEmptyRaceIsOverAtOnce() {
        let s = Racing.initialState(players: [], seed: 1)
        XCTAssertNotNil(Racing.result(s))
    }

    // MARK: Formatting

    func testFormatting() {
        XCTAssertEqual(RaceFormat.time(62.346), "1:02.35")
        XCTAssertEqual(RaceFormat.time(42.1), "42.10")
        XCTAssertEqual(RaceFormat.time(5.05), "5.05")
        XCTAssertEqual(RaceFormat.time(600), "10:00.00")
        XCTAssertEqual(RaceFormat.time(.nan), "0.00")
        XCTAssertEqual(RaceFormat.ordinal(1), "1st")
        XCTAssertEqual(RaceFormat.ordinal(2), "2nd")
        XCTAssertEqual(RaceFormat.ordinal(3), "3rd")
        XCTAssertEqual(RaceFormat.ordinal(4), "4th")
        XCTAssertEqual(RaceFormat.ordinal(12), "12th")
        XCTAssertEqual(RaceFormat.ordinal(22), "22nd")
        // The HUD's one place readout: "2nd" big with "/ 4" beside it, read aloud as "2nd of 4".
        XCTAssertEqual(RaceFormat.ordinal(2) + " " + RaceFormat.racerCount(4), "2nd / 4")
        XCTAssertEqual(RaceFormat.spokenPlace(2, of: 4), "2nd of 4")
        XCTAssertEqual(RaceFormat.spokenPlace(11, of: 12), "11th of 12")
        XCTAssertEqual(RaceFormat.clock(7.9), "0:07")
        XCTAssertEqual(RaceFormat.clock(62.3), "1:02")
        XCTAssertEqual(RaceFormat.clock(.nan), "0:00")
        XCTAssertEqual(RaceFormat.finishTitle(place: 1, isSolo: false), "You win")
        XCTAssertEqual(RaceFormat.finishTitle(place: 3, isSolo: false), "3rd place")
        XCTAssertEqual(RaceFormat.finishTitle(place: 1, isSolo: true), "Finished")
        XCTAssertNil(RaceFormat.finishCheer(place: 1, isSolo: false, gapToCarAhead: nil))
        XCTAssertEqual(RaceFormat.finishCheer(place: 2, isSolo: false, gapToCarAhead: 1.4), "So close — try again")
        XCTAssertEqual(RaceFormat.finishCheer(place: 3, isSolo: false, gapToCarAhead: 5), "Nice drive")
    }
}
