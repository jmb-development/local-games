import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// The shared animation math every phone draws from, and the fielding outcomes behind it.
final class BaseballMotionTests: XCTestCase {
    typealias B = Baseball

    func testPitchFlightEndsOnItsSpot() {
        for kind in B.PitchKind.allCases {
            let p = B.PitchRecord(number: 1, kind: kind, x: -0.6, y: 0.4, aimX: 0, aimY: 0)
            let windup = B.pitchPoint(p, at: 0.2)
            XCTAssertFalse(windup.released)
            let atPlate = B.pitchPoint(p, at: p.plateTime)
            XCTAssertEqual(atPlate.x, -0.6, accuracy: 1e-9)
            XCTAssertEqual(atPlate.y, 0.4, accuracy: 1e-9)
            XCTAssertEqual(atPlate.depth, 1, accuracy: 1e-9)
            let mid = B.pitchPoint(p, at: B.windup + kind.flight / 2)
            XCTAssertEqual(mid.depth, 0.5, accuracy: 1e-9)
        }
        // A Swirl leaves the hand heading out wide on the first-base side, past both its release and its spot,
        // then sweeps back across onto the spot (its sidespin breaks toward third base).
        let swirl = B.PitchRecord(number: 1, kind: .swirl, x: 0.5, y: 0, aimX: 0, aimY: 0)
        XCTAssertGreaterThan(B.pitchPoint(swirl, at: B.windup + 0.3).x, B.releasePoint.x + 0.3,
                             "a Swirl sweeps out wide first")
        XCTAssertGreaterThan(B.pitchPoint(swirl, at: B.windup + 0.5).x, 0.5 + 0.8, "still well wide at halfway")
    }

    /// Over many swings: every kind of play happens, a good share hangs on a fielding tap, and the hit rate
    /// depends on the fielders (all taps made versus none) while staying in a sensible range.
    func testFieldingOutcomesCoverTheGame() {
        var rng = GameRNG(seed: 1)
        var kinds: [B.HitKind: Int] = [:]
        var fouls = 0, fair = 0, chances = 0, dives = 0, hitsIfFielded = 0, hitsIfMissed = 0
        for _ in 0..<4000 {
            let y = Double.random(in: -1...1, using: &rng)
            let pitch = B.PitchRecord(number: 1, kind: .swirl, x: 0, y: y, aimX: 0, aimY: y)
            let late = Double.random(in: -0.2...0.2, using: &rng)
            let swing = B.Swing(pitch: 1, time: pitch.plateTime + late)
            guard let contact = B.contact(pitch: pitch, swing: swing, difficulty: .easy) else { continue }
            let ball = B.battedBall(contact, pitch: pitch, difficulty: .easy, rng: &rng)
            if ball.isFoul { fouls += 1; continue }
            fair += 1
            let bases = Int.random(in: 0...7, using: &rng), outs = Int.random(in: 0...2, using: &rng)
            let auto = B.fieldBall(ball, bases: bases, outs: outs, rng: &rng)
            var endings = [auto]
            if let contest = B.fieldingChance(ball, auto: auto, bases: bases, outs: outs, difficulty: .easy, rng: &rng) {
                chances += 1
                if contest.chance.dive { dives += 1 }
                XCTAssertFalse(contest.fielded.kind.isHit)
                XCTAssertTrue(contest.missed.kind.isHit)
                XCTAssertGreaterThan(contest.chance.window, 0.05)
                XCTAssertLessThan(contest.chance.window, 0.4, "generous for kids, still a timing test")
                endings = [contest.fielded, contest.missed]
                if contest.fielded.kind.isHit { hitsIfFielded += 1 }
                hitsIfMissed += 1
            } else if auto.kind.isHit {
                hitsIfFielded += 1
                hitsIfMissed += 1
            }
            for hit in endings {
                kinds[hit.kind, default: 0] += 1
                XCTAssertEqual(hit.runners.count, 4)
                // As long as the rules' runners take to get where they are going (`settledRunEnd`: a triple's
                // batter is on third `batterReaches(3)` after the crack), then a beat; never longer.
                XCTAssertTrue(hit.duration > 1, "\(hit.kind) \(hit.duration)")
                XCTAssertLessThanOrEqual(hit.duration, max(5, (B.settledRunEnd(hit) ?? 0) + B.trotSettle) + 1e-9,
                                         "\(hit.kind)")
                XCTAssertLessThanOrEqual(hit.duration, B.batterReaches(3) + B.trotSettle + 1e-9, "\(hit.kind)")
                // Animation stays finite and ends where the record says.
                let (end, height) = B.ballInPlay(hit, at: hit.duration)
                XCTAssertTrue(end.x.isFinite && end.y.isFinite && height.isFinite)
            }
        }
        let caughtRate = Double(hitsIfFielded) / Double(fair), droppedRate = Double(hitsIfMissed) / Double(fair)
        print("Spoon Ball outcomes: \(kinds.sorted { $0.value > $1.value }.map { "\($0.key)=\($0.value)" }), fouls=\(fouls), chances \(Double(chances) / Double(fair)) (dives \(dives)), hit rate \(caughtRate) if every chance is taken, \(droppedRate) if none")
        for kind in [B.HitKind.single, .double, .homeRun, .groundOut, .flyOut, .lineOut] {
            XCTAssertGreaterThan(kinds[kind] ?? 0, 0, "\(kind) never happens")
        }
        XCTAssertGreaterThan(Double(chances) / Double(fair), 0.35, "the fielders have plenty to do")
        XCTAssertGreaterThan(caughtRate, 0.15)
        XCTAssertLessThan(caughtRate, 0.55)
        XCTAssertGreaterThan(droppedRate, caughtRate + 0.2)
    }

