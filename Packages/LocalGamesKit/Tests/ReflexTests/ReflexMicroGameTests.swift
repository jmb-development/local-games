import XCTest
import GameCore
@testable import Reflex

final class ReflexMicroGameTests: ReflexTestCase {
    // MARK: Green Light

    func testGreenLightEarlyTapDisqualifies() throws {
        var sim = try simInPlay(.greenLight, players: 3, live: false)
        XCTAssertFalse(sim.publicView().isLive)
        XCTAssertNil(sim.publicView().phaseDuration, "the red-light wait is secret")
        try sim.send(.tap, as: sim[0])
        XCTAssertEqual(sim.privateView(for: sim[0]).status, .out)
        XCTAssertEqual(sim.publicView().outCount, 1)
        XCTAssertEqual(sim.effects.last, .haptic(.error, players: [sim[0]]))
        assertThrows("out this round") { try sim.send(.tap, as: sim[0]) }

        try sim.fireScheduledTick()                                  // GO
        XCTAssertTrue(sim.publicView().isLive)
        XCTAssertEqual(sim.publicView().phaseDuration, 8)
        XCTAssertTrue(sim.effects.contains(.haptic(.heavy, players: [])))
        assertThrows("out this round") { try sim.send(.tap, as: sim[0]) }

        clock.now += 0.31
        try sim.send(.tap, as: sim[2])
        XCTAssertEqual(sim.privateView(for: sim[2]).status, .answered(place: 1))
        assertThrows("already answered") { try sim.send(.tap, as: sim[2]) }
        clock.now += 0.2
        try sim.send(.tap, as: sim[1])                               // everyone done → results

        let view = sim.publicView()
        XCTAssertEqual(view.phase, .results)
        XCTAssertEqual(view.results.map(\.player), [sim[2], sim[1], sim[0]])
        XCTAssertEqual(view.results.map(\.place), [1, 2, nil])
        XCTAssertEqual(view.results.map(\.points), [3, 2, 0])
        XCTAssertEqual(view.results.map(\.detail), ["0.31 s", "0.51 s", "Too early!"])
        XCTAssertEqual(view.scoreboard.map(\.points), [0, 2, 3])
    }

    func testGreenLightEndsAtOnceWhenEveryoneJumpsTheGun() throws {
        var sim = try simInPlay(.greenLight, players: 2, live: false)
        try sim.send(.tap, as: sim[0])
        try sim.send(.tap, as: sim[1])
        XCTAssertEqual(sim.state.phase, .results)
        XCTAssertEqual(sim.publicView().results.map(\.detail), ["Too early!", "Too early!"])
        XCTAssertEqual(sim.scheduledTick, Reflex.resultsSeconds, "the pending GO tick was replaced")
    }

    // MARK: Odd One Out, Quick Math, Colour Word

    func testOddOneOutCorrectAndWrongTaps() throws {
        var sim = try simInPlay(.oddOneOut)
        guard case let .oddOneOut(grid)? = sim.publicView().challenge else { return XCTFail("no grid") }
        XCTAssertEqual(grid.cells.filter { $0 == grid.odd }.count, 1)
        assertThrows("one of the pictures") { try sim.send(.choose(25), as: sim[0]) }
        assertThrows("one of the pictures") { try sim.send(.choose(-1), as: sim[0]) }
        try sim.send(.choose((grid.oddIndex + 7) % 25), as: sim[0])
        XCTAssertEqual(sim.privateView(for: sim[0]).status, .out)
        try sim.send(.choose(grid.oddIndex), as: sim[1])
        XCTAssertEqual(sim.privateView(for: sim[1]).status, .answered(place: 1))
        XCTAssertEqual(sim.effects.last, .haptic(.success, players: [sim[1]]))
        XCTAssertEqual(sim.publicView().answeredCount, 1)
        XCTAssertEqual(sim.publicView().outCount, 1)
        XCTAssertEqual(sim.publicView().scoreboard.map(\.mark), [.out, .answered, nil])
    }

    func testQuickMathRevealsTheAnswerOnlyAfterPlay() throws {
        var sim = try simInPlay(.quickMath, players: 2)
        guard case let .quickMath(question, options, answerIndex)? = sim.publicView().challenge,
              case let .quickMath(problem) = sim.state.spec else { return XCTFail("no problem") }
        XCTAssertEqual(question, problem.question)
        XCTAssertEqual(options, problem.options)
        XCTAssertNil(answerIndex)
        assertThrows("one of the answers") { try sim.send(.choose(4), as: sim[0]) }
        try sim.send(wrongAction(sim)!, as: sim[0])
        try sim.send(correctAction(sim)!, as: sim[1])
        XCTAssertEqual(sim.state.phase, .results)
        guard case let .quickMath(_, _, revealed)? = sim.publicView().challenge else { return XCTFail() }
        XCTAssertEqual(revealed, problem.correctIndex)
        XCTAssertEqual(sim.publicView().results.map(\.detail).last, "Wrong answer")
    }

