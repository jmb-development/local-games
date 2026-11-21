import XCTest
import Foundation
import GameCore
import RealtimeKit
@testable import Baseball
#if canImport(simd)
import simd
#endif

/// Spoon Ball's feel (`SpoonBallFeel`, `SpoonBallFeelWatch`): the effects' particles and timing, the haptics, the
/// camera nudge, the warnings, the batter's own contact and whiff, and over whole games with computer players
/// that every Out and Safe call is a real out or a real safe runner, that throws thud into gloves, catches pop and
/// home runs throw sprinkles, all short. Nothing here changes a rule: the feel only reads the client.
final class BaseballFeelTests: XCTestCase {
    typealias B = Baseball
    typealias Feel = SpoonBallFeel
    typealias F = SpoonBallFraming

    // MARK: Particles

    private func burst(_ kind: Feel.Kind, age: Double, strength: Float = 1, floor: Float? = nil,
                       seed: UInt64 = 7) -> Feel.Burst {
        Feel.Burst(kind: kind, at: [3, 2, -40], age: age, strength: strength, size: 0.5, floor: floor, seed: seed)
    }

    /// The same burst draws the same particles on every frame and phone; another seed draws others; a burst with
    /// a floor never puts a particle under the table; everything fades out by the end of its life.
    func testParticlesAreDeterministicStayOnTheTableAndFadeOut() {
        for kind in Feel.Kind.allCases {
            for age in stride(from: 0.0, to: kind.seconds, by: 0.05) {
                let a = burst(kind, age: age, floor: 1.5)
                for k in 0..<Feel.count(a, still: false) {
                    let p = Feel.particle(k, of: a, still: false)
                    XCTAssertEqual(p, Feel.particle(k, of: a, still: false), "\(kind) is deterministic")
                    XCTAssertGreaterThanOrEqual(a.at.y + p.offset.y, 1.5 - 1e-4, "\(kind) stays on the table")
                    XCTAssertTrue(p.offset.x.isFinite && p.offset.y.isFinite && p.offset.z.isFinite)
                    XCTAssertGreaterThanOrEqual(p.opacity, 0)
                    XCTAssertLessThanOrEqual(p.opacity, 1)
                    XCTAssertGreaterThan(p.size, 0)
                }
            }
            // Near its end every particle has nearly gone.
            let late = burst(kind, age: kind.seconds * 0.99)
            for k in 0..<Feel.count(late, still: false) {
                XCTAssertLessThan(Feel.particle(k, of: late, still: false).opacity, 0.05, "\(kind) fades out")
            }
            let other = Feel.particle(0, of: burst(kind, age: 0.1, seed: 8), still: false)
            XCTAssertNotEqual(other.offset, Feel.particle(0, of: burst(kind, age: 0.1), still: false).offset)
        }
    }

    /// Particle counts: the kind's full count at full strength, half at the weakest, scaled by the tier, halved
    /// under Reduce Motion, never none while it shows and none once faded (a skipped celebration).
    func testCountsScaleWithStrengthTierAndReduceMotion() {
        for kind in Feel.Kind.allCases {
            XCTAssertEqual(Feel.count(burst(kind, age: 0.1), still: false), kind.particles)
            XCTAssertEqual(Feel.count(burst(kind, age: 0.1, strength: 0), still: false),
                           max(1, Int((Double(kind.particles) * 0.5).rounded())))
            XCTAssertLessThanOrEqual(Feel.count(burst(kind, age: 0.1), still: true), max(1, kind.particles / 2 + 1))
            XCTAssertLessThanOrEqual(Feel.count(burst(kind, age: 0.1), still: false, particleScale: 0.5),
                                     kind.particles / 2 + 1)
            XCTAssertGreaterThanOrEqual(Feel.count(burst(kind, age: 0.1, strength: 0), still: true, particleScale: 0.5), 1)
            var faded = burst(kind, age: 0.1)
            faded.fade = 0
            XCTAssertEqual(Feel.count(faded, still: false), 0)
        }
        // The biggest burst fits the renderer's pools at full size (sprinkles 30, crumbs 24, puffs 28).
        XCTAssertLessThanOrEqual(Feel.Kind.sprinkles.particles, 30)
        XCTAssertLessThanOrEqual(Feel.Kind.contact.particles + Feel.Kind.spill.particles, 24)
    }

