import Foundation
import GameCore
import RealtimeKit

// MARK: - Plays at the bag: what the fielders see, close plays, rundowns, slides

/// **Plays at the bag** (after the Nov 23 playtest: "there's not really a concept of a close play, or getting
/// caught in a rundown, or the AI turning a double play... intent turns into a force out").
///
/// - **No reading intent** (`fielderView`): every throw the host chooses for a fielder (a computer's, a person's
///   fallback, the pad's star) is chosen from the runners as a fielder can see them: a Run or a Back counts for the
///   fielders only `fielderReaction` after the runner acted on it. Until then that runner is read as still going
///   where they were, from where they really are. A throw already made toward the bag a runner later commits to is
///   fair; the outcome is always the real race (`judgeArrival`, `touch`).
/// - **The race at the bag**: a force is the ball in the glove on the bag against the foot on it; a tag play adds
///   the tag (`tagSeconds`). Either decided by less than `closePlay` is a **close play**: the runner slides, the
///   tag sweeps at `RunEvent.made`, and the call ("Out!" or "Safe!") is made `closeCallBeat` later, held on
///   `RunPlay.calling` until then so every phone stages it the same way before the words show.
/// - **Rundowns** (`Rundown`): a runner the tag would have had to chase down well short of the bag ahead
///   (`rundownGap`) is caught between bases instead of out on the spot. The fielders throw back and forth and close
///   in; the runner's own Run and Back still steer them (a computer, or auto running, tries to get back and jukes);
///   it ends in a tag, a runner back on a bag, or a bad throw that lets them go.
/// - **Slides** (`liveSlide`): a runner going into a bag with a throw coming (and every close play) slides in feet
///   first, and stays down a beat; the fielder there stretches for the throw and sweeps the tag (`bagWork`).
extension Baseball {
    // MARK: Tuning

    /// How long after a runner acts on a Run or a Back the fielders read it (seconds): before that, the throw is
    /// chosen as if they were still going where they were (`fielderView`).
    public static let fielderReaction = 0.3
    /// A play at a bag decided by less than this (seconds, ball against foot, the tag counted) is a close play.
    public static let closePlay = 0.25
    /// The beat between the slide and tag meeting and the call on a close play.
    public static let closeCallBeat = 0.4
    /// A runner further than this short of the bag (bases) when a tag throw gets there is caught in a rundown.
    public static let rundownGap = 0.3

    /// A runner in a rundown jogs and jukes at this share of full stride.
    public static let rundownStride = 0.7
    /// The fielder with the ball in a rundown runs at the runner this fast (bases a second); the one without it
    /// creeps in (`rundownCreep`).
    public static let rundownChase = 0.3
    public static let rundownCreep = 0.15
    /// After the last throw (`rundownThrows`), the fielder with the ball runs the runner down at this (bases a
    /// second, quicker than the runner's jog): without it a runner who outlasted the throws jogged to a bag.
    public static let rundownCharge = 0.55
    /// Within this (bases) of the runner, the fielder with the ball has the tag on.
    public static let rundownTagReach = 0.06
    /// The fielder with the ball throws ahead to meet the runner about this far (bases) from the fielder there.
    public static let rundownMeet = 0.18
    /// The fielders closing to this far apart (bases) with the ball in hand box the runner in: the tag.
    public static let rundownBox = 0.3
    /// The catch on the end of a rundown throw (seconds, on top of its flight).
    public static let rundownCatch = 0.1
    /// A bad throw in a rundown gets away from the fielder for this long.
    public static let rundownRecover = 0.8
    /// The most throws in one rundown (a safety net: the fielders box the runner in sooner).
    public static let rundownThrows = 4
    /// A computer runner (or auto running) reads the throw ahead of them and turns round this long before it is
    /// in the glove there.
    public static let rundownJuke = 0.15

    /// How likely each rundown throw is to get away: the young fielders throw it away now and then. A computer's
    /// by its level (`computerLevel`: 7 in 100 a throw at the bottom, 2 at the top); otherwise by the difficulty.
    public static func rundownBadThrow(_ difficulty: SpoonBallDifficulty?, computerLevel level: Double? = nil) -> Double {
        // (Easy was 10 in 100 a throw: about a third of four-throw rundowns got away, more than were tagged.)
        if let level { return 0.07 - 0.05 * min(max(level, 0), 1) }
        return difficulty == .pro ? 0.04 : 0.06
    }

