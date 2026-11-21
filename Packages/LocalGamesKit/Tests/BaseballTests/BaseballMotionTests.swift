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
            // Easing into the plate (`PitchFlight.progress`): 0.55 of the way there halfway in time, while the
            // timing ring is halfway closed.
            let mid = B.pitchPoint(p, at: B.windup + kind.flight / 2)
            XCTAssertEqual(mid.depth, 0.5 + (1 - B.PitchFlight.plateSpeedShare) / 8, accuracy: 1e-9)
            XCTAssertEqual(B.ringClosure(p, at: B.windup + kind.flight / 2), 0.5, accuracy: 1e-9)
            XCTAssertEqual(B.pitchPoint(p, at: B.windup).depth, 0, accuracy: 1e-9)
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
    /// The longest a settled play lasts: a triple's batter on third (`batterReaches(3)`, 3.4 + 2 * 2.6 game
    /// seconds after the crack), then the beat after (`trotSettle`).
    static let longestPlay = 9.05

    /// A settled play's length: more than a moment, never under the ball's own play (`baseDuration`), and never
    /// past `longestPlay`; its animation stays finite and ends where the record says. `ballRunDown`: a real
    /// flight, whose ball can take longer than that to run down (off the wall, into a corner; `baseDuration`, as
    /// before the runners' pace counted): such a play lasts as the ball does, and the runners never add to it.
    private func checkLength(_ hit: B.HitRecord, ballRunDown: Bool = false,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(hit.runners.count, 4, file: file, line: line)
        XCTAssertGreaterThan(hit.duration, 1, "\(hit.kind)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(hit.duration, hit.baseDuration, "\(hit.kind)", file: file, line: line)
        XCTAssertLessThanOrEqual((B.settledRunEnd(hit) ?? 0) + B.trotSettle, Self.longestPlay + 1e-9,
                                 "\(hit.kind): the runners' part", file: file, line: line)
        if ballRunDown, hit.duration > Self.longestPlay + 1e-9 {
            XCTAssertEqual(hit.duration, hit.baseDuration, "\(hit.kind): the ball's own", file: file, line: line)
            XCTAssertLessThanOrEqual(hit.baseDuration, hit.fieldTime + 1.1 + 1e-9, file: file, line: line)
        } else {
            XCTAssertLessThanOrEqual(hit.duration, Self.longestPlay + 1e-9, "\(hit.kind) \(hit.duration)",
                                     file: file, line: line)
        }
        let (end, height) = B.ballInPlay(hit, at: hit.duration)
        XCTAssertTrue(end.x.isFinite && end.y.isFinite && height.isFinite, file: file, line: line)
    }

    /// Fair real-flight balls in play (`flightBattedBall`, `flightPlay`) with each way they can end as the host
    /// settles them: the auto play, or a chance's try held and dropped (`chance` and `fielded` set, as
    /// `resolveCatch` does).
    static func flightEndings(count: Int, seed: UInt64) -> [B.HitRecord] {
        var rng = GameRNG(seed: seed)
        var out: [B.HitRecord] = []
        for _ in 0..<count {
            let y = Double.random(in: -1...1, using: &rng)
            let pitch = B.PitchRecord(number: 1, kind: .swirl, x: 0, y: y, aimX: 0, aimY: y)
            let swing = B.Swing(pitch: 1, time: pitch.plateTime + Double.random(in: -0.2...0.2, using: &rng),
                                height: y, power: Double.random(in: 0.15...1, using: &rng))
            guard let contact = B.contact(pitch: pitch, swing: swing, difficulty: .easy) else { continue }
            let ball = B.flightBattedBall(contact, pitch: pitch, difficulty: .easy, rng: &rng)
            guard !ball.isFoul else { continue }
            let bases = Int.random(in: 0...7, using: &rng), outs = Int.random(in: 0...2, using: &rng)
            let play = B.flightPlay(ball, bases: bases, outs: outs, difficulty: .easy, rng: &rng)
            guard let contest = play.contest else {
                out.append(play.auto)
                continue
            }
            var fielded = contest.fielded, missed = contest.missed
            fielded.chance = contest.chance
            fielded.fielded = true
            missed.chance = contest.chance
            missed.fielded = false
            out += [fielded, missed]
        }
        return out
    }

    /// Rules-table balls in play (`battedBall`, `fieldBall`, `fieldingChance`) with each way they can end, as
    /// `flightEndings`.
    static func tableEndings(count: Int, seed: UInt64) -> [B.HitRecord] {
        var rng = GameRNG(seed: seed)
        var out: [B.HitRecord] = []
        for _ in 0..<count {
            let y = Double.random(in: -1...1, using: &rng)
            let pitch = B.PitchRecord(number: 1, kind: .swirl, x: 0, y: y, aimX: 0, aimY: y)
            let swing = B.Swing(pitch: 1, time: pitch.plateTime + Double.random(in: -0.2...0.2, using: &rng))
            guard let contact = B.contact(pitch: pitch, swing: swing, difficulty: .easy) else { continue }
            let ball = B.battedBall(contact, pitch: pitch, difficulty: .easy, rng: &rng)
            guard !ball.isFoul else { continue }
            let bases = Int.random(in: 0...7, using: &rng), outs = Int.random(in: 0...2, using: &rng)
            let auto = B.fieldBall(ball, bases: bases, outs: outs, rng: &rng)
            guard let contest = B.fieldingChance(ball, auto: auto, bases: bases, outs: outs, difficulty: .easy,
                                                 rng: &rng) else {
                out.append(auto)
                continue
            }
            var fielded = contest.fielded, missed = contest.missed
            fielded.chance = contest.chance
            fielded.fielded = true
            missed.chance = contest.chance
            missed.fielded = false
            out += [fielded, missed]
        }
        return out
    }

    /// Every out on a settled play (no throw picked) is seen made: the runner is marked out (tagged, then gone)
    /// well before the play ends, never one who is simply missing at the next pitch. Across a seeded sweep of
    /// swings, on the rules' table and on the ball's real flight.
    func testEverySettledOutIsSeenMadeBeforeThePlayEnds() {
        var outs = 0, onTheWay = 0
        let plays = Self.tableEndings(count: 3000, seed: 3) + Self.flightEndings(count: 3000, seed: 3)
        for hit in plays where hit.kind != .homeRun && B.throwTimeline(hit) == nil {
            for start in 0..<4 where hit.runners[start] == 0 {
                outs += 1
                var madeAt: Double?
                for i in 0...Int((hit.duration * 100).rounded(.up)) {
                    let t = Double(i) / 100
                    if B.runner(start: start, end: 0, hit: hit, at: t).out { madeAt = t; break }
                }
                guard let madeAt else {
                    XCTFail("\(hit.kind) runner from \(start): never marked out in \(hit.duration) s")
                    continue
                }
                XCTAssertLessThanOrEqual(madeAt, hit.duration - 0.5,
                                         "\(hit.kind) runner from \(start): out at \(madeAt) of \(hit.duration) s")
                // Once out, out to the end.
                XCTAssertTrue(B.runner(start: start, end: 0, hit: hit, at: hit.duration).out)
                if hit.duration > hit.baseDuration { onTheWay += 1 }
            }
        }
        XCTAssertGreaterThan(outs, 500, "the sweep has outs to look at")
        XCTAssertGreaterThan(onTheWay, 0, "and some on plays longer than the ball's own (the case that hid them)")
    }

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
                checkLength(hit)
            }
        }
        // Real-flight plays (the ball's own flight, the host's `flightPlay`), each ending as the host settles it.
        var flightPlays = 0, ranDown = 0
        for hit in Self.flightEndings(count: 3000, seed: 1) {
            flightPlays += 1
            if hit.duration > Self.longestPlay + 1e-9 { ranDown += 1 }
            checkLength(hit, ballRunDown: true)
        }
        XCTAssertGreaterThan(flightPlays, 1000)
        XCTAssertLessThan(ranDown, 5, "a ball run down that long is rare")
        XCTAssertEqual(B.batterReaches(3) + B.trotSettle, Self.longestPlay, accuracy: 1e-9)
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
