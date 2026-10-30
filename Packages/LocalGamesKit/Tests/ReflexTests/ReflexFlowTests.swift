import XCTest
import GameCore
@testable import Reflex

final class ReflexFlowTests: ReflexTestCase {
    func testInfo() {
        let info = Reflex.info
        XCTAssertEqual(info.id, "reflex")
        XCTAssertEqual(info.minPlayers, 2)
        XCTAssertEqual(info.maxPlayers, 8)
        XCTAssertEqual(info.minimumAge, 6)
        XCTAssertEqual(info.estimatedMinutes, 2)
        XCTAssertEqual(info.categories, [.party, .kids])
        XCTAssertNil(info.tickRate, "event-driven")
        XCTAssertFalse(info.sendsViewsUnreliably)
        XCTAssertGreaterThanOrEqual(info.rules.components(separatedBy: "\n\n").count, 6)
        for game in Reflex.MicroGame.allCases {
            XCTAssertTrue(info.rules.contains(game.title), "rules mention \(game.title)")
            XCTAssertFalse(game.howTo.isEmpty)
        }
    }

    func testStartShowsIntroAndFirstReadyStartsTheClock() throws {
        let sim = Sim(playerCount: 3, seed: 5)
        let view = sim.publicView()
        XCTAssertEqual(view.phase, .intro)
        XCTAssertEqual(view.round, 1)
        XCTAssertEqual(view.totalRounds, 5)
        XCTAssertNil(view.challenge)
        XCTAssertEqual(view.phaseDuration, Reflex.introSeconds)
        XCTAssertEqual(view.scoreboard.map(\.player), sim.ids)
        XCTAssertEqual(view.scoreboard.map(\.points), [0, 0, 0])
        XCTAssertEqual(Set(sim.state.plan).count, 5, "five different micro-games")
        // Every client sent `.ready` automatically; only the first scheduled a tick.
        XCTAssertTrue(sim.state.clockStarted)
        XCTAssertEqual(sim.scheduledTick, Reflex.introSeconds)
        XCTAssertEqual(sim.effects, [.scheduleTick(after: Reflex.introSeconds)])
        XCTAssertTrue(sim.localState(for: sim[2]).sentReady)
    }

    func testReadyIsHarmlessAfterTheStartAndRejectsStrangers() throws {
        var sim = Sim(playerCount: 2)
        let before = sim.effects.count
        try sim.send(.ready, as: sim[0])
        XCTAssertEqual(sim.effects.count, before)
        assertThrows("Unknown player") { try sim.send(.ready, as: PlayerID("stranger")) }
        try sim.fireScheduledTick()
        try sim.send(.ready, as: sim[1])            // mid-round: still a no-op
        XCTAssertEqual(sim.state.phase, .play)
    }

    func testAutoActionsSendReadyExactlyOnce() {
        var local = Reflex.makeLocalState(me: PlayerID("p1"), players: .sample(2))
        let sim = Sim(playerCount: 2)
        XCTAssertEqual(Reflex.autoActions(local: &local, me: sim[0], publicView: sim.publicView(),
                                          privateView: sim.privateView(for: sim[0])), [.ready])
        XCTAssertEqual(Reflex.autoActions(local: &local, me: sim[0], publicView: sim.publicView(),
                                          privateView: sim.privateView(for: sim[0])), [])
    }