    // MARK: How steady a computer's fielders are

    /// The level of the computer whose fielders are on the field for `player` (the fielder, a thrower), as its
    /// pitches said it (`Aim.level`): that player's own, or, for a fielder it hasn't pitched as, its side's pitcher's.
    /// Nil: a person, or a computer whose level the host hasn't heard (older recordings): the mistakes are then by
    /// the difficulty, as before.
    static func computerLevel(_ state: State, _ player: PlayerID?) -> Double? {
        guard let player, state.bots.contains(player) else { return nil }
        if let level = state.computerLevels[player] { return level }
        return state.pitcher.flatMap { state.bots.contains($0) ? state.computerLevels[$0] : nil }
    }

    // MARK: How a throw comes off the hand

    /// How a throw came off the hand. A person's throw is a tap on the pad's base and leaves at once: always a good
    /// throw (John, Nov 24: the timing check on the throw "just feels weird, I always forget to do it"; deciding
    /// quickly is the skill, since the ball goes when you tap). A computer's is rolled by its level
    /// (`computerThrowGrade`): now and then a great one (quick and on the bag), a poor one (it leaves
    /// `poorThrowLate` later) or a wild one (past the bag, the ball loose for `wideRecover`, nobody out there and
    /// the runners going on). The play line says it ("Great throw", "Wild throw!", `words`).
    public enum ThrowGrade: String, Codable, Sendable, Hashable {
        case great, good, poor, wild

        /// The play line's word for it (nil: an ordinary throw).
        public var words: String? {
            switch self {
            case .great: return "Great throw"
            case .good: return nil
            case .poor: return "Slow throw"
            case .wild: return "Wild throw!"
            }
        }
    }

    /// A great throw is this share of the average throw's flight (a strong, flat one).
    public static let greatThrowCarry = 0.88
    /// A poor throw leaves this much later.
    public static let poorThrowLate = 0.3

    /// A computer's throw (a roll, 0 ..< 1), by its level (`computerLevel`): the youngest now and then throw one
    /// away or hang on to it a beat, the best very seldom, and the better the level the more great throws. A
    /// mistake, never a slow arm: an ordinary throw is the same at every level. On Pro (the person's own
    /// difficulty) every level's mistakes are a little rarer. With no level known, by the difficulty, as before.
    public static func computerThrowGrade(difficulty: SpoonBallDifficulty?, roll: Double,
                                          computerLevel level: Double? = nil) -> ThrowGrade {
        // (Easy was 10 wild, 28 poor in 100 for every computer, after 5 and 17: the brisk pick-up of Nov 23 was paid
        // for here. John, Nov 24, against the easiest: "it felt like the way we made things easier was by tuning
        // their throw times to be really slow". Now the youngest are 7 wild and 14 slow in 100, the best 1 and 3.)
        let (wild, poor, great): (Double, Double, Double)
        if let level {
            let l = min(max(level, 0), 1), steady = difficulty == .pro ? 0.8 : 1
            (wild, poor, great) = ((0.07 - 0.06 * l) * steady, (0.14 - 0.11 * l) * steady, 0.1 + 0.32 * l)
        } else {
            (wild, poor, great) = difficulty == .pro ? (0.015, 0.08, 0.4) : (0.1, 0.28, 0.18)
        }
        if roll < wild { return .wild }
        if roll < wild + poor { return .poor }
        if roll < wild + poor + great { return .great }
        return .good
    }

    // MARK: Every throw a little different

    /// How much a live throw's flight varies from the average a runner judges against (`liveThrowFlight`): from
    /// the outfield (past `infieldThrow`) a kid's long throw comes in anywhere from `outfieldCarry.lowerBound`
    /// quicker to `upperBound` slower; from the infield a little either way (`infieldCarry`). Rolled by the host
    /// for each throw (`throwCarry`, the same on every run of a play) and sent as the throw's own flight
    /// (`HitRecord.throwFlight`, `relayFlight`), so a runner going on a close read is in a close race, either way.
    public static let outfieldCarry = -0.18...0.18
    public static let infieldCarry = -0.06...0.06

