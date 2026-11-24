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
            let weakest = Feel.count(burst(kind, age: 0.1, strength: 0), still: false)
            XCTAssertGreaterThanOrEqual(weakest, 1, "never none while it shows")
            XCTAssertLessThan(weakest, max(2, kind.particles), "fewer at the weakest")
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
            XCTAssertLessThanOrEqual(abs(watching.push), abs(n.push) + 1e-6, "gentler for someone else's moment")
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

        // A watcher's phone (the pitcher's): nothing until the play arrives, then the same contact at the plate,
        // from the host's play (its contact and grade), starting as it arrives.
        let watcher = SpoonBallFeelWatch()
        let sent = clock.now() + 0.08
        watcher.update(client: pitcher, runners: [], at: sent)
        XCTAssertFalse(watcher.bursts.contains { $0.kind == .contact }, "nothing on a watcher's phone before the play")
        XCTAssertNil(Feel.contact(client: pitcher, at: sent))
        try sim.send(.swing(try XCTUnwrap(batter.mySwing)), as: sim[0])
        let play = sim.publicView()
        let percent = try XCTUnwrap(play.contact, "the host has the contact")
        XCTAssertEqual(Double(percent) / 100, mine.quality, accuracy: 0.01, "the host's contact is the batter's")
        pitcher.receive(play, at: sent)
        let seen = try XCTUnwrap(Feel.contact(client: pitcher, at: sent + 0.05))
        XCTAssertEqual(seen.age, 0.05, accuracy: 0.02, "from when the play arrived")
        XCTAssertEqual(seen.grade, mine.grade)
        XCTAssertEqual(seen.quality, Double(percent) / 100, accuracy: 1e-9)
        watcher.update(client: pitcher, runners: [], at: sent + 0.05)
        let watched = try XCTUnwrap(watcher.bursts.first { $0.kind == .contact },
                                    "the contact shows on the watcher's phone")
        XCTAssertEqual(watched.strength, shown.strength, accuracy: 0.01)
        XCTAssertEqual(watched.at.x, shown.at.x, accuracy: 1e-4)
        XCTAssertEqual(watched.at.z, shown.at.z, accuracy: 1e-4)
        XCTAssertEqual(Feel.contactHaptic(grade: seen.grade, quality: seen.quality).weight,
                       Feel.contactHaptic(grade: mine.grade, quality: mine.quality).weight)
        XCTAssertLessThan(Feel.cameraNudge(age: seen.age, quality: seen.quality, mine: false, still: false).push,
                          Feel.cameraNudge(age: contact.age, quality: contact.quality, mine: true, still: false).push,
                          "a watcher's nudge is the smaller one")
        watcher.update(client: pitcher, runners: [], at: sent + 0.6)
        XCTAssertFalse(watcher.bursts.contains { $0.kind == .contact }, "gone after half a second there too")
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

    /// What is wrong with `call` on the play in `view`, if anything: every call is checked against the play the
    /// host settled, for the runner it names and the bag it floats over (on the old play the throw's call for the
    /// runner forced there, `Baseball.throwCall`, a relay's and the plain throw's for the batter at first; on a live
    /// play one of its own calls, `RunPlay.events`; a steal's for the runner stealing; a runner leaving the field
    /// for a runner the play put out).
    private func wrongCall(_ call: Feel.Call, view: B.PublicView) -> String? {
        func near(_ base: Int) -> Bool {
            let w = bag(base)
            return abs(call.at.x - w.x) < 1e-3 && abs(call.at.z - w.z) < 1e-3
        }
        let kind = call.id.split(separator: "-").dropFirst().joined(separator: "-")
        let hit = view.hit
        switch kind {
        case "catch":
            guard call.out, Feel.hostFielded(view) != false else { return "\(call.id): a catch the host has dropped" }
        case "throw":
            guard let hit, let thrown = B.throwCall(hit, run: view.run) else { return "\(call.id): no throw to call" }
            guard thrown.out == call.out, hit.runners[thrown.start] == (thrown.out ? 0 : thrown.base), near(thrown.base)
            else { return "\(call.id): \(call.out) at \(call.at) for \(thrown) on \(hit.runners)" }
        case "relay", "first":
            guard let hit, call.out ? hit.runners[0] == 0 : hit.runners[0] > 0, near(1) else {
                return "\(call.id): \(call.out) for the batter on \(hit?.runners ?? [])"
            }
        case "steal":
            guard let steal = view.steal, let pitch = view.pitch, let thrown = B.stealThrow(steal, pitch: pitch),
                  thrown.out == call.out, near(thrown.base) else { return "\(call.id): not the steal's call" }
        case let live where live.hasPrefix("live"):
            // A live play's own call: one the host made, at its bag.
            guard let k = Int(live.dropFirst(4)), let events = view.run?.events, events.indices.contains(k),
                  events[k].out == call.out, near(events[k].base) else { return "\(call.id): not the play's call" }
        default:
            guard kind.hasPrefix("left-"), let start = Int(kind.dropFirst(5)), call.out else {
                return "\(call.id): unknown call"
            }
            let stealOut = view.steal.flatMap { steal in
                view.pitch.flatMap { B.stealThrow(steal, pitch: $0) }
            }.map { $0.runner == start && $0.out == true } ?? false
            guard stealOut || hit?.runners[start] == 0 else {
                return "\(call.id): runner \(start) left the field on \(hit?.runners ?? [])"
            }
        }
        return nil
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
        var lastPlay: B.PublicView?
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
            if shown.phase == .play || shown.phase == .pitch { lastPlay = shown }
            if shown.phase == .play, let hit = shown.hit {
                seen.outs[pitch] = hit.runners.filter { $0 == 0 }.count
                // A runner can be called safe at each bag they reached on the play (a throw on after the first
                // can be at them again: plays go on, Nov 23), so the bound is the bases they took, one at least.
                seen.safe[pitch] = hit.runners.enumerated().filter { $0.element > 0 }
                    .reduce(0) { $0 + max(1, $1.element - $1.offset) }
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
                // A call made late in a play (an out `outBeat` before its end) runs its whole `callSeconds`, a
                // moment into the next pitch's aim: it is judged by the play it was made on.
                let judged = shown.phase == .play || shown.phase == .pitch ? shown : lastPlay ?? shown
                if let problem = wrongCall(call, view: judged) { seen.problems.append(problem) }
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

    // MARK: Who the throw went for, and where the last out is made

    private func record(_ kind: B.HitKind, hang: Double = 0, runners: [Int]) -> B.HitRecord {
        B.HitRecord(kind: kind, speed: 30, launch: hang > 0 ? 40 : 5, spray: 0, hang: hang, distance: 60, fielder: 7,
                    fieldX: 0, fieldY: 40, fieldTime: max(hang, 1), runners: runners,
                    runs: runners.filter { $0 == 4 }.count)
    }

    /// A live play (base running) with runners on first and third, a throw to first in the air, and its calls so
    /// far: `events`.
    private func livePlay(events: [B.RunEvent], done: Double? = nil) -> (B.HitRecord, B.RunPlay) {
        var run = B.contactRun(bases: 0b101, hold: nil)
        run.events = events.isEmpty ? nil : events
        run.done = done
        var hit = record(.single, runners: [1, 2, -1, 4])
        hit.chance = B.FieldChance(fielder: 7, x: 0, y: 60, time: 2.0, window: 0, hang: 0, dive: false)
        hit.throwTo = 1
        hit.throwAt = 2.4
        hit.relayTo = 0
        return (hit, run)
    }

    /// A play on a real view (the host's own view, with this play put on it).
    private func playView(_ hit: B.HitRecord, run: B.RunPlay?) -> B.PublicView {
        let sim = GameSimulator<B>(playerCount: 2, seed: 1)
        var view = sim.publicView()
        view.phase = .play
        view.hit = hit
        view.run = run
        view.chance = nil
        view.throwChoice = nil
        view.steal = nil
        return view
    }

    private func bag(_ base: Int) -> SIMD3<Float> { F.world(B.basePosition(base % 4), height: 0) }

    /// On a live play every Out and Safe is the play's own (`RunPlay.events`), shown over its bag from the moment
    /// the host made it and never before; the call slot says the latest one; the outs are claimed so the watch
    /// doesn't call them again.
    func testALivePlaysCallsShowOverTheBagAsTheyAreMade() throws {
        let events = [B.RunEvent(start: 1, base: 2, out: true, at: 2.5), B.RunEvent(start: 3, base: 4, out: false, at: 3)]
        let (hit, run) = livePlay(events: events)
        let client = BaseballClient(me: PlayerID("watcher"))
        client.receive(playView(hit, run: run), at: 10)
        let all = Feel.playCalls(client: client, at: 10, all: true).filter { $0.id.contains("-live") }
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(all.map(\.out), [true, false])
        XCTAssertEqual(all[0].at.x, bag(2).x, accuracy: 1e-4)
        XCTAssertEqual(all[1].at.z, bag(4).z, accuracy: 1e-4)
        // On this phone's play clock: nothing before the moment it was made.
        XCTAssertTrue(Feel.playCalls(client: client, at: 12.4).filter { $0.id.contains("-live") }.isEmpty)
        let shown = Feel.playCalls(client: client, at: 12.6).filter { $0.id.contains("-live") }
        XCTAssertEqual(shown.map(\.out), [true], "the out at second, as it is made")
        XCTAssertEqual(Feel.claimedOuts(client: client), [1])
        XCTAssertEqual(B.throwCallText(hit, run: run), "Safe at home", "the call slot: the latest")
        // Before any call, the call slot's words are none (it says Run!).
        let (quiet, nobody) = livePlay(events: [])
        XCTAssertNil(B.throwCall(quiet, run: nobody))
    }

    /// The phone works a play's throw call out once per view (`BaseballClient.throwCall(for:run:)`): the same call
    /// as `Baseball.throwCall`, and a new one when the play changes, even on the same pitch.
    func testTheThrowCallIsWorkedOutOncePerPlay() throws {
        let client = BaseballClient(me: PlayerID("watcher"))
        var seen: [Bool] = []
        for out in [true, false, true] {
            let (hit, run) = livePlay(events: [B.RunEvent(start: 0, base: 1, out: out, at: 3)])
            client.receive(playView(hit, run: run), at: 0)
            for _ in 0..<3 {
                let call = try XCTUnwrap(client.throwCall(for: hit, run: run))
                XCTAssertEqual(call.base, 1)
                XCTAssertEqual(call.start, 0)
                XCTAssertEqual(call.out, out)
            }
            XCTAssertEqual(B.throwCallText(client.throwCall(for: hit, run: run)), B.throwCallText(hit, run: run))
            seen.append(out)
        }
        // The old play's reading (no base running): the runner forced there.
        let old = record(.groundOut, runners: [0, -1, -1, -1])
        var thrown = old
        thrown.throwTo = 1
        XCTAssertEqual(client.throwCall(for: thrown, run: nil)?.start, 0)
        XCTAssertEqual(Set(seen), [true, false], "the call follows the play")
    }

    /// A double play's sprinkles burst at the bag where its last out is made, as the ball gets there: home for a
    /// tag-up thrown out there, first for a relay. Never on an
    /// empty first-base bag.
    func testADoublePlayCelebratesWhereTheLastOutIsMade() throws {
        // The old play: a caught fly, the runner on third tagging, out at home.
        var home = record(.doublePlay, hang: 2.0, runners: [0, -1, -1, 0])
        home.chance = B.FieldChance(fielder: 7, x: 0, y: 60, time: 2.0, window: 0.3, hang: 2.0, dive: false)
        home.fielded = true
        home.throwTo = 4
        home.throwAt = 2.6
        let homePlan = try XCTUnwrap(B.throwTimeline(home))
        XCTAssertNil(homePlan.relayArrive)
        let atHome = try XCTUnwrap(Feel.celebration(playView(home, run: nil)))
        let plate = Feel.fieldPoint(B.basePosition(4), height: B.gloveHeight)
        XCTAssertEqual(simd_distance(atHome.at, plate), 0, accuracy: 1e-4, "at home")
        XCTAssertEqual(atHome.time, homePlan.arrive, accuracy: 1e-9)
        XCTAssertGreaterThan(simd_distance(atHome.at, Feel.fieldPoint(B.basePosition(1), height: B.gloveHeight)), 10)

        // A relay: the last out is the batter at first, as the relay gets there.
        var relay = record(.doublePlay, runners: [0, 0, -1, -1])
        relay.chance = B.FieldChance(fielder: 6, x: -10, y: 30, time: 1.2, window: 0, hang: 0, dive: false)
        relay.fielded = true
        relay.throwTo = 2
        relay.throwAt = 1.6
        relay.relayTo = 1
        let relayPlan = try XCTUnwrap(B.throwTimeline(relay))
        let atFirst = try XCTUnwrap(Feel.celebration(playView(relay, run: nil)))
        XCTAssertEqual(simd_distance(atFirst.at, Feel.fieldPoint(B.basePosition(1), height: B.gloveHeight)), 0,
                       accuracy: 1e-4)
        XCTAssertEqual(atFirst.time, try XCTUnwrap(relayPlan.relayArrive), accuracy: 1e-9)
    }

    /// The fielder's own phone: the puff and the Out over the glove at once from their own judgement; once the
    /// host's play arrives the call is the host's, so a catch the host has as dropped is never called Out (the
    /// puff, already shown, stays as it was).
    func testTheFieldersOwnOutFollowsTheHost() throws {
        var found: (GameSimulator<B>, B.FieldChance)?
        search: for seed in 1...300 as ClosedRange<UInt64> {
            for y in [-0.4, 0.0, 0.3] {
                for off in [0.0, -0.04, 0.04, -0.08, 0.08] {
                    var sim = GameSimulator<B>(playerCount: 2, seed: seed)
                    try sim.send(.pitch(B.Aim(kind: .swirl, x: 0, y: y, accuracy: 1)), as: sim[1])
                    let pitch = try XCTUnwrap(sim.state.pitch)
                    for _ in 0..<Int((pitch.plateTime + 0.1) * B.stepRate) { try sim.tick(B.dt) }
                    try sim.send(.swing(B.Swing(pitch: pitch.number, time: pitch.plateTime + off)), as: sim[0])
                    // A ball that takes a try (a dive): a routine one is caught by itself (`Baseball.catchesItself`).
                    if let chance = sim.publicView().chance, chance.hang > 0.6, B.diveIsTheTry(chance, route: []) {
                        found = (sim, chance)
                        break search
                    }
                }
            }
        }
        let start = try XCTUnwrap(found, "a fly ball to dive for")
        var sim = start.0
        let chance = start.1
        let fielder = BaseballClient(me: sim[1])
        fielder.steeringEnabled = false
        fielder.receive(sim.publicView(), at: 50)
        XCTAssertNotNil(fielder.field(at: 50 + chance.time))
        XCTAssertEqual(fielder.myCatchMade, true, "a catch on the fielder's phone")
        let now = 50 + chance.time + 0.1
        // At once: the puff and the Out, before the host has said.
        var bursts: [Feel.Burst] = []
        Feel.bursts(client: fielder, at: now, into: &bursts)
        XCTAssertTrue(bursts.contains { $0.kind == .glovePop }, "the puff at once")
        XCTAssertTrue(Feel.playCalls(client: fielder, at: now).contains { $0.id.hasSuffix("-catch") && $0.out })
        XCTAssertTrue(Feel.claimedOuts(client: fielder).contains(0))
        // The host never got the try (or judged it otherwise): the ball drops.
        var guardSteps = 0
        while sim.publicView().hit == nil, guardSteps < 2000 {
            try sim.tick(B.dt)
            guardSteps += 1
        }
        let dropped = sim.publicView()
        let hit = try XCTUnwrap(dropped.hit)
        XCTAssertNotEqual(hit.fielded, true, "the host has it dropped")
        XCTAssertEqual(dropped.pitchNumber, fielder.view?.pitchNumber)
        fielder.receive(dropped, at: now + 0.05)
        XCTAssertEqual(fielder.myCatchMade, true, "the phone still has its own try")
        XCTAssertEqual(Feel.hostFielded(fielder.view!), false)
        for t in stride(from: now + 0.05, through: now + 3, by: 0.05) {
            XCTAssertFalse(Feel.playCalls(client: fielder, at: t).contains { $0.id.hasSuffix("-catch") && $0.out },
                           "never Out on a ball the host dropped (at \(t))")
        }
        XCTAssertFalse(Feel.playCalls(client: fielder, at: now, all: true).contains { $0.id.hasSuffix("-catch") })
        XCTAssertEqual(Feel.claimedOuts(client: fielder).contains(0), hit.runners[0] == 0 && hit.throwTo != nil,
                       "the batter isn't the catch's out")
        // The fielder's own glove event (the puff, the haptic) is still their own try.
        XCTAssertEqual(Feel.gloveEvent(client: fielder, view: fielder.view!, now: now + 0.1)?.made, true)
    }

    /// The host's catch haptic goes to the fielding side but not to the catcher, whose own phone gave a tap
    /// scaled to how it went: one tap, not two.
    func testTheCatchersPhoneGetsOneTap() throws {
        var checked = false
        search: for seed in 1...300 as ClosedRange<UInt64> {
            var sim = GameSimulator<B>(playerCount: 4, seed: seed)
            guard let pitcher = sim.state.pitcher else { continue }
            try sim.send(.pitch(B.Aim(kind: .swirl, x: 0, y: 0, accuracy: 1)), as: pitcher)
            let pitch = try XCTUnwrap(sim.state.pitch)
            for _ in 0..<Int((pitch.plateTime + 0.1) * B.stepRate) { try sim.tick(B.dt) }
            guard let batter = sim.state.batter else { continue }
            try sim.send(.swing(B.Swing(pitch: pitch.number, time: pitch.plateTime)), as: batter)
            guard let chance = sim.publicView().chance, chance.hang > 0.6 else { continue }
            let side = sim.state.teams[1 - sim.state.half]
            let catcher = BaseballClient(me: chance.by ?? pitcher)
            catcher.steeringEnabled = false
            catcher.receive(sim.publicView(), at: 0)
            while B.phaseElapsed(sim.state) < chance.time { try sim.tick(B.dt) }
            guard let action = catcher.field(at: chance.time), catcher.myCatchMade == true else { continue }
            let before = sim.effects.count
            try sim.send(action, as: catcher.me)
            let taps = sim.effects[before...].compactMap { effect -> [PlayerID]? in
                if case let .haptic(.medium, players) = effect { return players }
                return nil
            }
            guard let tapped = taps.first else { continue }
            XCTAssertFalse(tapped.contains(catcher.me), "not the catcher's phone: it tapped already")
            XCTAssertFalse(tapped.isEmpty, "an empty list would go to everyone")
            XCTAssertEqual(Set(tapped), Set(side.filter { $0 != catcher.me }), "the rest of the fielding side")
            checked = true
            break search
        }
        XCTAssertTrue(checked, "a catch to check")
    }

    /// One a side, the fielding side is the catcher alone: the host's catch tap goes to nobody, and never as an
    /// empty list (which would go to every phone). Whole games with computer players, base running off and on.
    @MainActor
    func testTwoPlayersNeverGetAnEmptyCatchTap() async throws {
        var catches = 0
        for (seed, flight, running) in [(UInt64(3), false, false), (5, false, true), (9, true, true)] {
            let arena = BotArena<B>(skills: [.expert, .expert], seed: seed) {
                $0.realFlightOn = flight
                $0.runOn = running
            }
            var seen: Set<Int> = []
            while arena.result == nil, arena.step(until: 3600) {
                let view = arena.publicView()
                if view.phase == .play, let hit = view.hit, hit.fielded == true, (hit.chance?.hang ?? 0) > 0 {
                    seen.insert(view.pitchNumber)
                }
            }
            XCTAssertNotNil(arena.result)
            catches += seen.count
            let empty = arena.effects.filter { effect in
                if case let .haptic(.medium, players) = effect { return players.isEmpty }
                return false
            }
            XCTAssertEqual(empty.count, 0, "seed \(seed) flight \(flight) running \(running)")
        }
        XCTAssertGreaterThan(catches, 0, "catches to check")
    }

    /// The glint sits beside the tomato and never covers it at the moment to swing: its centre more than a
    /// radius off the ball's, its bright core clear of the ball, never more than 2.4 radii across, never more
    /// than 0.8 opaque.
    func testTheGlintNeverCoversTheBall() {
        for k in 0...20 {
            let amount = Float(k) / 20
            let place = Feel.glintPlacement(amount: amount)
            let off = simd_length(place.offset)
            XCTAssertGreaterThanOrEqual(off, 1.1)
            XCTAssertLessThanOrEqual(place.size, 2.4 + 1e-6)
            XCTAssertLessThanOrEqual(place.opacity, 0.8 + 1e-6)
            XCTAssertGreaterThanOrEqual(off - Feel.glintCore * place.size, 1, "the core clears the ball")
            XCTAssertGreaterThan(place.offset.y, 0, "above the ball, not in front of the spoon's line")
        }
        XCTAssertGreaterThan(Feel.glintPlacement(amount: 1).size, Feel.glintPlacement(amount: 0.2).size, "it swells")
    }

    /// The runners' last strides are forgotten each pitch (a runner's id is the play's), so a new play's first
    /// step never puffs off an old stride; the fielders' (negative ids) carry on.
    func testRunnersStridesAreForgottenEachPitch() throws {
        let sim = GameSimulator<B>(playerCount: 2, seed: 3)
        let client = BaseballClient(me: sim[0])
        var view = sim.publicView()
        client.receive(view, at: 0)
        let watch = SpoonBallFeelWatch()
        watch.update(client: client, runners: [], at: 0)
        watch.footfall(id: 7, stride: 0.1, run: 1, feet: [0, 0.6, -20], at: 0, still: false)
        watch.footfall(id: -2, stride: 0.1, run: 1, feet: [0, 0.6, -20], at: 0, still: false)
        view.pitchNumber += 1
        client.receive(view, at: 0.1)
        watch.update(client: client, runners: [], at: 0.1)
        watch.footfall(id: 7, stride: 3.5, run: 1, feet: [0, 0.6, -20], at: 0.1, still: false)
        watch.update(client: client, runners: [], at: 0.15)
        XCTAssertTrue(watch.bursts.filter { $0.kind == .footfall }.isEmpty, "a runner's first stride of a play")
        watch.footfall(id: -2, stride: 3.5, run: 1, feet: [0, 0.6, -20], at: 0.15, still: false)
        watch.update(client: client, runners: [], at: 0.2)
        XCTAssertEqual(watch.bursts.filter { $0.kind == .footfall }.count, 1, "a fielder's stride carries on")
    }

    /// Late picked throws in real games: at each throw pick of whole games with computer players, a throw to
    /// each base it offers, picked at the end of its window (and a late, slow one off the throw meter), as the
    /// host settles it. Every call is the one the
    /// play made, over the right bag for the right runner: Safe where that runner made it, Out where the ball
    /// beat them, the same words as the call slot; and Safe calls do happen.
    @MainActor
    func testLatePickedThrowsAreCalledOutOrSafeForTheirRunner() async throws {
        var safes = 0, outs = 0, homeOuts = 0, turned = 0
        // Whole games, base running off (the old play: a late pick gives the runner time) and on (live: the runners
        // run on while it is picked, and the call is made when the ball gets there), now and then with real flight,
        // until every kind of call below has come up. No hand-picked seeds: whole games move whenever the rules or
        // the computers change, so the test plays on until it has seen what it checks.
        var extra = UInt64(1)
        while extra <= 8 || (safes < 3 || turned < 1 || outs <= 3 || homeOuts == 0) && extra <= 160 {
            let game = lateThrowCalls(skills: [.medium, .medium, .medium, .medium], seed: extra,
                                      flight: extra % 3 == 0, running: extra % 2 == 0)
            outs += game.outs
            safes += game.safes
            homeOuts += game.homeOuts
            turned += game.turned
            extra += 1
        }
        print("Spoon Ball late throws (\(extra - 1) games): outs \(outs), safes \(safes), out at home \(homeOuts), turned \(turned)")
        XCTAssertGreaterThanOrEqual(safes, 3, "runners beat throws, and are called Safe")
        XCTAssertGreaterThanOrEqual(turned, 1, "a throw that beat the runner, made late, is called Safe instead")
        XCTAssertGreaterThan(outs, 3, "and throws still beat runners")
        XCTAssertGreaterThan(homeOuts, 0, "including at the plate")
    }

    /// The late picked throws of one whole game (see `testLatePickedThrowsAreCalledOutOrSafeForTheirRunner`).
    @MainActor
    func lateThrowCalls(skills: [BotSkill], seed: UInt64, flight: Bool, running: Bool)
        -> (outs: Int, safes: Int, homeOuts: Int, turned: Int) {
        var safes = 0, outs = 0, homeOuts = 0
        // Picks that beat the runner on time and lose them when slow: (seed, pitch, base).
        var onTime: Set<[Int]> = [], turned = 0
        let arena = BotArena<B>(skills: skills, seed: seed) {
            $0.realFlightOn = flight
            $0.runOn = running
        }
        var tried: Set<Int> = []
        while arena.result == nil, arena.step(until: 3600) {
            let state = arena.state
            guard state.phase == .play, let choice = state.throwChoice, !tried.contains(state.pitchNumber) else {
                continue
            }
            tried.insert(state.pitchNumber)
            for base in choice.targets {
                for slow in [false, true] {
                    // Picked at the end of the window; `slow`: a late hold on the throw meter (the needle short of
                    // the green as the window closes, `isLateHold`), which leaves `slowThrowSeconds` later.
                    var settled = state
                    _ = B.resolveThrow(&settled, to: base, at: choice.closes, release: slow ? 0 : nil, late: slow)
                    if running {
                        // Live: the call is made as the ball gets to the bag (or as the runner beats it there).
                        guard let thrown = settled.hit, let plan = B.throwTimeline(thrown) else {
                            XCTFail("a throw to \(base) is in the air")
                            continue
                        }
                        while settled.phase == .play, (settled.run?.judged ?? 0) < 1, settled.run?.done == nil {
                            _ = try? B.reduce(&settled, .tick(elapsed: B.dt))
                        }
                        // A close play's call comes a beat after the slide and the tag (`RunPlay.calling`); a runner
                        // caught well short is in a rundown instead, not called at the bag.
                        while settled.phase == .play, !(settled.run?.calling ?? []).isEmpty, settled.run?.done == nil {
                            _ = try? B.reduce(&settled, .tick(elapsed: B.dt))
                        }
                        if settled.run?.rundown != nil { continue }
                        let tag = "seed \(seed) live slow \(slow) pitch \(settled.pitchNumber) to \(base)"
                        guard let event = settled.run?.events?.last(where: { $0.base == base }),
                              let runner = settled.run?.runners.first(where: { $0.start == event.start }) else { continue }
                        if event.out {
                            XCTAssertNotNil(runner.out, tag)
                            if let made = event.made {
                                // Close: called a beat after the foot (or the tag) met the ball.
                                XCTAssertEqual(event.at, made + B.closeCallBeat, accuracy: 1e-3, tag)
                                XCTAssertLessThanOrEqual(made, plan.caught + B.tagSeconds + B.closePlay + 1e-6, tag)
                            } else {
                                XCTAssertEqual(event.at, plan.arrive, accuracy: 0.05, "\(tag): out as it got there")
                            }
                            outs += 1
                            if base == 4 { homeOuts += 1 }
                        } else {
                            XCTAssertGreaterThanOrEqual(runner.touched, base, tag)
                            XCTAssertLessThanOrEqual(event.made ?? event.at, plan.caught + B.runnerTie + 1e-6,
                                                     "\(tag): safe ahead of the ball")
                            safes += 1
                        }
                        let client = BaseballClient(me: arena.ids[0])
                        client.receive(B.publicView(settled), at: 0)
                        let shown = Feel.playCalls(client: client, at: 0, all: true).filter { $0.id.contains("-live") }
                        XCTAssertFalse(shown.isEmpty, tag)
                        continue
                    }
                    let view = B.publicView(settled)
                    guard let hit = view.hit, let plan = B.throwTimeline(hit) else {
                        XCTFail("a throw to \(base) settles the play")
                        continue
                    }
                    let tag = "seed \(seed) running \(running) slow \(slow) pitch \(view.pitchNumber) to \(base)"
                    let call = B.throwCall(hit, run: view.run)
                    let client = BaseballClient(me: arena.ids[0])
                    client.receive(view, at: 0)
                    let shown = Feel.playCalls(client: client, at: 0, all: true)
                        .filter { $0.id.hasSuffix("-throw") }
                    guard let call else {
                        XCTAssertTrue(shown.isEmpty, "\(tag): nothing to call, nothing called")
                        continue
                    }
                    XCTAssertEqual(call.base, base, tag)
                    XCTAssertEqual(hit.runners[call.start], call.out ? 0 : base, "\(tag): the runner's own fate")
                    XCTAssertEqual(shown.count, 1, tag)
                    XCTAssertEqual(shown.first?.out, call.out, tag)
                    XCTAssertEqual(shown.first?.at.x ?? 9_999, bag(base).x, accuracy: 1e-4, tag)
                    XCTAssertEqual(shown.first?.at.z ?? 9_999, bag(base).z, accuracy: 1e-4, tag)
                    XCTAssertEqual(B.throwCallText(hit, run: view.run),
                                   "\(call.out ? "Out" : "Safe") at \(B.baseName(base))", tag)
                    XCTAssertEqual(Feel.claimedOuts(client: client).contains(call.start), call.out,
                                   "\(tag): the watch leaves the throw's out to it")
                    // Not before the ball reaches the bag (on the drawn clock).
                    let arrive = plan.arrive - client.motionTime(at: 0)
                    if arrive > 0.06 {
                        let early = Feel.playCalls(client: client, at: arrive - 0.05)
                        XCTAssertFalse(early.contains { $0.id.hasSuffix("-throw") }, tag)
                    }
                    if call.out { outs += 1 } else { safes += 1 }
                    if call.out, base == 4 { homeOuts += 1 }
                    let pick = [Int(seed), view.pitchNumber, base]
                    if !slow, call.out { onTime.insert(pick) }
                    if slow, !call.out, onTime.contains(pick) { turned += 1 }
                }
            }
        }
        return (outs, safes, homeOuts, turned)
    }
}
