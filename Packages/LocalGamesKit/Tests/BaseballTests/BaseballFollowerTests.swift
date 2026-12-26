import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// The scene's followers (`Follower`) on their own: a person's starts and stops, on the spot at the end; and the
/// runner pad through a catchable fly with a runner on second.
final class BaseballFollowerTests: XCTestCase {
    typealias B = Baseball

    /// The most a drawn runner may be short of a base at the moment the rules put them on it (bases).
    static let arrivalGap = 0.15

    /// A runner the rules put on a base is drawn there (within `arrivalGap`) at that moment, on a sample of plays
    /// (the soak, `BaseballMotionFeelSoakTests`, walks 240): the settled play runs at the rules' pace, and the
    /// scene's runners keep up with it.
    func testDrawnRunnersReachTheirBasesWithTheRules() throws {
        var all = MotionProbe.Arrivals()
        for seed in UInt64(1)...30 {
            all.add(try MotionProbe.arrivals(seed: seed, bases: Int(seed % 8)))
        }
        XCTAssertGreaterThan(all.count, 15)
        XCTAssertLessThanOrEqual(all.worst.gap, Self.arrivalGap, all.line)
    }

    /// The settled play's runners run at the rules' pace: the batter is on first at `runnerToFirst` and on each base
    /// after `baseRunSeconds` later (`flightBases`), however long the play lasts, and the play lasts until they
    /// are there.
    func testTheSettledRunIsTheRulesClock() {
        typealias B = Baseball
        for kind in [B.HitKind.single, .double, .triple] {
            let end = kind == .single ? 1 : kind == .double ? 2 : 3
            let hit = B.HitRecord(kind: kind, speed: 40, launch: 10, spray: 0, hang: 1, distance: 50, fielder: 7,
                                  fieldX: 0, fieldY: 60, fieldTime: 2, runners: [end, 2, 3, 4], runs: 1)
            for base in 1...end {
                let at = B.batterReaches(base)
                XCTAssertEqual(B.runner(start: 0, end: end, hit: hit, at: at).s, Double(base), accuracy: 1e-9)
                XCTAssertEqual(B.settledRun(start: 0, end: end, hit: hit).reaches(Double(base)) ?? -1, at,
                               accuracy: 1e-9)
            }
            XCTAssertGreaterThanOrEqual(hit.duration, B.batterReaches(end) + B.trotSettle - 1e-9)
            // Never faster than a runner at full stride.
            var last = 0.0
            for k in 1...800 {
                let t = Double(k) / 100
                let s = B.runner(start: 0, end: end, hit: hit, at: t).s
                XCTAssertLessThanOrEqual(s - last, B.runnerSpeed / 100 + 1e-9)
                last = s
            }
        }
    }

    func testAFollowerStartsAndStopsLikeAPerson() {
        let limits = Follower.runner
        let dt = 1.0 / 60
        // A spot that sets off at full stride and stops dead on the bag a base later.
        var f = Follower(at: Vec2(1, 0))
        var spot = 1.0, last = 0.0, worst = 0.0, top = 0.0
        var t = 0.0
        while t < 4 {
            spot = min(spot + B.runnerSpeed * dt, 2)
            let before = f.position.x
            f.step(to: Vec2(spot, 0), dt: dt, limits: limits)
            let v = (f.position.x - before) / dt
            worst = max(worst, abs(v - last) / dt)
            top = max(top, v)
            XCTAssertLessThanOrEqual(f.position.x, 2 + 1e-3, "never past the bag")
            XCTAssertGreaterThanOrEqual(v, -1e-9, "never backs up")
            last = v
            t += dt
        }
        XCTAssertLessThanOrEqual(worst, limits.accel + 1e-6, "no standing start or dead stop")
        XCTAssertLessThanOrEqual(top, limits.top + 1e-9)
        XCTAssertEqual(f.position.x, 2, accuracy: 1e-9, "on the bag")
        XCTAssertEqual(f.velocity.length, 0, accuracy: 1e-9)
    }

