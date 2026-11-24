import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Whole computer games (slow tier) tallying the plays at the bag: how many Outs and Safes at a bag are close
/// (`Baseball.closePlay`), how many rundowns there are and how they end, and how often a double-play chance is
/// turned. What the close-play and rundown tuning is judged by.
final class BaseballPlaysBotTests: XCTestCase {
    struct Tally: CustomStringConvertible {
        var games = 0
        var calls = 0
        var close = 0
        var closeOuts = 0
        /// Tag plays (no force: extra bases, the plate, tag-ups), and how many were close.
        var tagCalls = 0
        var tagClose = 0
        var rundowns = 0
        var rundownTags = 0
        var rundownEscapes = 0
        var rundownSeconds: [Double] = []
        var rundownThrows: [Int] = []
        var balance = BalanceStats()

        var closeShare: Double { Double(close) / Double(max(calls, 1)) }
        var description: String {
            let mean = rundownSeconds.isEmpty ? 0 : rundownSeconds.reduce(0, +) / Double(rundownSeconds.count)
            let longest = rundownSeconds.max() ?? 0
            return "games \(games): calls at a bag \(calls), close \(close) (\(String(format: "%.2f", closeShare))), "
                + "close outs \(closeOuts), tag plays close \(tagClose)/\(tagCalls); rundowns \(rundowns): tagged \(rundownTags), escaped \(rundownEscapes), "
                + "mean \(String(format: "%.2f", mean)) s, longest \(String(format: "%.2f", longest)) s, throws "
                + "\(rundownThrows); \(balance)"
        }
    }

    static func measure(skill: Double, games: Int, firstSeed: UInt64 = 1) throws -> Tally {
        var tally = Tally()
        for g in 0..<games {
            let seed = firstSeed &+ UInt64(g)
            var players = [PlayerInfo].sample(2)
            for i in players.indices { players[i].isBot = true }
            var state = Baseball.initialState(players: players, seed: seed &* 7 &+ 1, chase: Baseball.chaseFielding,
                                              running: true, flight: true)
            var bots = players.enumerated().map {
                BaseballBot(me: $0.element.id, skill: BotSkill(level: skill), seed: seed &* 13 &+ UInt64($0.offset))
            }
            var now = 0.0
            var counted = -1
            func look(_ state: Baseball.State) {
                guard let run = state.run, run.done != nil, counted != state.pitchNumber else { return }
                counted = state.pitchNumber
                for e in run.events ?? [] where !(run.rundown.map { $0.start == e.start } ?? false) {
                    tally.calls += 1
                    if e.tag == true {
                        tally.tagCalls += 1
                        if e.close == true { tally.tagClose += 1 }
                    }
                    if e.close == true {
                        tally.close += 1
                        if e.out { tally.closeOuts += 1 }
                    }
                }
                if let rd = run.rundown {
                    tally.rundowns += 1
                    if rd.escaped == true { tally.rundownEscapes += 1 } else { tally.rundownTags += 1 }
                    tally.rundownSeconds.append((rd.over ?? rd.began) - rd.began)
                    tally.rundownThrows.append(rd.throwsMade)
                }
            }
            while !state.finished, now < 3600 {
                now += Baseball.dt
                _ = try Baseball.reduce(&state, .tick(elapsed: Baseball.dt))
                look(state)
                let view = Baseball.publicView(state)
                for i in bots.indices {
                    let ctx = BotContext<Baseball>(me: bots[i].me, players: players, publicView: view,
                                                   privateView: Baseball.PrivateView(),
                                                   localState: Baseball.makeLocalState(me: bots[i].me, players: players),
                                                   skill: bots[i].skill, now: now)
                    for action in bots[i].act(ctx).actions {
                        _ = try Baseball.reduce(&state, .action(action, from: bots[i].me))
                        look(state)
                    }
                }
            }
            tally.games += 1
        }
        return tally
    }

    /// A fair share of the plays at a bag are close, and rundowns happen, stay short, and mostly end in a tag.
    func testPlaysAtTheBagAreOftenCloseAndRundownsAreShort() throws {
        for skill in [0.0, 1.0] {
            let tally = try Self.measure(skill: skill, games: 40)
            print("Spoon Ball plays skill \(skill): \(tally)")
            XCTAssertGreaterThan(tally.closeShare, 0.03, "close plays happen (skill \(skill)): 3 in 100 before")
            XCTAssertLessThan(tally.closeShare, 0.5, "most plays still read one way (skill \(skill))")
            if skill >= 1 {
                XCTAssertGreaterThan(Double(tally.tagClose) / Double(max(tally.tagCalls, 1)), 0.2,
                                     "tag plays (extra bases, the plate) are often close (\(tally.tagClose)/\(tally.tagCalls))")
            }
            XCTAssertLessThan(tally.rundownSeconds.max() ?? 0, 6, "a rundown is a few seconds (skill \(skill))")
            XCTAssertGreaterThanOrEqual(tally.rundownTags, tally.rundownEscapes, "usually a tag (skill \(skill))")
        }
    }
}
