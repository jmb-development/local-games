import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// The pace (`Baseball.pace`) only slows the clock the game runs on: computer games played the way a host plays
/// them at a slower `GameInfo.timeScale` (a tick every game step, `elapsed` in game seconds, the computer players
/// thinking on a `PausableBotClock` at that rate) go exactly as they do in real time, step for step: the same runs,
/// the same line score, the same plays.
final class BaseballPaceBotTests: XCTestCase {
    /// One computer game as `HostSession` hosts it at `pace`: real time moves a tick interval at a time
    /// (`HostSession.tickInterval`'s one tick a game step), the game hears that at `pace`, and every computer
    /// player acts on each tick with `now` from a `PausableBotClock` at `pace`. Its fingerprint: the line score,
    /// the runs, the pitches and every play's kind; and its runs and misplays (chances not taken).
    @MainActor
    static func play(seed: UInt64, players count: Int, skill: Double, pace: Double) throws
        -> (fingerprint: String, runs: Int, errors: Int) {
        var players = [PlayerInfo].sample(count)
        for i in players.indices { players[i].isBot = true }
        var state = Baseball.initialState(players: players, seed: seed &* 7 &+ 1, chase: Baseball.chaseFielding,
                                          flight: true)
        var bots = players.enumerated().map {
            BaseballBot(me: $0.element.id, skill: BotSkill(level: skill), seed: seed &* 13 &+ UInt64($0.offset))
        }
        let rate = GameInfo.clockRate(pace)
        let base = ManualBotClock()
        let clock = PausableBotClock(base: base, rate: rate)
        let interval = 1 / (Baseball.stepRate * rate)
        var real = 0.0
        var plays: [String] = []
        var lastHit = -1
        var errors = 0
        func note() {
            guard let hit = state.hit, lastHit != state.pitchNumber else { return }
            lastHit = state.pitchNumber
            plays.append("\(state.pitchNumber)\(hit.kind.rawValue)\(hit.fielder)")
            if hit.chance != nil, hit.fielded == false { errors += 1 }
        }
        while !state.finished, clock.now < 3600 {
            real += interval
            base.advance(to: real)
            _ = try Baseball.reduce(&state, .tick(elapsed: interval * rate))
            note()
            let view = Baseball.publicView(state)
            for i in bots.indices {
                let ctx = BotContext<Baseball>(me: bots[i].me, players: players, publicView: view,
                                               privateView: Baseball.PrivateView(),
                                               localState: Baseball.makeLocalState(me: bots[i].me, players: players),
                                               skill: bots[i].skill, now: clock.now)
                for action in bots[i].act(ctx).actions {
                    _ = try Baseball.reduce(&state, .action(action, from: bots[i].me))
                    note()
                }
            }
        }
        XCTAssertTrue(state.finished, "seed \(seed) never finished")
        let fingerprint = "\(state.runs) \(state.line) p\(state.pitchNumber) " + plays.joined(separator: ",")
        return (fingerprint, state.runs.reduce(0, +), errors)
    }

    /// About a hundred computer games at two, three and four players and a few skills play out identically at the
    /// match's pace and in real time.
    ///
    /// Step for step, almost always: the host steps the game exactly as often a game second at any pace and the
    /// computers see the same game time, but their clock is the host's times the rate, which can differ in the last
    /// binary digit, and a tap landing exactly on the edge of a catch window can then fall the other side of it (as
    /// a host's own tick jitter does in real time). So at most one game in twenty-five may go another way from
    /// there, and the runs over all of them stay within 2%.
    @MainActor
    func testThePaceChangesNoComputerGame() async throws {
        let pace = Baseball.pace == 1 ? 0.75 : Baseball.pace
        var games = 0, same = 0, runs = (real: 0, slow: 0), errors = (real: 0, slow: 0)
        for count in [2, 3, 4] {
            for skill in [0.0, 0.15, 0.5, 1.0] {
                for seed in UInt64(1)...8 {
                    let real = try Self.play(seed: seed, players: count, skill: skill, pace: 1)
                    let slow = try Self.play(seed: seed, players: count, skill: skill, pace: pace)
                    games += 1
                    if real.fingerprint == slow.fingerprint {
                        same += 1
                    } else {
                        print("PACE differs: \(count) players, skill \(skill), seed \(seed)")
                    }
                    runs.real += real.runs
                    runs.slow += slow.runs
                    errors.real += real.errors
                    errors.slow += slow.errors
                }
            }
        }
        print("PACE fingerprint: \(same) of \(games) games at pace \(pace) identical to real time; runs \(runs.slow) "
              + "against \(runs.real), misplays \(errors.slow) against \(errors.real)")
        XCTAssertGreaterThanOrEqual(same * 25, games * 24)
        XCTAssertEqual(Double(runs.slow), Double(runs.real), accuracy: 0.02 * Double(runs.real))
    }
}