    func testAFollowerKeepsUpWithARunnerAndRunsToAJump() {
        let limits = Follower.runner
        let dt = 1.0 / 60
        var f = Follower(at: Vec2(0, 0))
        var spot = 0.0
        for _ in 0..<120 {
            spot += B.runnerSpeed * dt
            f.step(to: Vec2(spot, 0), dt: dt, limits: limits)
        }
        XCTAssertLessThan(spot - f.position.x, 0.07, "a stride behind a runner in full stride at most")
        // The spot jumps a base back (a call put them back): run there, not jumped there.
        spot -= 1
        f.step(to: Vec2(spot, 0), dt: dt, limits: limits)
        XCTAssertGreaterThan(f.position.x - spot, 0.95)
        var frames = 0
        while abs(f.position.x - spot) > 1e-6, frames < 600 {
            f.step(to: Vec2(spot, 0), dt: dt, limits: limits)
            frames += 1
        }
        XCTAssertGreaterThan(Double(frames) * dt, 1 / limits.top, "ran there")
        XCTAssertLessThan(Double(frames) * dt, 3)
        // Too far to run (off the field): jumped.
        f.step(to: Vec2(spot + 3.9, 0), dt: dt, limits: limits)
        XCTAssertEqual(f.position.x, spot + 3.9, accuracy: 1e-9)
    }

    /// A runner who scores is seen on the plate for a moment, fading (never brighter again, never moving off it), and
    /// is then gone for good, whether the play is still on or the next pitch has come up meanwhile. Nobody on the way
    /// home just vanishes, however the phone's frames fall (the soak, `BaseballMotionFeelSoakTests`, plays more).
    func testAScorerFadesOffThePlate() throws {
        try Self.checkScorersFade(rates: [60, 47], seeds: 1...8)
    }

    static func checkScorersFade(rates: [Double], seeds: ClosedRange<UInt64>) throws {
        for rate in rates {
            var scorers = 0
            for seed in seeds {
                let label = "seed \(seed) at \(Int(rate)) a second"
                // Each runner figure drawn on the plate: when they got there, and how much of them was last drawn.
                var home: [Int: (at: Double, fade: Double, last: Double)] = [:]
                var ran = Set<Int>()
                // Everyone drawn last frame: where, and how much of them.
                var before: [Int: (s: Double, fade: Double)] = [:]
                _ = try MotionProbe.play(seed: seed, bases: 7, computerRuns: true, frameRate: rate, watch: { phone, now in
                    var shown: [Int: (s: Double, fade: Double)] = [:]
                    var over = Set<Int>()   // out, or waiting on the plate
                    for runner in phone.followedRunners(at: now) {
                        if runner.out || runner.staysHome { over.insert(runner.id) }
                        guard runner.visible, !runner.out, !runner.staysHome else { continue }
                        if runner.homeFade > 0 { shown[runner.id] = (runner.s, runner.homeFade) }
                        if runner.s < 3.99 {
                            XCTAssertEqual(runner.homeFade, 1, "all there until home, \(label)")
                            XCTAssertNil(home[runner.id], "back on the bases after scoring, \(label)")
                            ran.insert(runner.id)
                        } else if runner.homeFade > 0, runner.homeFade < 1 {
                            XCTAssertTrue(ran.contains(runner.id), "faded in from nowhere, \(label)")
                            let was = home[runner.id] ?? (now, 1, now)
                            XCTAssertLessThanOrEqual(runner.homeFade, was.fade, label)
                            XCTAssertLessThan(now - was.last, 0.05, "gone and back, \(label)")
                            home[runner.id] = (was.at, runner.homeFade, now)
                        }
                    }
                    // The field is cleared between sides and at the end of the game; nobody on it is a scorer then.
                    if phone.view?.phase != .switchSides, phone.view?.phase != .over {
                        for (id, was) in before where was.s > 3.5 && shown[id] == nil && !over.contains(id) {
                            XCTAssertLessThan(was.fade, 0.15, "vanished at \(was.s), \(label)")
                        }
                    }
                    before = shown
                })
                for (_, seen) in home where seen.fade < 0.1 {
                    scorers += 1
                    XCTAssertGreaterThan(seen.last - seen.at, 0.2, "long enough to see, \(label)")
                    XCTAssertLessThan(seen.last - seen.at, 1, label)
                }
            }
            XCTAssertGreaterThan(scorers, 3, "\(rate)")
        }
    }

