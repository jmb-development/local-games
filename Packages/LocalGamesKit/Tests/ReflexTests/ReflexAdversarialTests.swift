import XCTest
import GameCore
@testable import Reflex

/// Adversarial play through `GameSimulator`: random fuzzing, departures at every stage, duplicate and
/// out-of-order actions, strangers, and every timer path.
final class ReflexAdversarialTests: ReflexTestCase {

    // MARK: - Fuzzing

    func testRandomPlayAlwaysEndsAndOnlyEverThrowsGameErrors() throws {
        let stranger = PlayerID("intruder")
        var accepted = 0, rejected = 0, finishedByTimers = 0
        for count in [2, 3, 5, 8] {
            for seed in UInt64(1)...30 {
                var rng = GameRNG(seed: seed &* 7_919 &+ UInt64(count))
                var sim = Sim(playerCount: count, seed: seed)
                var lastStage = sim.publicView().stage
                let budget = seed % 2 == 0 ? 500 : 40          // short runs leave the rest to the timers
                for step in 0..<budget where !sim.isOver {
                    let context = "\(count) players, seed \(seed), step \(step)"
                    let before = try GameCoding.encode(sim.state)
                    let pool = sim.ids + [stranger]
                    do {
                        switch rng.int(in: 0...99) {
                        case 0..<70:
                            let who = pool[rng.int(in: 0...(pool.count - 1))]
                            let action = randomAction(&rng, sim)
                            let others = sim.ids.filter { $0 != who }.map { ($0, sim.privateView(for: $0)) }
                            let publicBefore = sim.publicView()
                            try sim.send(action, as: who)
                            accepted += 1
                            for (id, view) in others {
                                XCTAssertEqual(sim.privateView(for: id), view, "\(who)'s \(action) changed \(id)'s view: \(context)")
                            }
                            if case .tapProgress = action {
                                XCTAssertEqual(sim.publicView(), publicBefore, "tap counts are private: \(context)")
                            }
                        case 70..<84:
                            try sim.fireScheduledTick()
                        case 84..<92:
                            try sim.tick(randomElapsed(&rng))
                        case 92:
                            try sim.playerLeft(pool[rng.int(in: 0...(pool.count - 1))])
                        default:
                            clock.now += Double(rng.int(in: 0...300)) / 100
                        }
                    } catch let error as GameError {
                        rejected += 1
                        XCTAssertFalse(error.message.isEmpty, context)
                        XCTAssertEqual(try GameCoding.encode(sim.state), before, "rejection mutated state: \(error), \(context)")
                    } catch {
                        XCTFail("not a GameError: \(error), \(context)")
                    }
                    try checkInvariants(sim, lastStage: &lastStage, context: context)
                }
                // Hands off: the timers alone must finish the match.
                if !sim.isOver { finishedByTimers += 1 }
                for _ in 0..<80 where !sim.isOver {
                    try sim.fireScheduledTick()
                    try checkInvariants(sim, lastStage: &lastStage, context: "draining seed \(seed)")
                }
                let result = try XCTUnwrap(sim.result, "never ended: \(count) players, seed \(seed)")
                checkResult(result, sim)
                _ = try sim.codableRoundTrip()
            }
        }
        // The fuzzer really exercised both sides (individual runs may end early when players leave).
        XCTAssertGreaterThan(accepted, 600)
        XCTAssertGreaterThan(rejected, 2_000)
        XCTAssertGreaterThan(finishedByTimers, 20)
    }

    // MARK: - Leaving