    /// Every effect is short, so play never waits on one: the celebration under 1.5 s (the brief's ceiling), the
    /// rest under two thirds of a second; the calls under a second. Reduce Motion: the sprinkles fall gently
    /// rather than fountain (lower peak), and everything moves less.
    func testEffectsAreShortAndGentlerUnderReduceMotion() {
        XCTAssertLessThanOrEqual(Feel.Kind.sprinkles.seconds, 1.5)
        for kind in Feel.Kind.allCases where kind != .sprinkles { XCTAssertLessThanOrEqual(kind.seconds, 0.65, "\(kind)") }
        XCTAssertLessThan(Feel.callSeconds, 1)
        // On the table, as they are drawn (each burst's floor is the table under it, or the contact's in the air).
        func peak(_ kind: Feel.Kind, still: Bool) -> Float {
            var high: Float = 0
            for age in stride(from: 0.0, to: kind.seconds, by: 0.02) {
                let b = burst(kind, age: age, floor: kind == .contact ? nil : 2)
                for k in 0..<Feel.count(b, still: still) {
                    high = max(high, simd_length(Feel.particle(k, of: b, still: still).offset))
                }
            }
            return high
        }
        for kind in Feel.Kind.allCases {
            XCTAssertLessThan(peak(kind, still: true), peak(kind, still: false), "\(kind) moves less when still")
        }
    }

    /// Rings only for a throw into the glove on a bag (a catch has the scene's own shock ring), spreading and
    /// fading; the contact flash is a quick pop in the first tenth of a second, bigger the better the contact.
    func testRingsAndFlash() throws {
        XCTAssertEqual(Feel.Kind.allCases.filter(\.rings), [.baseThud])
        let early = try XCTUnwrap(Feel.ring(burst(.baseThud, age: 0.05)))
        let late = try XCTUnwrap(Feel.ring(burst(.baseThud, age: 0.3)))
        XCTAssertGreaterThan(late.radius, early.radius)
        XCTAssertLessThan(late.opacity, early.opacity)
        XCTAssertNil(Feel.ring(burst(.baseThud, age: 0.5)))
        XCTAssertNil(Feel.ring(burst(.glovePop, age: 0.1)))
        let strong = try XCTUnwrap(Feel.flash(burst(.contact, age: 0.02, strength: 1)))
        let weak = try XCTUnwrap(Feel.flash(burst(.contact, age: 0.02, strength: 0.2)))
        XCTAssertGreaterThan(strong.size, weak.size)
        XCTAssertNil(Feel.flash(burst(.contact, age: Feel.flashSeconds)))
        XCTAssertNil(Feel.flash(burst(.whiff, age: 0.02)))
    }

    // MARK: Haptics, the camera and the warnings

    /// The batter's tap grows with the contact: a whiff the softest, off the end light, Good a medium knock,
    /// Perfect the heavy thump, and within a grade a better contact is firmer. A clean catch is firmer than a
    /// juggle, and a drop softer.
    func testHapticsAreScaledToHowItWent() {
        func rank(_ h: Feel.Haptic) -> Double {
            let weight: [Feel.Weight: Double] = [.soft: 0, .light: 1, .medium: 2, .heavy: 3]
            return weight[h.weight]! * 10 + h.intensity
        }
        let whiff = Feel.contactHaptic(grade: nil, quality: 0)
        let early = Feel.contactHaptic(grade: .early, quality: 0.3)
        let good = Feel.contactHaptic(grade: .good, quality: 0.6)
        let perfect = Feel.contactHaptic(grade: .perfect, quality: 1)
        XCTAssertLessThan(rank(whiff), rank(early))
        XCTAssertLessThan(rank(early), rank(good))
        XCTAssertLessThan(rank(good), rank(perfect))
        XCTAssertEqual(Feel.contactHaptic(grade: .late, quality: 0.3), early)
        XCTAssertLessThan(Feel.contactHaptic(grade: .good, quality: 0.2).intensity,
                          Feel.contactHaptic(grade: .good, quality: 0.9).intensity)
        for grade in [B.ContactGrade.early, .late, .good, .perfect] {
            for q in [-1.0, 0, 0.5, 1, 2] {
                let h = Feel.contactHaptic(grade: grade, quality: q)
                XCTAssertTrue((0...1).contains(h.intensity), "\(grade) \(q)")
            }
        }
        let clean = Feel.catchHaptic(made: true, feel: nil)
        let juggled = Feel.catchHaptic(made: true, feel: .juggled)
        let dropped = Feel.catchHaptic(made: false, feel: nil)
        XCTAssertLessThan(rank(juggled), rank(clean))
        XCTAssertLessThan(rank(dropped), rank(juggled))
    }