    /// A fielder with no sure out anywhere still goes for one where the lead runner is predicted safe by less than
    /// this (seconds, the tag counted): the throw home on a runner trying to score, the throw to third on a batter
    /// stretching it. With every throw a little different (`throwCarry`) those are close plays, either way. (Before,
    /// a fielder threw only where the average throw got someone, so a runner who went was nearly always safe by a
    /// lot: plays at the plate were won by 1 to 2.5 s.)
    public static let contestMargin = 0.35
    /// A throw in goes no further round than the base whose runner it would reach less than this after (seconds):
    /// a ball thrown home a second behind a run that scored is no play (`throwInBase`).
    public static let throwInLate = 0.6

    /// The base where a throw from `from` leaving at `leaves` would come closest to getting a runner it doesn't
    /// quite get (safe by under `contestMargin`), the most advanced on a tie; nil: none that close. A runner
    /// scrambling back to a bag counts too, first base included: the throw behind a runner who went too far
    /// (John, Nov 24: "I never ended up in a rundown"; a runner hung up got back with nobody throwing).
    static func contestedThrow(_ run: RunPlay, from: Vec2, leaves: Double, fielder: Int? = nil) -> Int? {
        var best: (margin: Double, base: Int)?
        for base in liveTargets(run, at: leaves) {
            let held = liveCaught(run, from: from, leaves: leaves, to: base, fielder: fielder).at
            guard held.isFinite else { continue }
            for r in run.runners(at: leaves) where r.inPlay && r.goal == base && r.running(at: leaves)
                && (base >= 2 || r.spot(at: leaves) > Double(base) + 1e-6) {
                let margin = held + tagSeconds - reachTime(r.target == base ? r : r.advanced(to: leaves), base: base)
                guard margin > 0, margin < contestMargin else { continue }
                if best.map({ margin < $0.margin }) ?? true { best = (margin, base) }
            }
        }
        return best?.base
    }

    /// The share of the average flight this throw takes (1 the average): see `outfieldCarry`.
    static func throwCarry(from: Vec2, pitch: Int, throwIndex: Int) -> Double {
        let span = from.length > infieldThrow ? outfieldCarry : infieldCarry
        let u = unitHash(UInt64(max(pitch, 0)) &+ 0x5EED, UInt64(throwIndex))
        return 1 + span.lowerBound + (span.upperBound - span.lowerBound) * u
    }

    // MARK: What the fielders see

    /// `run` as the fielders read it at `t`: each runner whose latest Run or Back took effect less than
    /// `fielderReaction` ago is read as still going for the base they were going for, from where they really are.
    public static func fielderView(_ run: RunPlay, at t: Double) -> RunPlay {
        var seen = run
        for i in run.runners.indices {
            let r = run.runners[i]
            guard r.out == nil, r.inPlay, let turned = r.turned, let was = r.was, t < turned + fielderReaction,
                  t >= turned - 1e-9 else { continue }
            var old = r.rebased(at: max(t, r.at))
            guard old.goal != was else { continue }
            old.target = was
            old.then = nil
            old.pace = nil
            seen.runners[i] = old
        }
        return seen
    }

    // MARK: The race at the bag

    /// When runner `r` gets to `base` on the leg they are on (infinity: they aren't going there).
    static func reachTime(_ r: LiveRunner, base: Int) -> Double {
        let b = Double(base)
        if abs(r.s - b) < 1e-9 { return r.at }
        guard r.target >= base, b > r.s else { return .infinity }
        return r.leaves + r.timeTo(b)
    }

    /// When the ball is on `base` on `plan` (the first throw's bag, or the throw on's), nil if it never is.
    static func ballHeld(_ plan: ThrowTimeline, base: Int) -> Double? {
        plan.legs.last { $0.base == base }?.caught
    }

    /// A close call decided now, made at its `at` (`makeDueCalls`).
    static func call(_ run: inout RunPlay, _ event: RunEvent) {
        run.calling = ((run.calling ?? []) + [event]).sorted { $0.at < $1.at }
        run.calmSince = nil
    }

