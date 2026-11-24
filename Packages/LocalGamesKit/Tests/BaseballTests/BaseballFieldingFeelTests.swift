import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Fielding for 6 to 8 year olds: windows a child can make, an early tap that doesn't waste the try, a camera that
/// comes in on outfield chances, and a ball that never jumps between the arc, the glove, the drop and the throw.
final class BaseballFieldingFeelTests: XCTestCase {
    typealias B = Baseball
    typealias F = SpoonBallFraming

    // MARK: Finding plays

    /// Fielding chances from many swings: (ball, the auto play, the contest).
    private func chances(count: Int = 3000, seed: UInt64 = 7)
        -> [(chance: B.FieldChance, fielded: B.HitRecord, missed: B.HitRecord)] {
        var rng = GameRNG(seed: seed)
        var out: [(B.FieldChance, B.HitRecord, B.HitRecord)] = []
        for _ in 0..<count {
            let y = Double.random(in: -1...1, using: &rng)
            let pitch = B.PitchRecord(number: 1, kind: .swirl, x: 0, y: y, aimX: 0, aimY: y)
            let late = Double.random(in: -0.2...0.2, using: &rng)
            let power = Double.random(in: 0.15...1, using: &rng)
            let swing = B.Swing(pitch: 1, time: pitch.plateTime + late, height: y, power: power)
            guard let contact = B.contact(pitch: pitch, swing: swing, difficulty: .easy) else { continue }
            let ball = B.battedBall(contact, pitch: pitch, difficulty: .easy, rng: &rng)
            guard !ball.isFoul else { continue }
            let bases = Int.random(in: 0...7, using: &rng)
            let auto = B.fieldBall(ball, bases: bases, outs: 0, rng: &rng)
            guard let contest = B.fieldingChance(ball, auto: auto, bases: bases, outs: 0, difficulty: .easy, rng: &rng) else { continue }
            var fielded = contest.fielded, missed = contest.missed
            fielded.chance = contest.chance
            fielded.fielded = true
            missed.chance = contest.chance
            missed.fielded = false
            out.append((contest.chance, fielded, missed))
        }
        return out
    }

    // MARK: Windows

    func testFieldingWindowsAreSizedForKids() {
        let all = chances()
        XCTAssertGreaterThan(all.count, 200)
        for (chance, _, _) in all {
            if chance.dive {
                // These are the rules table's chances: since Nov 23 its dives have their own window,
                // `tableDiveWindow` (real flight's stays `diveWindow`), set so the two take as many chances
                // (`BaseballFlightBalanceTests`).
                XCTAssertEqual(chance.window, B.tableDiveWindow, accuracy: 1e-9)
            } else {
                XCTAssertGreaterThanOrEqual(chance.window, 0.22 - 1e-9, "every catch has at least 0.44 s to tap in")
            }
        }
        XCTAssertGreaterThan(B.popUpWindow, B.lineDriveWindow, "an easy pop-up is easier than a liner")
        XCTAssertGreaterThan(B.grounderWindow, B.hardGrounderWindow)
    }

    /// Time to read the ball: a quick chance waits in the glove for the try until `catchReadSeconds` after contact
    /// (scaled on Pro), so a liner caught 0.3 s in can still be caught by a press 1.1 s in; a fly's window is
    /// unchanged; too early is still too early; and once the wait is over the try misses.
    func testAQuickBallWaitsInTheGloveForTheTry() {
        for level in SpoonBallDifficulty.allCases {
            var liner = B.FieldChance(fielder: 6, x: 0, y: 30, time: 0.3, window: B.lineDriveWindow * level.tuning.catchWindow,
                                      hang: 0.3, dive: false)
            liner.difficulty = level
            let late = B.catchLate(liner, window: liner.window)
            XCTAssertEqual(liner.time + late, B.catchReadSeconds * level.tuning.catchWindow, accuracy: 1e-9, "\(level)")
            XCTAssertGreaterThan(late, liner.window)
            XCTAssertTrue(B.catches(at: liner.time + late - 0.01, chance: liner, route: []), "\(level): late in the wait")
            XCTAssertFalse(B.catches(at: liner.time + late + 0.01, chance: liner, route: []), "\(level): after the wait")
            XCTAssertFalse(B.catches(at: liner.time - liner.window - 0.01, chance: liner, route: []), "\(level): early")
            XCTAssertTrue(B.catchCue(at: liner.time + late - 0.01, chance: liner, route: []).live)
            XCTAssertEqual(B.catchFeel(made: false, reached: true, time: liner.time + late + 0.01, chance: liner,
                                       window: liner.window), .bobbled, "just after the wait: a bobble")
            var fly = B.FieldChance(fielder: 7, x: 0, y: 70, time: 2.5, window: B.flyWindow, hang: 2.5, dive: false)
            fly.difficulty = level
            XCTAssertEqual(B.catchLate(fly, window: fly.window), fly.window, "\(level): a fly is timed as before")
        }
        // Real seconds on Easy: a press well over a second after contact still counts (a child's read).
        XCTAssertGreaterThanOrEqual(B.catchReadSeconds / B.pace, 1.2)
    }