    /// The follower alone: whichever of the drawn runner and the play's spot is on the plate first, the runner is drawn
    /// in full and then fades; one already home when first seen, or put there from across the field, is never drawn.
    func testTheFadeStartsWheneverTheRunnerWasOnTheBases() {
        // The runner over the plate a frame before the spot is: the spot crawls the last of the way.
        for crawl in [0.0005, 0.002, 0.01] {
            var f = Follower(at: Vec2(3, 0))
            var spot = 3.0, now = 0.0, fades: [Double] = [], wasAhead = false
            while now < 4 {
                now += 1.0 / 47
                spot = min(spot + (spot > 3.98 ? crawl : B.runnerSpeed / 47), 4)
                f.step(to: Vec2(spot, 0), dt: 1.0 / 47, limits: Follower.runner)
                if f.position.x >= Follower.home, spot < Follower.home { wasAhead = true }
                fades.append(f.homeFade(at: now))
            }
            for (a, b) in zip(fades, fades.dropFirst()) {
                XCTAssertLessThanOrEqual(b, a + 1e-9, "crawl \(crawl)")
                XCTAssertLessThan(a - b, 0.25, "faded, not gone, crawl \(crawl) \(wasAhead)")
            }
            XCTAssertEqual(fades.last, 0)
        }
        var there = Follower(at: Vec2(4, 0))
        there.step(to: Vec2(4, 0), dt: 1.0 / 60, limits: Follower.runner)
        XCTAssertEqual(there.homeFade(at: 1), 0, "home when first seen")
        var put = Follower(at: Vec2(0, 0))
        XCTAssertEqual(put.homeFade(at: 1), 1)
        put.step(to: Vec2(4, 0), dt: 1.0 / 60, limits: Follower.runner)
        XCTAssertEqual(put.homeFade(at: 1.02), 0, "put there by a jump")
    }

    /// Runner on second, a fly someone can catch: the pad says to wait at second (no way "back"), the runner is
    /// drawn on or by the bag waiting, then after the catch says where to go; dropped, it says they're running.
    func testThePadOnAFlyWithARunnerOnSecond() throws {
        for tap in [true, false] {
            var lines: [String] = []
            var held: [Double] = []
            var backs = 0
            // The round Run button while they wait, and its word once caught.
            var waitingGo: [RunnerButton] = []
            var caughtWords: [String] = []
            var found: MotionProbe.Play?
            for seed in UInt64(1)...40 where found == nil {
                lines = []
                held = []
                backs = 0
                waitingGo = []
                caughtWords = []
                found = try MotionProbe.play(seed: seed, bases: 2, tap: tap,
                                             accept: { ($0.chance?.hang ?? 0) > 0 }) { phone, now in
                    guard let view = phone.view, view.phase == .play else { return }
                    let line = phone.runnerHeadline(at: now) ?? "-"
                    if line != lines.last { lines.append(line) }
                    if line.hasPrefix("Caught!") { caughtWords.append(phone.runButton(go: true, at: now).word) }
                    if line.hasPrefix("Wait") {
                        let go = phone.runButton(go: true, at: now)
                        if go.enabled { waitingGo.append(go) }
                        if phone.runButton(go: false, at: now).enabled { backs += 1 }
                        if let runner = phone.followedRunners(at: now).first(where: { $0.start == 2 }) {
                            held.append(runner.s)
                        }
                    }
                }
            }
            XCTAssertNotNil(found)
            XCTAssertEqual(lines.first, "Wait at 2nd for the catch", "tap \(tap): \(lines)")
            XCTAssertEqual(backs, 0, "nowhere to go back to from second")
            XCTAssertLessThanOrEqual(held.max() ?? 0, 2 + B.leadOff(base: 2) + 1e-6, "waiting by the bag")
            XCTAssertGreaterThanOrEqual(held.min() ?? 0, 2 - 1e-6)
            XCTAssertFalse(waitingGo.isEmpty, "Run can be pressed while they wait (they leave early)")
            for go in waitingGo {
                XCTAssertEqual(go.title, "Wait for the catch. Runner on 2nd: send to 3rd", "for the lead runner, named")
                XCTAssertEqual(go.word, "Send to 3rd")
                XCTAssertTrue(go.waiting, "quiet until the catch")
                XCTAssertFalse(go.urgent)
            }
            if tap {
                XCTAssertTrue(lines.contains("Caught! Tap Go!"), "\(lines)")
                XCTAssertTrue(caughtWords.contains("Go!"), "\(caughtWords)")
            } else {
                XCTAssertTrue(lines.contains { $0.hasPrefix("Running") || $0.hasPrefix("Batter to") }, "\(lines)")
            }
        }
    }
}
