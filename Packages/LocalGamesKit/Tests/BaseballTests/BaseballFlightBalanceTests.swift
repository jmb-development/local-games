import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Real flight keeps the game's balance: runs a game, home runs, what contact turns into and how often a chance
/// is taken stay close to the rules table's, with computers of every strength on both sides, and the youngest
/// players still get hits and home runs.
final class BaseballFlightBalanceTests: XCTestCase {
    /// Games per skill and setting (`SPOONBALL_BALANCE_GAMES` changes it). Runs a game swing a lot from game to
    /// game, so the default plays enough for the measured ratios to be the game's rather than the luck of the
    /// first few seeds: over 120 games the runs ratio at skill 0.15 read 0.80, over 300 it reads 0.87.
    private var games: Int { Int(ProcessInfo.processInfo.environment["SPOONBALL_BALANCE_GAMES"] ?? "") ?? 300 }

    /// How far real flight's double plays a chance may be from the rules table's: 0.1, or two standard errors of
    /// the difference between the two measured rates when that is wider (from the rate of both together, so a
    /// short run that happens to turn every chance doesn't read as certain), so a short run (fewer games, and only
    /// about one chance in five games at skill 1 with the rules table) isn't failed by its own luck. Over the
    /// default 300 games two standard errors are under 0.1 at every skill (0.089 at most), so the band there is
    /// 0.1.
    static func doublePlayBand(_ on: BalanceStats, _ off: BalanceStats) -> Double {
        let n = Double(max(on.doublePlayChances, 1)), m = Double(max(off.doublePlayChances, 1))
        let rate = Double(on.doublePlays + off.doublePlays) / Double(max(on.doublePlayChances + off.doublePlayChances, 1))
        return max(0.1, 2 * (rate * (1 - rate) * (1 / n + 1 / m)).squareRoot())
    }

    // One test per skill, and one for the youngest players, so `swift test --parallel` plays them side by side: the
    // same games from the same seeds as when they were one test, every band as it was. Fewer games won't do: over
    // 300 games the runs and hits bands at skills 0 and 0.15 already have little room to spare on some seed ranges
    // (seeds 1 to 300 leave 10% of the hits band at skill 0), and over 200 or 150 a third or more of seed ranges
    // fail one.
    func testRealFlightKeepsTheBalanceAtTheBottomOfTheRange() throws { try checkTheBalance(skill: 0) }

    func testRealFlightKeepsTheBalanceLowInTheRange() throws { try checkTheBalance(skill: 0.15) }

    func testRealFlightKeepsTheBalanceAtTheTopOfTheRange() throws { try checkTheBalance(skill: 1) }

    func checkTheBalance(skill: Double) throws {
        let off = try BalanceRun.measure(skill: skill, flight: false, games: games)
        let on = try BalanceRun.measure(skill: skill, flight: true, games: games)
        print("Spoon Ball balance skill \(skill) flight off: \(off)")
        print("Spoon Ball balance skill \(skill) flight on:  \(on)")
        print("Spoon Ball balance skill \(skill) double-play band \(String(format: "%.3f", Self.doublePlayBand(on, off)))")
        let label = "skill \(skill)"
        XCTAssertEqual(on.runsPerGame / off.runsPerGame, 1, accuracy: 0.2, "runs a game, \(label)")
        XCTAssertEqual(on.homeRunShare, off.homeRunShare, accuracy: 0.02, "home runs a ball in play, \(label)")
        XCTAssertEqual(on.hitShare, off.hitShare, accuracy: 0.05, "hits a ball in play, \(label)")
        XCTAssertEqual(on.foulShare, off.foulShare, accuracy: 0.03, "fouls a contact, \(label)")
        XCTAssertEqual(on.catchRate, off.catchRate, accuracy: 0.05, "chances taken, \(label)")
        XCTAssertEqual(on.chancesPerBall, off.chancesPerBall, accuracy: 0.15, "chances a ball in play, \(label)")
        // About as many grounders with a runner on first turn two as with the rules table (within
        // `doublePlayBand`, 0.1 over 300 games: 0.56, 0.58 and 0.97 against 0.54, 0.58 and 0.91 when this was
        // written; 0.77, 0.79 and 0.99 before the relay), and the others are ground outs or force outs. Enough
        // chances on both sides for the rates to mean something, in proportion to the games played (over 300:
        // more than 100 with real flight, more than 30 with the rules table; there were 200 to 315, and 58 to
        // 255).
        XCTAssertGreaterThan(on.doublePlayChances, games / 3, label)
        XCTAssertGreaterThan(off.doublePlayChances, games / 10, label)
        XCTAssertEqual(on.doublePlayRate, off.doublePlayRate, accuracy: Self.doublePlayBand(on, off),
                       "double plays a chance, \(label)")
        XCTAssertGreaterThan(on.groundOutsAdvancing + on.forceOuts, 0, label)
        // Every kind of hit still happens.
        XCTAssertGreaterThan(on.singles, 0, label)
        XCTAssertGreaterThan(on.doubles, 0, label)
        XCTAssertGreaterThan(on.triples, 0, label)
        XCTAssertGreaterThan(on.homeRuns, 0, label)
    }