    /// The close calls whose beat is up by `t` go on the play's calls, in order.
    static func makeDueCalls(_ run: inout RunPlay, at t: Double) {
        guard let calling = run.calling, !calling.isEmpty else { return }
        let due = calling.filter { $0.at <= t + 1e-9 }
        guard !due.isEmpty else { return }
        run.events = (run.events ?? []) + due
        let left = calling.filter { $0.at > t + 1e-9 }
        run.calling = left.isEmpty ? nil : left
    }

    // MARK: Rundowns

    /// A runner caught between `low` and `high` (`low + 1`) with the ball ahead of them. The two fielders (on
    /// those bags at first) close in, the one with the ball (`holder`, the bag end it is at or on its way to)
    /// running at the runner (`rundownChase`), the other creeping in (`rundownCreep`); the fielders' spots run from
    /// `lowS` / `highS` at `at` (bases along the path), marked again at each throw. Each phone draws it from these
    /// numbers alone; the host plays it (`stepRundown`).
    public struct Rundown: Codable, Sendable, Hashable {
        public var start: Int
        public var low: Int
        public var began: Double
        public var at: Double
        public var lowS: Double
        public var highS: Double
        public var holder: Int
        public var thrown: Double?
        public var flight: Double?
        public var bad: Bool?
        public var throwsMade = 0
        public var over: Double?
        public var escaped: Bool?
        /// The fielders on each end (by index), for the drawing.
        public var lowFielder: Int
        public var highFielder: Int
        enum CodingKeys: String, CodingKey {
            case start = "w", low = "l", began = "t", at = "a", lowS = "ls", highS = "hs", holder = "h"
            case thrown = "th", flight = "fl", bad = "bd", throwsMade = "n", over = "o", escaped = "e"
            case lowFielder = "lf", highFielder = "hf"
        }

        public var high: Int { low + 1 }

        /// When the fielder at `holder` has the ball in hand (a bad throw: once they have run it down).
        public var inHandAt: Double {
            guard let thrown, let flight else { return began }
            return thrown + flight + (bad == true ? Baseball.rundownRecover : 0)
        }

        public func inHand(at t: Double) -> Bool { t >= inHandAt - 1e-9 }

        /// The fielder at bag end `end` (bases along the path) at `t`, where the play has them (`fielder` keeps
        /// them off the runner).
        public func raw(_ end: Int, at t: Double) -> Double {
            let t = over.map { min(t, $0) } ?? t
            let from = end == low ? lowS : highS
            let dir: Double = end == low ? 1 : -1
            var d = max(0, t - at) * Baseball.rundownCreep
            if end == holder {
                // With the throws used up, the fielder with the ball runs the runner down (`rundownCharge`).
                let caught = max(at, inHandAt)
                let chase = throwsMade >= Baseball.rundownThrows ? Baseball.rundownCharge : Baseball.rundownChase
                d = max(0, min(t, caught) - at) * Baseball.rundownCreep + max(0, t - caught) * chase
            }
            return from + dir * d
        }

        /// Where the fielder at `end` is drawn, the runner at `p`: as `raw`, never through the runner.
        public func fielder(_ end: Int, at t: Double, runner p: Double) -> Double {
            let x = raw(end, at: t)
            return end == low ? max(Double(low) - 0.05, min(x, p - 0.04)) : min(Double(high) + 0.05, max(x, p + 0.04))
        }
    }

    /// Runner `i` is caught between bag `ball` and bag `other` (next to it) as a tag throw gets to `ball` (at `t`):
    /// a rundown. They turn round for the other bag (anyone would); their Run and Back still steer them between the
    /// two bags. (It was only ever a runner going on, caught short of the bag ahead; a runner caught going back is
    /// trapped the same way now, John, Nov 23.)
    static func startRundown(_ run: inout RunPlay, _ i: Int, ball: Int, other: Int, at t: Double) {
        var r = run.runners[i].rebased(at: max(t, run.runners[i].at))
        let low = min(ball, other), high = max(ball, other)
        let covers = run.covers
        let ballFielder = covers?.cover(ball)?.fielder ?? run.ballFielder ?? 0
        var otherFielder = covers?.cover(other)?.fielder ?? run.ballFielder ?? 0
        if otherFielder == ballFielder { otherFielder = ballFielder == 0 ? 3 : 0 }
        run.rundown = Rundown(start: r.start, low: low, began: round(t, 3), at: round(t, 3), lowS: Double(low),
                              highS: Double(high), holder: ball,
                              lowFielder: ball == low ? ballFielder : otherFielder,
                              highFielder: ball == high ? ballFielder : otherFielder)
        r.was = r.goal
        r.turned = round(t, 3)
        r.target = other
        r.then = nil
        r.pace = nil
        r.jog = rundownStride
        r.depart = nil
        run.runners[i] = r
        // The ball is in the rundown: nobody else is thrown at, and nobody else is sent on.
        run.throwsMade = max(run.throwsMade ?? 0, liveThrows)
        run.calmSince = nil
    }