    func testColourWordInkIsTheAnswerNotTheWord() throws {
        var sim = try simInPlay(.colourWord, players: 2)
        guard case let .colourWord(card)? = sim.publicView().challenge else { return XCTFail() }
        assertThrows("one of the colors") { try sim.send(.choose(4), as: sim[0]) }
        assertThrows("one of the colors") { try sim.send(.choose(-1), as: sim[0]) }
        let wordIndex = try XCTUnwrap(card.options.firstIndex(of: card.word))
        try sim.send(.choose(wordIndex), as: sim[0])                 // fell for the word
        XCTAssertEqual(sim.privateView(for: sim[0]).status, .out)
        try sim.send(.choose(card.correctIndex!), as: sim[1])
        XCTAssertEqual(sim.publicView().results.first?.player, sim[1])
        XCTAssertEqual(sim.publicView().results.first?.points, 3)
    }

    func testOrderingAndPoints() throws {
        var sim = try simInPlay(.quickMath, players: 5)
        let answer = correctAction(sim)!
        let order = [sim[3], sim[0], sim[4], sim[1]]
        for (i, player) in order.enumerated() {
            clock.now += 0.25
            try sim.send(answer, as: player)
            XCTAssertEqual(sim.privateView(for: player).status, .answered(place: i + 1))
        }
        try sim.send(wrongAction(sim)!, as: sim[2])
        let results = sim.publicView().results
        XCTAssertEqual(results.map(\.player), order + [sim[2]])
        XCTAssertEqual(results.map(\.place), [1, 2, 3, 4, nil])
        XCTAssertEqual(results.map(\.points), [3, 2, 1, 0, 0])
        XCTAssertEqual(results.map(\.detail), ["0.25 s", "0.50 s", "0.75 s", "1.00 s", "Wrong answer"])
        XCTAssertEqual(sim.publicView().scoreboard.map(\.points), [2, 0, 0, 3, 1])
        XCTAssertEqual(sim.state.roundWins[sim[3]], 1)
    }

    // MARK: Tap Frenzy

    func testTapFrenzyKeepsTheHighestReportedCount() throws {
        var sim = try simInPlay(.tapFrenzy, players: 3)
        try sim.send(.tapProgress(10), as: sim[0])
        try sim.send(.tapProgress(5), as: sim[0])                  // out-of-order batch: ignored
        XCTAssertEqual(sim.privateView(for: sim[0]).taps, 10)
        try sim.send(.tapProgress(22), as: sim[0])
        try sim.send(.tapProgress(9), as: sim[1])
        XCTAssertEqual(sim.privateView(for: sim[0]).taps, 22)
        XCTAssertEqual(sim.privateView(for: sim[1]).taps, 9)
        XCTAssertEqual(sim.privateView(for: sim[0]).status, .waiting)
        assertThrows("doesn't add up") { try sim.send(.tapProgress(-1), as: sim[1]) }
        assertThrows("more taps") { try sim.send(.tapProgress(Reflex.maxFrenzyTaps + 1), as: sim[1]) }
        try sim.send(.tapProgress(Reflex.maxFrenzyTaps), as: sim[1])
        try sim.send(.tapProgress(0), as: sim[2])
        XCTAssertEqual(sim.state.phase, .play, "Tap Frenzy only ends on its timer")

        try sim.fireScheduledTick()
        let results = sim.publicView().results
        XCTAssertEqual(results.map(\.player), [sim[1], sim[0], sim[2]])
        XCTAssertEqual(results.map(\.points), [3, 2, 0])
        XCTAssertEqual(results.map(\.detail), ["\(Reflex.maxFrenzyTaps) taps", "22 taps", "No taps"])
        XCTAssertTrue(sim.effects.contains(.haptic(.success, players: [sim[1]])))

        // A batch that was in flight at the buzzer is dropped quietly, not toasted.
        try sim.send(.tapProgress(30), as: sim[2])
        XCTAssertEqual(sim.publicView().results.map(\.points), [3, 2, 0])
    }

    func testTapFrenzyTiesSharePlaces() throws {
        var sim = try simInPlay(.tapFrenzy, players: 4)
        try sim.send(.tapProgress(30), as: sim[0])
        try sim.send(.tapProgress(30), as: sim[1])
        try sim.send(.tapProgress(1), as: sim[2])
        try sim.send(.tapProgress(12), as: sim[3])
        try sim.fireScheduledTick()
        let results = sim.publicView().results
        XCTAssertEqual(results.map(\.place), [1, 1, 3, 4])
        XCTAssertEqual(results.map(\.points), [3, 3, 1, 0])
        XCTAssertEqual(results.map(\.detail).last, "1 tap")
    }

    // MARK: Simon

