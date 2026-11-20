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
            // The play is decided on the fielder's exact reach; the chance carries it rounded (0.1 m, 0.01 s).
            let margin = B.turnMargin(fieldTime: chance.time, from: chance.point)
            guard abs(margin) > 0.01 else { continue }
            let turns = margin > 0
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
        XCTAssertTrue((0.4...0.8).contains(share), "double plays per chance \(share)")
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
}