    func testFullGamesReachAResult() throws {
        for seed: UInt64 in [1, 2, 77] {
            for count in [2, 4, 8] {
                var sim = Sim(playerCount: count, seed: seed)
                var played: [Reflex.MicroGame] = []
                for round in 1...Reflex.roundCount {
                    XCTAssertNil(sim.result)
                    XCTAssertEqual(sim.publicView().round, round)
                    played.append(sim.state.game)
                    try playRound(&sim, order: sim.ids)
                }
                XCTAssertEqual(played, sim.state.plan)
                XCTAssertEqual(Set(played).count, 5)
                let result = try XCTUnwrap(sim.result, "seed \(seed), \(count) players")
                XCTAssertEqual(sim.state.phase, .finished)
                XCTAssertEqual(result.winners, [sim[0]])
                XCTAssertEqual(result.headline, "Ava has the fastest reflexes! ⚡️")
                XCTAssertEqual(result.standings.count, count)
                // Seat order answered every round: 3, 2, 1 points per round for the first three seats.
                let scores = Dictionary(uniqueKeysWithValues: result.standings.map { ($0.playerID, $0.score ?? -1) })
                XCTAssertEqual(scores[sim[0]], 15)
                XCTAssertEqual(scores[sim[1]], 10)
                if count > 2 { XCTAssertEqual(scores[sim[2]], 5) }
                XCTAssertEqual(result.standings.first?.detail, "5 round wins")
                if count > 3 {
                    // Everyone from the fourth seat on scored 0 and shares 4th place.
                    XCTAssertEqual(Set(result.standings.dropFirst(3).map(\.rank)), [4])
                }
                XCTAssertNil(sim.scheduledTick, "nothing left to time")
                _ = try sim.codableRoundTrip()
            }
        }
    }