    /// The camera's nudge: one soft bump in and out over a quarter second, never past 3 % in or 0.5 degrees of
    /// roll (the art direction's limit), half on a phone that only watches, none under Reduce Motion, none
    /// without contact.
    func testCameraNudgeIsSmallShortAndNoneUnderReduceMotion() {
        var biggest: Float = 0, rollMost: Float = 0
        for age in stride(from: 0.0, to: 0.4, by: 0.005) {
            let n = Feel.cameraNudge(age: age, quality: 1, mine: true, still: false)
            biggest = max(biggest, n.push)
            rollMost = max(rollMost, abs(n.roll))
            XCTAssertGreaterThanOrEqual(n.push, 0)
            if age >= Feel.nudgeSeconds { XCTAssertEqual(n.push, 0) }
            XCTAssertEqual(Feel.cameraNudge(age: age, quality: 1, mine: true, still: true).push, 0)
            XCTAssertEqual(Feel.cameraNudge(age: age, quality: 1, mine: true, still: true).roll, 0)
            let watching = Feel.cameraNudge(age: age, quality: 1, mine: false, still: false)
            XCTAssertEqual(watching.push, n.push / 2, accuracy: 1e-6)
        }
        XCTAssertLessThanOrEqual(biggest, Feel.maxNudgePush + 1e-6)
        XCTAssertGreaterThan(biggest, Feel.maxNudgePush * 0.8, "it does nudge")
        XCTAssertLessThanOrEqual(rollMost, 0.5 * .pi / 180 + 1e-6)
        XCTAssertEqual(Feel.cameraNudge(age: nil, quality: 1, mine: true, still: false).push, 0)
        XCTAssertLessThan(Feel.cameraNudge(age: 0.06, quality: 0.3, mine: true, still: false).push,
                          Feel.cameraNudge(age: 0.06, quality: 0.9, mine: true, still: false).push)
    }

    /// The glint: nothing early in the flight, swelling over the last stretch, at its brightest a beat before
    /// the ball crosses, and gone a moment after.
    func testGlintPeaksJustBeforeTheCrossing() {
        XCTAssertEqual(Feel.pitchGlint(closure: 0.5), 0)
        XCTAssertEqual(Feel.pitchGlint(closure: Feel.glintFrom - 0.01), 0)
        XCTAssertEqual(Feel.pitchGlint(closure: Feel.glintPeak), 1, accuracy: 1e-6)
        XCTAssertEqual(Feel.pitchGlint(closure: 1.05), 0)
        var last: Float = 0
        for c in stride(from: Feel.glintFrom, through: Feel.glintPeak, by: 0.01) {
            let g = Feel.pitchGlint(closure: c)
            XCTAssertGreaterThanOrEqual(g, last)
            last = g
        }
        XCTAssertGreaterThan(Feel.pitchGlint(closure: 1.0), 0, "still there at the crossing")
        XCTAssertLessThan(Feel.pitchGlint(closure: 1.02), Feel.pitchGlint(closure: 0.99))
    }

    // MARK: The batter's own phone

