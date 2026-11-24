import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Double plays with real flight: a grounder with a runner on first and fewer than two outs turns two only when the
/// relay through second (the feed, the turn, the throw across) beats the batter, so it hangs on how soon and where
/// the ball was fielded. The rest are ground outs with the runner moving up, or the lead runner forced; a wide
/// throw is a fielder's choice. The rules table keeps its own test.
final class BaseballDoublePlayTests: XCTestCase {
    typealias B = Baseball

    private let launch = B.BallLaunch(speed: 40, launch: -5, spray: -20)

    private func choice(_ targets: [Int], auto: Int) -> B.ThrowChoice {
        B.ThrowChoice(targets: targets, auto: auto, opens: 1, window: B.throwWindow, thrower: PlayerID("p2"))
    }

    /// Real flight's grounders with a runner on first and fewer than two outs that an infielder fields cleanly.
    private var doublePlayChances: [(play: BaseballFlightTests.Play, chance: B.FieldChance, fielded: B.HitRecord)] {
        BaseballFlightTests.plays.compactMap { play in
            guard let contest = play.contest, contest.chance.hang == 0, contest.chance.foul != true,
                  play.bases & 1 != 0, play.outs < 2 else { return nil }
            return (play, contest.chance, contest.fielded)
        }
    }

    func testTheRelayIsThePlainSum() {
        let point = Vec2(-8.5, 37)
        let feed = (B.basePosition(2) - point).length / B.throwSpeed + B.throwRelease
        let across = (B.basePosition(1) - B.basePosition(2)).length / B.throwSpeed
        XCTAssertEqual(B.turnMargin(fieldTime: 0.7, from: point),
                       B.runnerToFirst - (0.7 + feed + B.doublePlayTurn + across), accuracy: 1e-9)
        XCTAssertEqual(B.turnMargin(fieldTime: 0.7, from: point, late: B.slowThrowSeconds),
                       B.turnMargin(fieldTime: 0.7, from: point) - B.slowThrowSeconds, accuracy: 1e-9,
                       "a slow throw off the meter counts in the relay too")
    }

    func testWithRealFlightTheTurnHangsOnWhereAndWhenTheBallWasFielded() {
        // The shortstop, near second, gets to it quickly: two.
        let quick = B.FieldChance(fielder: 4, x: -8.5, y: 37, time: 0.7, window: 0.26, hang: 0, dive: false,
                                  flight: launch)
        XCTAssertGreaterThan(B.turnMargin(fieldTime: quick.time, from: quick.point), 0)
        XCTAssertEqual(B.throwPlay(chance: quick, choice: choice([1, 2], auto: 2), to: 2, bases: 1, outs: 0).kind,
                       .doublePlay)
        // The third baseman, a long feed from second, a moment later: the runner from first is out at second and
        // the batter is safe. The rules table, on the same numbers, still turns two (its out at first has
        // `doublePlayMargin` to spare), as it always has.
        let far = B.FieldChance(fielder: 5, x: -20, y: 25, time: 0.8, window: 0.26, hang: 0, dive: false,
                                flight: launch)
        XCTAssertLessThan(B.turnMargin(fieldTime: far.time, from: far.point), 0)
        let forced = B.throwPlay(chance: far, choice: choice([1, 2], auto: 1), to: 2, bases: 1, outs: 0)
        XCTAssertEqual(forced.kind, .forceOut)
        XCTAssertEqual(forced.runners, [1, 0, 2, 3])
        var table = far
        table.flight = nil
        XCTAssertGreaterThan(B.forceMargin(fieldTime: far.time, from: far.point, to: 1), B.doublePlayMargin)
        XCTAssertEqual(B.throwPlay(chance: table, choice: choice([1, 2], auto: 2), to: 2, bases: 1, outs: 0).kind,
                       .doublePlay)
        // The same ball a moment sooner turns two.
        XCTAssertTrue(B.turnsTwo(fieldTime: 0.6, from: far.point, realFlight: true))
        XCTAssertFalse(B.turnsTwo(fieldTime: far.time, from: far.point, realFlight: true))
        // The computer fielder takes the lead runner when two can't be turned, and two when they can.
        XCTAssertEqual(B.bestThrow(chance: far, choice: choice([1, 2], auto: 1), bases: 1, outs: 0), 2)
        XCTAssertEqual(B.bestThrow(chance: quick, choice: choice([1, 2], auto: 2), bases: 1, outs: 0), 2)
    }

