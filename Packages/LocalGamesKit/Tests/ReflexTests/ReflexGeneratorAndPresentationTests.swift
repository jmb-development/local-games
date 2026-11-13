import XCTest
import GameCore
@testable import Reflex

final class ReflexGeneratorTests: XCTestCase {
    func testPlanIsFiveDifferentGamesAndCoversAllSix() {
        var seen = Set<Reflex.MicroGame>()
        for seed in UInt64(0)..<200 {
            var rng = GameRNG(seed: seed)
            let plan = Reflex.makePlan(rng: &rng)
            XCTAssertEqual(plan.count, Reflex.roundCount)
            XCTAssertEqual(Set(plan).count, plan.count)
            seen.formUnion(plan)
        }
        XCTAssertEqual(seen, Set(Reflex.MicroGame.allCases))
    }

    func testOddOneOutHasExactlyOneOddCell() {
        var rng = GameRNG(seed: 1)
        for _ in 0..<500 {
            let grid = Reflex.makeOddOneOut(rng: &rng)
            XCTAssertNotEqual(grid.odd, grid.common)
            XCTAssertTrue((0..<Reflex.gridCellCount).contains(grid.oddIndex))
            let cells = grid.cells
            XCTAssertEqual(cells.count, 25)
            XCTAssertEqual(cells.indices.filter { cells[$0] != grid.common }, [grid.oddIndex])
        }
        for (a, b) in Reflex.lookAlikes { XCTAssertNotEqual(a, b) }
    }

    func testQuickMathHasExactlyOneCorrectOption() {
        var rng = GameRNG(seed: 2)
        var ops = Set<Reflex.MathOperator>()
        for _ in 0..<1_000 {
            let p = Reflex.makeMathProblem(rng: &rng)
            ops.insert(p.op)
            XCTAssertEqual(p.options.count, Reflex.optionCount)
            XCTAssertEqual(Set(p.options).count, p.options.count, "distinct options")
            XCTAssertEqual(p.options.filter { $0 == p.answer }.count, 1, p.question)
            XCTAssertNotNil(p.correctIndex)
            XCTAssertTrue(p.options.allSatisfy { $0 >= 0 }, "no negative answers for kids")
            XCTAssertGreaterThanOrEqual(p.answer, 1)
            XCTAssertLessThanOrEqual(p.answer, 81)
        }
        XCTAssertEqual(ops, Set(Reflex.MathOperator.allCases))
        XCTAssertEqual(Reflex.MathProblem(left: 7, op: .plus, right: 5, options: [12, 11, 13, 2]).question, "7 + 5")
        XCTAssertEqual(Reflex.MathProblem(left: 9, op: .minus, right: 4, options: [5]).answer, 5)
        XCTAssertEqual(Reflex.MathProblem(left: 3, op: .times, right: 6, options: [18]).question, "3 × 6")
    }

    func testColourWordInkDiffersFromTheWordAndIsAnOption() {
        var rng = GameRNG(seed: 3)
        for _ in 0..<500 {
            let card = Reflex.makeColourWord(rng: &rng)
            XCTAssertNotEqual(card.word, card.ink)
            XCTAssertEqual(card.options.count, Reflex.optionCount)
            XCTAssertEqual(Set(card.options).count, card.options.count)
            XCTAssertEqual(card.options.filter { $0 == card.ink }.count, 1)
            XCTAssertTrue(card.options.contains(card.word), "the word's colour is the trap option")
            XCTAssertTrue(card.options.allSatisfy(Reflex.colourWordPalette.contains))
        }
    }

    func testSimonSequenceLength() {
        var rng = GameRNG(seed: 4)
        var lengths = Set<Int>()
        for _ in 0..<500 {
            let s = Reflex.makeSimonSequence(rng: &rng)
            lengths.insert(s.count)
            XCTAssertTrue(Reflex.simonLength.contains(s.count))
            XCTAssertTrue(s.allSatisfy { (0..<Reflex.simonPadCount).contains($0) })
            for i in s.indices.dropFirst(2) {
                XCTAssertFalse(s[i] == s[i - 1] && s[i] == s[i - 2], "no triple repeats: \(s)")
            }
        }
        XCTAssertEqual(lengths, [4, 5, 6])
    }

