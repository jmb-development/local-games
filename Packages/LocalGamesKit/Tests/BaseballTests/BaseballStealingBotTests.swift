import XCTest
import GameCore
@testable import Baseball

/// Stealing against computers (`Baseball.baseStealing`), in the slow tier: the steal race on the pitches computer
/// pitchers really throw (whole bot games), and how computer runners steal by skill (the planner over many
/// computers, and whole games). The rule checks are in `BaseballStealingTests`.
final class BaseballStealingBotTests: XCTestCase {
    typealias B = Baseball

    // MARK: The race on real pitching

    /// The pitches computer pitchers really throw, by skill: each kind and grade (and so how long it takes to reach
    /// the plate), as often as they threw it in twelve whole games between computers of that skill. Played once a
    /// run for each skill.
    @MainActor
    private func botPitches(level: Double) -> [(pitch: B.PitchRecord, count: Int)] {
        if let known = Self.pitchesBySkill[level] { return known }
        var counts: [B.PitchRecord: Int] = [:]
        let games: ClosedRange<UInt64> = 1...12
        for seed in games {
            let arena = BotArena<Baseball>(skills: Array(repeating: BotSkill(level: level), count: 4), seed: seed)
            var seen = Set<Int>()
            while !arena.isOver, arena.now < 3600 {
                _ = arena.step(until: arena.now + B.dt)
                guard let p = arena.state.pitch, seen.insert(p.number).inserted else { continue }
                let key = B.PitchRecord(number: 1, kind: p.kind, x: 0, y: 1.6, aimX: 0, aimY: 0, grade: p.grade)
                counts[key, default: 0] += 1
            }
        }
        let pitches = counts.map { (pitch: $0.key, count: $0.value) }.sorted { $0.pitch.plateTime < $1.pitch.plateTime }
        Self.pitchesBySkill[level] = pitches
        return pitches
    }
    @MainActor private static var pitchesBySkill: [Double: [(pitch: B.PitchRecord, count: Int)]] = [:]

    /// A good jump (a Go early in the wind-up, 0.2 s) on the pitches computers really throw (`botPitches`), over
    /// the catcher's spread: against weak pitching (mostly slow simmers) second is made about 7 times in 10, third
    /// clearly less, home almost never; strong pitching still gives up second now and then. A late jump (a Go just
    /// before the ball reaches the plate) is mostly thrown out. Prints the table.
    @MainActor
    func testAGoodJumpAgainstRealPitching() async {
        // The catcher's spread: the sum of two even rolls, on a fine grid.
        let releases = (-40...40).map { i -> (Double, Double) in
            let u = Double(i) / 40
            return (B.stealThrowRelease + B.stealThrowSpread * u, 1 - abs(u))
        }
        func safeShare(_ pitches: [(pitch: B.PitchRecord, count: Int)], base: Int,
                       go: (B.PitchRecord) -> Double) -> Double {
            var safe = 0.0, all = 0.0
            for (pitch, count) in pitches {
                for (release, w) in releases {
                    var steal = B.Steal(pitch: 1, runners: 1 << base, time: go(pitch))
                    steal.release = release
                    let race = B.stealRace(steal, pitch: pitch, bases: 1 << (base - 1), outs: 0, strikeout: false)
                    if race.ends[base] != 0 { safe += Double(count) * w }
                    all += Double(count) * w
                }
            }
            return safe / all
        }
        let good: (B.PitchRecord) -> Double = { _ in 0.2 }
        let late: (B.PitchRecord) -> Double = { $0.plateTime - 0.1 }
        var lines = ["STEAL RACE, a good jump (Go at 0.2 s), by the pitcher's skill: to 2nd / 3rd / home (late jump to 2nd)"]
        var shares: [Double: [Double]] = [:]
        for level in [0.0, 0.15, 0.5, 1.0] {
            let pitches = botPitches(level: level)
            XCTAssertGreaterThan(pitches.map(\.count).reduce(0, +), 300)
            let row = (1...3).map { safeShare(pitches, base: $0, go: good) }
            shares[level] = row
            let lateShare = safeShare(pitches, base: 1, go: late)
            lines.append(String(format: "  skill %.2f: %.2f / %.2f / %.2f  (late %.2f)", level, row[0], row[1], row[2],
                                lateShare))
            XCTAssertLessThan(lateShare, 0.1, "a late jump is mostly out at second (skill \(level))")
        }
        print(lines.joined(separator: "\n"))
        for level in [0.0, 0.15] {
            let row = shares[level]!
            XCTAssertTrue((0.65...0.75).contains(row[0]), "weak pitching, second: \(row[0])")
            XCTAssertLessThan(row[1], row[0] - 0.25, "third clearly less: \(row[1])")
            XCTAssertGreaterThan(row[1], 0.15, "third still on: \(row[1])")
            XCTAssertLessThan(row[2], 0.05, "home almost never: \(row[2])")
        }
        let strong = shares[1.0]!, middle = shares[0.5]!
        XCTAssertTrue((0.2...0.5).contains(strong[0]), "strong pitching still beatable at second: \(strong[0])")
        XCTAssertLessThan(strong[0], middle[0])
        XCTAssertLessThan(middle[0], shares[0.0]![0])
        XCTAssertLessThan(strong[2], 0.01)
    }