    /// The same for a runner going on, caught short of `high` (the bag behind, `high - 1`, the other end).
    static func startRundown(_ run: inout RunPlay, _ i: Int, high: Int, at t: Double) {
        startRundown(&run, i, ball: high, other: high - 1, at: t)
    }

    /// A rundown's step on the host: the tag (the fielder with the ball on the runner, or the two of them boxing
    /// the runner in), the throw ahead when the runner closes on the fielder without it, and a runner on auto (or
    /// the computer, `BaseballBot`) juking (`rundownSteer`). A runner who gets to a bag is out of it (`touch`).
    static func stepRundown(_ state: inout State) {
        guard var run = state.run, run.liveRundown != nil else { return }
        let fielding = state.hit?.choice?.thrower ?? state.fieldBy ?? state.pitcher
        advanceRundown(&run, at: phaseElapsed(state), pitch: state.pitchNumber, difficulty: state.difficulty,
                       computerLevel: computerLevel(state, fielding))
        state.run = run
    }

    /// `stepRundown` on the play alone, at play-clock `now` (pure: the tests drive a rundown through it).
    static func advanceRundown(_ run: inout RunPlay, at now: Double, pitch: Int, difficulty: SpoonBallDifficulty?,
                               computerLevel level: Double? = nil) {
        guard var rd = run.liveRundown, let i = run.index(rd.start) else { return }
        let r = run.runners[i]
        guard r.out == nil else {
            rd.over = round(now, 3)
            run.rundown = rd
            return
        }
        let p = r.spot(at: now)
        if rd.inHand(at: now) {
            let x = rd.raw(rd.holder, at: now)
            let reached = rd.holder == rd.low ? x >= p - rundownTagReach : x <= p + rundownTagReach
            let boxed = rd.raw(rd.high, at: now) - rd.raw(rd.low, at: now) <= rundownBox
            if reached || boxed {
                var tagged = r.rebased(at: max(now, r.at))
                tagged.out = tagged.at
                tagged.jog = nil
                run.runners[i] = tagged
                rd.over = round(now, 3)
                run.rundown = rd
                let base = p - Double(rd.low) < 0.5 ? rd.low : rd.high
                run.events = (run.events ?? []) + [RunEvent(start: r.start, base: base, out: true, at: now, tag: true)]
                run.calmSince = nil
                return
            }
        }
        // Thrown ahead: the runner is heading at the fielder without the ball, near enough that a throw now meets
        // them about `rundownMeet` short of that fielder.
        if rd.inHand(at: now), r.moving(at: now), r.target != rd.holder, rd.throwsMade < rundownThrows,
           r.target == rd.low || r.target == rd.high {
            let receiver = r.target
            let rx = rd.raw(receiver, at: now), hx = rd.raw(rd.holder, at: now)
            let flight = max(0.25, abs(hx - rx) * baseDistance / throwSpeed) + rundownCatch
            let closing = r.speed + rundownCreep
            if (abs(p - rx) - rundownMeet) / closing <= flight {
                rd.lowS = round(rd.raw(rd.low, at: now), 4)
                rd.highS = round(rd.raw(rd.high, at: now), 4)
                rd.at = round(now, 3)
                rd.holder = receiver
                rd.thrown = round(now, 3)
                rd.flight = round(flight, 3)
                rd.throwsMade += 1
                let roll = unitHash(UInt64(max(pitch, 0)), UInt64(rd.throwsMade))
                rd.bad = roll < rundownBadThrow(difficulty, computerLevel: level) ? true : nil
                run.rundown = rd
            }
        }
        // A runner on auto running jukes on their own (a computer runner sends the same calls, `BaseballBot`).
        if run.onAuto(rd.start), let want = rundownSteer(run, at: now),
           let leg = steered(run, i, go: want == rd.high, to: want, at: max(now, r.at)) {
            run.runners[i] = leg
        }
    }

