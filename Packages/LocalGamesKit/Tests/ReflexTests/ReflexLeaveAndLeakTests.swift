import XCTest
import GameCore
@testable import Reflex

final class ReflexLeaveTests: ReflexTestCase {
    func testLeavingDuringTheIntroRemovesThePlayerFromScoring() throws {
        var sim = Sim(playerCount: 3, seed: 4)
        try sim.playerLeft(sim[1])
        XCTAssertEqual(sim.publicView().scoreboard.map(\.player), [sim[0], sim[2]])
        XCTAssertNil(sim.state.scores[sim[1]])
        XCTAssertEqual(sim.state.phase, .intro)
        XCTAssertEqual(sim.scheduledTick, Reflex.introSeconds, "the intro timer keeps running")
        try playRound(&sim, order: [sim[2], sim[0]])
        XCTAssertEqual(sim.publicView().scoreboard.map(\.points), [2, 3])
    }

    func testLeavingMidRoundEndsTheRoundWhenEveryoneElseIsDone() throws {
        var sim = try simInPlay(.quickMath, players: 3)
        try sim.send(correctAction(sim)!, as: sim[0])
        try sim.send(wrongAction(sim)!, as: sim[1])
        XCTAssertEqual(sim.state.phase, .play)
        try sim.playerLeft(sim[2])                                   // the one we were waiting for
        XCTAssertEqual(sim.state.phase, .results)
        XCTAssertEqual(sim.publicView().results.map(\.player), [sim[0], sim[1]])
        XCTAssertEqual(sim.scheduledTick, Reflex.resultsSeconds)
    }

    func testLeavingFirstPlacePromotesTheOthers() throws {
        var sim = try simInPlay(.oddOneOut, players: 4)
        let answer = correctAction(sim)!
        try sim.send(answer, as: sim[0])
        try sim.send(answer, as: sim[1])
        XCTAssertEqual(sim.privateView(for: sim[1]).status, .answered(place: 2))
        try sim.playerLeft(sim[0])
        XCTAssertEqual(sim.privateView(for: sim[1]).status, .answered(place: 1))
        XCTAssertEqual(sim.privateView(for: sim[0]), Reflex.PrivateView(status: .waiting, taps: 0))
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.publicView().results.map(\.points), [3, 0, 0])
        XCTAssertFalse(sim.publicView().results.contains { $0.player == sim[0] })
    }

    func testLeavingDuringRedLightAndSimonShowAndFrenzy() throws {
        var red = try simInPlay(.greenLight, players: 3, live: false)
        try red.send(.tap, as: red[0])
        try red.send(.tap, as: red[1])
        try red.playerLeft(red[2])                                   // the rest already jumped the gun
        XCTAssertEqual(red.state.phase, .results)

        var simon = try simInPlay(.simon, players: 3, live: false)
        try simon.playerLeft(simon[0])
        XCTAssertEqual(simon.state.phase, .play)
        XCTAssertFalse(simon.state.isLive)
        try simon.fireScheduledTick()
        XCTAssertTrue(simon.state.isLive)

        var frenzy = try simInPlay(.tapFrenzy, players: 3)
        try frenzy.send(.tapProgress(40), as: frenzy[0])
        try frenzy.send(.tapProgress(20), as: frenzy[1])
        try frenzy.playerLeft(frenzy[0])
        XCTAssertNil(frenzy.state.taps[frenzy[0]])
        try frenzy.fireScheduledTick()
        XCTAssertEqual(frenzy.publicView().results.map(\.player), [frenzy[1], frenzy[2]])
        XCTAssertEqual(frenzy.publicView().results.first?.points, 3)
    }

    func testLeavingDuringResultsCarriesOn() throws {
        var sim = try simInPlay(.colourWord, players: 3)
        for p in sim.ids { try sim.send(correctAction(sim)!, as: p) }
        XCTAssertEqual(sim.state.phase, .results)
        try sim.playerLeft(sim[0])
        XCTAssertEqual(sim.publicView().results.map(\.player), [sim[1], sim[2]])
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.state.phase, .intro)
        XCTAssertEqual(sim.publicView().round, 2)
        try playRound(&sim, order: [sim[1], sim[2]])
        XCTAssertEqual(sim.publicView().scoreboard.map(\.points), [5, 3])
    }

    func testLastPlayerStandingWins() throws {
        var sim = try simInPlay(.oddOneOut, players: 3)
        try sim.send(correctAction(sim)!, as: sim[1])
        try sim.playerLeft(sim[0])
        XCTAssertNil(sim.result)
        try sim.playerLeft(sim[1])
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.standings.map(\.playerID), [sim[2]])
        XCTAssertEqual(result.winners, [sim[2]])
        XCTAssertEqual(result.headline, "Cleo wins — everyone else left!")
        XCTAssertEqual(sim.publicView().phase, .finished)
        // Further departures and ticks are harmless.
        try sim.playerLeft(sim[2])
        try sim.playerLeft(PlayerID("never-here"))
        try sim.tick(3)
        XCTAssertEqual(sim.state.phase, .finished)
    }

    func testEveryoneLeaving() throws {
        var sim = Sim(playerCount: 2)
        try sim.playerLeft(sim[0])
        XCTAssertEqual(sim.result?.headline, "Ben wins — everyone else left!")
        var empty = Sim(playerCount: 2)
        try empty.playerLeft(empty[0])
        try empty.playerLeft(empty[0])                               // twice: no-op
        XCTAssertEqual(empty.state.active, [empty[1]])
    }

    func testLeavingAtEveryPhaseOfAFullGameStillFinishes() throws {
        for leaveAt in 0..<12 {
            var sim = Sim(playerCount: 4, seed: UInt64(30 + leaveAt))
            var steps = 0
            while sim.result == nil && steps < 100 {
                if steps == leaveAt { try sim.playerLeft(sim[3]) }
                if sim.state.phase == .play, sim.state.isLive, let answer = correctAction(sim),
                   !sim.state.isDone(sim[0]) {
                    try sim.send(answer, as: sim[0])
                }
                try sim.fireScheduledTick()
                steps += 1
            }
            let result = try XCTUnwrap(sim.result, "left at step \(leaveAt)")
            XCTAssertEqual(result.standings.count, 3)
            XCTAssertFalse(result.standings.contains { $0.playerID == sim[3] })
        }
    }
}

