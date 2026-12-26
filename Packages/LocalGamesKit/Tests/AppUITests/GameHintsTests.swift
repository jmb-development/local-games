import XCTest
@testable import AppUI

/// The first-time hints' sequencer (`HintSequence`, `GameHints`) and the catalog's copy rules.
@MainActor
final class GameHintsTests: XCTestCase {
    private func steps(_ ids: [String], trigger: GameHint.Trigger = .immediate) -> [GameHint] {
        ids.map { GameHint($0, "Do \($0).", trigger: trigger) }
    }

    // MARK: One at a time, in order, then done

    func testShowsOneHintAtATimeAndAdvancesOnCompletion() async {
        var seq = HintSequence(steps: steps(["a", "b", "c"]), isActive: true)
        var seen: [String] = []
        while let hint = seq.current {
            seen.append(hint.id)
            seq.complete(hint.id)
        }
        XCTAssertEqual(seen, ["a", "b", "c"], "each hint once, in list order")
        XCTAssertTrue(seq.isFinished)
        XCTAssertNil(seq.current)
    }

    func testTimingOutEndsTheHintAndTheNextComes() async {
        var seq = HintSequence(steps: steps(["a", "b"]), isActive: true)
        seq.timeOut("a")
        XCTAssertEqual(seq.current?.id, "b")
        seq.timeOut("b")
        XCTAssertNil(seq.current)
        XCTAssertTrue(seq.isFinished)
    }

    func testALateTimeOutCannotEndTheNextHint() async {
        var seq = HintSequence(steps: steps(["a", "b"]), isActive: true)
        seq.complete("a")
        seq.timeOut("a")   // the timer for "a" fires after the player did it
        XCTAssertEqual(seq.current?.id, "b")
    }

    func testTimeOnScreenAddsUpAcrossInterruptions() async {
        let hint = GameHint("a", "Do a.", timeout: 4)
        var seq = HintSequence(steps: [hint, GameHint("b", "Do b.")], isActive: true)
        seq.noteShown("a", seconds: hint.timeout / 2)
        XCTAssertEqual(seq.current?.id, "a", "half its time: still to come back")
        XCTAssertLessThan(seq.remaining("a"), hint.timeout)
        seq.noteShown("a", seconds: hint.timeout / 2)
        XCTAssertEqual(seq.current?.id, "b", "its time used up: done with")
    }

    func testSomethingDoneAheadOfItsHintIsNeverShown() async {
        var seq = HintSequence(steps: steps(["steer", "boost"]), isActive: true)
        seq.complete("boost")
        seq.complete("steer")
        XCTAssertNil(seq.current)
        XCTAssertTrue(seq.isFinished)
    }

    func testUnknownIdsChangeNothing() async {
        var seq = HintSequence(steps: steps(["a"]), isActive: true)
        let before = seq
        seq.complete("nope")
        seq.cue("nope")
        seq.timeOut("nope")
        XCTAssertEqual(seq, before)
    }

    // MARK: Cues

    func testACuedHintWaitsForItsMoment() async {
        var seq = HintSequence(steps: steps(["flip"], trigger: .onCue), isActive: true)
        XCTAssertNil(seq.current, "not my turn yet")
        seq.cue("flip")
        XCTAssertEqual(seq.current?.id, "flip")
    }

    func testAHintWaitingForItsCueDoesNotHoldUpALaterOne() async {
        var seq = HintSequence(steps: steps(["draw", "guess"], trigger: .onCue), isActive: true)
        seq.cue("guess")
        XCTAssertEqual(seq.current?.id, "guess", "a guesser isn't stuck behind the drawer's hint")
    }

    func testTheHintShowingStaysWhenAnEarlierOneIsCued() async {
        var seq = HintSequence(steps: steps(["draw", "guess"], trigger: .onCue), isActive: true)
        seq.cue("guess")
        seq.cue("draw")
        XCTAssertEqual(seq.current?.id, "guess", "never swapped mid-read")
        seq.complete("guess")
        XCTAssertEqual(seq.current?.id, "draw")
    }

    func testAHintWhoseMomentPassesStepsDownAndComesBack() async {
        var seq = HintSequence(steps: steps(["move"], trigger: .onCue), isActive: true)
        seq.cue("move")
        seq.cue("move", false)   // the turn passed before they moved
        XCTAssertNil(seq.current)
        XCTAssertFalse(seq.isFinished)
        seq.cue("move")
        XCTAssertEqual(seq.current?.id, "move")
    }

    // MARK: Played before, and showing again

    func testNothingShowsWhenTheGameWasPlayedBefore() async {
        let hints = GameHints(steps: steps(["a", "b"]), firstMatch: false)
        hints.cue("a")
        XCTAssertNil(hints.current)
        XCTAssertTrue(hints.sequence.isFinished)
        XCTAssertTrue(hints.hasHints, "they can still be asked for again")
    }

    func testFirstMatchShowsTheFirstHint() async {
        let hints = GameHints(steps: steps(["a", "b"]), firstMatch: true)
        XCTAssertEqual(hints.current?.id, "a")
    }

    func testAGameKeepsItsRoomForHintsAllMatch() async {
        let hints = GameHints(steps: steps(["a"]), firstMatch: true)
        hints.complete("a")
        XCTAssertNil(hints.current)
        XCTAssertTrue(hints.isOn, "nothing moves as the last hint goes")
        let later = GameHints(steps: steps(["a"]), firstMatch: false)
        XCTAssertFalse(later.isOn, "and no room is lost in later matches")
        later.restart()
        XCTAssertTrue(later.isOn)
        XCTAssertFalse(GameHints(lesson: LessonCatalog.steps(for: "memory-match")).isOn)
    }

    func testShowHintsAgainStartsOverEvenAfterPlayingBefore() async {
        let hints = GameHints(steps: steps(["a", "b"]), firstMatch: false)
        hints.restart()
        XCTAssertEqual(hints.current?.id, "a")
        hints.complete("a")
        hints.complete("b")
        XCTAssertNil(hints.current)
        hints.restart()
        XCTAssertEqual(hints.current?.id, "a", "and again")
    }

    func testAGameWithoutHintsHasNothingToShowAgain() async {
        let hints = GameHints(gameID: "no-such-game", firstMatch: true)
        XCTAssertFalse(hints.hasHints)
        hints.restart()
        XCTAssertNil(hints.current)
    }

    // MARK: The catalog's copy

    func testCatalogCopyIsShortPlainAndWellFormed() async {
        XCTAssertFalse(GameHintCatalog.gameIDs.isEmpty)
        for game in GameHintCatalog.gameIDs {
            let hints = GameHintCatalog.steps(for: game)
            XCTAssertFalse(hints.isEmpty, game)
            XCTAssertEqual(Set(hints.map(\.id)).count, hints.count, "\(game): ids are unique")
            for hint in hints {
                let where_ = "\(game).\(hint.id)"
                XCTAssertFalse(hint.text.isEmpty, where_)
                XCTAssertFalse(hint.text.contains("!"), "\(where_): no exclamation marks")
                XCTAssertFalse(hint.text.unicodeScalars.contains { $0.properties.isEmojiPresentation }, "\(where_): no emoji")
                // One short line or two on a phone held sideways: a hint is read at a glance mid-play.
                XCTAssertLessThanOrEqual(hint.text.count, 70, "\(where_): too long to read at a glance")
                XCTAssertGreaterThan(hint.timeout, 0, where_)
            }
        }
    }
}
