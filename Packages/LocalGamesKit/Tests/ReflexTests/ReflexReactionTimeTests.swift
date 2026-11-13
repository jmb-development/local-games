import XCTest
import GameCore
@testable import Reflex

/// Placings follow the reaction time each device measured (`Action.timed`), clamped by the host, so a client's
/// network round trip never hands the host (or a nearer phone) the win.
final class ReflexReactionTimeTests: ReflexTestCase {
    func testFasterReactionArrivingLaterTakesFirstPlace() throws {
        var sim = try simInPlay(.greenLight, players: 3)
        clock.now += 0.30
        try sim.send(.tap, as: sim[0])                                       // the host: no network delay
        XCTAssertEqual(sim.privateView(for: sim[0]).status, .answered(place: 1))
        clock.now += 0.10
        try sim.send(.timed(.tap, reaction: 0.25), as: sim[1])               // quicker, but its tap travelled
        XCTAssertEqual(sim.privateView(for: sim[1]).status, .answered(place: 1))
        XCTAssertEqual(sim.privateView(for: sim[0]).status, .answered(place: 2), "pushed down a place")
        clock.now += 0.10
        try sim.send(.timed(.tap, reaction: 0.45), as: sim[2])

        let view = sim.publicView()
        XCTAssertEqual(view.phase, .results)
        XCTAssertEqual(view.results.map(\.player), [sim[1], sim[0], sim[2]])
        XCTAssertEqual(view.results.map(\.points), [3, 2, 1])
        XCTAssertEqual(view.results.map(\.detail), ["0.25 s", "0.30 s", "0.45 s"])
        XCTAssertEqual(view.results.map(\.time), [0.25, 0.30, 0.45], "the numbers behind the details, for the photo finish")
    }

    func testTapFrenzyResultsCarryTheCounts() throws {
        var sim = try simInPlay(.tapFrenzy, players: 3)
        try sim.send(.tapProgress(12), as: sim[0])
        try sim.send(.tapProgress(20), as: sim[1])
        try sim.fireScheduledTick()
        let results = sim.publicView().results
        XCTAssertEqual(results.map(\.taps), [20, 12, nil])
        XCTAssertEqual(results.map(\.time), [nil, nil, nil])
    }

    func testReportedReactionIsClampedToHumanAndHostLimits() throws {
        var sim = try simInPlay(.quickMath, players: 3)
        let answer = correctAction(sim)!
        clock.now += 0.50
        try sim.send(.timed(answer, reaction: 0.001), as: sim[0])           // impossibly quick
        try sim.send(.timed(answer, reaction: 9), as: sim[1])               // longer than the round has been live
        try sim.send(.timed(answer, reaction: -.infinity), as: sim[2])
        XCTAssertEqual(sim.state.answerTimes[sim[0]], Reflex.minReaction)
        XCTAssertEqual(sim.state.answerTimes[sim[1]], 0.5, "capped at the host's own elapsed time")
        XCTAssertEqual(sim.state.answerTimes[sim[2]], 0.5, "an unusable report falls back to the host's clock")
    }

    func testEqualReactionsKeepArrivalOrder() throws {
        var sim = try simInPlay(.colourWord, players: 3)
        let answer = correctAction(sim)!
        clock.now += 1
        try sim.send(.timed(answer, reaction: 0.4), as: sim[2])
        try sim.send(.timed(answer, reaction: 0.4), as: sim[0])
        try sim.send(.timed(answer, reaction: 0.3), as: sim[1])
        XCTAssertEqual(sim.state.answerOrder, [sim[1], sim[2], sim[0]])
    }

    func testTimedWrongAnswerIsStillOut() throws {
        var sim = try simInPlay(.oddOneOut, players: 2)
        try sim.send(.timed(wrongAction(sim)!, reaction: 0.2), as: sim[0])
        XCTAssertEqual(sim.privateView(for: sim[0]).status, .out)
        XCTAssertNil(sim.state.answerTimes[sim[0]])
    }

    func testTimedRedLightTapIsOut() throws {
        var sim = try simInPlay(.greenLight, players: 2, live: false)
        try sim.send(.timed(.tap, reaction: 0.2), as: sim[0])
        XCTAssertEqual(sim.privateView(for: sim[0]).status, .out)
    }

    func testTimedSimonSequenceRanksByReaction() throws {
        var sim = try simInPlay(.simon, players: 2)
        let answer = correctAction(sim)!
        clock.now += 3
        try sim.send(.timed(answer, reaction: 2.5), as: sim[0])
        try sim.send(.timed(answer, reaction: 1.8), as: sim[1])
        XCTAssertEqual(sim.publicView().results.map(\.player), [sim[1], sim[0]])
    }

    func testOnlyAnswersCanBeTimed() throws {
        var sim = try simInPlay(.tapFrenzy, players: 2)
        assertThrows("can't be timed") { try sim.send(.timed(.tapProgress(5), reaction: 0.2), as: sim[0]) }
        assertThrows("can't be timed") { try sim.send(.timed(.ready, reaction: 0.2), as: sim[0]) }
        assertThrows("can't be timed") {
            try sim.send(.timed(.timed(.tap, reaction: 0.1), reaction: 0.2), as: sim[0])
        }
        assertThrows("doesn't work") { try sim.send(.timed(.tap, reaction: 0.2), as: sim[0]) }
        assertThrows("Unknown player") { try sim.send(.timed(.tap, reaction: 0.2), as: PlayerID("nobody")) }
        XCTAssertNil(sim.state.taps[sim[0]])
    }

    func testTimedActionRoundTripsThroughCoding() throws {
        let action = Reflex.Action.timed(.choose(3), reaction: 0.42)
        XCTAssertEqual(try GameCoding.decode(Reflex.Action.self, from: GameCoding.encode(action)), action)
    }
}