    /// Where a runner in a rundown should be going now, if not where they are (nil: keep on): away from the ball,
    /// turning round as it gets to the glove ahead of them (`rundownJuke` before, reading the throw); with a bad
    /// throw loose, for the nearer bag.
    public static func rundownSteer(_ run: RunPlay, at t: Double) -> Int? {
        guard let rd = run.liveRundown, let i = run.index(rd.start), run.runners[i].out == nil else { return nil }
        let r = run.runners[i]
        let p = r.spot(at: t)
        let want: Int
        if rd.bad == true, !rd.inHand(at: t) {
            want = p - Double(rd.low) < 0.5 ? rd.low : rd.high
        } else if rd.holder == r.target {
            // The ball is ahead of them: turn round as it gets to the glove (or straight away if it already was),
            // or sooner only if they would run into the fielder there before it does. (Turning as it leaves the
            // hand ran them back at the fielder who threw it, and the throw back came too late: rundowns ended in
            // the runner jogging onto a bag.)
            let gap = abs(p - rd.raw(rd.holder, at: t))
            let left = max(0, rd.inHandAt - t)
            guard left <= rundownJuke || gap - (r.speed + rundownCreep) * left <= rundownTagReach else { return nil }
            want = r.target == rd.low ? rd.high : rd.low
        } else {
            return nil
        }
        return want == r.target ? nil : want
    }

    /// A deterministic number in 0 ..< 1 from two seeds (the same on every phone and every run).
    static func unitHash(_ a: UInt64, _ b: UInt64) -> Double {
        var x = a &* 0x9E3779B97F4A7C15 ^ (b &+ 0x632BE59BD9B4E019)
        x ^= x >> 31
        x = x &* 0xBF58476D1CE4E5B9
        x ^= x >> 29
        x = x &* 0x94D049BB133111EB
        x ^= x >> 32
        return Double(x >> 11) / Double(1 << 53)
    }

    /// How far inside the diamond (field units) a rundown's fielders stand off the base path, beside the runner.
    static let rundownSide = 1.1

    /// Fielder `index`'s spot in a rundown at `t` (nil: not in one), the same on every phone. Kept for a beat after
    /// it ends (the follow eases them back).
    public static func rundownFielderSpot(_ index: Int, run: RunPlay?, at t: Double) -> Vec2? {
        guard let run, let rd = run.rundown, index == rd.lowFielder || index == rd.highFielder,
              t >= rd.began, t <= (rd.over ?? .infinity) + 0.6, let i = run.index(rd.start) else { return nil }
        let p = run.runners[i].spot(at: t)
        let end = index == rd.lowFielder ? rd.low : rd.high
        return sideOfPath(rd.fielder(end, at: t, runner: p))
    }

    /// A point `s` bases along the path, `rundownSide` toward the middle of the diamond.
    static func sideOfPath(_ s: Double) -> Vec2 {
        let a = basePath(min(max(s, 0), 4)), b = basePath(min(max(s + 0.02, 0), 4.02))
        let along = (b - a).length > 1e-9 ? (b - a).normalized : Vec2(0, 1)
        var inward = Vec2(-along.y, along.x)
        if (a + inward - basePosition(2) * 0.5).length > (a - basePosition(2) * 0.5).length { inward = inward * -1 }
        return a + inward * rundownSide
    }