    func testGreenLightWaitRange() {
        var rng = GameRNG(seed: 5)
        var seen = Set<Double>()
        for _ in 0..<1_000 {
            let w = Reflex.makeGreenLightWait(rng: &rng)
            XCTAssertTrue(Reflex.greenLightWait.contains(w), "\(w)")
            seen.insert(w)
        }
        XCTAssertTrue(seen.contains(1.5) && seen.contains(5.0))
    }

    func testSameSeedSameMatch() throws {
        let a = Reflex.initialState(players: .sample(4), seed: 99)
        let b = Reflex.initialState(players: .sample(4), seed: 99)
        XCTAssertEqual(a.plan, b.plan)
        XCTAssertEqual(a.spec, b.spec)
        XCTAssertEqual(a.rng, b.rng)
    }
}

final class ReflexPresentationTests: XCTestCase {
    func testTapBatcherSendsAtMostEveryInterval() {
        var b = TapBatcher()
        XCTAssertEqual(b.tap(at: 10.0), 1, "the first tap goes straight out")
        XCTAssertNil(b.tap(at: 10.1))
        XCTAssertNil(b.tap(at: 10.2))
        XCTAssertTrue(b.hasUnsent)
        XCTAssertNil(b.flushIfDue(at: 10.25))
        XCTAssertEqual(b.flushIfDue(at: 10.3), 3)
        XCTAssertFalse(b.hasUnsent)
        XCTAssertNil(b.flushIfDue(at: 11), "nothing new to send")
        XCTAssertEqual(b.tap(at: 11), 4)
        XCTAssertEqual(b.count, 4)
        XCTAssertEqual(b.sentCount, 4)
    }

    func testSimonScheduleLightsEachStepInTurn() {
        let seq = [2, 0, 0, 3]
        XCTAssertNil(SimonSchedule.litPad(at: 0, sequence: seq), "lead-in")
        for (i, pad) in seq.enumerated() {
            let start = Reflex.simonLeadIn + Double(i) * Reflex.simonStep
            XCTAssertEqual(SimonSchedule.litPad(at: start + 0.01, sequence: seq), pad)
            XCTAssertEqual(SimonSchedule.litStep(at: start + Reflex.simonFlash - 0.01, count: seq.count), i)
            XCTAssertNil(SimonSchedule.litPad(at: start + Reflex.simonFlash + 0.01, sequence: seq), "gap after step \(i)")
        }
        let end = Reflex.simonLeadIn + Double(seq.count) * Reflex.simonStep
        XCTAssertNil(SimonSchedule.litPad(at: end + 0.01, sequence: seq))
        XCTAssertGreaterThanOrEqual(Reflex.simonWatchSeconds(count: seq.count), end)
        XCTAssertNil(SimonSchedule.litPad(at: -1, sequence: seq))
    }

    func testTimeTextAndPoints() {
        XCTAssertEqual(Reflex.timeText(0.4), "0.40 s")
        XCTAssertEqual(Reflex.timeText(0.057), "0.06 s")
        XCTAssertEqual(Reflex.timeText(12.346), "12.35 s")
        XCTAssertEqual(Reflex.timeText(-3), "0.00 s")
        XCTAssertEqual((0...5).map(Reflex.points(forPlace:)), [0, 3, 2, 1, 0, 0])
        XCTAssertEqual(Reflex.listText(["Ava"]), "Ava")
        XCTAssertEqual(Reflex.listText(["Ava", "Ben", "Cleo"]), "Ava, Ben and Cleo")
    }

