import Foundation
import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Every Safe a phone shows is a runner that phone draws on that bag (the playtest's "it said I was safe, but the
/// guy was never on first"): whole computer games with base running, checked step by step. On the host's view
/// alone (`Baseball.runnerSpots`): a runner called safe is on the bag at that moment, a runner called out is out
/// then, every runner the play puts on the board stands on that base when it settles (and the board's bases after
/// it say the same), the play's card never says Safe for a runner who isn't there, and a hit always has the batter
/// on base. On the phones (`BaseballClient`, with a lag each way and a person's random Run and Back taps sent from
/// the runner pad): the runner pad's "Safe" and "Safe at 2nd!" always have the drawn runner there. And the covers
/// (`Baseball.LiveCovers`): every out at a bag is made with its cover drawn on it, no throw gets to a bag before
/// its cover, and no throw leaves before the fielder can have it away (`liveRelease`: up after a dive).
///
/// The phantom safe it found: with everyone standing and the play winding down, the runner pad said "Safe" even
/// when the batter was out (every fly caught with the bases empty, and a batter thrown out at first).
final class BaseballRunnerCallBotTests: XCTestCase {
    typealias B = Baseball

    struct Problem: CustomStringConvertible {
        var seed: UInt64
        var pitch: Int
        var what: String
        var description: String { "seed \(seed) pitch \(pitch): \(what)" }
    }

    /// Plays `games` games and returns every mismatch. `taps`: the chance each frame of a random tap on the runner
    /// pad (0: the computers run their own runners); `lag`: seconds each way between the host and the phones.
    static func sweep(games: Int, firstSeed: UInt64, skill: Double, taps: Double, lag: Double = 0,
                      flight: Bool) throws -> [Problem] {
        var problems: [Problem] = []
        for g in 0..<games {
            let seed = firstSeed &+ UInt64(g)
            var players = [PlayerInfo].sample(2)
            for i in players.indices { players[i].isBot = true }
            var state = B.initialState(players: players, seed: seed &* 7 &+ 3, chase: B.chaseFielding, running: true,
                                       flight: flight)
            if taps > 0 {
                // People run their own runners (the computers still bat, pitch and field).
                state.bots = []
            }
            var bots = players.enumerated().map {
                BaseballBot(me: $0.element.id, skill: BotSkill(level: skill), seed: seed &* 13 &+ UInt64($0.offset))
            }
            var rng = GameRNG(seed: seed &+ 99)
            var now = 0.0
            var seenEvents = 0
            var seenPitch = -1
            var settledPitch = -1
            var expectBases: (bases: Int, half: Int, inning: Int)?
            func note(_ what: String) { problems.append(Problem(seed: seed, pitch: state.pitchNumber, what: what)) }

            func check() {
                if state.pitchNumber != seenPitch {
                    seenPitch = state.pitchNumber
                    seenEvents = 0
                }
                if let expect = expectBases, state.phase == .aim {
                    if expect.half == state.half, expect.inning == state.inning, state.bases != expect.bases {
                        note("board bases \(state.bases) after a play that ended with \(expect.bases)")
                    }
                    expectBases = nil
                }
                guard state.phase == .play, let run = state.run else { return }
                // Every throw meets its cover on the bag, and leaves the hand of a fielder on their feet.
                if let hit = state.hit, let plan = B.throwTimeline(hit), let chance = hit.chance,
                   let covers = run.covers, hit.wide != true {
                    // (A fielder nearer the bag runs it there themselves: no cover needed, `HitRecord.carried`.)
                    if !plan.carried, let on = covers.onBag(plan.base), plan.caught < on - 1e-6 {
                        note("throw to \(plan.base) caught at \(plan.caught), before its cover (\(on))")
                    }
                    // A person's tap throws on the tap (`Baseball.tapRelease`), after the glove-to-hand at least.
                    let person = hit.choice.map { !state.bots.contains($0.thrower) } ?? false
                    let release = person && !(chance.dive || chance.layout != nil)
                        ? min(B.liveRelease(chance), chance.time + B.throwRelease) : B.liveRelease(chance)
                    if plan.start < release - 1e-6 {
                        note("throw away at \(plan.start), before the release \(release)")
                    }
                    // Computers never hold the ball: away at the release (a step and the round-up aside; a poor throw,
                    // `ThrowGrade.poor`, `poorThrowLate` after it).
                    let poor = hit.throwGrade == .poor ? B.poorThrowLate : 0
                    if taps == 0, plan.start > B.liveRelease(chance) + poor + 0.1 {
                        note("throw held: away at \(plan.start), release \(B.liveRelease(chance))")
                    }
                    if let relay = plan.relayCaught, hit.relayTo.map({ $0 > 0 }) == true,
                       let on = covers.onBag(plan.relayBase), relay < on - 1e-6 {
                        note("relay to \(plan.relayBase) there at \(relay), before its cover (\(on))")
                    }
                }
                let view = B.publicView(state)
                let events = run.events ?? []
                while seenEvents < events.count {
                    let e = events[seenEvents]
                    seenEvents += 1
                    // An out is drawn from the call (a tie's worth after the ball got there).
                    guard let spots = B.runnerSpots(view, at: e.at + (e.out ? B.runnerTie + 0.01 : 0)),
                          let spot = spots.first(where: { $0.start == e.start }) else {
                        note("event \(e) with no drawn runner")
                        continue
                    }
                    if e.out {
                        if !spot.out { note("out \(e) but drawn not out (s \(spot.s))") }
                        // An out at a bag is made by the fielder covering it, on it with the ball (a fly caught
                        // puts the batter out in the glove, with no event).
                        // (Or by the fielder who ran it onto the bag themselves: `HitRecord.carried`.)
                        let carried = state.hit.map { $0.carried == true && $0.throwTo == e.base } ?? false
                        if let covers = run.covers, !carried {
                            if let on = covers.onBag(e.base), let who = covers.cover(e.base)?.fielder {
                                if e.at < on - 1e-3 { note("out \(e) before the cover was on the bag (\(on))") }
                                let drawn = B.fielderPosition(who, hit: state.hit, chance: state.chance,
                                                              covers: covers, at: e.at)
                                if (drawn - B.coverSpot(e.base)).length > 0.05 {
                                    note("out \(e) with the cover drawn \((drawn - B.coverSpot(e.base)).length) off")
                                }
                            } else {
                                note("out \(e) at a bag nobody covers")
                            }
                        }
                    } else if spot.out || abs(spot.s - Double(e.base)) > 0.02 {
                        note("safe \(e) but drawn at \(spot.s) out \(spot.out)")
                    }
                }
                if let done = run.done, settledPitch != state.pitchNumber, let hit = state.hit {
                    settledPitch = state.pitchNumber
                    // The third out ends the half where everyone is: nothing they were running for counts.
                    guard state.outs < B.outsPerHalf, let spots = B.runnerSpots(view, at: done + 0.01) else { return }
                    for spot in spots {
                        let end = hit.runners[spot.start]
                        if end == 0 {
                            if !spot.out { note("runner \(spot.start) out on the board, drawn at \(spot.s)") }
                        } else if end > 0, spot.out || abs(spot.s - Double(end)) > 0.02 {
                            note("runner \(spot.start) on \(end) on the board, drawn at \(spot.s) out \(spot.out) "
                                 + "kind \(hit.kind)")
                        }
                    }
                    if let call = B.throwCall(hit, run: run), !call.out {
                        let end = hit.runners[call.start]
                        // Safe at a base they then ran on from is fine; a Safe for a runner who ended out or behind
                        // it is not.
                        if end <= 0 || end < call.base {
                            note("card says Safe at \(call.base) for runner \(call.start) who ended \(end)")
                        }
                    }
                    // A batter put out going for one more base keeps his hit (`Baseball.liveKind`): not one put
                    // out before first.
                    let reached = run.runners.first { $0.start == 0 }?.touched ?? 0
                    if hit.kind.isHit, hit.runners[0] < 1, reached < 1 {
                        note("a \(hit.kind) with the batter at \(hit.runners[0])")
                    }
                    var bases = 0
                    for end in hit.runners where (1...3).contains(end) { bases |= 1 << (end - 1) }
                    expectBases = (bases, state.half, state.inning)
                }
            }

            let phones = Dictionary(uniqueKeysWithValues: players.map { ($0.id, BaseballClient(me: $0.id)) })
            var views: [(at: Double, view: B.PublicView)] = []
            var sent: [(at: Double, from: PlayerID, action: B.Action)] = []
            func checkPhones() {
                views.append((now, B.publicView(state)))
                while let first = views.first, first.at <= now - lag + 1e-9 {
                    views.removeFirst()
                    for phone in phones.values { phone.receive(first.view, at: now) }
                }
                while let first = sent.first, first.at <= now - lag + 1e-9 {
                    sent.removeFirst()
                    _ = try? B.reduce(&state, .action(first.action, from: first.from))
                    check()
                }
                for (id, phone) in phones {
                    // Drawn every frame, as the scene does.
                    _ = phone.drawnRunners(at: now)
                    if taps > 0, phone.runsRunners, phone.view?.phase == .play,
                       Double.random(in: 0..<1, using: &rng) < taps {
                        if Double.random(in: 0..<1, using: &rng) < 0.3 {
                            phone.selectRunner(Bool.random(using: &rng) ? nil : Int.random(in: 0...3, using: &rng))
                        }
                        if let action = phone.sendRun(go: Double.random(in: 0..<1, using: &rng) < 0.7, at: now) {
                            sent.append((now, id, action))
                        }
                    }
                    if let action = phone.runTick(now: now) { sent.append((now, id, action)) }
                    guard let line = phone.runnerHeadline(at: now), line.hasPrefix("Safe") else { continue }
                    let drawn = phone.drawnRunners(at: now)
                    if line == "Safe" {
                        let batter = drawn.first { $0.start == 0 }
                        if batter.map({ !$0.visible || $0.s < 1 - 0.02 }) ?? true {
                            note("\"Safe\" with the batter drawn at "
                                 + "\(batter.map { "\($0.s) visible \($0.visible)" } ?? "-")")
                        }
                    } else if let event = phone.view?.run?.events?.last, !event.out {
                        // Safe there: on the bag, or on from it.
                        if !drawn.contains(where: { $0.start == event.start && $0.visible
                                                    && $0.s >= Double(event.base) - 0.02 }) {
                            note("\"\(line)\" with runner \(event.start) drawn at "
                                 + "\(drawn.first { $0.start == event.start }.map { "\($0.s)" } ?? "-")")
                        }
                    }
                }
            }

            while !state.finished, now < 3600 {
                now += B.dt
                _ = try B.reduce(&state, .tick(elapsed: B.dt))
                check()
                checkPhones()
                let view = B.publicView(state)
                for i in bots.indices {
                    let ctx = BotContext<B>(me: bots[i].me, players: players, publicView: view,
                                            privateView: B.PrivateView(),
                                            localState: B.makeLocalState(me: bots[i].me, players: players),
                                            skill: bots[i].skill, now: now)
                    for action in bots[i].act(ctx).actions {
                        // A person runs the runners when `taps`: the computer's own run calls are left out.
                        if taps > 0, case .run = action { continue }
                        _ = try? B.reduce(&state, .action(action, from: bots[i].me))
                        check()
                    }
                }
            }
            if !state.finished { problems.append(Problem(seed: seed, pitch: state.pitchNumber, what: "never finished")) }
        }
        return problems
    }

    func testEverySafeIsARunnerOnTheBag() throws {
        var all: [Problem] = []
        all += try Self.sweep(games: 10, firstSeed: 500, skill: 0.5, taps: 0, flight: true)
        all += try Self.sweep(games: 10, firstSeed: 600, skill: 0.3, taps: 0.03, lag: 0.12, flight: true)
        all += try Self.sweep(games: 6, firstSeed: 700, skill: 0.7, taps: 0.02, flight: false)
        for p in all.prefix(30) { print("PROBLEM", p) }
        XCTAssertEqual(all.count, 0, "\(all.count) mismatches, first: \(all.first.map { "\($0)" } ?? "-")")
    }
}
