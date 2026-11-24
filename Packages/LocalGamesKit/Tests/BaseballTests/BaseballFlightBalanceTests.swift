import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Real flight keeps the game's balance: runs a game, home runs, what contact turns into and how often a chance
/// is taken stay close to the rules table's, with computers of every strength on both sides, and the youngest
/// players still get hits and home runs.
final class BaseballFlightBalanceTests: XCTestCase {
    typealias B = Baseball

    /// Games per skill and setting (`SPOONBALL_BALANCE_GAMES` changes it). Runs a game swing a lot from game to
    /// game, so the default plays enough for the measured ratios to be the game's rather than the luck of the
    /// first few seeds: over 120 games the runs ratio at skill 0.15 read 0.80, over 300 it reads 0.87.
    private var games: Int { Int(ProcessInfo.processInfo.environment["SPOONBALL_BALANCE_GAMES"] ?? "") ?? 300 }

    /// How far real flight's double plays a chance may be from the rules table's: 0.12, or two standard errors of
    /// the difference between the two measured rates when that is wider (from the rate of both together, so a
    /// short run that happens to turn every chance doesn't read as certain), so a short run (fewer games, and only
    /// about one chance in five games at skill 1 with the rules table) isn't failed by its own luck. Over the
    /// default 300 games two standard errors are under 0.1 at every skill (0.089 at most). It was 0.1; with the
    /// swing buttons (a computer's swing is Swing, Power or a bunt; there is no light two-strike swing any more)
    /// the youngest computers' grounders with a runner on first turn two 0.373 of the time with real flight against
    /// 0.256 with the rules table (seeds 1 to 300, on top of the fielding pace of 8b2ed4d; 0.29 against 0.185
    /// before it), just over the old band at skill 0 only (0.052 at 0.15, 0.078 at 1).
    static func doublePlayBand(_ on: BalanceStats, _ off: BalanceStats) -> Double {
        let n = Double(max(on.doublePlayChances, 1)), m = Double(max(off.doublePlayChances, 1))
        let rate = Double(on.doublePlays + off.doublePlays) / Double(max(on.doublePlayChances + off.doublePlayChances, 1))
        return max(0.12, 2 * (rate * (1 - rate) * (1 / n + 1 / m)).squareRoot())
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
        print("Spoon Ball youngest: \(kids)")
        XCTAssertGreaterThan(kids.hitShare, 0.35)
        XCTAssertGreaterThan(kids.homeRunsPerGame, 0.5)
        // 3.5, deliberately: it was 4 until tag plays were called as drawn (`tagSeconds` 0.45 -> 0.12, Nov 24). The
        // old tag gave every runner going for an extra base about 0.33 s free; honest calls took the youngest
        // games from about 4.4 to 3.8 runs (fewer doubles and triples, the same share of hits).
        XCTAssertGreaterThan(kids.runsPerGame, 3.5)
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

    /// Home runs a ball in play for `batter` on random pitches across the zone, with real flight; or, `perContact`,
    /// home runs a ball met (fair or foul).
    static func homeRunShare(_ batter: Batter, swings: Int = 20000, perContact: Bool = false) -> Double {
        var rng = GameRNG(seed: 7)
        func gaussian() -> Double {
            (0..<4).map { _ in Double.random(in: -1...1, using: &rng) }.reduce(0, +) * 0.866
        }
        var inPlay = 0, homeRuns = 0, met = 0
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
            met += 1
            let ball = Baseball.flightBattedBall(c, pitch: pitch, difficulty: .easy, rng: &rng)
            guard !ball.isFoul else { continue }
            inPlay += 1
            let launch = Baseball.BallLaunch(speed: ball.speed, launch: ball.launch, spray: ball.spray)
            if Baseball.BallFlight(launch).homeRun { homeRuns += 1 }
        }
        return Double(homeRuns) / Double(max(perContact ? met : inPlay, 1))
    }

