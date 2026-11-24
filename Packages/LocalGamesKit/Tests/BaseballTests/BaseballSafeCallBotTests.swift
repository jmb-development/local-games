import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Whole computer games (slow tier), drawn on a phone as they are played: every call at a bag on a throw against
/// what that phone shows (John: "beat by the throw to a base and yet still safe"). A runner the drawn ball beat to
/// the bag clearly (in the cover's glove `clearly` before the drawn runner is on the bag) is out; a runner drawn
/// clearly on the bag first is safe. In between is a close play, either way.
final class BaseballSafeCallBotTests: XCTestCase {
    typealias B = Baseball
    /// What reads as plainly first on screen (seconds).
    static let clearly = 0.2

    struct Call {
        var seed: UInt64
        var pitch: Int
        var start: Int
        var base: Int
        var out: Bool
        var forced: Bool
        /// The drawn runner on the bag minus the drawn ball in the glove there (seconds; above zero: ball first).
        var drawnGap: Double
    }

    /// Plays `games` computer games at `skill` with a phone getting every view as it is made, drawing at 60 frames
    /// a second the way the scene does (`followedRunners`, the ball on `motionTime`), and returns each call at a
    /// bag on a throw (runners heading on to it; not one going back to a bag, not in a rundown) with its drawn race.
    static func calls(skill: Double, games: Int) throws -> [Call] {
        var calls: [Call] = []
        for g in 0..<games {
            let seed = UInt64(g + 1)
            var players = [PlayerInfo].sample(2)
            for i in players.indices { players[i].isBot = true }
            var state = B.initialState(players: players, seed: seed &* 7 &+ 1, chase: B.chaseFielding, running: true,
                                       flight: true)
            var bots = players.enumerated().map {
                BaseballBot(me: $0.element.id, skill: BotSkill(level: skill), seed: seed &* 13 &+ UInt64($0.offset))
            }
            let phone = BaseballClient(me: players[0].id)
            var now = 0.0, frame = 0.0
            var lastView: B.PublicView?
            // When the drawn runner was first on a bag (pitch-start-base) and the drawn ball first in a glove there
            // (pitch-base-throw), on the play clock.
            var drawnOn: [String: Double] = [:]
            var drawnIn: [String: Double] = [:]
            var found: [(call: Call, ball: String, runner: String)] = []
            var seen = Set<String>()
            var before: B.RunPlay?

            func draw() {
                let view = B.publicView(state)
                if view != lastView {
                    lastView = view
                    phone.receive(view, at: now)
                }
                while frame <= now + 1e-9 {
                    let t = frame
                    frame += 1.0 / 60
                    let runners = phone.followedRunners(at: t)
                    guard let shown = phone.view, shown.phase == .play else { continue }
                    for r in runners where r.visible {
                        for base in 1...4 where r.s >= Double(base) - 0.02 {
                            let key = "\(shown.pitchNumber)-\(r.start)-\(base)"
                            if drawnOn[key] == nil { drawnOn[key] = phone.playTime(at: t) }
                        }
                    }
                    if let hit = shown.hit, let plan = B.throwTimeline(hit) {
                        for leg in plan.legs where leg.miss == nil && phone.motionTime(at: t) >= leg.arrive {
                            let key = "\(shown.pitchNumber)-\(leg.base)-\(Int(leg.arrive * 1000))"
                            if drawnIn[key] == nil { drawnIn[key] = phone.playTime(at: t) }
                        }
                    }
                }
            }
            func look() {
                defer { before = state.run }
                guard let run = state.run, let was = before, let hit = state.hit, let plan = B.throwTimeline(hit)
                else { return }
                for e in (run.events ?? []) + (run.calling ?? []) where (1...4).contains(e.base) {
                    let key = "\(state.pitchNumber)-\(e.start)-\(e.base)"
                    guard !seen.contains(key) else { continue }
                    seen.insert(key)
                    // Only runners heading on to the bag, out of any rundown.
                    guard run.rundown?.start != e.start, let i = was.index(e.start),
                          Double(e.base) > was.runners[i].s + 1e-6, was.runners[i].retouch != true,
                          let leg = plan.legs.last(where: { $0.base == e.base && $0.start <= e.met + 1e-6 }),
                          leg.miss == nil else { continue }
                    let call = Call(seed: seed, pitch: state.pitchNumber, start: e.start, base: e.base, out: e.out,
                                    forced: e.tag != true, drawnGap: 0)
                    found.append((call, "\(state.pitchNumber)-\(e.base)-\(Int(leg.arrive * 1000))", key))
                }
            }

            while !state.finished, now < 3600 {
                now += B.dt
                _ = try B.reduce(&state, .tick(elapsed: B.dt))
                look()
                draw()
                let view = B.publicView(state)
                for i in bots.indices {
                    let ctx = BotContext<Baseball>(me: bots[i].me, players: players, publicView: view,
                                                   privateView: B.PrivateView(),
                                                   localState: B.makeLocalState(me: bots[i].me, players: players),
                                                   skill: bots[i].skill, now: now)
                    for action in bots[i].act(ctx).actions {
                        _ = try B.reduce(&state, .action(action, from: bots[i].me))
                        look()
                    }
                }
            }
            // A runner put out short of the bag is never drawn on it: drawn at the call's end, after the ball.
            for (call, ball, runner) in found {
                guard let inGlove = drawnIn[ball] else { continue }
                var c = call
                c.drawnGap = (drawnOn[runner] ?? .infinity) - inGlove
                calls.append(c)
            }
        }
        return calls
    }

    func testTheCallAtTheBagIsTheRaceThePhoneShows() throws {
        var beatenSafe: [Call] = [], firstOut: [Call] = []
        var ballFirstTags = 0, runnerFirst = 0
        for skill in [0.1, 0.6] {
            let calls = try Self.calls(skill: skill, games: 20)
            beatenSafe += calls.filter { $0.drawnGap > Self.clearly && !$0.out }
            firstOut += calls.filter { $0.drawnGap < -Self.clearly && $0.out }
            ballFirstTags += calls.filter { !$0.forced && $0.drawnGap > Self.clearly && $0.drawnGap.isFinite }.count
            runnerFirst += calls.filter { $0.drawnGap < -Self.clearly }.count
        }
        func say(_ c: [Call]) -> String {
            c.prefix(4).map { "seed \($0.seed) pitch \($0.pitch) runner \($0.start) at \($0.base) "
                + "(\($0.forced ? "force" : "tag"), drawn gap \(String(format: "%.2f", $0.drawnGap)) s)" }
                .joined(separator: "; ")
        }
        // Not vacuous: both kinds of plain race come up.
        XCTAssertGreaterThan(ballFirstTags, 3, "tag plays the ball plainly won")
        XCTAssertGreaterThan(runnerFirst, 10, "runners plainly in first")
        XCTAssertTrue(beatenSafe.isEmpty, "safe though the ball was plainly first: \(say(beatenSafe))")
        XCTAssertTrue(firstOut.isEmpty, "out though plainly in first: \(say(firstOut))")
    }
}
