import XCTest
import GameCore
@testable import AppUI

/// Learn's step sequencer (`LessonSequence`, `GameHints(lesson:)`) and the lesson flag a match is started with.
@MainActor
final class LessonTests: XCTestCase {
    private let steps = [
        LessonStep("steer", "Steer", "Hold a side."),
        LessonStep("about", "Items", "Boxes give items.", advance: .next),
        LessonStep("race", "Race", "Beat them.", computersJoin: true),
        LessonStep("finish", "Finish", "Cross the line."),
    ]

    func testEachStepWaitsUntilDoneThenMovesOnAfterTheBeat() async {
        var lesson = LessonSequence(steps: steps)
        XCTAssertEqual(lesson.current?.id, "steer")
        lesson.advance()
        XCTAssertEqual(lesson.current?.id, "steer", "a step to do doesn't move on until it is done")
        lesson.complete("steer")
        XCTAssertTrue(lesson.currentDone)
        XCTAssertEqual(lesson.current?.id, "steer", "a done step stays up, ticked, until the beat is over")
        lesson.advance()
        XCTAssertEqual(lesson.current?.id, "about")
        XCTAssertFalse(lesson.currentDone)
    }

    func testOnlyTheStepShowingCounts() async {
        var lesson = LessonSequence(steps: steps)
        lesson.complete("race")
        lesson.complete("finish")
        lesson.advance()
        XCTAssertEqual(lesson.current?.id, "steer", "doing a later thing early doesn't count for it")
        lesson.complete("steer")
        lesson.advance()
        lesson.advance()
        lesson.complete("race")
        lesson.advance()
        XCTAssertEqual(lesson.current?.id, "finish", "the later step has to be done again once it is showing")
    }

    func testTheNextStepDoneDuringTheTickedBeatComesUpDone() async {
        let quick = [LessonStep("pick", "Pick", "Tap a card."), LessonStep("flip", "Flip", "Tap another.")]
        var lesson = LessonSequence(steps: quick)
        lesson.complete("pick")
        lesson.complete("flip")
        lesson.advance()
        XCTAssertEqual(lesson.current?.id, "flip")
        XCTAssertTrue(lesson.currentDone, "done during the beat, so it is ticked at once")

        var notTicked = LessonSequence(steps: quick)
        notTicked.complete("flip")
        notTicked.complete("pick")
        notTicked.advance()
        XCTAssertFalse(notTicked.currentDone, "before the step showing was done, a later report still doesn't count")
    }

    func testStepsLeftOutDontShowOrCount() async {
        var lesson = LessonSequence(steps: steps)
        lesson.leaveOut(["about"])
        XCTAssertEqual(lesson.steps.count, 3, "the count only counts what this player will see")
        lesson.complete("steer")
        lesson.advance()
        XCTAssertEqual(lesson.current?.id, "race")

        var showing = LessonSequence(steps: steps)
        showing.leaveOut(["steer"])
        XCTAssertEqual(showing.current?.id, "about", "a step showing that doesn't apply gives way to the next")
        showing.advance()
        showing.leaveOut(["about"])
        XCTAssertEqual(showing.steps.map(\.id), ["about", "race", "finish"], "a step already behind stays counted")
    }

    func testAStepThatExplainsMovesOnWithNext() async {
        var lesson = LessonSequence(steps: steps)
        lesson.complete("steer")
        lesson.advance()
        XCTAssertEqual(lesson.current?.advance, .next)
        lesson.advance()
        XCTAssertEqual(lesson.current?.id, "race")
    }

    func testComputersPlayFromTheirStepOnAndAfterTheEnd() async {
        var lesson = LessonSequence(steps: steps)
        XCTAssertFalse(lesson.computersPlay)
        lesson.complete("steer"); lesson.advance()
        lesson.advance()
        XCTAssertTrue(lesson.computersPlay, "the step that brings them in")
        lesson.complete("race"); lesson.advance()
        XCTAssertTrue(lesson.computersPlay, "and every step after it")

        var skipped = LessonSequence(steps: steps)
        skipped.skip()
        XCTAssertTrue(skipped.isFinished)
        XCTAssertTrue(skipped.skipped)
        XCTAssertTrue(skipped.computersPlay, "skipping lets them play")
    }

    func testLessonModeKeepsHintsOffAndRoutesReports() async {
        let hints = GameHints(lesson: steps)
        XCTAssertNil(hints.current, "no first-time hints during a lesson")
        XCTAssertTrue(hints.isLesson)
        hints.complete("steer")
        XCTAssertEqual(hints.lesson?.currentDone, true)
        hints.advanceLesson()
        XCTAssertEqual(hints.lessonStep?.id, "about")
        hints.skipLesson()
        XCTAssertFalse(hints.isLesson, "over once skipped")
    }

    func testTheLessonFlagSurvivesSettingsResolution() async {
        let settings = [GameSetting(id: "speed", title: "Speed",
                                    choices: [.init(id: "slow", title: "Slow", detail: ""),
                                              .init(id: "fast", title: "Fast", detail: "")],
                                    defaultChoice: "slow")]
        XCTAssertFalse(GameSetting.isLesson(GameSetting.resolve(["speed": "fast"], for: settings)))
        let lesson = GameSetting.resolve(GameSetting.withLesson(["speed": "fast"]), for: settings)
        XCTAssertTrue(GameSetting.isLesson(lesson))
        XCTAssertEqual(lesson["speed"], "fast")
        XCTAssertFalse(GameSetting.isLesson(GameSetting.resolve(["lesson": "yes please"], for: settings)),
                       "only the flag's own value counts")
    }
}