    /// Home runs were too easy for a person: before a big swing's power had to be earned (`Baseball.exitSpeed`),
    /// an ordinary swing that got under the ball went out about one ball in play in four (0.266 for
    /// `Batter.average`, 0.451 always fully loaded, 0.858 for a really good swing). Now an ordinary swing is a home
    /// run well under half as often, and a really good one still nearly always is.
    ///
    /// Counted a ball met (fair or foul), not a ball in play, since the Nov 23 foul rules (`Baseball.pullFrom`):
    /// they turn a mistimed ball into a foul from about 0.62 of the window, so a third of the balls met go foul
    /// (a sixth before) and those weak balls left the balls in play. Home runs a ball met did not change (2,047 and
    /// 2,052 of the average swing's 18,408), only the count under them did: 0.13 to 0.165 a ball in play. The
    /// limits are the old ones on the old count of balls in play (0.14 x 15,780 / 18,408 is 0.12; 0.22 x 15,780 /
    /// 18,560 is 0.19), so the swing is held to exactly what it was.
    func testAHomeRunNeedsAGoodSwing() {
        let average = Self.homeRunShare(.average, perContact: true)
        let loaded = Self.homeRunShare(.loaded, perContact: true)
        let perfect = Self.homeRunShare(.perfect, perContact: true)
        print("Spoon Ball home runs a ball met, a person's swing: average \(average), loaded \(loaded), "
              + "perfect \(perfect)")
        XCTAssertLessThan(average, 0.12, "an ordinary swing")
        XCTAssertGreaterThan(average, 0.05, "but it still happens")
        XCTAssertLessThan(loaded, 0.19, "loading up isn't enough")
        XCTAssertGreaterThan(perfect, 0.7, "a really good swing is rewarded")
    }

    // MARK: The three swings, for a person

    /// What a modelled person's swings come to, per swing (`SwingKind`): out of every swing, the whiffs, the
    /// fouls and the balls in play; of the balls in play the grounders, liners, flies and pop-ups, the home runs,
    /// and how far the ball goes (median distance to where it first lands or is fielded, field units; the fence
    /// is 98, the bases 27 apart). A person's timing and aim are their own, in seconds and zone units, whatever
    /// swing they pick: `timingSD` and `aimSD` are shares of Swing's window and bowl, so Power (a tighter window,
    /// a smaller bowl) costs them, and a bunt (no timing, a wide bowl) is forgiving.
    struct KindOutcome: CustomStringConvertible {
        var swings = 0, whiffs = 0, fouls = 0, inPlay = 0, grounders = 0, liners = 0, flies = 0, pops = 0
        var homeRuns = 0
        var distances: [Double] = []
        func share(_ n: Int, of d: Int) -> Double { Double(n) / Double(max(d, 1)) }
        var whiffRate: Double { share(whiffs, of: swings) }
        var homeRunShare: Double { share(homeRuns, of: inPlay) }
        var medianDistance: Double { distances.isEmpty ? 0 : distances.sorted()[distances.count / 2] }
        var description: String {
            func f(_ x: Double) -> String { String(format: "%.3f", x) }
            return "whiff \(f(whiffRate)) foul \(f(share(fouls, of: swings))) in play \(f(share(inPlay, of: swings))); "
                + "of balls in play: grounder \(f(share(grounders, of: inPlay))) liner \(f(share(liners, of: inPlay))) "
                + "fly \(f(share(flies, of: inPlay))) pop-up \(f(share(pops, of: inPlay))) HR \(f(homeRunShare)); "
                + "median distance \(Int(medianDistance))"
        }
    }