final class ReflexLeakTests: ReflexTestCase {
    func testRedLightWaitIsNeverSent() throws {
        for seed in UInt64(1)...40 {
            var sim = Sim(playerCount: 2, seed: seed)
            guard sim.state.plan.contains(.greenLight) else { continue }
            for _ in 0..<40 where !(sim.state.game == .greenLight && sim.state.phase == .play) {
                try sim.fireScheduledTick()
            }
            XCTAssertEqual(sim.state.game, .greenLight)
            XCTAssertFalse(sim.state.isLive)
            guard case let .greenLight(wait) = sim.state.spec else { return XCTFail() }
            let pub = try json(sim.publicView())
            XCTAssertFalse(pub.contains("wait"), pub)
            XCTAssertFalse(pub.contains("\(wait)"), "seed \(seed): \(pub)")
            XCTAssertNil(sim.publicView().phaseDuration)
            XCTAssertEqual(sim.publicView().challenge, .greenLight)
            for id in sim.ids { XCTAssertFalse(try json(sim.privateView(for: id)).contains("\(wait)")) }
        }
    }

    func testIntroRevealsNothingAboutTheRoundOrLaterRounds() throws {
        for seed in UInt64(1)...30 {
            let sim = Sim(playerCount: 3, seed: seed)
            let pub = try json(sim.publicView())
            XCTAssertNil(sim.publicView().challenge)
            switch sim.state.spec {
            case let .oddOneOut(grid): XCTAssertFalse(pub.contains(grid.odd) || pub.contains(grid.common))
            case let .quickMath(problem): XCTAssertFalse(pub.contains(problem.question))
            case let .simon(sequence): XCTAssertFalse(pub.contains("sequence"), "\(sequence)")
            case .colourWord: XCTAssertFalse(pub.contains("ink"))
            case .greenLight, .tapFrenzy: break
            }
            for later in sim.state.plan.dropFirst() {
                XCTAssertFalse(pub.contains(later.rawValue), "seed \(seed) leaks \(later)")
            }
        }
    }

    func testQuickMathAnswerIsHiddenDuringPlay() throws {
        var sim = try simInPlay(.quickMath, players: 3)
        let pub = try json(sim.publicView())
        XCTAssertFalse(pub.contains("answerIndex"))
        XCTAssertFalse(pub.contains("correct"))
        try sim.send(wrongAction(sim)!, as: sim[0])
        XCTAssertFalse(try json(sim.publicView()).contains("answerIndex"), "someone's wrong guess reveals nothing")
    }

    func testOtherPlayersTapsAndChoicesStayPrivate() throws {
        var sim = try simInPlay(.tapFrenzy, players: 3)
        let pubBefore = try json(sim.publicView())
        let otherBefore = sim.privateView(for: sim[1])
        try sim.send(.tapProgress(137), as: sim[0])
        XCTAssertEqual(try json(sim.publicView()), pubBefore, "tap counts are not public during the round")
        XCTAssertEqual(sim.privateView(for: sim[1]), otherBefore)
        XCTAssertEqual(sim.privateView(for: sim[0]).taps, 137)
        XCTAssertFalse(try json(sim.privateView(for: sim[2])).contains("137"))

        var math = try simInPlay(.colourWord, players: 3)
        let theirs = math.privateView(for: math[2])
        try math.send(wrongAction(math)!, as: math[0])
        try math.send(correctAction(math)!, as: math[1])
        XCTAssertEqual(math.privateView(for: math[2]), theirs, "my view never shows others' answers")
        let marks = math.publicView().scoreboard.map(\.mark)
        XCTAssertEqual(marks, [.out, .answered, nil], "only who is done, never what they picked")
    }

    func testPublicViewIsSmallAndFinite() throws {
        var sim = Sim(playerCount: 8, seed: 12)
        for _ in 0..<100 where sim.result == nil {
            let data = try GameCoding.encode(sim.publicView())
            XCTAssertLessThan(data.count, 2_500, String(decoding: data, as: UTF8.self))
            if let d = sim.publicView().phaseDuration { XCTAssertTrue(d.isFinite && d > 0) }
            if sim.state.phase == .play, sim.state.isLive, let answer = correctAction(sim) {
                for p in sim.ids.prefix(5) where !sim.state.isDone(p) { try sim.send(answer, as: p) }
            }
            try sim.fireScheduledTick()
        }
    }
}
