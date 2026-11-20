import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// How crowded each map is with two and with four computer players: deterministic rounds at fixed seeds, measured
/// every combat step. Four players are measured on the two-player map and on its wider cut (`Tuning.widerMapsForMore`,
/// what a real four-player round plays). Prints a table (`CROWD` lines) and checks only that the runs are sane, so
/// the numbers can be compared before and after a map or movement change. Slow tier (a soak).
final class PerkDuelCrowdingSoakTests: XCTestCase {
    /// Rounds measured per map and player count (set SPLAT_CROWD_ROUNDS for more).
    private var roundsPerRun: Int {
        ProcessInfo.processInfo.environment["SPLAT_CROWD_ROUNDS"].flatMap(Int.init) ?? 16
    }

    func testCrowdingOnEveryMapWithTwoAndFourBots() {
        var lines: [String] = []
        for id in DuelMaps.all.map(\.id) {
            for (players, wide) in [(2, false), (4, false), (4, true)] {
                let c = Self.measure(map: id, players: players, rounds: roundsPerRun, widerMaps: wide)
                XCTAssertGreaterThanOrEqual(c.rounds, roundsPerRun, "\(id) \(players)")
                XCTAssertGreaterThan(c.fighterSteps, 0)
                XCTAssertTrue(c.medianNearest.isFinite && c.medianNearest > 0, "\(id) \(players)")
                lines.append(c.line(map: id, players: players, label: wide ? " wide" : ""))
            }
        }
        print(Crowding.header)
        for line in lines { print(line) }
    }

    // MARK: The measure

    struct Crowding {
        var rounds = 0
        var combatSteps = 0
        /// Living fighter-steps, and the nearest living rival's distance on each.
        var fighterSteps = 0
        var nearest: [Double] = []
        var close = 0
        var hits = 0
        var falls = 0
        var roundSeconds: [Double] = []

        static let closeRange = 60.0

        var medianNearest: Double {
            guard !nearest.isEmpty else { return .nan }
            let sorted = nearest.sorted()
            return sorted[sorted.count / 2]
        }
        var closeShare: Double { fighterSteps > 0 ? Double(close) / Double(fighterSteps) : 0 }
        var seconds: Double { Double(combatSteps) * PerkDuel.Tuning.dt }
        var hitsPerSecond: Double { seconds > 0 ? Double(hits) / seconds : 0 }
        var fallsPerRound: Double { rounds > 0 ? Double(falls) / Double(rounds) : 0 }
        var meanRound: Double { roundSeconds.isEmpty ? 0 : roundSeconds.reduce(0, +) / Double(roundSeconds.count) }

        static let header = "CROWD map            players  rounds  median-nearest  within-60u  hits/s  falls/round  round-s"
        func line(map: MapID, players: Int, label: String = "") -> String {
            func f(_ v: Double, _ places: Int) -> String { String(format: "%.\(places)f", v) }
            let name = "\(map)\(label)".padding(toLength: 16, withPad: " ", startingAt: 0)
            return "CROWD \(name) \(players)        \(rounds)       \(f(medianNearest, 0))u"
                + "            \(f(closeShare * 100, 1))%       \(f(hitsPerSecond, 2))    \(f(fallsPerRound, 2))         \(f(meanRound, 1))"
        }
    }

    /// Plays `rounds` rounds (over as many matches as it takes, seed after seed) on `map` with `players` bots of
    /// mixed skill, and measures every combat step. `widerMaps` false keeps four players on the two-player map.
    static func measure(map: MapID, players: Int, rounds: Int, firstSeed: UInt64 = 7, widerMaps: Bool = false) -> Crowding {
        var c = Crowding()
        var seed = firstSeed
        let skills: [BotSkill] = [.medium, .hard, .expert, .easy]
        while c.rounds < rounds {
            var infos = [PlayerInfo].sample(players)
            for i in infos.indices { infos[i].isBot = true }
            var s = PerkDuel.initialState(players: infos, seed: seed)
            s.mapOrder = [map]
            s.map = map
            s.widerMaps = widerMaps
            var bots = (0..<players).map { PerkDuelBot(me: infos[$0].id, skill: skills[$0 % skills.count], seed: seed &* 131 &+ UInt64($0)) }
            var effects: [GameEffect] = []
            var falls = s.fighters.map(\.falls)
            var steps = 0
            while s.phase != .finished, c.rounds < rounds, steps < 30 * 60 * 12 {
                let pub = PerkDuel.publicView(s)
                for seat in 0..<players {
                    let ctx = BotContext<PerkDuel>(me: infos[seat].id, players: infos, publicView: pub,
                                                   privateView: PerkDuel.privateView(s, for: infos[seat].id),
                                                   localState: NoLocalState(), skill: skills[seat % skills.count],
                                                   now: Double(steps) * PerkDuel.Tuning.dt)
                    for action in bots[seat].act(ctx).actions {
                        _ = try? PerkDuel.reduce(&s, .action(action, from: infos[seat].id))
                    }
                }
                for i in s.fighters.indices { s.fighters[i].inputAge = 0 }
                let wasCombat = s.phase == .combat
                PerkDuel.step(&s, effects: &effects)
                effects.removeAll(keepingCapacity: true)
                steps += 1
                guard wasCombat else { continue }

                c.combatSteps += 1
                let living = s.fighters.indices.filter { s.fighters[$0].alive }
                for i in living {
                    let p = s.fighters[i].body.pos
                    let d = living.filter { $0 != i }.map { s.fighters[$0].body.pos.distance(to: p) }.min()
                    guard let d else { continue }
                    c.fighterSteps += 1
                    c.nearest.append(d)
                    if d <= Crowding.closeRange { c.close += 1 }
                }
                c.hits += s.pops.filter { $0.kind == .hit && $0.steps == PerkDuel.Tuning.popSteps }.count
                for i in s.fighters.indices {
                    c.falls += s.fighters[i].falls - falls[i]
                    falls[i] = s.fighters[i].falls
                }
                if s.phase != .combat {
                    c.rounds += 1
                    c.roundSeconds.append(s.roundTime)
                }
            }
            seed += 1
        }
        return c
    }
}