    // MARK: Computers

    /// How computer runners of `level` decide on pitches from computer pitchers of the same skill
    /// (`botPitches`): for each of `bots` computers (their own random streams), a decision on every pitch with a
    /// lone runner on `base` (first by default) in the situation given. Returns the share of pitches they go on and
    /// how often those steals are safe, worked out over the catcher's spread (so no roll of the catcher's arm
    /// decides it).
    @MainActor
    private func plannedSteals(level: Double, pitches: [(pitch: B.PitchRecord, count: Int)], base: Int = 1,
                               outs: Int = 0, strikes: Int = 0,
                               bots: ClosedRange<UInt64> = 1...200) throws -> (tries: Double, safe: Double) {
        let bases = 1 << (base - 1)
        var sim = Table(playerCount: 4, seed: 4)
        sim.overrideState(B.initialState(players: sim.players, seed: 4, chase: true, running: true, stealing: true))
        sim.state.bases = bases
        sim.state.outs = outs
        sim.state.strikes = strikes
        try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: 0, accuracy: 1)), as: try XCTUnwrap(sim.state.pitcher))
        let by = try XCTUnwrap(B.stealBy(sim.state))
        var chances = 0.0, tries = 0.0, safe = 0.0
        for seed in bots {
            var bot = BaseballBot(me: by, skill: BotSkill(level: level), seed: seed)
            for (pitch, count) in pitches {
                sim.state.pitch = pitch
                let view = sim.publicView()
                for _ in 0..<count {
                    chances += 1
                    guard let plan = bot.planSteal(view, pitch: pitch) else { continue }
                    XCTAssertEqual(plan.runners, 1 << base)
                    tries += 1
                    // Safe against how much of the catcher's spread (the sum of two even rolls, on a fine grid).
                    var made = 0.0, all = 0.0
                    for i in -20...20 {
                        let u = Double(i) / 20
                        var steal = B.Steal(pitch: pitch.number, runners: plan.runners, time: plan.at)
                        steal.release = B.stealThrowRelease + B.stealThrowSpread * u
                        let race = B.stealRace(steal, pitch: pitch, bases: bases, outs: outs, strikeout: false)
                        if race.ends[base] != 0 { made += 1 - abs(u) }
                        all += 1 - abs(u)
                    }
                    safe += made / all
                }
            }
        }
        return (tries / chances, safe / max(tries, 1))
    }

    /// Computer runners steal by skill, on the pitches computers of their skill really throw, over many computers
    /// (each its own random stream, so no seed is picked to pass): the weaker they are, the less often they go and
    /// the more often they are thrown out (the weakest more often than not); the strongest go most and are nearly
    /// always safe, and a computer of middling skill is safe well above the break-even. They mind the situation:
    /// with two outs (thrown out ends the inning) or two strikes (a strikeout and a throw-out) a strong computer
    /// goes less and only when surer; the weakest hardly notice.
    @MainActor
    func testComputersStealBySkill() async throws {
        var rows: [Double: (tries: Double, safe: Double)] = [:]
        var lines = ["STEALS planned, a runner on first, no outs, no strikes (share of pitches tried, safe):"]
        var pitchesBy: [Double: [(pitch: B.PitchRecord, count: Int)]] = [:]
        for level in [0.0, 0.15, 0.5, 1.0] {
            let pitches = botPitches(level: level)
            pitchesBy[level] = pitches
            let row = try plannedSteals(level: level, pitches: pitches)
            rows[level] = row
            lines.append(String(format: "  skill %.2f: tries %.3f, safe %.2f", level, row.tries, row.safe))
        }
        let strongTwoOuts = try plannedSteals(level: 1, pitches: pitchesBy[1]!, outs: 2)
        let strongTwoStrikes = try plannedSteals(level: 1, pitches: pitchesBy[1]!, strikes: 2)
        let weakTwoOuts = try plannedSteals(level: 0, pitches: pitchesBy[0]!, outs: 2)
        lines.append(String(format: "  skill 1.00, two outs: tries %.3f, safe %.2f; two strikes: tries %.3f, safe %.2f",
                            strongTwoOuts.tries, strongTwoOuts.safe, strongTwoStrikes.tries, strongTwoStrikes.safe))
        lines.append(String(format: "  skill 0.00, two outs: tries %.3f, safe %.2f", weakTwoOuts.tries, weakTwoOuts.safe))
        print(lines.joined(separator: "\n"))
        let levels = [0.0, 0.15, 0.5, 1.0]
        for (a, b) in zip(levels, levels.dropFirst()) {
            XCTAssertLessThan(rows[a]!.tries, rows[b]!.tries, "skill \(b) goes more than \(a)")
            XCTAssertLessThan(rows[a]!.safe, rows[b]!.safe, "skill \(b) is safe more than \(a)")
        }
        XCTAssertLessThan(rows[0]!.tries, 0.06, "the weakest seldom go")
        XCTAssertLessThan(rows[0]!.safe, 0.5, "the weakest are thrown out more often than not")
        XCTAssertGreaterThan(rows[0.5]!.safe, 0.72, "middling skill steals above the break-even")
        XCTAssertGreaterThan(rows[1]!.safe, 0.9, "the strongest pick their spots")
        XCTAssertGreaterThan(rows[1]!.tries, 2 * rows[0]!.tries, "the strongest go far more")
        XCTAssertLessThan(strongTwoOuts.tries, rows[1]!.tries * 0.8, "two outs: a strong computer goes less")
        XCTAssertGreaterThanOrEqual(strongTwoOuts.safe, rows[1]!.safe - 1e-9)
        XCTAssertLessThan(strongTwoStrikes.tries, rows[1]!.tries * 0.9, "two strikes: a strong computer goes less")
        XCTAssertGreaterThan(weakTwoOuts.tries, rows[0]!.tries * 0.7, "the weakest hardly notice")
    }

    /// In whole games between computers, every steal they send is one the host takes, and they do steal (the
    /// weakest seldom). How often by skill, and how often safe, is `testComputersStealBySkill`'s to pin: a few
    /// dozen games give only a handful of throws, too few to compare skills on whatever games are picked. Prints
    /// tries and safe steals (of those the catcher threw on); `SPOONBALL_STEAL_GAMES_FROM` picks other games.
    @MainActor
    func testComputersStealInGames() async throws {
        guard B.baseRunning, B.baseStealing else { throw XCTSkip("stealing is off in this run") }
        /// Pitches it could steal on, pitches it went on, of those the ones the catcher threw on (nobody put the
        /// ball in play or fouled it), and of those the ones the lead runner made.
        func steals(level: Double, games: ClosedRange<UInt64>) -> (chances: Int, tries: Int, thrown: Int, safe: Int) {
            var chances = 0, tries = 0, thrown = 0, safe = 0
            for seed in games {
                let arena = BotArena<Baseball>(skills: Array(repeating: BotSkill(level: level), count: 4), seed: seed)
                var offered = Set<Int>()
                var went = Set<Int>()
                var counted = Set<Int>()
                while !arena.isOver, arena.now < 3600 {
                    _ = arena.step(until: arena.now + B.dt)
                    let state = arena.state
                    if state.phase == .pitch, B.stealBy(state) != nil { offered.insert(state.pitchNumber) }
                    if state.phase == .pitch, state.steal != nil { went.insert(state.pitchNumber) }
                    if let steal = state.steal, let ends = steal.ends, steal.outAt != nil,
                       !counted.contains(steal.pitch), let lead = (1...3).last(where: { steal.has($0) }) {
                        counted.insert(steal.pitch)
                        if ends[lead] != 0 { safe += 1 }
                    }
                }
                XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
                chances += offered.count
                tries += went.count
                thrown += counted.count
            }
            return (chances, tries, thrown, safe)
        }
        let first = Int(ProcessInfo.processInfo.environment["SPOONBALL_STEAL_GAMES_FROM"] ?? "") ?? 1
        let games = UInt64(first)...UInt64(first + 39)
        var lines = ["STEALS in games \(games) (chances, tries, thrown on, safe):"]
        var rows: [Double: (chances: Int, tries: Int, thrown: Int, safe: Int)] = [:]
        for level in [0.0, 1.0] {
            let row = steals(level: level, games: games)
            rows[level] = row
            lines.append("  skill \(level): \(row.chances), \(row.tries), \(row.thrown), \(row.safe)")
        }
        print(lines.joined(separator: "\n"))
        let weak = rows[0]!, strong = rows[1]!
        XCTAssertGreaterThan(weak.chances, 0)
        XCTAssertGreaterThan(weak.tries, 0, "the weakest steal now and then")
        XCTAssertGreaterThan(strong.tries, 0, "the strongest steal")
        XCTAssertGreaterThan(weak.thrown + strong.thrown, 0, "and the catcher throws")
        XCTAssertLessThan(Double(weak.tries) / Double(weak.chances), 0.04, "the weakest seldom go")
    }

    /// Computer runners steal third (a lone runner on second) by skill, on the pitches computers of their skill
    /// really throw, over many computers: third is a shorter throw for the catcher than second, so below the top
    /// they go far less often than they steal second, and when they go they are safe above the break-even (about
    /// 7 in 10) from middling skill up; the weakest hardly ever try. Home (a lone runner on third, only the tag) is
    /// almost never tried. Prints the table.
    @MainActor
    func testComputersStealThirdBySkill() async throws {
        let levels = [0.0, 0.15, 0.5, 1.0]
        var second: [Double: (tries: Double, safe: Double)] = [:]
        var third: [Double: (tries: Double, safe: Double)] = [:]
        var home: [Double: (tries: Double, safe: Double)] = [:]
        var lines = ["STEALS planned by base, no outs, no strikes (share of pitches tried, safe): 2nd | 3rd | home"]
        for level in levels {
            let pitches = botPitches(level: level)
            second[level] = try plannedSteals(level: level, pitches: pitches, base: 1)
            third[level] = try plannedSteals(level: level, pitches: pitches, base: 2)
            home[level] = try plannedSteals(level: level, pitches: pitches, base: 3)
            lines.append(String(format: "  skill %.2f: %.3f %.2f | %.4f %.2f | %.4f %.2f", level, second[level]!.tries,
                                second[level]!.safe, third[level]!.tries, third[level]!.safe, home[level]!.tries,
                                home[level]!.safe))
        }
        print(lines.joined(separator: "\n"))
        for level in levels {
            let (two, three, four) = (second[level]!, third[level]!, home[level]!)
            // Thrown out at third, a pitch: whatever the skill, hardly ever (before this, 0.018 at skill 0.15).
            XCTAssertLessThan(three.tries * (1 - three.safe), 0.001, "thrown out at third, skill \(level)")
            XCTAssertLessThan(four.tries, 0.0005, "home is almost never tried, skill \(level)")
            if level < 1 {
                XCTAssertLessThan(three.tries, two.tries * 0.15, "third far less than second, skill \(level)")
            }
        }
        XCTAssertLessThan(third[0]!.tries, 0.003, "the weakest hardly ever go for third")
        XCTAssertLessThan(third[0.15]!.tries, 0.003, "nor do weak computers")
        XCTAssertGreaterThan(third[0.5]!.tries, 0, "middling skill still goes for third now and then")
        XCTAssertGreaterThan(third[0.5]!.safe, 0.7, "and is safe above the break-even when it does")
    }

    /// Steals in whole games between computers of one skill, by the base the lead runner went for: pitches it
    /// could steal on (`chances`), and for each base the pitches it went on, of those the ones the catcher threw
    /// on (nobody put the ball in play or fouled it), and of those the ones the lead runner made.
    @MainActor
    private func stealsByBase(level: Double, games: ClosedRange<UInt64>)
        -> (chances: Int, tries: [Int], thrown: [Int], safe: [Int]) {
        var chances = 0
        var tries = [0, 0, 0, 0, 0], thrown = [0, 0, 0, 0, 0], safe = [0, 0, 0, 0, 0]
        for seed in games {
            let arena = BotArena<Baseball>(skills: Array(repeating: BotSkill(level: level), count: 4), seed: seed)
            var offered = Set<Int>(), went = Set<Int>(), counted = Set<Int>()
            while arena.step(until: 3600) {
                let state = arena.state
                if state.phase == .pitch, B.stealBy(state) != nil { offered.insert(state.pitchNumber) }
                guard let steal = state.steal, let lead = (1...3).last(where: { steal.has($0) }) else { continue }
                if went.insert(steal.pitch).inserted { tries[lead + 1] += 1 }
                if let ends = steal.ends, steal.outAt != nil, counted.insert(steal.pitch).inserted {
                    thrown[lead + 1] += 1
                    if ends[lead] != 0 { safe[lead + 1] += 1 }
                }
            }
            XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
            chances += offered.count
        }
        return (chances, tries, thrown, safe)
    }

    /// In whole games between computers (`SPOONBALL_STEAL_GAMES` games of four computers a skill, 40 unless set;
    /// `SPOONBALL_STEAL_GAMES_FROM` picks other games), by the base the lead runner went for. Prints the table.
    /// Over 80 games when this was written, tries a chance rose with skill (0.004, 0.009, 0.026, 0.037) and steals
    /// of third or home were one in all (before, 33 of 58 tries at skill 0.15 and 18 of 63 at 0.5 were, and skill
    /// 0.5 tried more often than 1.0). Too few throws to compare skills closely, so only the ends are checked.
    @MainActor
    func testComputersStealInGamesByBase() async throws {
        guard B.baseRunning, B.baseStealing else { throw XCTSkip("stealing is off in this run") }
        let env = ProcessInfo.processInfo.environment
        let first = Int(env["SPOONBALL_STEAL_GAMES_FROM"] ?? "") ?? 1
        let count = Int(env["SPOONBALL_STEAL_GAMES"] ?? "") ?? 40
        let games = UInt64(first)...UInt64(first + count - 1)
        var lines = ["STEALS in games \(games) by base (chances, tries/chance; then tries, thrown on, safe to 2nd | 3rd | home):"]
        var rate: [Double: Double] = [:]
        for level in [0.0, 0.15, 0.5, 1.0] {
            let row = stealsByBase(level: level, games: games)
            rate[level] = Double(row.tries.reduce(0, +)) / Double(max(row.chances, 1))
            if level < 1 {
                XCTAssertLessThan(row.tries[3] + row.tries[4], max(3, row.tries[2] / 4),
                                  "below the top, third and home are seldom tried (skill \(level))")
            }
            let all = row.tries.reduce(0, +), thrown = row.thrown.reduce(0, +), safe = row.safe.reduce(0, +)
            let bases = (2...4).map { "\(row.tries[$0]) \(row.thrown[$0]) \(row.safe[$0])" }.joined(separator: " | ")
            lines.append(String(format: "  skill %.2f: %d, %.4f; ", level, row.chances,
                                Double(all) / Double(max(row.chances, 1)))
                         + "\(bases); all \(all) \(thrown) \(safe)"
                         + String(format: " (safe %.2f)", Double(safe) / Double(max(thrown, 1))))
        }
        print(lines.joined(separator: "\n"))
        XCTAssertLessThan(rate[0]!, rate[1]!, "the strongest go more than the weakest")
    }
}
