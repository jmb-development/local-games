import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Base running after the Nov 23 evening playtest: one button for one runner at a time (the lead runner with a
/// decision), saying what a tap does now and flipping with each tap; trailing runners on auto, never passing or
/// crowding the runner ahead; and the running job (the button, Steal) on the phone of whoever isn't batting.
final class BaseballRunToggleTests: XCTestCase {
    typealias B = Baseball

    /// Two a side, my side batting: the state, the batter, and the teammate who runs the bases.
    private func sideOfTwo() -> (state: B.State, batter: PlayerID, runner: PlayerID) {
        var players = [PlayerInfo].sample(4)
        for i in players.indices { players[i].isBot = false }
        var state = B.initialState(players: players, seed: 2, chase: true, running: true, stealing: true, flight: true)
        state.half = 0
        let side = state.teams[0]
        state.batter = side[0]
        return (state, side[0], side[1])
    }

    /// A live play just after contact with `bases` on, run by `by`, on a phone that is `by`'s.
    private func livePhone(bases: Int) throws -> (phone: BaseballClient, state: B.State) {
        var (state, _, runner) = sideOfTwo()
        state.bases = bases
        state.phase = .play
        state.phaseStep = state.step
        var run = B.contactRun(bases: bases, hold: nil, by: runner)
        run.ballFielder = 7
        run.autoOn = true
        state.run = run
        let phone = BaseballClient(me: runner)
        phone.receive(B.publicView(state), at: 100)
        XCTAssertTrue(phone.runsRunners)
        return (phone, state)
    }

    /// With a runner on first and the batter, the button is the lead runner's: on the first leg the play gave him
    /// (forced to second) it sends him on ("Go to 3rd"); tapped, it flips to "Back to 2nd", and back again.
    func testTheButtonIsTheLeadRunnersAndFlips() throws {
        let (phone, _) = try livePhone(bases: 0b001)
        let first = try XCTUnwrap(phone.runToggle(at: 100.5))
        XCTAssertEqual(first.runner, 1, "the lead runner first")
        XCTAssertEqual(first.button.word, "Go to 3rd")
        XCTAssertNotNil(phone.sendRunToggle(at: 100.5))
        let flipped = try XCTUnwrap(phone.runToggle(at: 100.8))
        XCTAssertEqual(flipped.runner, 1, "still his: the focus stays while he has a decision")
        XCTAssertEqual(flipped.button.word, "Back to 2nd")
        _ = phone.sendRunToggle(at: 101.0)
        XCTAssertEqual(try XCTUnwrap(phone.runToggle(at: 101.2)).button.word, "Go to 3rd", "and back")
    }

    /// The lead runner out of it (put out), the button moves to the next runner with a decision: the batter.
    func testTheNextRunnerIsAskedOnceTheLeadRunnerIsDone() throws {
        var (_, state) = try livePhone(bases: 0b001)
        var run = try XCTUnwrap(state.run)
        let lead = try XCTUnwrap(run.index(1))
        run.runners[lead].out = 0.2
        state.run = run
        let phone = BaseballClient(me: try XCTUnwrap(run.by))
        phone.receive(B.publicView(state), at: 100)
        let toggle = try XCTUnwrap(phone.runToggle(at: 100.5))
        XCTAssertEqual(toggle.runner, 0, "then the batter")
        XCTAssertEqual(toggle.button.word, "Go to 2nd")
    }

    /// Trailing runners never pass or crowd the runner ahead: the batter can't be sent for the bag the runner from
    /// first is going to, and the button never offers it.
    func testTrailingRunnersNeverPass() throws {
        let (_, state) = try livePhone(bases: 0b001)
        let run = try XCTUnwrap(state.run)
        for base in 2...4 {
            XCTAssertTrue(B.liveChoices(run, runners: 1 << 0, go: true, to: base, pitch: state.pitchNumber, at: 0.5)
                .isEmpty, "the batter can't go to \(base) past the runner going to 2nd")
        }
    }

    /// On a side of two, whoever isn't batting runs the bases: their phone says so, and has the steal; the batter's
    /// phone only bats.
    func testTheRunningJobGoesToTheTeammateNotBatting() throws {
        var (state, batter, runner) = sideOfTwo()
        state.bases = 0b001
        state.phase = .aim
        let view = B.publicView(state)
        XCTAssertEqual(view.runner, runner)
        let runnerPhone = BaseballClient(me: runner), batterPhone = BaseballClient(me: batter)
        runnerPhone.receive(view, at: 10)
        batterPhone.receive(view, at: 10)
        XCTAssertTrue(runnerPhone.runsBasesForBatter, "You run the bases")
        XCTAssertFalse(batterPhone.runsBasesForBatter)
        XCTAssertFalse(batterPhone.armsSteal, "no Steal for the batter")
        // The pitch on its way: the steal is the runner's alone.
        state.phase = .pitch
        let pitching = B.publicView(state)
        XCTAssertEqual(pitching.stealBy, runner)
        runnerPhone.receive(pitching, at: 11)
        batterPhone.receive(pitching, at: 11)
        XCTAssertTrue(runnerPhone.runsRunners, "the runner's phone has Steal")
        XCTAssertFalse(batterPhone.runsRunners, "the batter's doesn't")
    }

    /// Alone on my side with a computer teammate: when the computer bats I run the bases; when I bat I bat (my
    /// runners are mine once the ball is in play).
    func testWithAComputerTeammateIRunWhenItBats() throws {
        var (state, batter, runner) = sideOfTwo()
        state.bots = [batter]
        XCTAssertEqual(B.publicView(state).runner, runner, "the computer bats: I run")
        state.bots = [runner]
        XCTAssertEqual(B.publicView(state).runner, batter, "I bat: my runners too")
    }
}
