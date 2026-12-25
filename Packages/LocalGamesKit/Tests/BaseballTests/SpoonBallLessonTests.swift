import XCTest
import GameCore
import AppUI
@testable import Baseball

/// Learn (`SpoonBallLesson`): in a lesson match the host keeps the match in the situation the lesson step needs,
/// waits for the player with no pitch clock, and never ends the game while the lesson runs; in any other match
/// nothing of it happens.
final class SpoonBallLessonTests: XCTestCase {
    typealias B = Baseball
    typealias Drill = SpoonBallLesson.Drill

    override func tearDown() {
        SpoonBallLesson.drill = nil
        super.tearDown()
    }

    /// A Learn match on this phone: the person (seat 0) and one computer.
    private func lessonMatch(seed: UInt64 = 5) -> (state: B.State, me: PlayerID, bot: PlayerID) {
        var players = [PlayerInfo].sample(2)
        players[1].isBot = true
        let state = B.initialState(players: players, seed: seed, settings: GameSetting.withLesson([:]))
        return (state, players[0].id, players[1].id)
    }

    private func tick(_ state: inout B.State, _ count: Int = 1) throws {
        for _ in 0..<count { _ = try B.reduce(&state, .tick(elapsed: B.dt)) }
    }

    /// Ticks until `done` holds (or `limit` steps); fails if it never does.
    private func tick(_ state: inout B.State, until done: (B.State) -> Bool, limit: Int = 3000,
                      _ what: String, file: StaticString = #filePath, line: UInt = #line) throws {
        var steps = 0
        while !done(state), steps < limit { try tick(&state); steps += 1 }
        XCTAssertTrue(done(state), "never: \(what)", file: file, line: line)
    }

    private func pitch(_ state: inout B.State, from pitcher: PlayerID) throws {
        _ = try B.reduce(&state, .action(.pitch(.init(kind: .simmer, x: 0, y: 0, accuracy: 1)), from: pitcher))
    }

    func testOnlyALessonMatchIsOne() {
        var players = [PlayerInfo].sample(2)
        players[1].isBot = true
        XCTAssertEqual(lessonMatch().state.lesson, true)
        XCTAssertNil(B.initialState(players: players, seed: 5, settings: [:]).lesson)
        XCTAssertNil(B.initialState(players: players, seed: 5).lesson)
    }

    /// An ordinary match ignores a drill left on the desk: its pitch clock still runs out.
    func testAnOrdinaryMatchIgnoresTheDesk() throws {
        var players = [PlayerInfo].sample(2)
        players[1].isBot = true
        var state = B.initialState(players: players, seed: 5, settings: [:])
        SpoonBallLesson.drill = .field
        let before = state.pitchNumber
        try tick(&state, Int(B.aimGameSeconds * B.stepRate) + 2)
        XCTAssertEqual(state.phase, .pitch, "the pitch was thrown for the pitcher who ran out of time")
        XCTAssertEqual(state.pitchNumber, before + 1)
        XCTAssertNil(state.lessonDrill)
        XCTAssertNil(state.practiceBall)
    }

    /// Every lesson step has a drill, and the steps that need a situation of their own get it.
    func testEveryStepHasADrill() {
        typealias Step = LessonCatalog.SpoonBallStep
        XCTAssertNil(SpoonBallLesson.drill(forStep: nil))
        for step in LessonCatalog.baseball {
            XCTAssertNotNil(SpoonBallLesson.drill(forStep: step.id), step.id)
        }
        XCTAssertEqual(SpoonBallLesson.drill(forStep: Step.swing), .bat)
        XCTAssertEqual(SpoonBallLesson.drill(forStep: Step.run), .batInPlay)
        XCTAssertEqual(SpoonBallLesson.drill(forStep: Step.steal), .steal)
        XCTAssertEqual(SpoonBallLesson.drill(forStep: Step.throwPitch), .pitch)
        XCTAssertEqual(SpoonBallLesson.drill(forStep: Step.throwBase), .field)
        // The computer pitcher waits through the first step and comes in at the second.
        XCTAssertFalse(LessonCatalog.baseball[0].computersJoin)
        XCTAssertEqual(LessonCatalog.baseball.firstIndex(where: \.computersJoin), 1)
    }

    /// Batting: the person is up, and with the computer held back nothing is thrown for it however long they read.
    func testBattingWaitsForThePlayer() throws {
        var (state, me, _) = lessonMatch()
        SpoonBallLesson.drill = .bat
        try tick(&state, Int(B.aimSeconds * B.pace * B.stepRate) * 3)
        XCTAssertEqual(state.batter, me)
        XCTAssertEqual(state.phase, .aim)
        XCTAssertNil(state.pitch)
    }

    /// Batting when the sides have switched: the person is put back at the plate.
    func testBattingPutsThePersonBackAtThePlate() throws {
        var (state, me, bot) = lessonMatch()
        SpoonBallLesson.drill = .pitch
        try tick(&state)
        XCTAssertEqual(state.pitcher, me)
        XCTAssertEqual(state.batter, bot)
        SpoonBallLesson.drill = .bat
        try tick(&state)
        XCTAssertEqual(state.batter, me)
        XCTAssertEqual(state.pitcher, bot)
        XCTAssertEqual(state.phase, .aim)
    }