    func testRoundTimersWithNobodyAnswering() throws {
        var sim = Sim(playerCount: 2, seed: 11)
        for round in 1...Reflex.roundCount {
            let game = sim.state.game
            XCTAssertEqual(sim.scheduledTick, Reflex.introSeconds, "intro of round \(round)")
            try sim.fireScheduledTick()
            XCTAssertEqual(sim.state.phase, .play)
            switch game {
            case .greenLight:
                XCTAssertFalse(sim.state.isLive)
                XCTAssertTrue(Reflex.greenLightWait.contains(try XCTUnwrap(sim.scheduledTick)))
                try sim.fireScheduledTick()
                XCTAssertEqual(sim.scheduledTick, 8)
            case .simon:
                XCTAssertFalse(sim.state.isLive)
                guard case let .simon(sequence) = sim.state.spec else { return XCTFail() }
                XCTAssertEqual(sim.scheduledTick, Reflex.simonWatchSeconds(count: sequence.count))
                try sim.fireScheduledTick()
                XCTAssertEqual(sim.scheduledTick, 15)
                XCTAssertEqual(sim.publicView().phaseDuration, 15)
            case .tapFrenzy:
                XCTAssertEqual(sim.scheduledTick, 5 + Reflex.frenzyGrace)
                XCTAssertEqual(sim.publicView().phaseDuration, 5)
            case .oddOneOut, .quickMath, .colourWord:
                XCTAssertEqual(sim.scheduledTick, 8)
                XCTAssertEqual(sim.publicView().phaseDuration, 8)
            }
            XCTAssertTrue(sim.state.isLive)
            try sim.fireScheduledTick()
            XCTAssertEqual(sim.state.phase, .results)
            XCTAssertEqual(sim.publicView().results.map(\.points), [0, 0])
            let expectedDetail = game == .tapFrenzy ? "No taps" : "Too slow"
            XCTAssertEqual(sim.publicView().results.map(\.detail), [expectedDetail, expectedDetail])
            let resultsLength = round == Reflex.roundCount ? Reflex.finalResultsSeconds : Reflex.resultsSeconds
            XCTAssertEqual(sim.scheduledTick, resultsLength)
            XCTAssertEqual(sim.publicView().phaseDuration, resultsLength)
            try sim.fireScheduledTick()
        }
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.standings.map(\.rank), [1, 1], "ties shared")
        XCTAssertEqual(result.headline, "It's a tie between Ava and Ben!")
        XCTAssertEqual(sim.publicView().phase, .finished)
        XCTAssertNil(sim.publicView().phaseDuration)
    }

    func testEarlyTickOnlyRearmsTheTimer() throws {
        var sim = Sim(playerCount: 2)
        try sim.tick(1)
        XCTAssertEqual(sim.state.phase, .intro)
        XCTAssertEqual(try XCTUnwrap(sim.scheduledTick), 1.5, accuracy: 1e-9)
        try sim.tick(0.3)
        XCTAssertEqual(try XCTUnwrap(sim.scheduledTick), 1.2, accuracy: 1e-9)
        try sim.tick(1.2)
        XCTAssertEqual(sim.state.phase, .play)
        // Non-finite or negative elapsed times are ignored.
        let stage = sim.state.stage
        try sim.tick(.nan)
        try sim.tick(-4)
        XCTAssertEqual(sim.state.stage, stage)
    }

    func testStageBumpsOnEveryPhaseChange() throws {
        var sim = Sim(playerCount: 2, seed: 3)
        var stages = [sim.publicView().stage]
        for _ in 0..<100 where sim.result == nil {
            try sim.fireScheduledTick()
            stages.append(sim.publicView().stage)
        }
        XCTAssertEqual(stages, stages.sorted())
        XCTAssertEqual(Set(stages).count, stages.count, "every tick changed the stage")
    }

    func testPhasesProgressThroughFiveRounds() throws {
        var sim = Sim(playerCount: 3, seed: 21)
        var seen: [String] = []
        for _ in 0..<100 where sim.result == nil {
            let v = sim.publicView()
            let label = "\(v.round)-\(v.phase.rawValue)"
            if seen.last != label { seen.append(label) }
            try sim.fireScheduledTick()
        }
        let expected = (1...5).flatMap { ["\($0)-intro", "\($0)-play", "\($0)-results"] }
        XCTAssertEqual(seen, expected)
        XCTAssertEqual(sim.publicView().round, 5)
        XCTAssertTrue(sim.publicView().isFinalRound)
        // Ticks after the end do nothing.
        let stage = sim.state.stage
        try sim.tick(10)
        XCTAssertEqual(sim.state.stage, stage)
        XCTAssertNil(sim.scheduledTick)
    }

    func testFewerThanTwoPlayersEndsImmediately() throws {
        let solo = Sim(playerCount: 1)
        let result = try XCTUnwrap(solo.result)
        XCTAssertEqual(result.headline, "Reflex needs at least 2 players")
        XCTAssertEqual(result.standings.map(\.playerID), [solo[0]])
        XCTAssertNil(solo.publicView().challenge)
        XCTAssertNil(solo.scheduledTick, "a finished match never starts its clock")
        let nobody = Sim(players: [], seed: 1)
        XCTAssertEqual(nobody.result?.standings, [])
    }

    func testCodableRoundTripAtEveryPhase() throws {
        var sim = Sim(playerCount: 4, seed: 8)
        for _ in 0..<100 {
            let decoded = try sim.codableRoundTrip()
            XCTAssertEqual(Reflex.publicView(decoded), sim.publicView())
            for id in sim.ids {
                XCTAssertEqual(Reflex.privateView(decoded, for: id), sim.privateView(for: id))
            }
            let pub = try GameCoding.decode(Reflex.PublicView.self, from: GameCoding.encode(sim.publicView()))
            XCTAssertEqual(pub, sim.publicView())
            let priv = try GameCoding.decode(Reflex.PrivateView.self, from: GameCoding.encode(sim.privateView(for: sim[0])))
            XCTAssertEqual(priv, sim.privateView(for: sim[0]))
            if sim.result != nil { break }
            if sim.state.phase == .play, sim.state.isLive, let answer = correctAction(sim), sim.state.answerOrder.isEmpty {
                try sim.send(answer, as: sim[1])
            }
            try sim.fireScheduledTick()
        }
        for action: Reflex.Action in [.ready, .tap, .choose(3), .tapProgress(12), .sequence([0, 3, 1])] {
            XCTAssertEqual(try GameCoding.decode(Reflex.Action.self, from: GameCoding.encode(action)), action)
        }
    }

    func testPublicViewEncodingIsDeterministic() throws {
        var sim = try simInPlay(.quickMath, players: 5)
        try sim.send(correctAction(sim)!, as: sim[3])
        let a = try GameCoding.encode(sim.publicView())
        let b = try GameCoding.encode(Reflex.publicView(try sim.codableRoundTrip()))
        XCTAssertEqual(a, b, "the host only re-sends a view when its bytes change")
    }
}
