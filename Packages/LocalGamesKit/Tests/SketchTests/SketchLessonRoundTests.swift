import XCTest
import AppUI
import GameCore
@testable import Sketch

/// Learn's pretend round of Sketch: the whole lesson can be played through, each step is reported by the thing it
/// asks for, and the others never take the player's moment away.
final class SketchLessonRoundTests: XCTestCase {
    typealias Step = LessonCatalog.SketchStep
    private let you = PlayerInfo(id: PlayerID("you"), name: "Sam", colorIndex: 2)

    private func line(_ id: Int, from: (Double, Double), to: (Double, Double)) -> Sketch.Action {
        .ink(StrokeChunk(strokeID: id, ink: .black, brush: .medium,
                         points: [SketchCanvas.quantise(x: from.0, y: from.1), SketchCanvas.quantise(x: to.0, y: to.1)],
                         ends: true))
    }

    func testEveryReportedStepIsInTheLesson() {
        let ids = Set(LessonCatalog.sketch.map(\.id))
        for id in [Step.pickWord, Step.draw, Step.undo, Step.saidIt, Step.next, Step.guess, Step.points, Step.winning] {
            XCTAssertTrue(ids.contains(id), id)
        }
    }

    func testISeatedFirstAndDrawFirst() {
        let round = SketchLessonRound(me: you)
        XCTAssertEqual(round.players.first?.id, you.id)
        XCTAssertEqual(Set(round.players.map(\.colorIndex)).count, round.players.count, "every player a colour")
        XCTAssertEqual(round.phase, .choosing)
        XCTAssertEqual(round.drawer, you.id)
        XCTAssertEqual(round.privateView.options.count, Sketch.Rules.optionCount)
    }

    func testTheWholeLessonPlaysThrough() throws {
        var round = SketchLessonRound(me: you)
        var reported: [String] = []

        // My turn: pick, draw two lines, undo one.
        reported += try round.play(.choose(0))
        XCTAssertEqual(round.phase, .drawing)
        let first = round.state.page.lastStrokeID + 1
        reported += try round.play(line(first, from: (0.2, 0.2), to: (0.8, 0.8)))
        reported += try round.play(line(first + 1, from: (0.2, 0.8), to: (0.8, 0.2)))
        reported += try round.play(.undo(strokeID: first + 1))

        // Theo's wrong guess goes in the feed and doesn't get him the word.
        round.theoGuessesWrong()
        XCTAssertFalse(round.state.solves.contains { $0.player == SketchLessonRound.theo })
        XCTAssertTrue(round.publicView.feed.contains { $0.player == SketchLessonRound.theo && $0.kind == .guess })

        // I give Mia the point; Theo then types it and the round ends.
        reported += try round.play(.award(SketchLessonRound.mia))
        XCTAssertEqual(round.phase, .drawing, "the round waits for the lesson to move on")
        round.othersGetIt()
        XCTAssertEqual(round.phase, .reveal)
        XCTAssertGreaterThan(round.publicView.scores[you.id] ?? 0, 0, "the drawer scored")

        // Next: the others are ready, so mine starts Mia's turn.
        round.othersReady()
        XCTAssertEqual(round.phase, .reveal, "the others alone don't end the reveal")
        reported += try round.play(.next)
        XCTAssertEqual(round.phase, .choosing)
        XCTAssertEqual(round.drawer, SketchLessonRound.mia)
        XCTAssertTrue(round.privateView.options.isEmpty, "Mia's words are hers")

        // Mia picks and draws; the drawing fits the page's limits.
        round.miaChooses()
        XCTAssertEqual(round.phase, .drawing)
        var chunks = 0
        while round.miaDrawsMore() { chunks += 1; XCTAssertLessThan(chunks, 500) }
        let sheet = Sketch.Sheet(round.publicView, round.privateView)
        XCTAssertEqual(sheet.strokes.count, SketchLessonRound.sunDrawing.count)
        XCTAssertNil(sheet.liveStrokeID, "every line finished")
        XCTAssertGreaterThan(round.publicView.inkLeft, 0)

        // Wrong guesses show letters, never the whole word.
        for guess in ["moon", "ball", "orange", "flower", "star", "wheel", "light", "egg"] {
            XCTAssertEqual(try round.play(.guess(guess)), [])
            XCTAssertTrue(round.publicView.pattern?.contains("_") ?? false)
        }
        XCTAssertNotEqual(round.publicView.pattern, GuessMatcher.pattern(for: SketchLessonRound.miasWord.word,
                                                                         revealed: []),
                          "wrong guesses brought some help")

        reported += try round.play(.guess(SketchLessonRound.miasWord.word))
        XCTAssertTrue(round.iHaveSolved)
        round.othersGetIt()
        XCTAssertEqual(round.phase, .reveal)

        // Mia's reveal waits for the lesson's last steps: nobody else taps Next.
        _ = try round.play(.next)
        XCTAssertEqual(round.phase, .reveal)

        let doable = LessonCatalog.sketch.filter { $0.advance == .whenDone }.map(\.id)
        for id in doable { XCTAssertTrue(reported.contains(id), "\(id) was never reported") }
        XCTAssertTrue(Set(reported).isSubset(of: Set(LessonCatalog.sketch.map(\.id))))
    }

    func testRulesStillRejectWhatAHostWould() {
        var round = SketchLessonRound(me: you)
        XCTAssertThrowsError(try round.play(.guess("cat")), "no guessing my own word")
        XCTAssertThrowsError(try round.play(.award(SketchLessonRound.mia)), "nothing to award before drawing")
    }

    func testTheOthersWaitForTheirTurn() {
        var round = SketchLessonRound(me: you)
        round.miaChooses()
        XCTAssertFalse(round.miaDrawsMore())
        round.othersGetIt()
        round.theoGuessesWrong()
        XCTAssertEqual(round.phase, .choosing)
        XCTAssertEqual(round.drawer, you.id)
    }
}