    /// The ball in a rundown at `t` (nil: not in one): in the glove of the fielder with it, or on a throw between
    /// them (a bad one bounding past and lying there until it is run down).
    public static func rundownBall(_ run: RunPlay?, at t: Double) -> (position: Vec2, height: Double)? {
        guard let run, let rd = run.rundown, t >= rd.began, let i = run.index(rd.start) else { return nil }
        let p = run.runners[i].spot(at: t)
        let to = sideOfPath(rd.fielder(rd.holder, at: t, runner: p))
        guard let thrown = rd.thrown, let flight = rd.flight, t < rd.inHandAt else { return (to, throwHeight) }
        let fromEnd = rd.holder == rd.low ? rd.high : rd.low
        let from = sideOfPath(rd.fielder(fromEnd, at: thrown, runner: run.runners[i].spot(at: thrown)))
        let catchSpot = sideOfPath(rd.fielder(rd.holder, at: thrown + flight, runner: run.runners[i].spot(at: thrown + flight)))
        if t < thrown { return (from, throwHeight) }
        if t < thrown + flight || rd.bad != true {
            let u = Easing.clamp01((t - thrown) / max(flight, 0.05))
            return (Vec2.lerp(from, catchSpot, u), throwHeight + 1.5 * 4 * u * (1 - u))
        }
        // Got away: on past the fielder and down, then back in the glove once run down.
        let past = catchSpot + (catchSpot - from).normalized * 4
        let u = Easing.easeOut(Easing.clamp01((t - thrown - flight) / 0.4))
        return (Vec2.lerp(catchSpot, past, u), throwHeight * (1 - u) + rollHeight * u)
    }

    /// Whose glove a rundown's ball is in, or going into, at `t` (`Baseball.throwGlove` for a rundown): the fielder
    /// with it, eased in over the last part of each throw; nil while a bad throw is loose.
    public static func rundownGlove(_ run: RunPlay?, at t: Double) -> (fielder: Int, weight: Double)? {
        guard let run, let rd = run.rundown, t >= rd.began, t <= (rd.over ?? .infinity) + 0.6 else { return nil }
        let holder = rd.holder == rd.low ? rd.lowFielder : rd.highFielder
        guard let thrown = rd.thrown, let flight = rd.flight, t < rd.inHandAt else { return (holder, 1) }
        if rd.bad == true, t >= thrown + flight { return nil }
        let thrower = rd.holder == rd.low ? rd.highFielder : rd.lowFielder
        if t < thrown + gloveOut { return (thrower, 1 - Easing.easeOut(Easing.clamp01((t - thrown) / gloveOut))) }
        let u = Easing.clamp01((t - (thrown + flight * (1 - gloveIn))) / max(flight * gloveIn, 0.02))
        return u > 0 ? (holder, Easing.easeIn(u)) : nil
    }

    /// A rundown thrower's arm (0 ... 1 through the throw, `SpoonBallFigure.throwHand`; nil: not throwing now).
    public static func rundownThrowPose(_ index: Int, run: RunPlay?, at t: Double) -> Double? {
        guard let rd = run?.rundown, let thrown = rd.thrown else { return nil }
        let fromEnd = rd.holder == rd.low ? rd.high : rd.low
        guard index == (fromEnd == rd.low ? rd.lowFielder : rd.highFielder) else { return nil }
        let u = 0.42 + (t - thrown) / 0.5
        return u >= 0.1 && u <= 1 ? u : nil
    }

    // MARK: Slides and the work at the bag (drawn, the same on every phone)

    /// How close to the bag (bases) a runner starts the slide, and how long they stay down on it once there.
    public static let slideReach = 0.16
    public static let slideHold = 0.45
    public static let slideRise = 0.25

    /// How far into a slide runner `start` is at `t` on a live play (0 running ... 1 down feet first): going into a
    /// bag past first with a throw coming there, on every close play, and at home with a throw coming; down a beat
    /// once there, then up.
    public static func liveSlide(start: Int, run: RunPlay?, hit: HitRecord?, at t: Double) -> Double {
        guard let run, let i = run.index(start) else { return 0 }
        let leg = run.runners[i]
        let r = leg.advanced(to: min(t, leg.out ?? t))
        let plan = hit.flatMap(throwTimeline)
        func playAt(_ base: Int) -> Bool {
            guard base >= 2 else { return false }
            let close = (run.calling ?? []).contains { $0.start == start && $0.base == base && $0.close == true }
                || (run.events ?? []).contains { $0.start == start && $0.base == base && $0.close == true }
            if close { return true }
            guard let plan, !plan.carried else { return false }
            return plan.legs.contains { $0.miss == nil && $0.base == base && t >= $0.start - 0.2
                && ($0.fromBase != nil || t <= $0.caught + 0.8) }
        }
        if run.liveRundown?.start == start { return 0 }
        let p = r.spot(at: t)
        // Going in.
        if Double(r.target) > p + 1e-6, Double(r.target) - p < slideReach, playAt(r.target) {
            let u = 1 - (Double(r.target) - p) / slideReach
            return Easing.easeOut(Easing.clamp01(u * 1.6))
        }
        // Down on the bag, then up.
        if abs(p - Double(r.touched)) < 1e-6, playAt(r.touched), r.at > 0 {
            let since = t - r.at
            guard since >= -1e-9 else { return 0 }
            if since < slideHold { return 1 }
            return 1 - Easing.easeInOut(Easing.clamp01((since - slideHold) / slideRise))
        }
        // Out on a close play: down where the tag found them.
        if let out = leg.out, t >= out - closeCallBeat - 0.05, playAt(r.target), abs(Double(r.target) - p) < slideReach {
            return 1
        }
        return 0
    }