    func testBannerTellsYouWhatToDo() {
        var view = Reflex.publicView(Reflex.initialState(players: .sample(2), seed: 1))
        XCTAssertEqual(ReflexText.banner(view, status: .waiting).canAct, false)
        XCTAssertEqual(ReflexText.banner(view, status: .waiting).text, "Read the rules, starting soon")
        XCTAssertFalse(ReflexText.banner(view, status: .waiting).text.contains(view.game.title), "the card names the game")
        view.phase = .play
        view.game = .greenLight
        view.isLive = false
        XCTAssertEqual(ReflexText.banner(view, status: .waiting).text, "Wait for green")
        XCTAssertFalse(ReflexText.banner(view, status: .waiting).canAct)
        view.isLive = true
        XCTAssertEqual(ReflexText.banner(view, status: .waiting).text, "Go, tap now")
        XCTAssertTrue(ReflexText.banner(view, status: .waiting).canAct)
        XCTAssertEqual(ReflexText.banner(view, status: .answered(place: 2)).text, "You were 2nd")
        XCTAssertEqual(ReflexText.banner(view, status: .out).text, "Too early, you're out this round")
        view.phase = .results
        view.round = 5
        XCTAssertEqual(ReflexText.banner(view, status: .waiting).text, "Final results")
    }

    func testBadgesRankingAndReveal() {
        let lines = [Reflex.ScoreLine(player: PlayerID("a"), points: 1, mark: .answered),
                     Reflex.ScoreLine(player: PlayerID("b"), points: 5, mark: .out),
                     Reflex.ScoreLine(player: PlayerID("c"), points: 1, mark: nil)]
        XCTAssertEqual(lines.map { ReflexText.badge($0).text }, ["1 pt", "5 pts", "1 pt"])
        XCTAssertEqual(lines.map { ReflexText.badge($0).symbol }, ["checkmark", "xmark", nil])
        XCTAssertEqual(lines.map { ReflexText.badge($0).spoken }, ["answered, 1 point", "out, 5 points", "1 point"])
        let ranked = ReflexText.ranked(lines)
        XCTAssertEqual(ranked.map(\.rank), [1, 2, 2])
        XCTAssertEqual(ranked.map(\.line.player.rawValue), ["b", "a", "c"])
        XCTAssertEqual(ReflexText.reveal(.quickMath(question: "7 + 5", options: [11, 12], answerIndex: 1)), "7 + 5 = 12")
        XCTAssertEqual(ReflexText.reveal(.colourWord(.init(word: 0, ink: 1, options: [0, 1, 2, 3]))), "The ink was Blue")
        XCTAssertEqual(ReflexText.reveal(.oddOneOut(.init(common: "star.fill", odd: "star.leadinghalf.filled", oddIndex: 3))), "The odd one was the half star")
        XCTAssertNil(ReflexText.reveal(nil))
        XCTAssertEqual(ReflexText.colourName(3), "Yellow")
    }

    func testOutcomeShowsMyTimeAndHowEarly() {
        XCTAssertNil(ReflexText.outcome(.waiting, game: .quickMath, reaction: 0.4, earlyBy: nil))
        XCTAssertEqual(ReflexText.outcome(.answered(place: 1), game: .quickMath, reaction: 0.84, earlyBy: nil), "1st · 0.84 s")
        XCTAssertEqual(ReflexText.outcome(.answered(place: 3), game: .simon, reaction: nil, earlyBy: nil), "3rd")
        XCTAssertEqual(ReflexText.outcome(.answered(place: 2), game: .tapFrenzy, reaction: 1, earlyBy: nil), "2nd")
        XCTAssertEqual(ReflexText.outcome(.out, game: .greenLight, reaction: nil, earlyBy: 0.42), "Too early by 0.42 s")
        XCTAssertEqual(ReflexText.outcome(.out, game: .greenLight, reaction: nil, earlyBy: nil), "Too early")
        XCTAssertEqual(ReflexText.outcome(.out, game: .oddOneOut, reaction: nil, earlyBy: 0.3), "Out this round")
    }

    private func line(_ id: String, _ place: Int?, _ detail: String, time: Double? = nil, taps: Int? = nil) -> Reflex.ResultLine {
        Reflex.ResultLine(player: PlayerID(id), place: place, points: place.map(Reflex.points(forPlace:)) ?? 0,
                          detail: detail, time: time, taps: taps)
    }