    // MARK: The early tap

    // These are for a phone that taps but doesn't steer (steering off in its build, or a teammate who isn't
    // running the fielder): the player running the fielder only ever steers before the band
    // (`BaseballChaseTests`).

    /// A chance that takes a try: a ball the fielder can only get by diving (a routine one is caught by itself,
    /// `Baseball.catchesItself`, and a tap on it is ignored), with room for an early tap.
    private func simWithChance() throws -> (GameSimulator<B>, B.FieldChance) {
        for seed in 1...300 as ClosedRange<UInt64> {
            for y in [-0.4, 0.0, 0.3] {
                for off in [0.0, -0.04, 0.04, -0.08, 0.08] {
                    var sim = GameSimulator<B>(playerCount: 2, seed: seed)
                    try sim.send(.pitch(B.Aim(kind: .swirl, x: 0, y: y, accuracy: 1)), as: sim[1])
                    let pitch = try XCTUnwrap(sim.state.pitch)
                    for _ in 0..<Int((pitch.plateTime + 0.1) * B.stepRate) { try sim.tick(B.dt) }
                    try sim.send(.swing(B.Swing(pitch: pitch.number, time: pitch.plateTime + off)), as: sim[0])
                    if let chance = sim.publicView().chance, B.diveIsTheTry(chance, route: []),
                       chance.time - chance.window - B.earlyTapGrace > 0.2 {
                        return (sim, chance)
                    }
                }
            }
        }
        throw XCTSkip("no fielding chance with room for an early tap")
    }

    func testAVeryEarlyTapIsIgnoredAndTheTryIsKept() throws {
        let (sim, chance) = try simWithChance()
        let fielder = BaseballClient(me: sim[1])
        fielder.steeringEnabled = false
        fielder.receive(sim.publicView(), at: 50)
        let early = 50 + chance.time - chance.window - B.earlyTapGrace - 0.1
        XCTAssertNil(fielder.field(at: early), "too early to be a try")
        XCTAssertNil(fielder.myCatch)
        XCTAssertTrue(fielder.canField, "still free to tap in time")
        XCTAssertTrue(fielder.showsWaitForIt(at: early + 0.2))
        XCTAssertFalse(fielder.showsWaitForIt(at: early + 1))
        // In time: a catch.
        XCTAssertNotNil(fielder.field(at: 50 + chance.time))
        XCTAssertEqual(fielder.myCatchMade, true)
        XCTAssertFalse(fielder.showsWaitForIt(at: 50 + chance.time + 0.05), "gone once the try is made")
    }

    func testAFairlyEarlyTapStillCountsAndMisses() throws {
        let (sim, chance) = try simWithChance()
        let fielder = BaseballClient(me: sim[1])
        fielder.steeringEnabled = false
        fielder.receive(sim.publicView(), at: 50)
        // Inside the grace but before the window: a real try, and a miss (so tapping over and over doesn't work).
        let tap = 50 + chance.time - chance.window - B.earlyTapGrace / 2
        XCTAssertNotNil(fielder.field(at: tap))
        XCTAssertEqual(fielder.myCatchMade, false)
        XCTAssertNil(fielder.field(at: 50 + chance.time), "one try per play")
    }