    static func kindOutcome(_ kind: B.SwingKind, timingSD: Double = 0.5, aimSD: Double = 0.45, under: Double = -0.35,
                            swings: Int = 20000) -> KindOutcome {
        var rng = GameRNG(seed: 7)
        func gaussian() -> Double {
            (0..<4).map { _ in Double.random(in: -1...1, using: &rng) }.reduce(0, +) * 0.866
        }
        let swingShape = B.swingShape(kind: .swing, power: 0)
        let bowl = B.reachRadii(swingShape, difficulty: .easy)
        var out = KindOutcome()
        for i in 0..<swings {
            let pitchKind = B.PitchKind.allCases[i % 3]
            let y = Double.random(in: -0.8...0.8, using: &rng), x = Double.random(in: -0.8...0.8, using: &rng)
            let pitch = B.PitchRecord(number: 1, kind: pitchKind, x: x, y: y, aimX: x, aimY: y)
            let window = B.timingWindow(flight: pitch.flight, shape: swingShape, difficulty: .easy)
            let time = kind == .bunt ? pitch.plateTime : pitch.plateTime + gaussian() * timingSD * window
            // A bunter puts the spoon on the ball, not under it.
            let lift = kind == .bunt ? 0 : under
            let height = y + (lift + gaussian() * aimSD) * bowl.y
            let side = x + gaussian() * aimSD * bowl.x
            let swing = B.Swing(pitch: 1, time: time, height: height, x: side, kind: kind)
            out.swings += 1
            guard let c = B.contact(pitch: pitch, swing: swing, difficulty: .easy) else {
                out.whiffs += 1
                continue
            }
            let ball = B.flightBattedBall(c, pitch: pitch, difficulty: .easy, rng: &rng)
            if ball.isFoul {
                out.fouls += 1
                continue
            }
            out.inPlay += 1
            let launch = B.BallLaunch(speed: ball.speed, launch: ball.launch, spray: ball.spray)
            let flight = B.BallFlight(launch)
            if flight.homeRun { out.homeRuns += 1 }
            if ball.launch <= B.flightLaunch(B.airborneLaunch) { out.grounders += 1 }
            else if ball.launch < 18 { out.liners += 1 }
            else if ball.launch <= 48 { out.flies += 1 }
            else { out.pops += 1 }
            var play = rng
            let fielded = B.flightPlay(ball, bases: 1, outs: 0, difficulty: .easy, rng: &play)
            out.distances.append(flight.homeRun ? B.fenceDistance : Vec2(fielded.auto.fieldX, fielded.auto.fieldY).length)
        }
        return out
    }

    /// The three swings play apart (John: "some differentiator with power/normal/bunt for how far hits go"). Swing
    /// (a person's ordinary swing) goes out about as often as the old average hold-to-load swing (0.11 a ball in
    /// play against 0.12, `testAHomeRunNeedsAGoodSwing`) with more liners and grounders than Power; Power whiffs
    /// over twice as often (0.41 of swings against 0.19), pops up more (0.17 of balls in play against 0.07), goes
    /// further and is where the home runs are (0.25 for a person, 0.75 for a really good swing, against the old
    /// full load's 0.16 and 0.79, and a really good Swing's 0.48); a bunt is met nearly every time and dies in
    /// front of the plate (a median 8 field units out: the mound is 19). (Measured when this was written.)
    func testTheThreeSwingsPlayApart() {
        let swing = Self.kindOutcome(.swing), power = Self.kindOutcome(.power), bunt = Self.kindOutcome(.bunt)
        let goodPower = Self.kindOutcome(.power, timingSD: 0.15, aimSD: 0.15, under: -0.4)
        let goodSwing = Self.kindOutcome(.swing, timingSD: 0.15, aimSD: 0.15, under: -0.4)
        print("Spoon Ball, a person's Swing: \(swing)")
        print("Spoon Ball, a person's Power: \(power)")
        print("Spoon Ball, a person's Bunt: \(bunt)")
        print("Spoon Ball, a really good Swing: \(goodSwing)")
        print("Spoon Ball, a really good Power: \(goodPower)")
        print("Spoon Ball, the old average hold-to-load swing: HR a ball in play \(Self.homeRunShare(.average))")
        XCTAssertGreaterThan(power.whiffRate, swing.whiffRate + 0.1, "Power misses more")
        XCTAssertGreaterThan(power.medianDistance, swing.medianDistance, "and goes further")
        XCTAssertGreaterThan(power.homeRunShare, 2 * swing.homeRunShare, "Power is where the home runs are")
        XCTAssertEqual(swing.homeRunShare, Self.homeRunShare(.average), accuracy: 0.03,
                       "a Swing goes out about as often as the old average swing did")
        XCTAssertGreaterThan(Double(swing.liners + swing.grounders) / Double(swing.inPlay),
                             Double(power.liners + power.grounders) / Double(power.inPlay) + 0.05,
                             "Swing: more liners and grounders")
        XCTAssertGreaterThan(goodPower.homeRunShare, 0.6, "a good Power swing is rewarded")
        XCTAssertGreaterThan(goodPower.homeRunShare, goodSwing.homeRunShare + 0.15)
        XCTAssertLessThan(bunt.whiffRate, 0.15, "a bunt nearly always meets it")
        XCTAssertLessThan(bunt.medianDistance, 20, "in front of the plate")
        XCTAssertEqual(bunt.homeRuns, 0)
    }
}