    /// A Perfect swing at a high pitch can leave the park; at a low one it stays in.
    func testPerfectSwingOnAHighPitchCanLeaveThePark() {
        var rng = GameRNG(seed: 2)
        func homers(y: Double) -> Int {
            let pitch = B.PitchRecord(number: 1, kind: .sizzler, x: 0, y: y, aimX: 0, aimY: y)
            var n = 0
            for _ in 0..<50 {
                let contact = B.contact(pitch: pitch, swing: B.Swing(pitch: 1, time: pitch.plateTime), difficulty: .easy)!
                let ball = B.battedBall(contact, pitch: pitch, difficulty: .easy, rng: &rng)
                if !ball.isFoul, B.fieldBall(ball, bases: 0, outs: 0, rng: &rng).kind == .homeRun { n += 1 }
            }
            return n
        }
        XCTAssertGreaterThan(homers(y: 0.7), 25)
        XCTAssertEqual(homers(y: -0.8), 0)
    }

    /// The preview flight leaves the spoon along the same line the host's ball will take (before its spread).
    func testPreviewFlightStartsOnTheSpoon() {
        let ball = B.BattedBall(speed: 50, launch: 20, spray: -10, isFoul: false)
        let start = B.previewFlight(ball, at: 0)
        XCTAssertEqual(start.position.length, 0, accuracy: 1e-9)
        XCTAssertEqual(start.height, 1, accuracy: 1e-9)
        let later = B.previewFlight(ball, at: 0.2)
        XCTAssertLessThan(later.position.x, 0, "pulled to left field")
        XCTAssertGreaterThan(later.height, 1)
    }

    /// The fielder on a chance gets to the glove spot with the ball.
    func testChanceFielderArrivesWithTheBall() {
        let chance = B.FieldChance(fielder: 4, x: -6, y: 30, time: 0.9, window: 0.2, hang: 0, dive: false)
        XCTAssertEqual((B.fielderPosition(4, hit: nil, chance: chance, at: 0) - B.fielderHomes[4]).length, 0, accuracy: 1e-9)
        XCTAssertLessThan((B.fielderPosition(4, hit: nil, chance: chance, at: chance.time) - chance.point).length, 1e-6)
        XCTAssertEqual((B.fielderPosition(7, hit: nil, chance: chance, at: 0.5) - B.fielderHomes[7]).length, 0, accuracy: 1e-9)
        XCTAssertLessThan((B.ballToGlove(chance, at: chance.time).position - chance.point).length, 1e-9)
        // The batter runs it out meanwhile, at the rules' pace (`batterRun`), up to a cautious turn past first.
        XCTAssertEqual(B.pendingRunner(start: 0, at: 2), B.batterRun(at: 2), accuracy: 1e-9)
        XCTAssertEqual(B.pendingRunner(start: 0, at: 5), B.pendingBatterTop, accuracy: 1e-9)
    }

    func testForceAdvance() {
        XCTAssertEqual(B.forceAdvance(bases: 0).bases, 1)
        XCTAssertEqual(B.forceAdvance(bases: 1).bases, 3)
        XCTAssertEqual(B.forceAdvance(bases: 2).bases, 3)
        XCTAssertEqual(B.forceAdvance(bases: 4).bases, 5)
        XCTAssertEqual(B.forceAdvance(bases: 5).bases, 7)
        XCTAssertEqual(B.forceAdvance(bases: 7).bases, 7)
        XCTAssertEqual(B.forceAdvance(bases: 7).runs, 1)
        XCTAssertEqual(B.forceAdvance(bases: 6).runs, 0)
    }

    /// A runner waiting on a base leads off it, and the play starts from that spot (no jump back to the bag), both
    /// while a fielding chance is open and once the play is settled.
    func testRunnersStartFromTheirLeadOff() {
        let hit = B.HitRecord(kind: .single, speed: 40, launch: 10, spray: 0, hang: 1, distance: 50, fielder: 7,
                              fieldX: 0, fieldY: 60, fieldTime: 2, runners: [1, 2, 3, 4], runs: 1)
        for base in 1...3 {
            let lead = Double(base) + B.leadOff(base: base)
            XCTAssertGreaterThan(B.leadOff(base: base), 0)
            XCTAssertEqual(B.runner(start: base, end: min(base + 1, 4), hit: hit, at: 0).s, lead, accuracy: 1e-9)
            XCTAssertEqual(B.pendingRunner(start: base, at: 0), lead, accuracy: 1e-9)
            XCTAssertEqual(B.runner(start: base, end: min(base + 1, 4), hit: hit, at: 10).s, Double(min(base + 1, 4)), accuracy: 1e-9)
        }
        XCTAssertEqual(B.leadOff(base: 0), 0, "the batter starts at home")
        XCTAssertEqual(B.runner(start: 0, end: 1, hit: hit, at: 0).s, 0, accuracy: 1e-9)
    }

    func testBasePath() {
        XCTAssertEqual(B.basePath(0), .zero)
        XCTAssertEqual(B.basePath(4).length, 0, accuracy: 1e-9)
        XCTAssertEqual((B.basePath(1) - B.basePosition(1)).length, 0, accuracy: 1e-9)
        XCTAssertEqual((B.basePath(2.5) - Vec2.lerp(B.basePosition(2), B.basePosition(3), 0.5)).length, 0, accuracy: 1e-9)
    }
}