    /// Tapping over and over from the start, at any steady pace, spends the try early: only the very first early
    /// tap is forgiven.
    func testMashingFromTheStartMisses() throws {
        let (sim, chance) = try simWithChance()
        var pace = 0.08
        while pace < chance.time - chance.window - 0.02 {
            let fielder = BaseballClient(me: sim[1])
            fielder.steeringEnabled = false
            fielder.receive(sim.publicView(), at: 0)
            var t = 0.0
            while fielder.myCatch == nil, t < chance.time + 1 {
                _ = fielder.field(at: t)
                t += pace
            }
            XCTAssertEqual(fielder.myCatchMade, false, "a tap every \(pace) s")
            pace += 0.04
        }
    }

    func testWaitForItNeverShowsInTheWindow() throws {
        let (sim, chance) = try simWithChance()
        let fielder = BaseballClient(me: sim[1])
        fielder.steeringEnabled = false
        fielder.receive(sim.publicView(), at: 0)
        // The latest early tap that is still ignored.
        let tap = chance.time - chance.window - B.earlyTapGrace - 0.01
        XCTAssertNil(fielder.field(at: tap))
        XCTAssertTrue(fielder.showsWaitForIt(at: tap + 0.05))
        var t = chance.time - chance.window
        while t < chance.time + chance.window {
            XCTAssertFalse(fielder.showsWaitForIt(at: t), "at \(t): time to tap, not to wait")
            t += 0.01
        }
    }

    /// The host decides a chance nobody tapped for only after the window and the call's lag; the ball waits at the
    /// glove until then, and the settled play carries on from the glove rather than from where it would be by now.
    func testALateCallCarriesOnFromTheGlove() throws {
        for (chance, fielded, missed) in chances(count: 1500) {
            for hit in [fielded, missed] {
                var view = B.PublicView.test(chance: chance)
                let watcher = BaseballClient(me: view.teams[0][0])
                watcher.receive(view, at: 0)
                let settle = chance.time + chance.window + B.fieldGrace + 0.15
                let waiting = B.waitingAtGlove(chance, after: settle - chance.time)
                view.chance = nil
                view.hit = hit
                watcher.receive(view, at: settle)
                XCTAssertEqual(watcher.motionTime(at: settle), chance.time, accuracy: 1e-9)
                let now = B.ballInPlay(hit, at: watcher.motionTime(at: settle))
                XCTAssertLessThan((now.position - chance.point).length, 0.3, "\(hit.kind) starts at the glove")
                XCTAssertLessThan(abs(now.height - waiting), 0.25, "\(hit.kind) fielded \(hit.fielded ?? false)")
                // Then it carries on at the play's speed, runs a little fast without a step (the lag closing along
                // a smoothstep), and is back on the play clock after the catch-up: `settleCatchUp` at least, longer
                // when a long lag would otherwise run the play faster than the scene's runners can follow
                // (`catchUpSeconds`).
                let delay = settle - chance.time
                let span = watcher.catchUpSeconds
                XCTAssertGreaterThanOrEqual(span, BaseballClient.settleCatchUp)
                var last = chance.time
                var lastStep = 0.01
                for k in 1...Int(span * 100) {
                    let m = watcher.motionTime(at: settle + Double(k) * 0.01)
                    XCTAssertGreaterThan(m, last)
                    XCTAssertLessThan(m - last, 0.01 * (1 + 1.5 * delay / span) + 1e-9)
                    XCTAssertLessThan(abs((m - last) - lastStep), 0.0002, "no change of speed in a step")
                    lastStep = m - last
                    last = m
                }
                XCTAssertEqual(watcher.motionTime(at: settle + span + 0.1), settle + span + 0.1, accuracy: 1e-9)
                // So the runners still reach their bases before the play ends.
                XCTAssertGreaterThanOrEqual(watcher.motionTime(at: hit.duration), hit.duration - 0.8)
                for i in B.fielderHomes.indices {
                    let before = B.fielderPosition(i, hit: nil, chance: chance, at: settle)
                    let after = B.fielderPosition(i, hit: hit, chance: nil, at: watcher.motionTime(at: settle))
                    XCTAssertLessThan((after - before).length, 0.5, "fielder \(i) on a \(hit.kind)")
                }
            }
        }
    }