    /// On the batter's own phone the contact (or the whiff) shows at once from its own judgement: a contact
    /// burst at the plate from the swing, and a camera nudge; the same burst on a watcher's phone when the play
    /// arrives. The haptic is the one the grade and quality give.
    func testTheBattersContactShowsAtOnceOnTheirPhone() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 11)
        let batter = BaseballClient(me: sim[0])
        let pitcher = BaseballClient(me: sim[1])
        let clock = ManualClock()
        batter.receive(sim.publicView(), at: clock.now())
        pitcher.receive(sim.publicView(), at: clock.now())
        pitcher.resetAimIfNeeded()
        pitcher.pitchKind = .simmer
        pitcher.pressAim(Vec2(0.2, 0.1), at: clock.now())
        let kind = B.PitchKind.simmer
        _ = clock.advance(by: kind.chargeSeconds * pow(kind.sweetSpot, 1 / 1.5) * B.clockRate(sim.publicView()))
        try sim.send(try XCTUnwrap(pitcher.throwPitch(at: clock.now())), as: sim[1])
        batter.receive(sim.publicView(), at: clock.now())
        let pitch = try XCTUnwrap(sim.state.pitch)
        // Glint on the way in, on the batter's clock.
        var glinted = false
        while batter.pitchTime(at: clock.now()) < pitch.plateTime {
            if Feel.pitchGlint(closure: B.ringClosure(pitch, at: batter.pitchTime(at: clock.now()))) > 0.5 { glinted = true }
            try sim.tick(B.dt)
            _ = clock.advance(by: B.dt)
        }
        XCTAssertTrue(glinted, "the glint shows before the ball crosses")
        let watch = SpoonBallFeelWatch()
        watch.update(client: batter, runners: [], at: clock.now())
        XCTAssertFalse(watch.bursts.contains { $0.kind == .contact }, "nothing before the swing")
        let swingAt = clock.now()
        _ = try XCTUnwrap(batter.swing(at: swingAt))
        let mine = try XCTUnwrap(batter.myContact)
        let contact = try XCTUnwrap(Feel.contact(client: batter, at: swingAt + 0.05))
        XCTAssertEqual(contact.age, 0.05, accuracy: 1e-9)
        XCTAssertEqual(contact.quality, mine.quality, accuracy: 1e-12)
        XCTAssertEqual(contact.grade, mine.grade)
        watch.update(client: batter, runners: [], at: swingAt + 0.05)
        let shown = try XCTUnwrap(watch.bursts.first { $0.kind == .contact })
        XCTAssertEqual(shown.strength, Float(mine.quality), accuracy: 1e-6)
        XCTAssertEqual(Feel.contactHaptic(grade: contact.grade, quality: contact.quality),
                       Feel.contactHaptic(grade: mine.grade, quality: mine.quality))
        XCTAssertGreaterThan(Feel.cameraNudge(age: contact.age, quality: contact.quality, mine: true, still: false).push, 0)
        XCTAssertNil(Feel.whiff(client: batter, at: swingAt + 0.05), "a contact is not a whiff")
        watch.update(client: batter, runners: [], at: swingAt + 0.6)
        XCTAssertFalse(watch.bursts.contains { $0.kind == .contact }, "gone after half a second")
    }

    /// A swing that misses: a whiff puff on the batter's phone at once, where the spoon went through, and no
    /// contact.
    func testAWhiffShowsWhereTheSpoonWentThrough() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 11)
        let batter = BaseballClient(me: sim[0])
        let pitcher = BaseballClient(me: sim[1])
        let clock = ManualClock()
        batter.receive(sim.publicView(), at: clock.now())
        pitcher.receive(sim.publicView(), at: clock.now())
        pitcher.resetAimIfNeeded()
        pitcher.pitchKind = .simmer
        pitcher.pressAim(Vec2(0.2, 0.1), at: clock.now())
        _ = clock.advance(by: 0.5)
        try sim.send(try XCTUnwrap(pitcher.throwPitch(at: clock.now())), as: sim[1])
        batter.receive(sim.publicView(), at: clock.now())
        // Far too early: a whiff.
        _ = clock.advance(by: 0.05)
        let at = clock.now()
        _ = try XCTUnwrap(batter.swing(at: at))
        XCTAssertNil(batter.myContact)
        let miss = try XCTUnwrap(Feel.whiff(client: batter, at: at + 0.1))
        XCTAssertEqual(miss.age, 0.1, accuracy: 1e-9)
        let watch = SpoonBallFeelWatch()
        watch.update(client: batter, runners: [], at: at + 0.1)
        XCTAssertTrue(watch.bursts.contains { $0.kind == .whiff })
        XCTAssertFalse(watch.bursts.contains { $0.kind == .contact })
        XCTAssertEqual(Feel.contactHaptic(grade: nil, quality: 0).weight, .soft)
    }

    // MARK: The watch

    /// Footfalls: a puff each time a hard-running figure's foot comes down (every half stride), none while it
    /// jogs, none under Reduce Motion, and never more than the slots at once.
    func testFootfallsOnlyUnderHardRunningFeet() throws {
        var sim = GameSimulator<B>(playerCount: 2, seed: 3)
        let client = BaseballClient(me: sim[0])
        client.receive(sim.publicView(), at: 0)
        try sim.tick(B.dt)
        let watch = SpoonBallFeelWatch()
        let still = SpoonBallFeelWatch()
        let jog = SpoonBallFeelWatch()
        var t = 0.0
        for frame in 0..<120 {
            t = Double(frame) / 60
            let stride = Float(t) * 9
            watch.footfall(id: 1, stride: stride, run: 1, feet: [0, 0.6, -20], at: t, still: false)
            still.footfall(id: 1, stride: stride, run: 1, feet: [0, 0.6, -20], at: t, still: true)
            jog.footfall(id: 1, stride: stride, run: 0.5, feet: [0, 0.6, -20], at: t, still: false)
        }
        for w in [watch, still, jog] { w.update(client: client, runners: [], at: t) }
        let feet = watch.bursts.filter { $0.kind == .footfall }
        XCTAssertGreaterThan(feet.count, 0, "hard running puffs")
        XCTAssertLessThanOrEqual(feet.count, SpoonBallFeelWatch.footSlots)
        for foot in feet { XCTAssertTrue(foot.isLive) }
        XCTAssertTrue(still.bursts.filter { $0.kind == .footfall }.isEmpty, "none under Reduce Motion")
        XCTAssertTrue(jog.bursts.filter { $0.kind == .footfall }.isEmpty, "none while jogging")
    }

    // MARK: Whole games

    /// What one phone saw of the feel over a game, sampled at every host step.
    private struct Seen {
        var outCalls: [Int: Set<String>] = [:]
        var safeCalls: [Int: Set<String>] = [:]
        var kinds: [Feel.Kind: Int] = [:]
        var sprinklesOn: Set<Int> = []
        var homeRuns: Set<Int> = []
        var catches: Set<Int> = []
        var throwsIn: Set<Int> = []
        var thudsOn: Set<Int> = []
        var popsOn: Set<Int> = []
        var markers = 0
        var outs: [Int: Int] = [:]
        var safe: [Int: Int] = [:]
        var stealOuts: Set<Int> = []
        var stealSafe: Set<Int> = []
        var problems: [String] = []
    }

    /// Plays a whole game and steps a watch on one on-time phone at every host step, as the scene would.
    @MainActor
    private func watchGame(skills: [BotSkill], seed: UInt64, flight: Bool) -> Seen {
        let arena = BotArena<B>(skills: skills, seed: seed) { $0.realFlightOn = flight }
        let client = BaseballClient(me: arena.ids[0])
        let watch = SpoonBallFeelWatch()
        var seen = Seen()
        var last = arena.publicView()
        client.receive(last, at: 0)
        var steals: [Int: B.PublicView] = [:]
        while arena.result == nil, arena.step(until: 3600) {
            let view = arena.publicView()
            if view != last {
                last = view
                client.receive(view, at: arena.now)
            }
            let now = arena.now
            let runners = client.followedRunners(at: now, still: false)
            watch.update(client: client, runners: runners, at: now)
            guard let shown = client.view else { continue }
            let pitch = shown.pitchNumber
            if shown.phase == .play, let hit = shown.hit {
                seen.outs[pitch] = hit.runners.filter { $0 == 0 }.count
                seen.safe[pitch] = hit.runners.filter { $0 > 0 }.count
                if hit.kind == .homeRun { seen.homeRuns.insert(pitch) }
                if let chance = hit.chance, hit.fielded == true, hit.runners[0] == 0, chance.hang > 0, !hit.kind.isHit {
                    seen.catches.insert(pitch)
                }
                if Baseball.throwTimeline(hit) != nil || Feel.autoThrowArrival(hit) != nil {
                    seen.throwsIn.insert(pitch)
                }
            }
            if shown.phase == .play, shown.hit == nil, shown.steal?.ends != nil { steals[pitch] = shown }
            for call in watch.calls {
                if call.age < 0 || call.age >= Feel.callSeconds { seen.problems.append("call \(call.id) at age \(call.age)") }
                if !(call.at.x.isFinite && call.at.y.isFinite && call.at.z.isFinite) {
                    seen.problems.append("call \(call.id) nowhere")
                }
                if call.out { seen.outCalls[pitch, default: []].insert(call.id) } else {
                    seen.safeCalls[pitch, default: []].insert(call.id)
                }
            }
            for burst in watch.bursts {
                seen.kinds[burst.kind, default: 0] += 1
                if !burst.isLive { seen.problems.append("\(burst.kind) shown at age \(burst.age)") }
                switch burst.kind {
                case .sprinkles: seen.sprinklesOn.insert(pitch)
                case .baseThud: seen.thudsOn.insert(pitch)
                case .glovePop: seen.popsOn.insert(pitch)
                default: break
                }
            }
            if let hit = shown.hit, shown.phase == .play, Feel.landingMarker(hit: hit, at: client.motionTime(at: now)) != nil {
                seen.markers += 1
            }
        }
        XCTAssertNotNil(arena.result)
        // A steal's outcome: the host's own steal record.
        for (pitch, view) in steals {
            guard let steal = view.steal, let p = view.pitch, let thrown = B.stealThrow(steal, pitch: p) else { continue }
            if thrown.out == true { seen.stealOuts.insert(pitch) } else if thrown.out == false { seen.stealSafe.insert(pitch) }
        }
        return seen
    }

    /// Over whole games with computer players, with real flight off and on: an Out call only ever comes on a play
    /// that put someone out, never more of them than the outs made; a Safe call only on a play that left someone
    /// safe; the throws into gloves thud, caught flies pop, home runs throw sprinkles (and nothing else throws
    /// the big ones), fly balls get their landing marker, and nothing shows past its time.
    @MainActor
    func testEveryCallIsARealOutOrSafeAndTheBigMomentsShow() async throws {
        var totals = (outs: 0, safes: 0, thuds: 0, pops: 0, homers: 0, sprinkles: 0, markers: 0)
        for (skills, seed, flight) in [([BotSkill.expert, .expert], UInt64(3), false),
                                       ([.expert, .hard, .expert, .medium], 8, true),
                                       ([.hard, .expert, .easy], 21, false),
                                       ([.expert, .expert, .expert, .expert], 12, true)] {
            let seen = watchGame(skills: skills, seed: seed, flight: flight)
            let tag = "\(skills) seed \(seed) flight \(flight)"
            XCTAssertEqual(seen.problems, [], tag)
            for (pitch, calls) in seen.outCalls {
                let made = (seen.outs[pitch] ?? 0) + (seen.stealOuts.contains(pitch) ? 1 : 0)
                XCTAssertLessThanOrEqual(calls.count, made, "\(tag): pitch \(pitch) called \(calls.sorted())")
            }
            for (pitch, calls) in seen.safeCalls {
                let safe = (seen.safe[pitch] ?? 0) + (seen.stealSafe.contains(pitch) ? 1 : 0)
                XCTAssertLessThanOrEqual(calls.count, safe, "\(tag): pitch \(pitch) safe \(calls.sorted())")
            }
            for pitch in seen.catches { XCTAssertTrue(seen.popsOn.contains(pitch), "\(tag): catch on pitch \(pitch) pops") }
            for pitch in seen.homeRuns { XCTAssertTrue(seen.sprinklesOn.contains(pitch), "\(tag): sprinkles on \(pitch)") }
            XCTAssertTrue(seen.thudsOn.isSubset(of: seen.throwsIn.union(seen.stealOuts).union(seen.stealSafe)), tag)
            totals.outs += seen.outCalls.values.reduce(0) { $0 + $1.count }
            totals.safes += seen.safeCalls.values.reduce(0) { $0 + $1.count }
            totals.thuds += seen.thudsOn.count
            totals.pops += seen.popsOn.count
            totals.homers += seen.homeRuns.count
            totals.sprinkles += seen.sprinklesOn.count
            totals.markers += seen.markers
        }
        print("Spoon Ball feel: \(totals)")
        XCTAssertGreaterThan(totals.outs, 10, "Out calls are made")
        XCTAssertGreaterThan(totals.thuds, 5, "throws thud into gloves")
        XCTAssertGreaterThan(totals.pops, 3, "catches pop")
        XCTAssertGreaterThan(totals.homers, 0, "the games include home runs")
        XCTAssertGreaterThan(totals.markers, 0, "fly balls get their landing marker")
    }

    /// A picked throw's call at its bag, as the ball gets there: Out when the runner it went for was put out, Safe
    /// (at the same bag) when the runner made it, nothing before the ball arrives, gone after `callSeconds`. Taken
    /// from a real play (computers rarely throw where the runner is safe), then with the runner made safe.
    @MainActor
    func testAPickedThrowIsCalledOutOrSafeAtItsBag() async throws {
        let arena = BotArena<B>(skills: [.expert, .hard, .expert, .medium], seed: 8) { $0.realFlightOn = true }
        var found: B.PublicView?
        while found == nil, arena.result == nil, arena.step(until: 3600) {
            let view = arena.publicView()
            if view.phase == .play, let hit = view.hit, B.throwTimeline(hit) != nil {
                found = view
            }
        }
        let view = try XCTUnwrap(found, "a play with a picked throw")
        let hit = try XCTUnwrap(view.hit)
        let plan = try XCTUnwrap(B.throwTimeline(hit))
        let bag = F.world(B.basePosition(plan.base % 4), height: 0)
        for safe in [false, true] {
            var shown = view
            // The old play (nobody running the runners: the computers' runner calls would make it a race).
            shown.run = nil
            shown.hit?.runners[plan.base - 1] = safe ? plan.base : 0
            let client = BaseballClient(me: arena.ids[0])
            client.receive(shown, at: 0)
            // The settled view arrives with its play: the drawn clock is the play clock here.
            let at = plan.arrive - client.motionTime(at: 0)
            XCTAssertFalse(Feel.playCalls(client: client, at: at - 0.05).contains { $0.id.hasSuffix("-throw") },
                           "not before the ball gets there")
            let calls = Feel.playCalls(client: client, at: at + 0.1).filter { $0.id.hasSuffix("-throw") }
            let call = try XCTUnwrap(calls.first, "called as the ball arrives")
            XCTAssertEqual(call.out, !safe)
            XCTAssertEqual(call.at.x, bag.x, accuracy: 1e-4)
            XCTAssertEqual(call.at.z, bag.z, accuracy: 1e-4)
            XCTAssertFalse(Feel.playCalls(client: client, at: at + Feel.callSeconds + 0.01).contains { $0.id.hasSuffix("-throw") })
            // Its thud at the glove on the bag, as the ball gets there.
            var bursts: [Feel.Burst] = []
            Feel.bursts(client: client, at: at + 0.1, into: &bursts)
            XCTAssertTrue(bursts.contains { $0.kind == .baseThud })
            // The out is the play's own call, so the watch doesn't call it again as the runner leaves the field.
            if !safe { XCTAssertTrue(Feel.claimedOuts(client: client).contains(plan.base - 1)) }
        }
    }

    /// A tap skips a home run's sprinkles (they fade out at once), only while they show, once per play.
    @MainActor
    func testATapSkipsTheCelebration() async throws {
        let arena = BotArena<B>(skills: [.expert, .expert], seed: 3) { $0.realFlightOn = false }
        let client = BaseballClient(me: arena.ids[0])
        let watch = SpoonBallFeelWatch()
        var last = arena.publicView()
        client.receive(last, at: 0)
        var skippedOne = false
        while !skippedOne, arena.result == nil, arena.step(until: 3600) {
            let view = arena.publicView()
            if view != last {
                last = view
                client.receive(view, at: arena.now)
            }
            let now = arena.now
            if !Feel.canSkip(client: client, at: now) {
                XCTAssertFalse(watch.skip(client: client, at: now), "nothing to skip")
                continue
            }
            watch.update(client: client, runners: [], at: now)
            XCTAssertTrue(watch.bursts.contains { $0.kind == .sprinkles })
            XCTAssertTrue(watch.skip(client: client, at: now))
            XCTAssertFalse(watch.skip(client: client, at: now), "once")
            watch.update(client: client, runners: [], at: now + Feel.skipFade / 2)
            let fading = try XCTUnwrap(watch.bursts.first { $0.kind == .sprinkles })
            XCTAssertLessThan(fading.fade, 1)
            watch.update(client: client, runners: [], at: now + Feel.skipFade + 0.01)
            XCTAssertFalse(watch.bursts.contains { $0.kind == .sprinkles }, "gone")
            skippedOne = true
        }
        XCTAssertTrue(skippedOne, "the game had a home run to skip")
    }
}