    /// On thousands of real-flight grounders: a double play exactly when the relay beats the batter, otherwise the
    /// batter out at first with the runner moving up to second; both happen often, and the share that turns two
    /// is in a stated band (0.63 when this was written; it was every one before the relay).
    func testRealFlightGroundersTurnTwoOnlyWhenTheRelayBeatsTheBatter() {
        var doublePlays = 0, groundOuts = 0
        for (play, chance, fielded) in doublePlayChances {
            let what = "\(play.launch) bases \(play.bases) outs \(play.outs)"
            // Exactly, on every play: the host races the spot and time the chance carries.
            let turns = B.turnMargin(fieldTime: chance.time, from: chance.point) > 0
            switch fielded.kind {
            case .doublePlay:
                doublePlays += 1
                XCTAssertTrue(turns, what)
                XCTAssertEqual(fielded.outs, 2, what)
            case .groundOut:
                groundOuts += 1
                XCTAssertFalse(turns, what)
                XCTAssertEqual(fielded.outs, 1, what)
                XCTAssertEqual(fielded.runners[0], 0, "the batter is out at first, \(what)")
                XCTAssertEqual(fielded.runners[1], 2, "the runner from first moves up, \(what)")
            default:
                XCTFail("\(fielded.kind), \(what)")
            }
            // A throw to second decides the same way as the play nobody picked.
            if let targets = B.throwTargets(for: fielded, bases: play.bases) {
                let pick = choice(targets.targets, auto: targets.auto)
                let second = B.throwPlay(chance: chance, choice: pick, to: 2, bases: play.bases, outs: play.outs)
                XCTAssertEqual(second.kind, turns ? .doublePlay : .forceOut, what)
            }
        }
        XCTAssertGreaterThan(doublePlays, 50)
        XCTAssertGreaterThan(groundOuts, 50)
        let share = Double(doublePlays) / Double(doublePlays + groundOuts)
        // 0.89 since Nov 23: the mistimed grounders pulled to the corners (the slow ones to turn) now go foul.
        XCTAssertTrue((0.4...0.93).contains(share), "double plays per chance \(share)")
    }

    /// Every real-flight grounder with a throw to pick, with any runners and outs: the race to the usual base
    /// (`throwPlay`, what the throw pad and the computer fielder go by) is exactly the play the host decided, on
    /// every play (the rules table's agree all but at the rounding edges).
    func testTheRaceToTheUsualBaseIsTheHostsPlayOnEveryRealFlightGrounder() {
        var checked = 0
        for play in BaseballFlightTests.plays {
            guard let contest = play.contest, contest.chance.hang == 0, contest.chance.foul != true,
                  let targets = B.throwTargets(for: contest.fielded, bases: play.bases) else { continue }
            let what = "\(play.launch) bases \(play.bases) outs \(play.outs)"
            let pick = choice(targets.targets, auto: targets.auto)
            let race = B.throwPlay(chance: contest.chance, choice: pick, to: targets.auto, bases: play.bases,
                                   outs: play.outs)
            var raced = contest.fielded
            B.settle(&raced, runners: race.runners, bases: play.bases)
            XCTAssertEqual(race.kind, contest.fielded.kind, what)
            XCTAssertEqual(raced.runners, contest.fielded.runners, what)
            checked += 1
        }
        XCTAssertGreaterThan(checked, 300)
    }