    func testHomeRunsComeDownWithoutAJump() {
        let hit = B.HitRecord(kind: .homeRun, speed: 62, launch: 32, spray: 10, hang: 2.7, distance: 112, fielder: 7,
                              fieldX: 0, fieldY: 96, fieldTime: 2.7, runners: [4, -1, -1, -1], runs: 1)
        var last = B.ballInPlay(hit, at: 0)
        var t = 1.0 / 240
        while t < hit.duration {
            let now = B.ballInPlay(hit, at: t)
            XCTAssertLessThan(abs(now.height - last.height), 0.35, "at \(t)")
            XCTAssertLessThan((now.position - last.position).length, 0.6, "at \(t)")
            last = now
            t += 1.0 / 240
        }
    }

    // MARK: The chase camera

    func testOutfieldChancesGetTheChaseShot() {
        var chased = 0, kept = 0
        for (chance, _, _) in chances() {
            if F.chases(chance) {
                chased += 1
                XCTAssertGreaterThanOrEqual(chance.point.length, F.chaseFrom)
            } else {
                kept += 1
            }
        }
        XCTAssertGreaterThan(chased, 20, "deep flies come in close")
        XCTAssertGreaterThan(kept, 20, "infield plays stay in the field shot")
    }

    /// In the chase shot the glove spot sits in the middle of the screen, clear of the HUD corners, the fielder
    /// is well over a third taller than in the field shot, and the ball is on screen from six tenths of the way
    /// (the camera is still arriving before that, and a sky-high pop-up may leave the top for a moment).
    func testTheChaseShotFramesTheCatch() throws {
        let screens: [SIMD2<Float>] = [[667, 375], [852, 393]]
        for (chance, _, _) in chances() where F.chases(chance) {
            let shot = F.chase(at: chance.point)
            XCTAssertGreaterThanOrEqual(shot.elevation, 34.99, "tabletop grammar")
            for size in screens {
                let glove = F.world(chance.point, height: 0)
                let s = try XCTUnwrap(shot.project(glove, width: size.x, height: size.y))
                XCTAssertGreaterThan(s.x, size.x * 0.3, "glove spot \(chance.point) on \(size)")
                XCTAssertLessThan(s.x, size.x * 0.7)
                XCTAssertGreaterThan(s.y, size.y * 0.2)
                XCTAssertLessThan(s.y, size.y * 0.62, "above the catch disc and the call column")
                let head = glove + [0, F.figureHeight, 0]
                let close = try XCTUnwrap(shot.project(head, width: size.x, height: size.y))
                let far = try XCTUnwrap(F.field.project(head, width: size.x, height: size.y))
                let farFeet = try XCTUnwrap(F.field.project(glove, width: size.x, height: size.y))
                XCTAssertGreaterThan(s.y - close.y, 1.35 * (farFeet.y - far.y), "the fielder reads bigger")
                for k in 6...10 {
                    let t = chance.time * Double(k) / 10
                    let (p, h) = B.ballToGlove(chance, at: t)
                    let b = try XCTUnwrap(shot.project(F.world(p, height: Float(h)), width: size.x, height: size.y))
                    XCTAssertGreaterThan(b.x, 0)
                    XCTAssertLessThan(b.x, size.x)
                    XCTAssertGreaterThan(b.y, 0, "ball at \(k)/10 of a \(chance.time) s fly on \(size)")
                    XCTAssertLessThan(b.y, size.y)
                }
            }
        }
    }