    func testSimonWatchThenRepeat() throws {
        var sim = try simInPlay(.simon, players: 3, live: false)
        guard case let .simon(sequence)? = sim.publicView().challenge else { return XCTFail() }
        XCTAssertTrue(Reflex.simonLength.contains(sequence.count))
        XCTAssertEqual(sim.publicView().phaseDuration, Reflex.simonWatchSeconds(count: sequence.count))
        assertThrows("Watch the colors first") { try sim.send(.sequence(sequence), as: sim[0]) }

        try sim.fireScheduledTick()
        XCTAssertTrue(sim.publicView().isLive)
        assertThrows("Tap all \(sequence.count) colors") { try sim.send(.sequence(Array(sequence.dropLast())), as: sim[0]) }
        assertThrows("Tap all") { try sim.send(.sequence(sequence + [0]), as: sim[0]) }
        assertThrows("Simon's colors") { try sim.send(.sequence(sequence.map { _ in 4 }), as: sim[0]) }
        XCTAssertEqual(sim.privateView(for: sim[0]).status, .waiting, "malformed input never knocks you out")

        try sim.send(wrongAction(sim)!, as: sim[0])
        XCTAssertEqual(sim.privateView(for: sim[0]).status, .out)
        assertThrows("out this round") { try sim.send(.sequence(sequence), as: sim[0]) }
        try sim.send(.sequence(sequence), as: sim[1])
        XCTAssertEqual(sim.privateView(for: sim[1]).status, .answered(place: 1))
        assertThrows("already answered") { try sim.send(.sequence(sequence), as: sim[1]) }
        try sim.fireScheduledTick()                                  // 15 s timer
        XCTAssertEqual(sim.publicView().results.map(\.detail), ["0.00 s", "Wrong order", "Too slow"])
    }

    // MARK: Rejections

    func testActionsForTheWrongMicroGameAreRejected() throws {
        let wrongMoves: [Reflex.MicroGame: [Reflex.Action]] = [
            .greenLight: [.choose(0), .tapProgress(3), .sequence([0, 1, 2, 3])],
            .oddOneOut: [.tap, .tapProgress(3), .sequence([0, 1, 2, 3])],
            .quickMath: [.tap, .tapProgress(3), .sequence([0, 1, 2, 3])],
            .colourWord: [.tap, .tapProgress(3), .sequence([0, 1, 2, 3])],
            .tapFrenzy: [.tap, .choose(0), .sequence([0, 1, 2, 3])],
            .simon: [.tap, .choose(0), .tapProgress(3)],
        ]
        for (game, moves) in wrongMoves {
            var sim = try simInPlay(game)
            for move in moves {
                assertThrows("doesn't work in \(game.title)") { try sim.send(move, as: sim[0]) }
            }
            XCTAssertEqual(sim.privateView(for: sim[0]), Reflex.PrivateView(status: .waiting, taps: 0), "\(game)")
        }
    }

    func testActionsOutsideThePlayPhaseAreRejected() throws {
        var sim = Sim(playerCount: 2, seed: seed(firstGame: .quickMath, players: 2))
        assertThrows("hasn't started") { try sim.send(.choose(0), as: sim[0]) }
        try sim.fireScheduledTick()
        try sim.send(correctAction(sim)!, as: sim[0])
        try sim.send(correctAction(sim)!, as: sim[1])
        XCTAssertEqual(sim.state.phase, .results)
        // Late answers after the buzzer are dropped quietly: no error, no change to the round.
        let before = (sim.publicView(), sim.privateView(for: sim[0]))
        try sim.send(.choose(0), as: sim[0])
        try sim.send(.tapProgress(3), as: sim[0])
        XCTAssertEqual(sim.publicView(), before.0)
        XCTAssertEqual(sim.privateView(for: sim[0]), before.1)
        while sim.result == nil { try sim.fireScheduledTick() }
        assertThrows("The game is over") { try sim.send(.tap, as: sim[0]) }
        assertThrows("Unknown player") { try sim.send(.tap, as: PlayerID("nobody")) }
    }

    func testAnswerTwiceAndUnknownOrDepartedPlayers() throws {
        var sim = try simInPlay(.colourWord, players: 3)
        try sim.send(correctAction(sim)!, as: sim[0])
        assertThrows("already answered") { try sim.send(correctAction(sim)!, as: sim[0]) }
        try sim.send(wrongAction(sim)!, as: sim[1])
        assertThrows("out this round") { try sim.send(correctAction(sim)!, as: sim[1]) }
        assertThrows("Unknown player") { try sim.send(correctAction(sim)!, as: PlayerID("ghost")) }
        try sim.playerLeft(sim[2])
        assertThrows("left this game") { try sim.send(.tapProgress(1), as: sim[2]) }
    }

    func testRejectedActionsLeaveStateUntouched() throws {
        var sim = try simInPlay(.oddOneOut, players: 2)
        let before = try json(sim.state)
        assertThrows("one of the pictures") { try sim.send(.choose(99), as: sim[0]) }
        assertThrows("doesn't work") { try sim.send(.tap, as: sim[0]) }
        XCTAssertEqual(try json(sim.state), before)
    }
}