    /// The youngest players (computers at the bottom of the range) still get plenty of hits and home runs.
    func testTheYoungestStillGetHitsAndHomeRuns() throws {
        let kids = try BalanceRun.measure(skill: 0, flight: true, games: games, firstSeed: 1000)
        XCTAssertGreaterThan(kids.hitShare, 0.35)
        XCTAssertGreaterThan(kids.homeRunsPerGame, 0.5)
        XCTAssertGreaterThan(kids.runsPerGame, 4)
        // Not every grounder with a runner on first is two for the youngest: a ground out with the runner moving
        // up, and the lead runner forced, both happen.
        XCTAssertGreaterThan(kids.groundOutsAdvancing, games / 30)
        XCTAssertGreaterThan(kids.forceOuts, games / 30)
        XCTAssertLessThan(kids.doublePlayRate, 0.7)
    }

    // MARK: A home run needs a good swing

    /// A modelled person at bat (not a computer): swings timed `timingSD` of the timing window either side of the
    /// plate (a normal spread), the ring `aimSD` of its radius off the ball each way and `under` of its half-height
    /// under it on average (a person soon learns that under the ball lifts it), at a power anywhere in `power`.
    struct Batter {
        var timingSD: Double, aimSD: Double, under: Double, power: ClosedRange<Double>
        /// An ordinary swing from someone who has played a few games: in time most of the time (about half of
        /// them Perfect), the ring on the ball and a little under it to lift it, loaded anywhere from light to full.
        static let average = Batter(timingSD: 0.5, aimSD: 0.45, under: -0.35, power: 0.3...1)
        /// The same, always fully loaded.
        static let loaded = Batter(timingSD: 0.5, aimSD: 0.45, under: -0.35, power: 0.85...1)
        /// A really good swing: right on time, the ball in the middle of the ring and just under it, fully loaded.
        static let perfect = Batter(timingSD: 0.1, aimSD: 0.1, under: -0.4, power: 0.95...1)
    }

    /// Home runs a ball in play for `batter` on random pitches across the zone, with real flight.
    static func homeRunShare(_ batter: Batter, swings: Int = 20000) -> Double {
        var rng = GameRNG(seed: 7)
        func gaussian() -> Double {
            (0..<4).map { _ in Double.random(in: -1...1, using: &rng) }.reduce(0, +) * 0.866
        }
        var inPlay = 0, homeRuns = 0
        for i in 0..<swings {
            let kind = Baseball.PitchKind.allCases[i % 3]
            let y = Double.random(in: -0.8...0.8, using: &rng), x = Double.random(in: -0.8...0.8, using: &rng)
            let pitch = Baseball.PitchRecord(number: 1, kind: kind, x: x, y: y, aimX: x, aimY: y)
            let power = Double.random(in: batter.power, using: &rng)
            let window = Baseball.timingWindow(flight: pitch.flight, power: power, difficulty: .easy)
            let scale = Baseball.reachScale(power: power)
            let time = pitch.plateTime + gaussian() * batter.timingSD * window
            let height = y + (batter.under + gaussian() * batter.aimSD) * Baseball.reachHeight * scale
            let side = x + gaussian() * batter.aimSD * Baseball.reachWidth * scale
            let swing = Baseball.Swing(pitch: 1, time: time, height: height, power: power, x: side)
            guard let c = Baseball.contact(pitch: pitch, swing: swing, difficulty: .easy) else { continue }
            let ball = Baseball.flightBattedBall(c, pitch: pitch, difficulty: .easy, rng: &rng)
            guard !ball.isFoul else { continue }
            inPlay += 1
            let launch = Baseball.BallLaunch(speed: ball.speed, launch: ball.launch, spray: ball.spray)
            if Baseball.BallFlight(launch).homeRun { homeRuns += 1 }
        }
        return Double(homeRuns) / Double(max(inPlay, 1))
    }

    /// Home runs were too easy for a person: before a big swing's power had to be earned (`Baseball.exitSpeed`),
    /// an ordinary swing that got under the ball went out about one ball in play in four (0.266 for
    /// `Batter.average`, 0.451 always fully loaded, 0.858 for a really good swing). Now an ordinary swing is a home
    /// run well under half as often, and a really good one still nearly always is.
    func testAHomeRunNeedsAGoodSwing() {
        let average = Self.homeRunShare(.average), loaded = Self.homeRunShare(.loaded)
        let perfect = Self.homeRunShare(.perfect)
        print("Spoon Ball home runs a ball in play, a person's swing: average \(average), loaded \(loaded), "
              + "perfect \(perfect)")
        XCTAssertLessThan(average, 0.14, "an ordinary swing")
        XCTAssertGreaterThan(average, 0.05, "but it still happens")
        XCTAssertLessThan(loaded, 0.22, "loading up isn't enough")
        XCTAssertGreaterThan(perfect, 0.7, "a really good swing is rewarded")
    }
}