    func testTheChaseHoldsThroughTheCatchThenPullsBack() throws {
        let chance = B.FieldChance(fielder: 7, x: 0, y: 70, time: 2.4, window: B.flyWindow, hang: 2.4, dive: false)
        XCTAssertTrue(F.chases(chance))
        var view = B.PublicView.test(chance: chance)
        let watcher = BaseballClient(me: view.teams[0][0])
        watcher.receive(view, at: 10)
        XCTAssertEqual(F.shotKind(for: watcher, at: 10.05), .plateSide, "the burst at the plate first, in the shot the pitch came in")
        XCTAssertEqual(F.shotKind(for: watcher, at: 11), .chase(x: 0, y: 70))
        view.chance = nil
        var hit = B.HitRecord(kind: .flyOut, speed: 40, launch: 40, spray: 0, hang: 2.4, distance: 70, fielder: 7,
                              fieldX: 0, fieldY: 70, fieldTime: 2.4, runners: [0, -1, -1, -1], runs: 0)
        hit.chance = chance
        hit.fielded = true
        view.hit = hit
        watcher.receive(view, at: 12.6)
        XCTAssertEqual(F.shotKind(for: watcher, at: 12.6), .chase(x: 0, y: 70), "same play: the clock carries on")
        XCTAssertEqual(F.shotKind(for: watcher, at: 10 + chance.time + F.chaseHold + 0.01), .chase(x: 0, y: 70),
                       "the call came 0.2 s late, so the drawn catch is too: the shot holds for it")
        XCTAssertEqual(F.shotKind(for: watcher, at: 10 + chance.time + 0.2 + F.chaseHold), .field)
    }

    func testTheChaseHoldsWhileTheCallIsLate() {
        let chance = B.FieldChance(fielder: 7, x: 0, y: 70, time: 2.4, window: B.flyWindow, hang: 2.4, dive: false)
        let watcher = BaseballClient(me: B.PublicView.test(chance: chance).teams[0][0])
        watcher.receive(B.PublicView.test(chance: chance), at: 10)
        XCTAssertEqual(F.shotKind(for: watcher, at: 10 + chance.time + F.chaseHold + 0.5), .chase(x: 0, y: 70))
    }

    // MARK: No jumps

    /// The ball's height and position never jump: along the arc to the glove, into the catch and the toss back,
    /// off a glove that dropped it, and from a scoop into the throw.
    func testTheBallNeverJumps() {
        let dt = 1.0 / 240
        for (chance, fielded, missed) in chances(count: 1500) {
            for hit in [fielded, missed] {
                var last = B.ballInPlay(hit, at: 0)
                var t = dt
                while t < hit.duration {
                    let now = B.ballInPlay(hit, at: t)
                    let move = (now.position - last.position).length
                    let rise = abs(now.height - last.height)
                    // The fastest real motion: a 64 u/s exit or a 42 u/s throw, so under ~0.35 per 1/240 s.
                    XCTAssertLessThan(move, 0.6, "\(hit.kind) fielded \(hit.fielded ?? false) at \(t)")
                    XCTAssertLessThan(rise, 0.35, "\(hit.kind) fielded \(hit.fielded ?? false) at \(t), chance \(chance)")
                    if move >= 0.6 || rise >= 0.35 { return }
                    last = now
                    t += dt
                }
            }
        }
    }

    func testGroundersSkipAndArriveRolling() {
        XCTAssertEqual(B.grounderHeight(0), B.rollHeight, accuracy: 1e-9, "off the spoon on the table")
        XCTAssertEqual(B.grounderHeight(1), B.rollHeight, accuracy: 1e-9, "rolling into the glove")
        let first = B.grounderHeight(1.0 / 6), last = B.grounderHeight(5.0 / 6)
        XCTAssertGreaterThan(first, 1, "a real hop early")
        XCTAssertLessThan(last, first / 4, "the hops die away")
        let grounder = B.FieldChance(fielder: 4, x: -8, y: 34, time: 0.9, window: B.grounderWindow, hang: 0, dive: false)
        XCTAssertEqual(B.waitingAtGlove(grounder, after: 0.2), B.rollHeight, "no hop up while the call is coming")
    }
}

extension Baseball.PublicView {
    /// A two-player view in the play phase with a fielding chance open (for camera tests).
    static func test(chance: Baseball.FieldChance) -> Baseball.PublicView {
        var sim = GameSimulator<Baseball>(playerCount: 2, seed: 1)
        var view = sim.publicView()
        _ = sim
        view.phase = .play
        view.pitchNumber = 1
        view.call = .inPlay
        view.chance = chance
        view.hit = nil
        return view
    }
}