    func testPhotoFinishPlacesTokensAlongTheRuler() throws {
        let results = [line("a", 1, "0.25 s", time: 0.25), line("b", 2, "0.30 s", time: 0.30),
                       line("c", 3, "0.45 s", time: 0.45), line("d", nil, "Too early")]
        let finish = try XCTUnwrap(ReflexText.photoFinish(results, game: .greenLight))
        XCTAssertEqual(finish.scaleEnd, 0.6, accuracy: 1e-9, "a little past the slowest, to the next 0.1 s")
        XCTAssertEqual(finish.marks.map(\.player.rawValue), ["a", "b", "c"], "only placed players run")
        XCTAssertEqual(finish.marks.map(\.position), [0.25 / 0.6, 0.30 / 0.6, 0.45 / 0.6])
        XCTAssertEqual(finish.marks.map(\.gap), [nil, "+0.05 s", "+0.20 s"])
        XCTAssertEqual(ReflexText.rulerTicks(scaleEnd: finish.scaleEnd, game: .greenLight),
                       [0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6])
        XCTAssertEqual(ReflexText.tickLabel(0.5, game: .greenLight), "0.5 s")
        XCTAssertEqual(ReflexText.tickLabel(2, game: .greenLight), "2 s")
        XCTAssertEqual(ReflexText.tickLabel(0.25, game: .greenLight), "0.25 s")

        // An older host sends no `time`: the number is read back from the detail.
        let old = [line("a", 1, "0.42 s"), line("b", 2, "1.10 s")]
        XCTAssertEqual(ReflexText.photoFinish(old, game: .quickMath)?.marks.map(\.value), [0.42, 1.10])
        XCTAssertNil(ReflexText.photoFinish([line("a", nil, "Too slow")], game: .quickMath), "nobody placed")
    }

    func testPhotoFinishForTapFrenzyCountsTaps() throws {
        let results = [line("a", 1, "30 taps", taps: 30), line("b", 2, "18 taps", taps: 18), line("c", nil, "No taps")]
        let finish = try XCTUnwrap(ReflexText.photoFinish(results, game: .tapFrenzy))
        XCTAssertEqual(finish.scaleEnd, 35)
        XCTAssertEqual(finish.marks.map(\.gap), [nil, "12 fewer taps"])
        XCTAssertEqual(finish.marks.map(\.value), [30, 18])
        XCTAssertEqual(ReflexText.rulerTicks(scaleEnd: 35, game: .tapFrenzy), [0, 10, 20, 30])
        XCTAssertEqual(ReflexText.photoFinish([line("a", 1, "7 taps")], game: .tapFrenzy)?.marks.first?.value, 7,
                       "an older host's count is read back from the detail")
    }

    func testGapLinesSayHowFarApartPlayersWere() {
        let names: (PlayerID) -> String = { ["a": "Ava", "b": "Ben", "c": "Cleo"][$0.rawValue] ?? "?" }
        let close = [line("a", 1, "0.25 s", time: 0.25), line("b", 2, "0.30 s", time: 0.30),
                     line("c", 3, "0.80 s", time: 0.80)]
        XCTAssertEqual(ReflexText.gapLines(close, game: .greenLight, name: names),
                       ["Ava beat Ben by 0.05 s, less than a blink", "Cleo took 3.2 times as long as Ava"])
        let two = [line("a", 1, "0.30 s", time: 0.30), line("b", 2, "0.90 s", time: 0.90)]
        XCTAssertEqual(ReflexText.gapLines(two, game: .quickMath, name: names),
                       ["Ava beat Ben by 0.60 s", "Ben took 3 times as long"])
        let tie = [line("a", 1, "0.30 s", time: 0.30), line("b", 2, "0.30 s", time: 0.30)]
        XCTAssertEqual(ReflexText.gapLines(tie, game: .colourWord, name: names), ["Ava and Ben tied at 0.30 s"])
        let taps = [line("a", 1, "30 taps", taps: 30), line("b", 2, "14 taps", taps: 14)]
        XCTAssertEqual(ReflexText.gapLines(taps, game: .tapFrenzy, name: names),
                       ["Ava beat Ben by 16 taps", "That's 2.1 times as many taps"])
        XCTAssertEqual(ReflexText.gapLines([line("a", 1, "0.30 s", time: 0.3)], game: .simon, name: names), [])
        XCTAssertEqual(ReflexText.timesText(2.04), "twice")
    }
}