    func testLeavingAtEveryStageOfEveryMicroGame() throws {
        for game in Reflex.MicroGame.allCases {
            for stage in ["intro", "play", "live", "answered", "results"] {
                let context = "\(game) / \(stage)"
                var sim = Sim(playerCount: 3, seed: seed(firstGame: game))
                try move(&sim, to: stage)
                let phase = sim.state.phase
                try sim.playerLeft(sim[1])
                XCTAssertFalse(sim.publicView().scoreboard.contains { $0.player == sim[1] }, context)
                XCTAssertFalse(sim.publicView().results.contains { $0.player == sim[1] }, context)
                XCTAssertEqual(sim.privateView(for: sim[1]), Reflex.PrivateView(status: .waiting, taps: 0), context)
                XCTAssertNil(sim.result, context)
                XCTAssertNotNil(sim.scheduledTick, "stalled: \(context)")
                if stage == "answered" && game != .tapFrenzy {
                    XCTAssertEqual(sim.state.phase, .results, "the one we waited for left: \(context)")
                } else {
                    XCTAssertEqual(sim.state.phase, phase, context)
                }
                var lastStage = sim.publicView().stage
                for _ in 0..<60 where !sim.isOver {
                    if sim.state.phase == .play, sim.state.isLive, !sim.state.isDone(sim[0]) {
                        try sim.send(correctAction(sim) ?? .tapProgress(25), as: sim[0])
                    }
                    try sim.fireScheduledTick()
                    try checkInvariants(sim, lastStage: &lastStage, context: context)
                }
                let result = try XCTUnwrap(sim.result, context)
                XCTAssertEqual(Set(result.standings.map(\.playerID)), [sim[0], sim[2]], context)
                XCTAssertEqual(result.winners, [sim[0]], context)
            }
        }
    }

    func testDroppingToOnePlayerAtAnyStageEndsTheMatchAtOnce() throws {
        for game in Reflex.MicroGame.allCases {
            for stage in ["intro", "play", "live", "answered", "results"] {
                var sim = Sim(playerCount: 2, seed: seed(firstGame: game, players: 2))
                try move(&sim, to: stage)
                guard !sim.isOver else { continue }   // "answered" with two players can end the round
                try sim.playerLeft(sim[0])
                let result = try XCTUnwrap(sim.result, "\(game) / \(stage)")
                XCTAssertEqual(result.standings.map(\.playerID), [sim[1]])
                XCTAssertEqual(result.headline, "Ben wins — everyone else left!")
                XCTAssertEqual(sim.publicView().phase, .finished)
                let frozen = sim.state.stage
                try sim.fireScheduledTick()                              // the stale timer goes off
                try sim.tick(30)
                XCTAssertEqual(sim.state.stage, frozen)
                XCTAssertEqual(sim.result, result)
            }
        }
    }