    /// Running: the next pitch goes in play whatever the batter does, here a pitch let go.
    func testTheRunDrillPutsThePitchInPlay() throws {
        var (state, me, bot) = lessonMatch()
        SpoonBallLesson.drill = .batInPlay
        try tick(&state)
        XCTAssertEqual(state.batter, me)
        try pitch(&state, from: bot)
        try tick(&state, until: { $0.phase != .pitch }, "the pitch to be over")
        XCTAssertEqual(state.call, .inPlay)
        XCTAssertNotNil(state.run, "the runners run")
    }

    /// Stealing: a runner who can steal is put on when there is none, and one already there is left alone.
    func testTheStealDrillHasARunnerWhoCanGo() throws {
        var (state, me, _) = lessonMatch()
        XCTAssertEqual(state.bases, 0)
        SpoonBallLesson.drill = .steal
        try tick(&state)
        XCTAssertEqual(state.batter, me)
        XCTAssertNotEqual(B.stealable(0b1110, bases: state.bases), 0)
        state.bases = 0b010
        state.balls = 2
        try tick(&state)
        XCTAssertEqual(state.bases, 0b010, "a runner on second can steal third: nothing reset")
        XCTAssertEqual(state.balls, 2)
    }

    /// Pitching: the person pitches to the computer, and the pitch clock never runs out on them.
    func testPitchingWaitsForThePlayer() throws {
        var (state, me, bot) = lessonMatch()
        SpoonBallLesson.drill = .pitch
        try tick(&state, Int(B.aimSeconds * B.pace * B.stepRate) * 2)
        XCTAssertEqual(state.pitcher, me)
        XCTAssertEqual(state.batter, bot)
        XCTAssertEqual(state.phase, .aim)
        XCTAssertNil(state.pitch)
        XCTAssertGreaterThan(B.publicView(state).phaseSeconds, B.aimSeconds * B.pace, "no countdown")
    }

    /// Fielding: one grounder after another comes to the person, each with a runner on first (a throw to make).
    func testFieldingSendsGrounderAfterGrounder() throws {
        var (state, me, _) = lessonMatch()
        SpoonBallLesson.drill = .field
        for round in 1...2 {
            try tick(&state, until: { $0.phase == .pitch }, "grounder \(round) thrown")
            XCTAssertEqual(state.pitcher, me)
            XCTAssertEqual(state.fieldBy, me)
            XCTAssertEqual(state.bases, 0b001, "grounder \(round): a runner on first")
            try tick(&state, until: { $0.phase == .play }, "grounder \(round) in play")
            XCTAssertEqual(state.call, .inPlay)
            XCTAssertEqual(state.chance?.by, me, "grounder \(round) is mine to field")
            XCTAssertEqual(state.chance.map { $0.hang > 0 }, false, "grounder \(round) is on the ground")
            try tick(&state, until: { $0.phase != .play }, "grounder \(round) settled")
        }
        XCTAssertFalse(state.finished)
    }

    /// While a drill is on the game never ends, however the score or the innings stand; once the lesson is over it
    /// ends as ever.
    func testTheGameDoesNotEndDuringTheLesson() throws {
        var (state, _, _) = lessonMatch()
        SpoonBallLesson.drill = .bat
        try tick(&state)
        XCTAssertEqual(state.lessonDrill, .bat)
        var late = state
        late.inning = B.innings
        late.half = 1
        late.runs = [0, 2]
        late.outs = B.outsPerHalf
        _ = B.endHalf(&late)
        XCTAssertFalse(late.finished, "last inning")
        var mercy = state
        mercy.runs = [0, B.mercyRuns + 1]
        mercy.outs = B.outsPerHalf
        _ = B.endHalf(&mercy)
        XCTAssertFalse(mercy.finished, "mercy rule")

        // The lesson is over.
        SpoonBallLesson.drill = nil
        try tick(&state)
        XCTAssertNil(state.lessonDrill)
        var over = state
        over.inning = B.innings
        over.half = 1
        over.runs = [0, 2]
        over.outs = B.outsPerHalf
        _ = B.endHalf(&over)
        XCTAssertTrue(over.finished)
    }

    /// When the lesson ends the pitch clock is back: the pitch is thrown for a pitcher who runs out of time again.
    func testAfterTheLessonThePitchClockRuns() throws {
        var (state, _, _) = lessonMatch()
        SpoonBallLesson.drill = .bat
        try tick(&state, 10)
        SpoonBallLesson.drill = nil
        try tick(&state)
        try tick(&state, until: { $0.phase == .pitch }, limit: Int(B.aimGameSeconds * B.stepRate) + 5,
                 "a pitch thrown for the waiting computer")
    }

    func testTheLessonStateRoundTrips() throws {
        var (state, _, _) = lessonMatch()
        SpoonBallLesson.drill = .steal
        try tick(&state)
        XCTAssertEqual(try GameCoding.decode(B.State.self, from: GameCoding.encode(state)), state)
    }
}