    /// Grounders right at the double-play cut-off: the host, the throw pad and the computer fielder agree on them,
    /// with any runner on first and fewer than two outs. (A sweep once found seven where the host turned two from
    /// the fielder's exact reach and the race from the rounded chance didn't.) The edges are found here, not
    /// recorded: along a few grounders' speeds, wherever the turn flips, the speed is narrowed to the flip and the
    /// balls just either side of it are checked.
    func testAtTheCutOffTheHostAndTheThrowersAgree() {
        typealias Grounder = (chance: B.FieldChance, fielded: B.HitRecord, targets: [Int], auto: Int)
        func grounder(_ speed: Double, _ launch: Double, _ spray: Double, bases: Int, outs: Int) -> Grounder? {
            let ball = B.BattedBall(speed: speed, launch: launch, spray: spray, isFoul: false, real: true)
            var rng = GameRNG(seed: 1)
            let play = B.flightPlay(ball, bases: bases, outs: outs, difficulty: .easy, rng: &rng)
            guard let contest = play.contest, contest.chance.hang == 0,
                  let targets = B.throwTargets(for: contest.fielded, bases: bases) else { return nil }
            return (contest.chance, contest.fielded, targets.targets, targets.auto)
        }
        func turns(_ g: Grounder) -> Bool { B.turnMargin(fieldTime: g.chance.time, from: g.chance.point) > 0 }
        var checked = 0
        for spray in [-38.0, -20, 0, 20, 38] {
            for launch in [-15.0, 3] {
                for (bases, outs) in [(1, 0), (3, 1), (7, 0)] {
                    var last: (speed: Double, turns: Bool)?
                    for speed in stride(from: 20.0, through: 60, by: 1) {
                        guard let g = grounder(speed, launch, spray, bases: bases, outs: outs) else { last = nil; continue }
                        let now = turns(g)
                        defer { last = (speed, now) }
                        guard let before = last, before.turns != now else { continue }
                        // Narrow to the flip, then check the balls just either side of it.
                        var lo = before.speed, hi = speed
                        for _ in 0..<30 {
                            let mid = (lo + hi) / 2
                            guard let m = grounder(mid, launch, spray, bases: bases, outs: outs) else { break }
                            if turns(m) == before.turns { lo = mid } else { hi = mid }
                        }
                        for edge in [lo, hi] {
                            guard let g = grounder(edge, launch, spray, bases: bases, outs: outs) else { continue }
                            let what = "speed \(edge) launch \(launch) spray \(spray) bases \(bases) outs \(outs)"
                            let chance = g.chance
                            let turns = turns(g)
                            XCTAssertEqual(g.fielded.kind, turns ? .doublePlay : .groundOut, what)
                            let pick = choice(g.targets, auto: g.auto)
                            let race = B.throwPlay(chance: chance, choice: pick, to: g.auto, bases: bases, outs: outs)
                            XCTAssertEqual(race.kind, g.fielded.kind, what)
                            if turns {
                                XCTAssertEqual(B.bestThrow(chance: chance, choice: pick, bases: bases, outs: outs), 2, what)
                            }
                            checked += 1
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(checked, 4, "enough edges found to check")
    }

    /// A fielder's choice with real flight: a wide throw (the throw meter) on a real-flight grounder gets nobody,
    /// and everyone forced moves up.
    func testAWideThrowOnARealFlightGrounderIsAFieldersChoice() {
        var choices = 0
        for (play, chance, fielded) in doublePlayChances {
            guard let targets = B.throwTargets(for: fielded, bases: play.bases) else { continue }
            let pick = choice(targets.targets, auto: targets.auto)
            for base in targets.targets where base > 1 {
                let wide = B.throwResult(fielded, chance: chance, choice: pick, to: base, at: pick.opens + 0.5,
                                         bases: play.bases, outs: play.outs, strength: .wide)
                XCTAssertEqual(wide.kind, .fieldersChoice)
                XCTAssertEqual(wide.outs, 0)
                XCTAssertEqual(wide.runners[0], 1, "the batter is safe at first")
                choices += 1
            }
        }
        XCTAssertGreaterThan(choices, 50)
    }

    /// With the bases loaded and one out, a double play forces the runner from second to third, so the runner from
    /// third is forced home (the run doesn't count: it's the third out). They used to stay on third with the runner
    /// from second, two runners on one base, drawn that way for the play's last moments. Checked on every way a
    /// double play is made: the rules table (`fieldBall`), real flight (`flightPlay`) and a throw to second
    /// (`throwPlay`, either way); no play from any of them ever ends with two runners on one base.
    func testABasesLoadedDoublePlayNeverPutsTwoRunnersOnThird() {
        func twoOnOneBase(_ runners: [Int]) -> Bool {
            let on = runners.filter { (1...3).contains($0) }
            return Set(on).count != on.count
        }
        func check(_ runners: [Int], _ kind: B.HitKind, bases: Int, outs: Int, _ what: String) -> Bool {
            XCTAssertFalse(twoOnOneBase(runners), "\(what): \(kind) \(runners), bases \(bases) outs \(outs)")
            guard kind == .doublePlay, bases == 7, outs < 2 else { return false }
            XCTAssertEqual(runners, [0, 0, 3, 4], "\(what), outs \(outs)")
            return true
        }
        var table = 0, flight = 0, thrown = 0
        // The rules table, on a sweep of grounders.
        var rng = GameRNG(seed: 41)
        for speed in stride(from: 10.0, through: 60, by: 2.5) {
            for spray in stride(from: -44.0, through: 44, by: 4) {
                let ball = B.BattedBall(speed: speed, launch: -4, spray: spray, isFoul: false)
                for bases in 1...7 {
                    for outs in 0...2 {
                        let record = B.fieldBall(ball, bases: bases, outs: outs, rng: &rng)
                        if check(record.runners, record.kind, bases: bases, outs: outs, "table") { table += 1 }
                    }
                }
            }
        }
        // Real flight, on the flight tests' balls with every setup.
        for play in BaseballFlightTests.plays.prefix(1500) {
            for bases in 1...7 {
                for outs in 0...2 {
                    var r = GameRNG(seed: UInt64(bases * 3 + outs))
                    let result = B.flightPlay(play.ball, bases: bases, outs: outs, difficulty: .easy, rng: &r)
                    for record in [result.auto, result.contest?.fielded].compactMap({ $0 }) {
                        if check(record.runners, record.kind, bases: bases, outs: outs, "flight") { flight += 1 }
                    }
                }
            }
        }
        // A throw to second, with real flight and with the rules table, on real-flight grounders.
        for (_, chance, _) in doublePlayChances.prefix(400) {
            var tableChance = chance
            tableChance.flight = nil
            for c in [chance, tableChance] {
                for outs in 0...1 {
                    let play = B.throwPlay(chance: c, choice: choice([1, 2, 3, 4], auto: 2), to: 2, bases: 7,
                                           outs: outs)
                    if check(play.runners, play.kind, bases: 7, outs: outs, "throw") { thrown += 1 }
                }
            }
        }
        XCTAssertGreaterThan(table, 10)
        XCTAssertGreaterThan(flight, 10)
        XCTAssertGreaterThan(thrown, 10)
    }
}