    func testADepartureAfterTheEndDoesNotRewriteTheResult() throws {
        var sim = Sim(playerCount: 3, seed: 9)
        for _ in 1...Reflex.roundCount { try playRound(&sim, order: [sim[2], sim[0], sim[1]]) }
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.winners, [sim[2]])
        let view = sim.publicView()
        try sim.playerLeft(sim[2])
        try sim.playerLeft(sim[0])
        XCTAssertEqual(sim.result, result, "the standings are final")
        XCTAssertEqual(sim.publicView(), view)
    }

    // MARK: - Duplicates, out-of-order, strangers

    func testDuplicateAndOutOfOrderActions() throws {
        var frenzy = try simInPlay(.tapFrenzy, players: 2)
        let quiet = frenzy.publicView()
        for n in [10, 10, 5, 12, 12, 3, 0] { try frenzy.send(.tapProgress(n), as: frenzy[0]) }
        XCTAssertEqual(frenzy.privateView(for: frenzy[0]).taps, 12)
        XCTAssertEqual(frenzy.publicView(), quiet)
        try frenzy.fireScheduledTick()
        XCTAssertEqual(frenzy.publicView().results.map(\.detail), ["12 taps", "No taps"])
        try frenzy.send(.tapProgress(99), as: frenzy[0])                // late batch: dropped quietly
        XCTAssertEqual(frenzy.state.taps[frenzy[0]], 12)

        var math = try simInPlay(.quickMath, players: 3)
        let answer = correctAction(math)!
        try math.send(answer, as: math[0])
        let afterFirst = try json(math.state)
        assertThrows("already answered") { try math.send(answer, as: math[0]) }
        assertThrows("already answered") { try math.send(wrongAction(math)!, as: math[0]) }
        XCTAssertEqual(try json(math.state), afterFirst)

        var red = try simInPlay(.greenLight, players: 2, live: false)
        try red.send(.tap, as: red[0])
        assertThrows("out this round") { try red.send(.tap, as: red[0]) }
        try red.fireScheduledTick()                                      // GO
        assertThrows("out this round") { try red.send(.tap, as: red[0]) }

        var simon = try simInPlay(.simon, players: 3)
        guard case let .simon(sequence) = simon.state.spec else { return XCTFail() }
        try simon.send(.sequence(sequence), as: simon[0])
        assertThrows("already answered") { try simon.send(.sequence(sequence), as: simon[0]) }
        assertThrows("already answered") { try simon.send(.sequence([sequence[0]]), as: simon[0]) }
        XCTAssertEqual(simon.state.answerOrder, [simon[0]])
    }

    func testReadyIsSilentAtEveryPhaseFromAnyoneInTheMatch() throws {
        var sim = Sim(playerCount: 3, seed: 14)
        try sim.playerLeft(sim[2])
        for _ in 0..<40 {
            let before = try json(sim.state)
            let effects = sim.effects.count
            for id in sim.ids { try sim.send(.ready, as: id) }          // including the one who left
            XCTAssertEqual(try json(sim.state), before)
            XCTAssertEqual(sim.effects.count, effects, "no stray ticks rescheduled")
            if sim.isOver { break }
            try sim.fireScheduledTick()
        }
        XCTAssertTrue(sim.isOver)
    }

    func testStrangersAreRejectedAtEveryPhaseWithoutSideEffects() throws {
        var sim = Sim(playerCount: 2, seed: 23)
        let strangers = [PlayerID("intruder"), PlayerID("")]
        let actions: [Reflex.Action] = [.ready, .tap, .choose(0), .choose(Int.min), .tapProgress(5),
                                        .tapProgress(Int.max), .sequence([0, 1, 2, 3]), .sequence([])]
        for _ in 0..<40 {
            let before = try json(sim.state)
            for who in strangers {
                for action in actions { assertThrows("Unknown player") { try sim.send(action, as: who) } }
                try sim.playerLeft(who)
            }
            XCTAssertEqual(try json(sim.state), before)
            if sim.isOver { break }
            if sim.state.phase == .play, sim.state.isLive, let answer = correctAction(sim), !sim.state.isDone(sim[1]) {
                try sim.send(answer, as: sim[1])
            }
            try sim.fireScheduledTick()
        }
        XCTAssertTrue(sim.isOver)
    }

    func testAbsurdIndicesAreRejectedNotTrapped() throws {
        for game in [Reflex.MicroGame.oddOneOut, .quickMath, .colourWord] {
            var sim = try simInPlay(game, players: 2)
            for index in [Int.min, -1, Reflex.gridCellCount, Int.max] {
                XCTAssertThrowsError(try sim.send(.choose(index), as: sim[0])) { XCTAssertTrue($0 is GameError) }
            }
            if game != .oddOneOut {
                XCTAssertThrowsError(try sim.send(.choose(Reflex.optionCount), as: sim[0])) { XCTAssertTrue($0 is GameError) }
            }
            XCTAssertEqual(sim.privateView(for: sim[0]).status, .waiting, "\(game)")
        }
        var simon = try simInPlay(.simon, players: 2)
        for entry in [[Int.min], [Int.max, 0, 0, 0], Array(repeating: 1, count: 10_000)] {
            XCTAssertThrowsError(try simon.send(.sequence(entry), as: simon[0])) { XCTAssertTrue($0 is GameError) }
        }
        var frenzy = try simInPlay(.tapFrenzy, players: 2)
        for n in [Int.min, -1, Reflex.maxFrenzyTaps + 1, Int.max] {
            XCTAssertThrowsError(try frenzy.send(.tapProgress(n), as: frenzy[0])) { XCTAssertTrue($0 is GameError) }
        }
        XCTAssertEqual(frenzy.privateView(for: frenzy[0]).taps, 0)
    }

    // MARK: - Simon fidelity

    func testSimonFirstWrongColourEndsYourGoAtOnce() throws {
        var sim = try simInPlay(.simon, players: 4)
        guard case let .simon(sequence) = sim.state.spec else { return XCTFail() }
        let wrongFirst = (sequence[0] + 1) % Reflex.simonPadCount
        try sim.send(.sequence([wrongFirst]), as: sim[0])                // wrong at the first colour
        XCTAssertEqual(sim.privateView(for: sim[0]).status, .out)
        let wrongLast = sequence.dropLast() + [(sequence[sequence.count - 1] + 2) % Reflex.simonPadCount]
        try sim.send(.sequence(Array(wrongLast)), as: sim[1])            // wrong at the last colour
        XCTAssertEqual(sim.privateView(for: sim[1]).status, .out)
        assertThrows("Tap all \(sequence.count) colours") { try sim.send(.sequence(Array(sequence.prefix(2))), as: sim[2]) }
        assertThrows("Tap all") { try sim.send(.sequence([]), as: sim[2]) }
        XCTAssertEqual(sim.privateView(for: sim[2]).status, .waiting, "a correct start is not an answer")
        try sim.send(.sequence(sequence), as: sim[2])
        XCTAssertEqual(sim.privateView(for: sim[2]).status, .answered(place: 1))
        try sim.send(.sequence([wrongFirst, 0]), as: sim[3])
        XCTAssertEqual(sim.state.phase, .results, "everyone is done")
        XCTAssertEqual(sim.publicView().results.map(\.detail).filter { $0 == "Wrong order" }.count, 3)
    }

    // MARK: - Timers

    func testEveryTimerPathReArmsEarlyTicksAndAdvancesOnTime() throws {
        for game in Reflex.MicroGame.allCases {
            var sim = Sim(playerCount: 2, seed: seed(firstGame: game, players: 2))
            // Intro.
            try sim.tick(1)
            XCTAssertEqual(sim.state.phase, .intro)
            XCTAssertEqual(try XCTUnwrap(sim.scheduledTick), Reflex.introSeconds - 1, accuracy: 1e-9)
            try sim.tick(Reflex.introSeconds - 1 - 0.03)                 // within tolerance: on time
            XCTAssertEqual(sim.state.phase, .play, "\(game)")
            // Red light / Simon show.
            if !sim.state.isLive {
                let wait = try XCTUnwrap(sim.scheduledTick)
                try sim.tick(0.5)
                XCTAssertFalse(sim.state.isLive)
                XCTAssertEqual(try XCTUnwrap(sim.scheduledTick), wait - 0.5, accuracy: 1e-9)
                try sim.tick(.nan)
                try sim.tick(-.infinity)
                XCTAssertFalse(sim.state.isLive, "junk ticks are ignored")
                try sim.tick(wait - 0.5)
                XCTAssertTrue(sim.state.isLive, "\(game)")
            }
            // Live round timer (Tap Frenzy adds the grace for in-flight batches).
            let length = game.playSeconds + (game == .tapFrenzy ? Reflex.frenzyGrace : 0)
            XCTAssertEqual(try XCTUnwrap(sim.scheduledTick), length, accuracy: 1e-9)
            XCTAssertEqual(sim.publicView().phaseDuration, game.playSeconds)
            try sim.tick(length - 0.2)
            XCTAssertEqual(sim.state.phase, .play, "\(game): 0.2 s early is still early")
            XCTAssertEqual(try XCTUnwrap(sim.scheduledTick), 0.2, accuracy: 1e-9)
            try sim.tick(0.2)
            XCTAssertEqual(sim.state.phase, .results, "\(game)")
            XCTAssertEqual(sim.scheduledTick, Reflex.resultsSeconds)
            // A tick after a long suspension advances exactly one stage.
            try sim.tick(1e9)
            XCTAssertEqual(sim.state.phase, .intro)
            XCTAssertEqual(sim.publicView().round, 2)
            XCTAssertEqual(sim.scheduledTick, Reflex.introSeconds)
        }
    }

    func testFinalResultsThenFinishedAndNothingAfterwards() throws {
        var sim = Sim(playerCount: 3, seed: 17)
        for _ in 1..<Reflex.roundCount { try playRound(&sim, order: [sim[1]]) }
        try sim.fireScheduledTick()
        if !sim.state.isLive { try sim.fireScheduledTick() }
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.state.phase, .results)
        XCTAssertTrue(sim.publicView().isFinalRound)
        XCTAssertEqual(sim.scheduledTick, Reflex.finalResultsSeconds)
        try sim.tick(Reflex.finalResultsSeconds - 1)
        XCTAssertNil(sim.result, "early tick in the final results")
        try sim.fireScheduledTick()
        XCTAssertEqual(try XCTUnwrap(sim.result).winners, [sim[1]])
        XCTAssertNil(sim.scheduledTick)
        let effects = sim.effects.count
        try sim.tick(100)
        try sim.send(.ready, as: sim[0])
        XCTAssertEqual(sim.effects.count, effects, "a finished match schedules nothing")
    }

    func testOnlyTheFirstReadyStartsTheClockWithTheTimeLeft() throws {
        var state = Reflex.initialState(players: .sample(3), seed: 2)
        XCTAssertFalse(state.clockStarted)
        XCTAssertEqual(try Reflex.reduce(&state, .action(.ready, from: PlayerID("p2"))), [.scheduleTick(after: Reflex.introSeconds)])
        XCTAssertEqual(try Reflex.reduce(&state, .action(.ready, from: PlayerID("p1"))), [])
        // A stray tick before anyone is ready also starts the clock; a later ready then adds nothing.
        var other = Reflex.initialState(players: .sample(2), seed: 2)
        XCTAssertEqual(try Reflex.reduce(&other, .tick(elapsed: 1)), [.scheduleTick(after: Reflex.introSeconds - 1)])
        XCTAssertEqual(try Reflex.reduce(&other, .action(.ready, from: PlayerID("p1"))), [])
    }

    func testSimonResultsShowTheSequence() {
        XCTAssertEqual(ReflexText.reveal(.simon(sequence: [0, 3, 1, 2])), "It was Red, Yellow, Blue, Green")
        XCTAssertEqual((0..<Reflex.simonPadCount).map { ReflexText.colourName($0) }, ["Red", "Blue", "Green", "Yellow"],
                       "the dots match the pad colours")
        XCTAssertEqual(ReflexText.simonColourName(9), "Grey")
    }

    func testMathStaysKidFriendly() {
        var rng = GameRNG(seed: 31)
        for _ in 0..<2_000 {
            let p = Reflex.makeMathProblem(rng: &rng)
            switch p.op {
            case .plus: XCTAssertLessThanOrEqual(p.answer, 24)
            case .minus: XCTAssertLessThanOrEqual(p.right, 9)
            case .times: XCTAssertTrue(p.left <= 5 && p.right <= 5, p.question)
            }
            XCTAssertEqual(p.options.filter { $0 == p.answer }.count, 1)
            XCTAssertEqual(Set(p.options).count, Reflex.optionCount)
        }
    }

    // MARK: - Helpers

    /// A random action: mostly plausible for some micro-game, sometimes absurd.
    private func randomAction(_ rng: inout GameRNG, _ sim: Sim) -> Reflex.Action {
        switch rng.int(in: 0...11) {
        case 0: return .ready
        case 1: return .tap
        case 2: return .choose(rng.int(in: -2...27))
        case 3: return .choose([Int.min, Int.max, -1, 4, 24, 25][rng.int(in: 0...5)])
        case 4: return .tapProgress(rng.int(in: -3...(Reflex.maxFrenzyTaps + 3)))
        case 5: return .tapProgress([Int.min, Int.max, 0][rng.int(in: 0...2)])
        case 6: return .sequence((0..<rng.int(in: 0...8)).map { _ in rng.int(in: -1...4) })
        case 7: return .sequence([Int.min, Int.max, 0])
        default:
            if case let .simon(sequence) = sim.state.spec, rng.int(in: 0...2) == 0 {
                return .sequence(Array(sequence.prefix(rng.int(in: 1...sequence.count))))
            }
            if rng.int(in: 0...3) == 0, let wrong = wrongAction(sim) { return wrong }
            return correctAction(sim) ?? .tapProgress(rng.int(in: 1...60))
        }
    }

    private func randomElapsed(_ rng: inout GameRNG) -> TimeInterval {
        let choices: [TimeInterval] = [0, -1, .nan, .infinity, -.infinity, 0.01, 0.5, 1, 2.5, 3, 5, 8, 1e9]
        return choices[rng.int(in: 0...(choices.count - 1))]
    }

    /// Moves a fresh match (first round = the game under test) to a stage of its first round.
    private func move(_ sim: inout Sim, to stage: String) throws {
        guard stage != "intro" else { return }
        try sim.fireScheduledTick()                                      // → play (red light / Simon show)
        guard stage != "play" else { return }
        if !sim.state.isLive { try sim.fireScheduledTick() }
        guard stage != "live" else { return }
        let others = sim.ids.filter { $0 != sim[1] }
        for p in others { try sim.send(correctAction(sim) ?? .tapProgress(20), as: p) }
        guard stage != "answered" else { return }
        if sim.state.phase == .play { try sim.fireScheduledTick() }      // → results
        XCTAssertEqual(sim.state.phase, .results)
    }

    /// Everything that must hold after any input.
    private func checkInvariants(_ sim: Sim, lastStage: inout Int, context: String,
                                 file: StaticString = #filePath, line: UInt = #line) throws {
        let state = sim.state
        let view = sim.publicView()
        let data = try GameCoding.encode(view)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertLessThan(data.count, 2_500, context, file: file, line: line)
        XCTAssertGreaterThanOrEqual(view.stage, lastStage, context, file: file, line: line)
        lastStage = view.stage
        XCTAssertEqual(sim.isOver, state.phase == .finished, context, file: file, line: line)
        if !sim.isOver { XCTAssertNotNil(sim.scheduledTick, "stalled: \(context)", file: file, line: line) }
        XCTAssertEqual(view.scoreboard.map(\.player), state.active, context, file: file, line: line)
        XCTAssertTrue(view.scoreboard.allSatisfy { $0.points >= 0 }, context, file: file, line: line)
        XCTAssertTrue(view.results.allSatisfy { state.active.contains($0.player) }, context, file: file, line: line)
        if let d = view.phaseDuration { XCTAssertTrue(d.isFinite && d > 0, context, file: file, line: line) }
        for later in state.plan.dropFirst(state.roundIndex + 1) {
            XCTAssertFalse(text.contains("\"\(later.rawValue)\""), "leaks a later round: \(context)", file: file, line: line)
        }
        switch view.phase {
        case .intro:
            XCTAssertNil(view.challenge, context, file: file, line: line)
            XCTAssertTrue(view.results.isEmpty, context, file: file, line: line)
        case .play:
            XCTAssertNotNil(view.challenge, context, file: file, line: line)
            XCTAssertTrue(view.results.isEmpty, context, file: file, line: line)
            if case let .quickMath(_, _, answer)? = view.challenge { XCTAssertNil(answer, context, file: file, line: line) }
            if case let .greenLight(wait) = state.spec, !state.isLive {
                XCTAssertNil(view.phaseDuration, context, file: file, line: line)
                XCTAssertFalse(text.contains("\(wait)"), "red-light wait leaked: \(context)", file: file, line: line)
            }
            let places = state.active.compactMap { id -> Int? in
                if case let .answered(place) = sim.privateView(for: id).status { return place }
                return nil
            }
            XCTAssertEqual(places.sorted(), (0..<places.count).map { $0 + 1 }, "places are 1…n: \(context)",
                           file: file, line: line)
        case .results:
            XCTAssertEqual(view.results.map(\.player).sorted(), state.active.sorted(), context, file: file, line: line)
        case .finished:
            XCTAssertNil(view.phaseDuration, context, file: file, line: line)
        }
        for id in sim.ids {
            let mine = sim.privateView(for: id)
            guard state.active.contains(id) else {
                XCTAssertEqual(mine, Reflex.PrivateView(status: .waiting, taps: 0), context, file: file, line: line)
                continue
            }
            XCTAssertEqual(mine.taps, state.taps[id] ?? 0, context, file: file, line: line)
            if view.phase == .play {
                let mark = view.scoreboard.first { $0.player == id }?.mark
                switch mine.status {
                case .waiting: XCTAssertNil(mark, context, file: file, line: line)
                case .answered: XCTAssertEqual(mark, .answered, context, file: file, line: line)
                case .out: XCTAssertEqual(mark, .out, context, file: file, line: line)
                }
            }
        }
    }

    private func checkResult(_ result: GameResult, _ sim: Sim, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(Set(result.standings.map(\.playerID)), Set(sim.state.active), file: file, line: line)
        for s in result.standings {
            let better = result.standings.filter { ($0.score ?? 0) > (s.score ?? 0) }.count
            XCTAssertEqual(s.rank, better + 1, "ties share a rank", file: file, line: line)
            XCTAssertEqual(s.score, sim.state.scores[s.playerID], file: file, line: line)
        }
        XCTAssertFalse(result.headline.isEmpty, file: file, line: line)
    }
}