    /// What fielder `index` is doing at a bag at `t` on a live play: stretching for a throw coming there
    /// (`stretch`, 0 ... 1, toward the thrower), or sweeping a tag down on the runner (`tag`, 0 ... 1, toward
    /// where the runner comes from). Nil: neither.
    public struct BagWork: Sendable, Hashable {
        public var stretch = 0.0
        public var tag = 0.0
        public var toward = Vec2(1, 0)
    }

    public static func bagWork(_ index: Int, run: RunPlay?, hit: HitRecord?, at t: Double) -> BagWork? {
        guard let run, let covers = run.covers else { return nil }
        // The tag in a rundown, by whoever had the ball.
        if let rd = run.rundown, let over = rd.over, rd.escaped != true, t >= over - 0.2, t <= over + 0.4,
           index == (rd.holder == rd.low ? rd.lowFielder : rd.highFielder), let i = run.index(rd.start) {
            let p = run.runners[i].spot(at: over)
            let me = sideOfPath(rd.raw(rd.holder, at: over))
            return BagWork(tag: tagCurve(t - over), toward: (basePath(p) - me).normalized)
        }
        guard let base = (1...4).first(where: { covers.cover($0)?.fielder == index }) else { return nil }
        var work = BagWork()
        let bag = basePosition(base)
        let fromRunner = basePath(Double(base) - 0.3) - bag
        // The tag (or the glove down on the bag) on a call at this bag: on a close play as ball and runner meet;
        // otherwise once the throw is in the glove (`tagReach` after the catch), never sweeping before the ball
        // is there (John, Nov 23: catch it, then reach and sweep the tag on the runner).
        let held = hit.flatMap(throwTimeline).flatMap { ballHeld($0, base: base) }
        for e in (run.calling ?? []) + (run.events ?? []) where e.base == base && e.tag == true {
            let sweep = e.close == true ? e.met : max(e.met, (held ?? e.met) + tagReach)
            let k = tagCurve(t - sweep)
            if k > work.tag {
                work.tag = k
                work.toward = fromRunner.normalized
            }
        }
        // Stretching for a throw coming in.
        if let plan = hit.flatMap(throwTimeline), !plan.carried, work.tag < 0.05 {
            let legs = plan.legs.filter { $0.miss == nil && $0.base == base }
                .map { (from: $0.from, start: $0.start, arrive: $0.caught) }
            for leg in legs where t >= leg.start && t <= leg.arrive + 0.2 {
                let into = Easing.easeOut(Easing.clamp01((t - (leg.arrive - 0.35)) / 0.3))
                let back = 1 - Easing.clamp01((t - leg.arrive) / 0.2)
                let k = into * back
                if k > work.stretch {
                    work.stretch = k
                    work.toward = (leg.from - bag).length > 1e-6 ? (leg.from - bag).normalized : Vec2(0, -1)
                }
            }
        }
        return work.stretch > 0.01 || work.tag > 0.01 ? work : nil
    }

    /// The tag goes on this long after the throw is in the glove on the bag (a non-close tag play): the catch, then
    /// the reach and sweep down onto the runner.
    public static let tagReach = 0.2

    /// The tag's sweep about the moment it goes on (`dt` from then): down over a fifth of a second, held, up.
    static func tagCurve(_ dt: Double) -> Double {
        if dt < -0.2 || dt > 0.45 { return 0 }
        if dt < 0 { return Easing.easeOut(1 + dt / 0.2) }
        if dt < 0.25 { return 1 }
        return 1 - Easing.easeInOut((dt - 0.25) / 0.2)
    }
}
