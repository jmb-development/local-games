import Foundation
import GameCore
import RealtimeKit
import AppUI

// MARK: - Base running (the batting side runs its runners)

/// **Base running**: while a ball is in play, one player on the batting side runs the runners (`RunPlay.by`,
/// chosen by `chooseRunBy`: on a side of two the one who isn't batting, on a side of one the batter). Each runner
/// has one clear state at every moment: heading to a base or standing on one (`RunnerSpot.target`). A call
/// (`RunCall`) names the runners it is for (`RunCall.runners`: all of them, or the one picked on the phone's
/// diamond); a **Go** sends each one base further (the lead runner first), a **Back** stops each a base sooner or
/// sends them back to the last base they touched (the trailing runner first). A runner forced by the runner
/// behind always goes, whatever anyone taps.
///
/// - **A person running the runners decides everything** (`ownsRun`): nothing is taken for granted about how good
///   the hit is. The batter runs to first and a forced runner to the next base (`ownPlan`); nobody else moves, and
///   nobody goes further, until the player taps Go, one base a tap. Such a play is decided by races from the crack
///   of the spoon (`RunPlay.calls` starts empty), so the old play's ends never go on the board.
/// - **A computer running them** plays on top of the old play: until its first call that takes, every play settles
///   exactly as before (the automatic plan, `RunPlay.plan`, is the old play's own runner ends). That first call
///   **reopens** the play: the board goes back to how it was before the ball was hit, and races decide it.
/// - **Tag-ups**: on a ball a fielder can catch in the air (`RunPlay.hold`), runners wait on their bag until the
///   catch. A Go before the catch keeps them on the bag and sends them to the next base the moment the ball is
///   caught (or, if it drops, the moment it lands); a Go after it sends them at once. A tag-up is a race to that
///   one base; going on from there is another Go. Nobody is ever stranded halfway: only a stealer, already off the
///   bag when the ball was hit, can be doubled off (`RunnerSpot.left`).
/// - **Races** (`race`): runners run along the base path (`runTrace`, the same on the host and every phone), at
///   `runnerLegSeconds` a base (the first leg from the swing timed to reach the next base at `runnerToFirst`,
///   as the old force plays had it). When the fielder has the ball, the fielding side picks a base (the usual
///   `ThrowChoice`, its targets the bases runners are heading to or will run through); the ball leaves
///   `throwRelease` after the fielder had it and flies at `throwSpeed`; the runner heading there, or running on
///   through it, is out if the ball gets there first (a runner arriving within `runnerTie` of the ball is safe):
///   sent on past a base the ball is already waiting at, they are tagged there. While the throw is picked the race
///   clock stands still (`RunClock`), as the old throw pick did, so a slow pick is never punished and runners may
///   still change their minds; once the ball is thrown their choices are fixed.
/// - Pure and deterministic: every phone walks the same calls through `runTrace` and draws the same runners.
extension Baseball {
    // MARK: Release gate

    /// The one switch for shipping base running in App Store builds. Off: an App Store build's host opens no
    /// running play (`State.run` stays nil, nothing new goes on the wire) and turns calls away, so the game plays
    /// exactly as before. Xcode (DEBUG) and Labs builds always have it.
    public static let baseRunningInAppStoreBuilds = true

    /// Whether a build runs the runners: every test build, and App Store builds once `baseRunningInAppStoreBuilds`
    /// is on.
    public static func baseRunningOn(testBuild: Bool) -> Bool { testBuild || baseRunningInAppStoreBuilds }

    /// Whether this build runs the runners (`AppModel.isTestBuild` is the build-time Labs flag).
    public static let baseRunning: Bool = baseRunningOverride ?? baseRunningOn(testBuild: AppModel.isTestBuild)

    /// DEBUG builds only: `SPOONBALL_BASE_RUNNING=0` (or `1`) in the environment switches the gate for a whole test
    /// run, so the suites can be run both ways.
    static var baseRunningOverride: Bool? {
        #if DEBUG
        guard let flag = ProcessInfo.processInfo.environment["SPOONBALL_BASE_RUNNING"] else { return nil }
        return flag != "0"
        #else
        return nil
        #endif
    }

    // MARK: Tuning

    /// Seconds a runner in full stride takes from one base to the next (the old tag-up's run from third).
    public static let runnerLegSeconds = tagUpSeconds
    /// Bases a second in full stride.
    public static var runnerSpeed: Double { 1 / runnerLegSeconds }
    /// A runner arriving at a base this long after the ball is still safe: a tie goes to the runner.
    public static let runnerTie = 0.08
    /// After a catch with runners on, how long a runner may still decide to tag up (if no throw is being picked).
    public static let tagWindow = 1.0
    /// The furthest the batter may run on a ball that stays in the park.
    public static let topBatterBase = 3
    /// The most calls the host keeps for one play.
    public static let runCallCap = 16
    /// A phone sends at most this many calls a second.
    public static let runSendRate = 5.0
    /// The round trip the host waits out after a throw pick on a loose ball closes (nobody tapped, so there is no
    /// measured one).
    public static let racedThrowLag = 0.5

    // MARK: Wire types

    /// One choice from the player running the runners: the runners picked on the diamond (`runners`, one bit per
    /// runner: bit 0 the batter, bits 1...3 the base they stood on when the ball was hit; every runner for All) go
    /// on (`go`) or come back, at play-clock second `time`. `seq` counts up through the play, so a call that
    /// arrives after a newer one is dropped.
    public struct RunCall: Codable, Sendable, Hashable {
        public var pitch: Int
        public var seq: Int
        public var runners: Int
        public var go: Bool
        public var time: Double
        enum CodingKeys: String, CodingKey { case pitch = "n", seq = "s", runners = "r", go = "g", time = "t" }

        public init(pitch: Int, seq: Int, runners: Int, go: Bool, time: Double) {
            self.pitch = pitch
            self.seq = seq
            self.runners = runners
            self.go = go
            self.time = Baseball.round(time, 3)
        }

        /// A call for one runner (0 the batter, 1...3 the base they stood on).
        public init(pitch: Int, seq: Int, runner: Int, go: Bool, time: Double) {
            self.init(pitch: pitch, seq: seq, runners: 1 << runner, go: go, time: time)
        }

        /// Whether runner `start` is one of the picked.
        public func has(_ start: Int) -> Bool { (0...3).contains(start) && runners & (1 << start) != 0 }
        /// Every runner (the All button).
        public static let all = 0b1111
    }

    /// A ball in play with base running on: who runs the runners (`by`), the runners on base and the outs when it
    /// was hit, whether they wait for a catch (`hold`: the moment the ball reaches the glove), the automatic plan
    /// (`plan`: where the batter and the runners on first, second and third go if nobody chooses; -1 nobody, 0 out
    /// on the catch, 1...3 a base, 4 home) and from when (`planAt`; nil: the plan at the crack of the spoon), the
    /// calls that took (nil until the first: the play is then exactly the old one), the last call seen (`seen`, so
    /// a phone can drop one the host turned away) and when calls stop counting (`closes`, play clock; nil: open).
    public struct RunPlay: Codable, Sendable, Hashable {
        public var by: PlayerID?
        public var bases: Int
        public var outs: Int
        public var hold: Double?
        public var plan: [Int]
        public var planAt: Double?
        public var calls: [RunCall]?
        public var seen: Int?
        public var closes: Double?
        /// Runners who were stealing when the ball was hit (`Steal.runners`), and how long they had been running
        /// (seconds): they start that far along, already on their way. Nil: nobody stole.
        public var steal: Int?
        public var jump: Double?
        /// How much of their lean-out (`stealLeanOut`) the stealers still had to go when the ball was hit (0...1):
        /// they start that much short of `stealFrom`. Nil: none (they had leaned all the way out).
        public var lean: Double?
        /// The runners the old play had safe (bits 0...3 by where they started; nil: not decided yet, or nobody):
        /// the play already gave them the base of their plan, so a throw can't beat them there or anywhere short
        /// of it (`isSafe`). Only going further than the old play took them is a risk.
        public var safe: Int?
        enum CodingKeys: String, CodingKey {
            case by, bases = "b", outs = "o", hold = "h", plan = "a", planAt = "at", calls = "c", seen = "sq"
            case closes = "x", steal = "st", jump = "j", safe = "sf", lean = "ln"
        }

        public init(by: PlayerID?, bases: Int, outs: Int, hold: Double?, plan: [Int], planAt: Double?) {
            self.by = by
            self.bases = bases
            self.outs = outs
            self.hold = hold.map { Baseball.round($0, 2) }
            self.plan = plan
            self.planAt = planAt.map { Baseball.round($0, 2) }
        }

        /// The fly was caught (the batter is out on it, and runners who left early have to go back).
        public var caught: Bool { hold != nil && planAt != nil && plan.first == 0 }
        /// A player has changed the play: it is decided by races.
        public var raced: Bool { calls != nil }
        /// Whether runner `start` (0 the batter) is in this play.
        public func has(_ start: Int) -> Bool { start == 0 || (1...3).contains(start) && bases & (1 << (start - 1)) != 0 }

        /// Whether `spot` can't be thrown out: the old play had that runner safe and they are heading no further
        /// than its plan took them (a runner who held up would have made the further base), nor past a base a call
        /// held them at short of it (`RunnerSpot.short`: they lost time there). A runner caught off the bag
        /// (`RunnerSpot.left`) never is.
        public func isSafe(_ spot: RunnerSpot) -> Bool {
            guard let safe, safe & (1 << spot.start) != 0, !spot.out, !spot.left,
                  plan.indices.contains(spot.start) else { return false }
            return spot.target <= min(plan[spot.start], spot.short ?? 4)
        }

        /// Sets the plan from a settled old play: where everyone goes, and who it had safe. The old play's ends
        /// assumed the throw nobody has made yet, so a runner whose base a throw can still go to isn't safe there.
        /// `own`: a person runs the runners (`ownsRun`), so the plan takes nothing from the old play but the batter
        /// out on a catch (`ownPlan`), and a runner is safe only as far as that plan, and only where the old play
        /// got them at least that far: every base further is the player's to choose, and raced.
        mutating func setPlan(_ record: HitRecord, caught: Bool, own: Bool = false) {
            plan = own ? Baseball.ownPlan(bases: bases, caught: caught)
                : Baseball.runPlan(record, caught: caught, bases: bases)
            var mask = Baseball.runSafe(record, caught: caught, bases: bases)
            if own {
                for start in 0...3 where mask & (1 << start) != 0 {
                    let end = record.runners.indices.contains(start) ? record.runners[start] : -1
                    if end < plan[start] { mask &= ~(1 << start) }
                }
            }
            if let open = Baseball.throwTargets(for: record, bases: bases)?.targets {
                for start in 0...3 where mask & (1 << start) != 0 && open.contains(plan[start]) {
                    mask &= ~(1 << start)
                }
            }
            safe = mask == 0 ? nil : mask
        }
    }

    /// The board before a play was put on it (host only): taken back when a call reopens the play.
    struct RunBoard: Codable, Sendable, Equatable {
        var outs: Int
        var bases: Int
        var runs: [Int]
        var halfRuns: Int
        var batter: PlayerID?
        var stats: BatterStats?
    }

    /// The race clock of a play whose throw is being picked: it runs with the play clock up to `release` (the
    /// ball leaving the fielder's hand, `throwRelease` after they had it), stands still while the throw is picked,
    /// and runs on from the moment it was thrown (`thrown`, play clock), so the ball leaves the hand on screen as
    /// it does in the race.
    public struct RunClock: Sendable, Hashable {
        public var release: Double?
        public var thrown: Double?

        public init(release: Double? = nil, thrown: Double? = nil) {
            self.release = release
            self.thrown = thrown
        }

        /// Race seconds at play-clock second `t`.
        public func race(_ t: Double) -> Double {
            guard let release, t > release else { return t }
            guard let thrown, t >= thrown else { return release }
            return release + (t - thrown)
        }
    }

    // MARK: The runners

    /// One runner in a running play: where they are on the base path (`s`, 0 home ... 4 home again), the base they
    /// are heading to or standing on (`target`), and how they stand: out, waiting on their bag for a fly
    /// (`holding`), off the bag before the catch (`left`), or under the player's control (`controlled`).
    public struct RunnerSpot: Sendable, Hashable {
        public var start: Int
        public var s: Double
        public var target: Int
        public var out = false
        public var holding = false
        public var left = false
        public var controlled = false
        /// The base a call held them up at, short of where the old play had them (`RunPlay.plan`; nil: never held
        /// short). They are still safe there (`RunPlay.isSafe`), but sent on past it they have lost time the old
        /// play never lost, and the race decides it.
        public var short: Int?

        /// On the way somewhere (not standing on their base).
        public var moving: Bool { !out && abs(s - Double(target)) > 1e-6 }
        /// Whether they will run on through `base` on the way to a base past it (not there yet).
        public func passes(_ base: Int) -> Bool { !out && target > base && s < Double(base) - 1e-6 }
        /// The same runner heading only as far as `base` (for whether a throw there could get them, `RunPlay.isSafe`).
        func stopped(at base: Int) -> RunnerSpot {
            var spot = self
            if passes(base) { spot.target = base }
            return spot
        }
        /// The last base touched (a runner between bases has passed it).
        public var lastBase: Int { Int(floor(s + 1e-6)) }
    }

    /// Where the batter and the runners go at the crack of the spoon: the batter to first; on a fly a fielder can
    /// catch, every runner waits on their bag; otherwise every forced runner runs and the others stay.
    static func contactPlan(bases: Int, hold: Bool) -> [Int] {
        var plan = [1, -1, -1, -1]
        var forced = true
        for base in 1...3 {
            guard bases & (1 << (base - 1)) != 0 else {
                forced = false
                continue
            }
            plan[base] = !hold && forced ? base + 1 : base
        }
        return plan
    }

    /// The plan when a person runs the runners (`ownsRun`), whatever the old play made of the ball: the batter out
    /// (0) on a catch, otherwise to first; after a catch every runner stays on their bag (a tag-up is a Go), and
    /// otherwise a runner forced by the runner behind goes one base and everyone else stays. Anything more is the
    /// player's call, a base a Go.
    static func ownPlan(bases: Int, caught: Bool) -> [Int] {
        var plan = contactPlan(bases: bases, hold: caught)
        if caught { plan[0] = 0 }
        return plan
    }

    /// The automatic plan after a settled play `record`: where each runner ends (a runner it put out runs to the
    /// base they were going for, the race decides it), the batter out (0) only on a ball caught in the air.
    static func runPlan(_ record: HitRecord, caught: Bool, bases: Int) -> [Int] {
        var plan = [-1, -1, -1, -1]
        for start in 0...3 where start == 0 || bases & (1 << (start - 1)) != 0 {
            let end = record.runners.indices.contains(start) ? record.runners[start] : -1
            if start == 0, caught { plan[0] = 0 }
            else if end >= 1 { plan[start] = min(end, 4) }
            else { plan[start] = caught ? start : start + 1 }
        }
        return plan
    }

    /// The runners the old play `record` had safe on a base or home (bits 0...3 by where they started).
    static func runSafe(_ record: HitRecord, caught: Bool, bases: Int) -> Int {
        var mask = 0
        for start in 0...3 where start == 0 || bases & (1 << (start - 1)) != 0 {
            if start == 0, caught { continue }
            let end = record.runners.indices.contains(start) ? record.runners[start] : -1
            if end >= 1 { mask |= 1 << start }
        }
        return mask
    }

    /// A runner while the play is walked.
    struct RunMotion {
        var spot: RunnerSpot
        /// Not moving before this (the batter finishing the swing; a tag-up waiting for the catch).
        var departAt: Double
        /// The first leg's pace (bases a second) until the next base is touched; nil: full stride.
        var breakSpeed: Double?
        /// Standing on the bag since the catch: a Go now is a tag-up from the catch.
        var tagFrom: Double?
        /// Sent on while the fly was up: back to this bag first (in full stride), then off at `departAt`.
        var bagFirst: Int?
    }

    /// The runners of `run` walked to race second `end`: the plan, the catch or the drop, and every call in order.
    struct RunSim {
        let run: RunPlay
        var runners: [RunMotion] = []
        var time = 0.0
        var resolved = false

        init(_ run: RunPlay) {
            self.run = run
            let plan = Baseball.contactPlan(bases: run.bases, hold: run.hold != nil)
            for start in 0...3 where run.has(start) {
                var spot = RunnerSpot(start: start, s: start == 0 ? 0 : Double(start) + Baseball.leadOff(base: start),
                                      target: plan[start])
                spot.holding = run.hold != nil && start > 0
                var motion = RunMotion(spot: spot, departAt: start == 0 ? Baseball.trotStart : 0)
                if start > 0, let steal = run.steal, steal & (1 << start) != 0 {
                    // Stealing: already on the way to the next base, in full stride. On a fly they are off the
                    // bag, so a catch sends them back.
                    let from = Baseball.stealFrom(base: start)
                    let short = (from - spot.s) * min(max(run.lean ?? 0, 0), 1)
                    motion.spot.s = min(Double(start) + 0.95,
                                        from - short + max(0, run.jump ?? 0) * Baseball.runnerSpeed)
                    motion.spot.target = start + 1
                    motion.spot.holding = false
                    motion.spot.left = run.hold != nil
                    motion.spot.controlled = true
                    runners.append(motion)
                    continue
                }
                if !spot.holding {
                    // The break: timed to reach the next base when the old force plays had them there.
                    let s0 = spot.s
                    motion.breakSpeed = (Double(start + 1) - s0) / max(0.5, Baseball.runnerToFirst - motion.departAt)
                }
                runners.append(motion)
            }
        }

        var spots: [RunnerSpot] { runners.map(\.spot) }

        func index(_ start: Int) -> Int? { runners.firstIndex { $0.spot.start == start } }

        /// The nearest runner ahead of runner `i` who is still in the play.
        func lead(_ i: Int) -> Int? { runners.indices.first { $0 > i && !runners[$0].spot.out } }
        /// The nearest runner behind runner `i` who is still in the play.
        func trail(_ i: Int) -> Int? { runners.indices.last { $0 < i && !runners[$0].spot.out } }

        /// Calls in the order they take: by race second (a call made while the throw was picked counts from the
        /// moment the race stood still), then by number. Calls made after the throw are left out.
        static func ordered(_ calls: [RunCall], clock: RunClock) -> [(Double, RunCall)] {
            calls.filter { call in clock.thrown.map { call.time < $0 } ?? true }
                .map { (clock.race($0.time), $0) }
                .sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1.seq < $1.1.seq }
        }

        /// Walks every event up to race second `end`.
        mutating func walk(calls: [RunCall], clock: RunClock, to end: Double) {
            var events = Self.ordered(calls, clock: clock)
            events.removeAll { $0.0 > end + 1e-9 }
            var planDone = run.planAt == nil
            for (at, call) in events {
                if !planDone, let planAt = run.planAt, planAt <= at + 1e-9 {
                    advance(to: planAt)
                    applyPlan(at: planAt)
                    planDone = true
                }
                advance(to: at)
                _ = apply(call, at: at)
            }
            if !planDone, let planAt = run.planAt, planAt <= end + 1e-9 {
                advance(to: planAt)
                applyPlan(at: planAt)
            }
            advance(to: end)
        }

        /// Everyone moves on to race second `t`.
        mutating func advance(to t: Double) {
            guard t > time else { return }
            for i in runners.indices { Self.move(&runners[i], from: time, to: t) }
            time = t
        }

        /// One runner from `t0` to `t1`: toward their target, the first leg at its break pace, then in full stride
        /// (always in full stride going back).
        static func move(_ r: inout RunMotion, from t0: Double, to t1: Double) {
            var t = t0
            if let bag = r.bagFirst, !r.spot.out {
                let gap = Double(bag) - r.spot.s
                let need = abs(gap) / Baseball.runnerSpeed
                if t + need > t1 + 1e-12 {
                    r.spot.s += (gap > 0 ? 1 : -1) * Baseball.runnerSpeed * max(0, t1 - t)
                    return
                }
                r.spot.s = Double(bag)
                t += need
                r.bagFirst = nil
            }
            t = max(t, r.departAt)
            while t < t1 - 1e-12, !r.spot.out {
                let target = Double(r.spot.target)
                let gap = target - r.spot.s
                guard abs(gap) > 1e-9 else {
                    r.spot.s = target
                    break
                }
                let forward = gap > 0
                if !forward { r.breakSpeed = nil }
                let speed = (forward ? r.breakSpeed : nil) ?? Baseball.runnerSpeed
                var stop = target
                if forward, r.breakSpeed != nil { stop = min(stop, Double(r.spot.start + 1)) }
                let need = abs(stop - r.spot.s) / speed
                if t + need <= t1 + 1e-12 {
                    r.spot.s = stop
                    t += need
                    if r.breakSpeed != nil, stop >= Double(r.spot.start + 1) - 1e-9 { r.breakSpeed = nil }
                } else {
                    r.spot.s += (forward ? 1 : -1) * speed * (t1 - t)
                    t = t1
                }
            }
        }

        /// Race second runner `r` (walked to `from`) stands on their target, with nothing else changing.
        static func arrival(_ r: RunMotion, from: Double) -> Double {
            var m = r
            var t = from
            if let bag = m.bagFirst, !m.spot.out {
                t += abs(Double(bag) - m.spot.s) / Baseball.runnerSpeed
                m.spot.s = Double(bag)
                m.bagFirst = nil
            }
            t = max(t, m.departAt)
            var guardSteps = 0
            while !m.spot.out, abs(Double(m.spot.target) - m.spot.s) > 1e-9, guardSteps < 8 {
                let gap = Double(m.spot.target) - m.spot.s
                let forward = gap > 0
                if !forward { m.breakSpeed = nil }
                let speed = (forward ? m.breakSpeed : nil) ?? Baseball.runnerSpeed
                var stop = Double(m.spot.target)
                if forward, m.breakSpeed != nil { stop = min(stop, Double(m.spot.start + 1)) }
                t += abs(stop - m.spot.s) / speed
                m.spot.s = stop
                if m.breakSpeed != nil, stop >= Double(m.spot.start + 1) - 1e-9 { m.breakSpeed = nil }
                guardSteps += 1
            }
            return t
        }

        /// Race second runner `r` (walked to `from`) reaches `base`, when a throw there could meet them: heading
        /// for it (on the way, not standing on it) or running on through it. Nil otherwise. The way to a base they
        /// run through is the start of their way on, so it is timed as if they stopped there.
        static func reaches(_ r: RunMotion, base: Int, from: Double) -> Double? {
            let spot = r.spot
            guard !spot.out, (spot.target == base && spot.moving) || spot.passes(base) else { return nil }
            var m = r
            m.spot.target = base
            return arrival(m, from: from)
        }

        /// The catch or the drop (or, on a clean hit, the crack of the spoon): the batter is out on a catch and
        /// anyone who left early heads back; everyone nobody has chosen for takes the play's plan; a runner waiting
        /// on the bag sets off now in full stride; and anyone forced moves up.
        mutating func applyPlan(at t: Double) {
            resolved = true
            let caught = run.caught
            // Runners who waited for the fly like everyone nobody touched (not a stealer, not the batter).
            var waited = Set<Int>()
            for i in runners.indices where !runners[i].spot.out {
                let start = runners[i].spot.start
                let wasHolding = runners[i].spot.holding
                if wasHolding { waited.insert(i) }
                runners[i].spot.holding = false
                if caught, start == 0 {
                    runners[i].spot.out = true
                    continue
                }
                if caught, runners[i].spot.left {
                    // Off the bag before the catch: back they go (and the race may double them off).
                    runners[i].spot.target = start
                    runners[i].breakSpeed = nil
                    continue
                }
                let onBag = abs(runners[i].spot.s - Double(start)) < 1e-6
                if run.plan.indices.contains(start), run.plan[start] >= 1 {
                    if !runners[i].spot.controlled {
                        runners[i].spot.target = run.plan[start]
                    } else if !caught, wasHolding, runners[i].spot.target > start {
                        // Sent on while the fly was up and it dropped: they go at least as far as the play takes
                        // everyone (a Go never leaves a runner short of where nobody choosing would have).
                        runners[i].spot.target = max(runners[i].spot.target, run.plan[start])
                    } else if runners[i].spot.target < run.plan[start] {
                        // Held up by a call before the play was decided: short of the old play's base.
                        runners[i].spot.short = min(runners[i].spot.short ?? 4, runners[i].spot.target)
                    }
                }
                if wasHolding {
                    runners[i].breakSpeed = nil
                    if runners[i].departAt > t, !caught { runners[i].departAt = t }
                    if caught, onBag, runners[i].spot.target == start { runners[i].tagFrom = t }
                }
            }
            if caught { separate(at: t) } else { force(at: t) }
            // A runner held short while they waited for the fly, then moved up by the play (forced on by the runner
            // behind), is safe as far as it takes them: waiting, they lost no time an untouched runner wouldn't
            // have. A stealer or the batter held up did lose it, and is raced.
            for i in waited {
                if let short = runners[i].spot.short, runners[i].spot.target > short {
                    runners[i].spot.short = runners[i].spot.target
                }
            }
        }

        /// After a catch nobody is forced, so nobody moves up: a runner going for the base of the runner ahead
        /// (or past it) stops one short, tagging up on their own bag if that is where it leaves them.
        mutating func separate(at t: Double) {
            for i in runners.indices.reversed() where !runners[i].spot.out {
                guard let front = lead(i) else { continue }
                let ahead = runners[front].spot.target
                guard ahead < 4, runners[i].spot.target >= ahead else { continue }
                let start = runners[i].spot.start
                runners[i].spot.target = max(start, ahead - 1)
                if runners[i].spot.target == start, abs(runners[i].spot.s - Double(start)) < 1e-6 {
                    runners[i].tagFrom = t
                }
            }
        }

        /// Nobody shares a base (home aside): a runner with someone coming up behind to their base moves up.
        mutating func force(at t: Double) {
            for i in runners.indices where !runners[i].spot.out {
                guard let back = trail(i) else { continue }
                let behind = runners[back].spot.target
                // Someone behind coming home (or to this base) can't pass: this runner goes on ahead of them.
                if runners[i].spot.target < 4, runners[i].spot.target <= behind {
                    runners[i].spot.target = min(behind + 1, 4)
                    runners[i].departAt = min(runners[i].departAt, t)
                }
            }
        }

        /// Applies a call at race second `t` (the runners already walked there) to every runner it picks: on a Go
        /// the lead runner first (so the ones behind can follow), on a Back the trailing one first. Returns whether
        /// it changed anything: a call that can't be done for any of them (a base taken, nothing to go back to)
        /// changes nothing.
        @discardableResult
        mutating func apply(_ call: RunCall, at t: Double) -> Bool {
            var changed = false
            let order = call.go ? Array(runners.indices.reversed()) : Array(runners.indices)
            for i in order where call.has(runners[i].spot.start) {
                if applyOne(i, go: call.go, at: t) { changed = true }
            }
            return changed
        }

        /// A Go or a Back for runner `i`.
        mutating func applyOne(_ i: Int, go: Bool, at t: Double) -> Bool {
            guard !runners[i].spot.out else { return false }
            var r = runners[i]
            let s = r.spot.s
            let ahead = Double(r.spot.target) > s + 1e-6
            let unresolvedHold = run.hold != nil && !resolved
            if go {
                let to = ahead ? r.spot.target + 1 : r.spot.lastBase + 1
                guard to <= (r.spot.start == 0 ? Baseball.topBatterBase : 4) else { return false }
                // Nobody passes the runner ahead or shares their base (home holds everyone). While the fly is up a
                // runner waiting on their bag is there until the catch, whatever they've been sent for: someone
                // already running (the batter) can come up to that bag, never past it.
                if let front = lead(i) {
                    let ahead = runners[front].spot
                    if unresolvedHold, ahead.holding, !r.spot.holding {
                        if to > ahead.start { return false }
                    } else if ahead.target < to || (to < 4 && ahead.target == to) {
                        return false
                    }
                }
                if r.spot.holding, let catchAt = run.hold, unresolvedHold {
                    // A Go while the fly is up: they stay on the bag and go the moment it comes down (a perfect
                    // tag-up if it's caught, a head start if it drops). Nobody is ever caught off the bag by it.
                    r.spot.target = to
                    r.breakSpeed = nil
                    r.departAt = max(r.departAt, catchAt)
                    if s > Double(r.spot.start) + 1e-9 { r.bagFirst = r.spot.start }
                } else if let from = r.tagFrom, abs(s - Double(r.spot.start)) < 1e-6 {
                    // Tagging up after the catch: they leave from the catch, as if they had gone the moment it
                    // landed in the glove (the choice is the thing, not how quick the thumb was).
                    r.spot.target = to
                    r.breakSpeed = nil
                    r.departAt = from
                    r.tagFrom = nil
                    Self.move(&r, from: from, to: t)
                } else {
                    r.spot.target = to
                    r.tagFrom = nil
                }
            } else {
                guard ahead else { return false }
                // The batter never heads back home: first base is as short as they can stop.
                let to = max(r.spot.lastBase, r.spot.target - 1, r.spot.start == 0 ? 1 : 0)
                guard to != r.spot.target else { return false }
                // Nobody backs into the base the runner behind is going for. While the fly is up the batter alone
                // may still be headed there: a catch puts them out, a drop forces the runner ahead back up.
                if let back = trail(i), runners[back].spot.target >= to,
                   !(unresolvedHold && runners[back].spot.start == 0) { return false }
                r.spot.target = to
                // Held up short of the old play's base: safe there, but a Go past it is raced.
                if resolved, run.plan.indices.contains(r.spot.start), to < run.plan[r.spot.start] {
                    r.spot.short = min(r.spot.short ?? 4, to)
                }
                if Double(to) < s { r.breakSpeed = nil }
                if r.spot.left, to == r.spot.start { r.spot.left = false }
                r.tagFrom = nil
            }
            r.spot.controlled = true
            runners[i] = r
            return true
        }
    }

    /// The runners of `run` at race second `time` with its calls and `extra` ones (a phone's own calls the host
    /// hasn't shown back yet). Pure: the host and every phone get the same runners from the same calls.
    public static func runTrace(_ run: RunPlay, extra: [RunCall] = [], clock: RunClock = RunClock(),
                                at time: Double) -> [RunnerSpot] {
        var sim = RunSim(run)
        sim.walk(calls: (run.calls ?? []) + extra, clock: clock, to: time)
        return sim.spots
    }

    /// Whether `call` would change anything if it were made now (the runners walked with the calls so far).
    static func runCallTakes(_ run: RunPlay, _ call: RunCall, clock: RunClock) -> Bool {
        var sim = RunSim(run)
        let at = clock.race(call.time)
        sim.walk(calls: run.calls ?? [], clock: clock, to: at)
        return sim.apply(call, at: at)
    }

    /// The base a Go or a Back would send runner `start` to now (nil: it can't be done now), for the buttons.
    public static func runChoice(_ run: RunPlay, extra: [RunCall] = [], clock: RunClock = RunClock(), runner start: Int,
                                 go: Bool, pitch: Int, at time: Double) -> Int? {
        var sim = RunSim(run)
        let at = clock.race(time)
        sim.walk(calls: (run.calls ?? []) + extra, clock: clock, to: at)
        let call = RunCall(pitch: pitch, seq: Int.max, runner: start, go: go, time: time)
        guard sim.apply(call, at: at), let i = sim.index(start) else { return nil }
        return sim.runners[i].spot.target
    }

    /// Which of the runners picked by `runners` (a `RunCall.runners` mask) a Go or a Back would move now, and
    /// where to: by runner, the base it sends them to. Empty: the button does nothing now.
    public static func runChoices(_ run: RunPlay, extra: [RunCall] = [], clock: RunClock = RunClock(), runners mask: Int,
                                  go: Bool, pitch: Int, at time: Double) -> [Int: Int] {
        var sim = RunSim(run)
        let at = clock.race(time)
        sim.walk(calls: (run.calls ?? []) + extra, clock: clock, to: at)
        let before = sim.spots
        let call = RunCall(pitch: pitch, seq: Int.max, runners: mask, go: go, time: time)
        guard sim.apply(call, at: at) else { return [:] }
        var moved: [Int: Int] = [:]
        for (old, new) in zip(before, sim.spots) where old.target != new.target { moved[new.start] = new.target }
        return moved
    }

    // MARK: The race

    /// How a raced play ends: where each runner ends (-1 nobody, 0 out, 1...3 a base, 4 scored), when each runner
    /// put out by the throw was out (race seconds), whether the ball went on from second to first, and when the
    /// last runner still running reaches their base (race seconds).
    public struct RaceOutcome: Sendable, Hashable {
        public var ends: [Int]
        public var outAt: [Double?]
        public var relay: Bool
        public var finish: Double
    }

    /// The race for a throw to `base` from `from` (nil: no throw): the runners walked to the moment the ball
    /// leaves the hand (`clock.release`, or `at` with no throw) with every call made before it was thrown; then
    /// each runner runs on to their target. The runner heading for `base` who gets there after the ball (more than
    /// `runnerTie` after) is out; if that was at second, the batter is still on the way to first and the inning
    /// isn't over, the ball goes on to first for the batter (`relayPivot`, the same race). Everyone else reaches
    /// their base. A batter caught out is out. `late`: a slow throw off the throw meter (`slowThrowSeconds`) leaves
    /// the hand that long after the release in race time, while the runners run on.
    public static func race(_ run: RunPlay, clock: RunClock, from: Vec2?, to base: Int?, outs: Int,
                            at time: Double = 0, realFlight: Bool = false, late: Double = 0) -> RaceOutcome {
        var sim = RunSim(run)
        let lock = clock.release ?? time
        sim.walk(calls: run.calls ?? [], clock: clock, to: lock)
        var ends = [-1, -1, -1, -1]
        var outAt: [Double?] = [nil, nil, nil, nil]
        var arrive = [Double](repeating: lock, count: 4)
        var finish = lock
        for r in sim.runners {
            let start = r.spot.start
            ends[start] = r.spot.out ? 0 : r.spot.target
            if r.spot.out { outAt[start] = run.hold }
            arrive[start] = RunSim.arrival(r, from: lock)
            if !r.spot.out { finish = max(finish, arrive[start]) }
        }
        var relay = false
        if let base, let from {
            let ballAt = lock + late + throwFlight(from: from, to: base)
            var made = ends.filter { $0 == 0 }.count
            // Everyone the ball can meet there: heading for that bag, or running on through it.
            var at: [Int: Double] = [:]
            for r in sim.runners where !r.spot.out && !run.isSafe(r.spot.stopped(at: base)) {
                if let t = RunSim.reaches(r, base: base, from: lock) { at[r.spot.start] = t }
            }
            let racers = sim.runners.filter { at[$0.spot.start] != nil }
                .sorted { at[$0.spot.start]! < at[$1.spot.start]! }
            if outs + made < outsPerHalf,
               let beaten = racers.first(where: { at[$0.spot.start]! > ballAt + runnerTie }) {
                ends[beaten.spot.start] = 0
                outAt[beaten.spot.start] = ballAt
                made += 1
                if base == 2, outs + made < outsPerHalf, let batter = sim.runners.first(where: { $0.spot.start == 0 }),
                   !batter.spot.out, batter.spot.target == 1, batter.spot.moving, !run.isSafe(batter.spot) {
                    // With real flight the double-play rule's own turn (`turnMargin`): no tie to the runner, so
                    // the race and `turnsTwo` agree on every ball.
                    let relayAt = relayArrival(from: from, thrown: lock + late, realFlight: realFlight)
                    if arrive[0] > relayAt + (realFlight ? 0 : runnerTie) {
                        ends[0] = 0
                        outAt[0] = relayAt
                        relay = true
                    }
                }
            }
        }
        return RaceOutcome(ends: ends, outAt: outAt, relay: relay, finish: finish)
    }

    /// How much time runner `start` would have to spare if the ball were thrown to the base they head for, or to
    /// the closest call of the bases they run through on the way (seconds; below `-runnerTie` they are out), with
    /// `extra` calls made too: the race of `race`, for one runner. Nil for a runner who is out, standing still, or
    /// not in the play. `clock.release` is when the ball leaves the fielder's hand (for a ball still loose, the
    /// moment the fielder will have it plus `throwRelease`).
    public static func runMargin(_ run: RunPlay, extra: [RunCall] = [], clock: RunClock, from: Vec2,
                                 runner start: Int) -> Double? {
        var sim = RunSim(run)
        let lock = clock.release ?? 0
        sim.walk(calls: (run.calls ?? []) + extra, clock: clock, to: lock)
        guard let i = sim.index(start), !sim.runners[i].spot.out, sim.runners[i].spot.moving else { return nil }
        let r = sim.runners[i]
        if run.isSafe(r.spot) { return .infinity }
        var margin = Double.infinity
        for base in 1...4 where !run.isSafe(r.spot.stopped(at: base)) {
            guard let arrive = RunSim.reaches(r, base: base, from: lock) else { continue }
            margin = min(margin, lock + throwFlight(from: from, to: base) - arrive)
        }
        return margin
    }

    /// The bases a throw could matter at when the ball leaves the hand: where every runner still running is
    /// heading and every base they will run through on the way, and after a catch, the next base for each runner
    /// who could still tag up (`tagUps` false: only the bases runners already run for).
    public static func racedTargets(_ run: RunPlay, clock: RunClock, tagUps: Bool = true) -> [Int] {
        let lock = clock.release ?? 0
        var bases = Set<Int>()
        for spot in runTrace(run, clock: clock, at: lock) where !spot.out {
            for base in 1...3 where spot.passes(base) && !run.isSafe(spot.stopped(at: base)) { bases.insert(base) }
            if spot.moving, !run.isSafe(spot) { bases.insert(spot.target) }
            else if tagUps, run.caught, spot.start > 0, spot.target == spot.start, spot.target < 4 {
                bases.insert(spot.target + 1)
            }
        }
        return bases.filter { (1...4).contains($0) }.sorted()
    }

    /// When a double play's relay reaches first (race clock): the ball thrown at `thrown` from `from` to second,
    /// turned there and thrown across. With real flight it is the double-play rule's relay (`turnMargin`: the feed,
    /// `doublePlayTurn`, the throw across), so a raced double play turns two exactly when `turnsTwo` says; with the
    /// rules table, the quick pivot (`relayPivot`).
    static func relayArrival(from: Vec2, thrown: Double, realFlight: Bool) -> Double {
        if realFlight {
            return thrown + (basePosition(2) - from).length / throwSpeed + doublePlayTurn
                + (basePosition(1) - basePosition(2)).length / throwSpeed
        }
        return thrown + throwFlight(from: from, to: 2) + relayPivot + throwFlight(from: basePosition(2), to: 1)
    }

    /// The throw made on a raced play if nobody picks, and the one the throw pad stars and a computer fielder
    /// picks: the best race (`bestRaceThrow`) among the offered bases a runner is heading for when the ball leaves
    /// the hand (`racedTargets`); the choice's own auto throw when nobody is. One function for the host, the pad and
    /// the computers, so all three always agree.
    public static func racedAutoThrow(_ run: RunPlay, chance: FieldChance, choice: ThrowChoice, outs: Int) -> Int {
        let clock = RunClock(release: chance.time + throwRelease)
        let heading = racedTargets(run, clock: clock, tagUps: false).filter { choice.targets.contains($0) }
        guard !heading.isEmpty else { return choice.auto }
        return bestRaceThrow(run, clock: clock, from: chance.point, targets: heading, outs: outs,
                             realFlight: chance.flight != nil)
    }

    /// The best of `targets` to throw to, by `throwValue` of the race (outs first, then runs, then bases), the
    /// lead runner's base on a tie.
    public static func bestRaceThrow(_ run: RunPlay, clock: RunClock, from: Vec2, targets: [Int], outs: Int,
                                     realFlight: Bool = false) -> Int {
        var best = targets.last ?? 1
        var top = -Double.infinity
        for base in targets.sorted(by: >) {
            let v = throwValue(race(run, clock: clock, from: from, to: base, outs: outs, realFlight: realFlight).ends)
            if v > top + 1e-9 {
                best = base
                top = v
            }
        }
        return best
    }

    /// What a raced play is called, from the old play `record` and where the runners ended.
    static func racedKind(_ record: HitRecord, ends: [Int], batterTarget: Int) -> HitKind {
        let outs = ends.filter { $0 == 0 }.count
        switch record.kind {
        case .flyOut, .lineOut, .popOut:
            return outs >= 2 ? .doublePlay : record.kind
        case .groundOut, .doublePlay, .forceOut, .fieldersChoice:
            if outs >= 2 { return .doublePlay }
            if outs == 1 { return ends[0] == 0 ? .groundOut : .forceOut }
            return .fieldersChoice
        case .single, .double, .triple:
            let reached = ends[0] >= 1 ? ends[0] : batterTarget - 1
            switch reached {
            case ..<1: return outs >= 2 ? .doublePlay : .groundOut
            case 1: return .single
            case 2: return .double
            default: return .triple
            }
        case .homeRun:
            return .homeRun
        }
    }

    // MARK: Host

    /// Who runs the batting side's runners (the runner controls), as in the big console baseball games: on a side
    /// of two, whoever isn't batting (teammates take turns at bat, so the controls swap with them); on a side of
    /// one (one on one, or the lone player of two against one), the batter. A person always comes before a
    /// computer player: a waiting person first, then the batter if they are a person, and only then a computer
    /// (the waiting one, else the batter), so a computer teammate never takes the controls from a person on its
    /// side. Nil when base running is off in this match. The one place this is decided: extend it here.
    static func chooseRunBy(_ state: State) -> PlayerID? {
        guard state.runOn, state.teams.indices.contains(state.half) else { return nil }
        let team = present(state.teams[state.half], state)
        guard !team.isEmpty else { return nil }
        let batter = state.batter.flatMap { team.contains($0) ? $0 : nil }
        let waiting = team.filter { $0 != batter }
        let isPerson = { (id: PlayerID) in !state.bots.contains(id) }
        if let person = waiting.first(where: isPerson) { return person }
        if let batter, isPerson(batter) { return batter }
        return waiting.first ?? batter
    }

    static func runBoard(_ state: State) -> RunBoard {
        RunBoard(outs: state.outs, bases: state.bases, runs: state.runs, halfRuns: state.halfRuns,
                 batter: state.batter, stats: state.batter.flatMap { state.stats[$0] })
    }

    /// The half is over on the board (three outs or the run limit): nobody runs any more.
    static func boardOver(_ state: State) -> Bool { state.outs >= outsPerHalf || state.halfRuns >= runLimit }

    /// The race clock now: standing still from the release while a throw is picked.
    static func runClock(_ state: State) -> RunClock {
        guard state.throwChoice != nil, let chance = state.chance else { return RunClock() }
        return RunClock(release: chance.time + throwRelease)
    }

    /// Whether a person runs the runners on this play (`RunPlay.by`, not a computer): then the play takes nothing
    /// for granted (`ownPlan`) and is raced from the start. A computer's play keeps the old play's plan.
    static func ownsRun(_ state: State, by: PlayerID?) -> Bool {
        guard let by else { return false }
        return !state.bots.contains(by)
    }

    /// A ball a fielder can get to has been hit: the runners break (or, on a fly, wait on their bags). A person's
    /// play (`ownsRun`) is raced from now: the catch or the drop settles it by races.
    static func openRun(_ state: inout State, chance: FieldChance) {
        guard state.runOn else { return }
        let hold = chance.hang > 0 ? chance.time : nil
        let by = chooseRunBy(state)
        state.run = RunPlay(by: by, bases: state.bases, outs: state.outs, hold: hold,
                            plan: contactPlan(bases: state.bases, hold: hold != nil), planAt: nil)
        if ownsRun(state, by: by) { state.run?.calls = [] }
        state.runBoard = nil
    }

    /// A clean hit has been put on the board (`board`: how it stood before): the runners may still change it
    /// until a fielder has the ball. A person's play (`ownsRun`) comes straight back off the board: the batter
    /// runs to first, forced runners a base, and the rest is theirs to choose until a fielder has the ball, when
    /// the race settles it. Returns whether it came off (the board's effects, a run scored, never happened).
    @discardableResult
    static func openRun(_ state: inout State, hit: HitRecord, board: RunBoard) -> Bool {
        guard state.runOn, hit.kind != .homeRun else { return false }
        let by = chooseRunBy(state)
        let own = ownsRun(state, by: by)
        var run = RunPlay(by: by, bases: board.bases, outs: board.outs, hold: nil, plan: [], planAt: 0)
        run.setPlan(hit, caught: false, own: own)
        run.closes = boardOver(state) && !own ? 0 : hit.fieldTime
        state.run = run
        state.runBoard = board
        guard own else { return false }
        state.run?.calls = []
        _ = reopenRun(&state)
        return true
    }

    /// An untouched play's fielding chance has been settled (`board`: how the board stood before it was put on
    /// it; nil while a throw is picked): the plan from here, and how long a call may still reopen it.
    static func noteRun(_ state: inout State, record: HitRecord, chance: FieldChance, fielded: Bool,
                        board: RunBoard?) {
        guard state.runOn, var run = state.run else { return }
        let caught = fielded && chance.hang > 0
        run.setPlan(record, caught: caught)
        run.planAt = round(chance.time, 2)
        if state.throwChoice != nil {
            run.closes = nil
        } else if boardOver(state) || (fielded && !caught) || (caught && run.bases == 0) {
            run.closes = 0
        } else if caught {
            let end = Double(state.phaseSteps) * dt
            run.closes = round(max(0, min(chance.time + tagWindow, end - fieldGrace)), 3)
        } else {
            run.closes = record.fieldTime
        }
        state.run = run
        state.runBoard = board
    }

    /// An untouched throw has been made: nobody may change anything now.
    static func closeRun(_ state: inout State) {
        guard state.run != nil else { return }
        state.run?.closes = 0
        state.runBoard = nil
    }

    static func clearRun(_ state: inout State) {
        state.run = nil
        state.runBoard = nil
        state.runDone = false
        state.runCatcher = nil
    }

    /// A call must come from the player running the runners, for the live play, at a moment that is possible
    /// (the same rules as a catch tap), naming a runner.
    static func validateRun(_ state: State, _ call: RunCall, from player: PlayerID) throws -> RunPlay {
        guard state.runOn else { throw GameError("There's no base running in this game") }
        guard state.phase == .play, let run = state.run, call.pitch == state.pitchNumber else {
            throw GameError("That play is already over")
        }
        guard let by = run.by, by == player else { throw GameError("You're not running the runners") }
        let elapsed = phaseElapsed(state)
        guard call.time.isFinite, call.time >= 0, call.time <= elapsed + timingTolerance else {
            throw GameError("That run didn't line up with the play")
        }
        guard elapsed - call.time <= maxSwingLag else { throw GameError("That run arrived too late") }
        guard (1...RunCall.all).contains(call.runners), (1...maxChaseSeq).contains(call.seq) else {
            throw GameError("That run didn't make sense")
        }
        return run
    }

    /// Keeps a valid call that changes something: in order (an older `seq` is dropped), its moment never before
    /// the last call's nor after what the host has simulated, and only while calls still count (`closes`; a call
    /// too late is dropped, not refused: it left the phone in good faith). The first call reopens the play.
    static func applyRun(_ state: inout State, _ call: RunCall, run: RunPlay) -> [GameEffect] {
        var run = run
        if let seen = run.seen, call.seq <= seen { return [] }
        run.seen = call.seq
        state.run = run
        guard !state.runDone, (run.calls?.count ?? 0) < runCallCap else { return [] }
        // Closed at `closes` (0: closed from the start, so even a call stamped at the first instant is late).
        if let closes = run.closes, call.time >= closes - 1e-9 { return [] }
        // A first call needs something it can still change: a chance not yet settled, a throw being picked, or a
        // play on the board to take back. Anything else is over (and counted).
        if run.calls == nil, state.chance == nil, state.throwChoice == nil, state.runBoard == nil { return [] }
        var kept = call
        kept.time = round(min(max(call.time, run.calls?.last?.time ?? 0), phaseElapsed(state)), 3)
        guard runCallTakes(run, kept, clock: runClock(state)) else { return [] }
        let first = run.calls == nil
        run.calls = (run.calls ?? []) + [kept]
        state.run = run
        // A tag-up on a held catch (`holdForTagUp`): now there is a throw to pick.
        if heldForTagUp(state) { return openHeldTagUp(&state) }
        return first ? reopenRun(&state) : widenThrow(&state)
    }

    /// A throw being picked takes in every base a runner now heads for, and the throw made if nobody picks goes
    /// to the best of those bases (never one nobody is running to any more).
    static func widenThrow(_ state: inout State) -> [GameEffect] {
        guard var choice = state.throwChoice, let run = state.run else { return [] }
        let clock = runClock(state)
        let heading = racedTargets(run, clock: clock, tagUps: false)
        let more = heading.filter { !choice.targets.contains($0) }
        if !more.isEmpty { choice.targets = (choice.targets + more).sorted() }
        if run.raced, let chance = state.chance {
            choice.auto = racedAutoThrow(run, chance: chance, choice: choice, outs: state.outs)
        }
        if choice != state.throwChoice { state.throwChoice = choice }
        return []
    }

    /// The first call: a play still open (a chance in the air, or a throw being picked) is now settled by races
    /// when it closes; a play already on the board comes off it (the board as it was before the hit) and is
    /// settled by races: a caught fly at once with a throw to pick, a hit when a fielder has the ball.
    static func reopenRun(_ state: inout State) -> [GameEffect] {
        guard state.chance == nil, state.throwChoice == nil, var hit = state.hit, let board = state.runBoard,
              let run = state.run else {
            return widenThrow(&state)
        }
        state.outs = board.outs
        state.bases = board.bases
        state.runs = board.runs
        state.halfRuns = board.halfRuns
        if let batter = board.batter { state.stats[batter] = board.stats }
        state.runBoard = nil
        hit.counted = nil
        if run.caught, let chance = hit.chance {
            // The catch stands; now the throw is picked.
            var fielded = hit
            fielded.chance = nil
            fielded.fielded = nil
            fielded.route = nil
            state.route = hit.route ?? []
            state.chance = chance
            state.ifFielded = fielded
            state.ifMissed = nil
            state.hit = nil
            // The catch already tapped the fielding side (`resolveCatch`): no second tap for the reopened pick.
            return openRacedThrow(&state, chance: chance, thrower: state.runCatcher ?? chance.by ?? state.pitcher,
                                  lag: racedThrowLag, tap: false)
        }
        // The ball is still loose: the board waits for the fielder to have it.
        state.hit = hit
        if let closes = run.closes {
            state.phaseSteps = max(state.phaseSteps, Int(((closes + 0.2) * stepRate).rounded(.up)))
        }
        return []
    }

    /// A raced play's fielder has the ball: the bases a throw could matter at light up for `thrower`, or with
    /// none (nobody running), the play is settled where everyone is going. `caughtBy`: the player whose own try
    /// made the catch (their phone gave its own tap, `catchHaptic`). `tap` false: the fielding side had its tap
    /// already (a caught fly reopened by a runner's call, `reopenRun`).
    static func openRacedThrow(_ state: inout State, chance: FieldChance, thrower: PlayerID?, lag: Double,
                               caughtBy: PlayerID? = nil, tap: Bool = true) -> [GameEffect] {
        guard let run = state.run, let thrower else { return settleRaced(&state) }
        let clock = RunClock(release: chance.time + throwRelease)
        let targets = racedTargets(run, clock: clock, tagUps: false)
        guard !targets.isEmpty else { return settleRaced(&state) }
        var choice = ThrowChoice(targets: targets, auto: targets.last ?? 1,
                                 opens: throwOpens(chance, caughtAt: phaseElapsed(state)), window: throwWindow,
                                 thrower: thrower, lag: lag)
        choice.auto = racedAutoThrow(run, chance: chance, choice: choice, outs: state.outs)
        state.throwChoice = choice
        state.run?.closes = nil
        state.phaseSteps = max(state.phaseSteps, Int(((choice.closes + choice.wait) * stepRate).rounded(.up)))
        return tap ? catchHaptic(state, by: caughtBy) : []
    }

    /// A raced play's fielding chance is settled: a catch (or a grounder fielded) goes to the throw pick, unless
    /// a catch is the third out (then the half is over and it is settled there), or nobody is running when it is
    /// caught in the air (then it waits for a tag-up, `holdForTagUp`); a drop leaves the ball loose until a fielder
    /// picks it up (`advanceRun`). A catch taps the fielding side (all but the catcher, `catchHaptic`) however it
    /// goes on, as the old play's catch does.
    static func resolveRacedCatch(_ state: inout State, fielded: Bool, by player: PlayerID?) -> [GameEffect] {
        guard let chance = state.chance, var record = fielded ? state.ifFielded : state.ifMissed,
              var run = state.run else { return [] }
        run.setPlan(record, caught: fielded && chance.hang > 0, own: ownsRun(state, by: run.by))
        run.planAt = round(chance.time, 2)
        state.run = run
        if fielded {
            state.runCatcher = player
            state.ifMissed = nil
            let tap = catchHaptic(state, by: player)
            // Caught for the third out: the half is over, so there is no throw to pick.
            if chance.hang > 0, state.outs + 1 >= outsPerHalf { return tap + settleRaced(&state) }
            let release = RunClock(release: chance.time + throwRelease)
            // Nobody running yet, but someone could tag up: wait for them (nobody who could: settled at once).
            if chance.hang > 0, racedTargets(run, clock: release, tagUps: false).isEmpty,
               !racedTargets(run, clock: release).isEmpty {
                holdForTagUp(&state, record, chance: chance)
                return tap
            }
            return tap + openRacedThrow(&state, chance: chance, thrower: player ?? chance.by ?? state.pitcher,
                                        lag: racedThrowLag, tap: false)
        }
        record.chance = chance
        record.fielded = false
        record.route = state.route.isEmpty ? nil : state.route
        record.counted = nil
        state.chance = nil
        state.ifFielded = nil
        state.ifMissed = nil
        state.route = []
        state.hit = record
        state.call = .inPlay
        state.atBatOver = true
        state.run?.closes = record.fieldTime
        state.phaseSteps = max(state.phaseSteps, Int(((record.fieldTime + 0.2) * stepRate).rounded(.up)))
        return []
    }

    /// A raced fly caught with nobody running: no throw to pick yet (the camera stays on the catch, as on the old
    /// play's catch). The catch is held as the play (`hit`, the caught record with its chance, not on the board)
    /// for `tagWindow` from the glove, as long as the old play's catch takes a tag-up call: a Go then is a tag-up
    /// from the catch and opens the throw pick (`openHeldTagUp`); nobody going, the race settles it there
    /// (`advanceRun`).
    static func holdForTagUp(_ state: inout State, _ record: HitRecord, chance: FieldChance) {
        var held = record
        held.chance = chance
        held.fielded = true
        held.route = state.route.isEmpty ? nil : state.route
        held.counted = nil
        state.chance = nil
        state.ifFielded = nil
        state.ifMissed = nil
        state.route = []
        state.hit = held
        state.call = .inPlay
        state.atBatOver = true
        let closes = round(chance.time + tagWindow, 3)
        state.run?.closes = closes
        state.phaseSteps = max(state.phaseSteps, Int(((closes + 0.2) * stepRate).rounded(.up)))
    }

    /// A raced catch held for a tag-up (`holdForTagUp`): nobody has been thrown at and the window is open.
    static func heldForTagUp(_ state: State) -> Bool {
        guard let run = state.run, run.raced, run.caught, !state.runDone, state.runBoard == nil, state.chance == nil,
              state.throwChoice == nil, let hit = state.hit else { return false }
        return hit.chance != nil && hit.fielded == true
    }

    /// A call on a held catch (`holdForTagUp`) sent a runner: the catch comes back as the chance, with the throw
    /// to pick (the catch tapped the fielding side already).
    static func openHeldTagUp(_ state: inout State) -> [GameEffect] {
        guard heldForTagUp(state), let hit = state.hit, let chance = hit.chance else { return [] }
        var fielded = hit
        fielded.chance = nil
        fielded.fielded = nil
        fielded.route = nil
        state.route = hit.route ?? []
        state.chance = chance
        state.ifFielded = fielded
        state.ifMissed = nil
        state.hit = nil
        return openRacedThrow(&state, chance: chance, thrower: state.runCatcher ?? chance.by ?? state.pitcher,
                              lag: racedThrowLag, tap: false)
    }

    /// Every step of a raced play: once the fielder has a loose ball, the throw is picked (or the play settled);
    /// a held catch nobody tagged up on is settled when its window closes. Nil when there is nothing to do.
    static func advanceRun(_ state: inout State) -> [GameEffect]? {
        guard state.runOn, let run = state.run, run.raced, !state.runDone, state.runBoard == nil,
              state.chance == nil, state.throwChoice == nil, let hit = state.hit, let closes = run.closes,
              phaseElapsed(state) >= closes - 1e-9 else { return nil }
        if heldForTagUp(state) { return settleRaced(&state) }
        // A real flight's ball is drawn along its flight (off the wall, into the corner) all the way to the glove.
        var spot = FieldChance(fielder: hit.fielder, x: hit.fieldX, y: hit.fieldY, time: hit.fieldTime, window: 0,
                               hang: 0, dive: false, by: state.fieldBy, flight: hit.flightLaunch)
        spot.difficulty = state.difficulty
        state.ifFielded = hit
        state.chance = spot
        state.hit = nil
        return openRacedThrow(&state, chance: spot, thrower: state.fieldBy ?? state.pitcher, lag: racedThrowLag)
    }

    /// A raced play's throw: the race decides it (`race`), the ball leaving the hand no sooner than the release.
    /// `strength`: the throw meter's verdict (`judgeThrow`; strong without the meter, exactly as before). A slow
    /// throw leaves `slowThrowSeconds` after the pick while the runners run on; a wide one gets nobody, and everyone
    /// reaches the base they were heading for. Either way the ball leaves that much later on screen (`throwAt`).
    static func resolveRacedThrow(_ state: inout State, to base: Int, at time: Double,
                                  strength: ThrowStrength = .strong) -> [GameEffect] {
        guard let chance = state.chance, let choice = state.throwChoice, let record = state.ifFielded,
              let run = state.run else { return [] }
        let release = chance.time + throwRelease
        let picked = round(max(time, choice.opens + pickupSeconds, release), 2)
        let late = strength == .strong ? 0 : slowThrowSeconds
        let thrown = round(picked + late, 2)
        let clock = RunClock(release: release, thrown: picked)
        let wide = strength == .wide
        let outcome = race(run, clock: clock, from: wide ? nil : chance.point, to: wide ? nil : base, outs: state.outs,
                           realFlight: chance.flight != nil, late: late)
        var hit = record
        let batterTarget = runTrace(run, clock: clock, at: release).first { $0.start == 0 }?.target ?? 1
        hit.kind = racedKind(record, ends: outcome.ends, batterTarget: batterTarget)
        settle(&hit, runners: outcome.ends, bases: run.bases)
        hit.chance = chance
        hit.fielded = chance.window > 0 ? true : record.fielded
        hit.choice = choice
        hit.throwTo = base
        hit.throwAt = thrown
        hit.wide = wide ? true : nil
        hit.slow = strength == .slow ? true : nil
        hit.relay = outcome.relay
        hit.counted = nil
        if !state.route.isEmpty { hit.route = state.route }
        let finish = max(picked + (outcome.finish - release), thrown)
        return settleRacedRecord(&state, hit, finish: finish)
    }

    /// A raced play with no throw to make: everyone reaches the base they are heading for.
    static func settleRaced(_ state: inout State) -> [GameEffect] {
        guard let run = state.run, var record = state.ifFielded ?? state.hit else { return [] }
        // A catch tapped a moment early is still the catch: the runners are walked at least to it (`planAt`), so the
        // batter is out on it and nobody is left sharing a base.
        let now = max(phaseElapsed(state), run.planAt ?? 0)
        let outcome = race(run, clock: RunClock(), from: nil, to: nil, outs: state.outs, at: now)
        let batterTarget = runTrace(run, at: now).first { $0.start == 0 }?.target ?? 1
        record.kind = racedKind(record, ends: outcome.ends, batterTarget: batterTarget)
        settle(&record, runners: outcome.ends, bases: run.bases)
        if let chance = state.chance, chance.window > 0 {
            record.chance = chance
            record.fielded = true
            if !state.route.isEmpty { record.route = state.route }
        }
        record.relay = false
        record.counted = nil
        return settleRacedRecord(&state, record, finish: outcome.finish)
    }

    /// Puts a raced play on the board and keeps it up until the last runner is on their base.
    static func settleRacedRecord(_ state: inout State, _ hit: HitRecord, finish: Double) -> [GameEffect] {
        state.chance = nil
        state.throwChoice = nil
        state.ifFielded = nil
        state.ifMissed = nil
        state.route = []
        state.runDone = true
        let settledAt = round(phaseElapsed(state), 3)
        state.run?.closes = settledAt
        let outsBefore = state.outs
        // The race ran the runners at its own pace (`runnerLegSeconds` a base), not the settled play's clock
        // (`HitRecord.duration`): the play lasts as the ball has it (`baseDuration`) and until the race is done.
        var effects = applyHit(&state, hit, continuing: true, length: hit.baseDuration)
        state.phaseSteps = max(state.phaseSteps, Int(((finish + throwSettle) * stepRate).rounded(.up)))
        if state.outs > outsBefore + (hit.runners.first == 0 && hit.hang > 0 ? 1 : 0) {
            effects.append(.haptic(.success, players: state.teams[1 - state.half]))
        }
        return effects
    }
}

// MARK: - Who the throw went for

extension Baseball {
    /// A throw's call (`throwCall`): the bag, the runner it raced there and whether the ball beat them.
    public typealias ThrowCall = (base: Int, start: Int, out: Bool)

    /// The race clock of a settled raced play's throw, as the host raced it (`resolveRacedThrow`): standing still
    /// from the release until the pick, which is `throwAt` less `slowThrowSeconds` when the throw meter made it slow
    /// or wide (`HitRecord.slow`, `wide`). Nil without a throw.
    static func racedThrowClock(_ hit: HitRecord) -> RunClock? {
        guard let chance = hit.chance, let thrown = hit.throwAt else { return nil }
        let late = hit.slow == true || hit.wide == true ? slowThrowSeconds : 0
        return RunClock(release: chance.time + throwRelease, thrown: round(thrown - late, 2))
    }

    /// The call where a settled play's throw went (`HitRecord.throwTo`): the bag, the runner it raced there
    /// (`RunnerSpot.start`: 0 the batter, 1...3 the base they began on) and whether the ball beat them. On the old
    /// play that is the runner forced there, one base back (the batter for first, the runner on third tagging
    /// home). On a raced play (`RunPlay.raced`) it is whoever was heading for that bag (or running on through it)
    /// as the ball left the hand, walked as the host's race walked them (`race`): after a caught fly a runner off
    /// first going back, say, not the batter caught out. Nil when the play has no throw or nobody was going there
    /// (no Out or Safe to call). The same on every phone: it reads only the settled play.
    public static func throwCall(_ hit: HitRecord, run: RunPlay?) -> ThrowCall? {
        guard let base = hit.throwTo, (1...4).contains(base), hit.runners.count == 4 else { return nil }
        guard let run, run.raced else {
            let fate = hit.runners[base - 1]
            guard fate == 0 || fate == base else { return nil }
            return (base, base - 1, fate == 0)
        }
        guard let clock = racedThrowClock(hit), let release = clock.release else { return nil }
        let going = runTrace(run, clock: clock, at: release)
            .filter { !$0.out && ($0.target == base || $0.passes(base)) && hit.runners.indices.contains($0.start) }
        if let beaten = going.first(where: { $0.moving && hit.runners[$0.start] == 0 }) {
            return (base, beaten.start, true)
        }
        // Safe only for a runner the throw raced: one still going there, or one who got there from another bag
        // before the release. A runner standing on the bag they began on (holding on third while the runner from
        // second tags up for it) was never in it.
        if let made = going.first(where: { ($0.moving || $0.start != base) && hit.runners[$0.start] == base }) {
            return (base, made.start, false)
        }
        return nil
    }

    /// The words for `throwCall`: "Out at second", "Safe at home".
    public static func throwCallText(_ hit: HitRecord, run: RunPlay?) -> String? {
        throwCallText(throwCall(hit, run: run))
    }

    /// The words for a call already worked out (`BaseballClient.throwCall(for:run:)`).
    public static func throwCallText(_ call: ThrowCall?) -> String? {
        guard let call else { return nil }
        return "\(call.out ? "Out" : "Safe") at \(baseName(call.base))"
    }
}

// MARK: - Drawing the runners

extension Baseball {
    /// Where every runner is drawn at play-clock `time` on a phone, or nil when the old drawing applies (base
    /// running off, no running play, or a play nobody changed that is already on the board: it is drawn as ever).
    /// An open play (a chance in the air, a throw being picked) and a raced one are drawn from `runTrace`, on the
    /// race clock (standing still while a throw is picked); a runner the throw beat stops where the ball reached
    /// the bag. `extra`: this phone's own calls the host hasn't shown back yet.
    public static func runnerSpots(_ view: PublicView, extra: [RunCall] = [], at time: Double) -> [RunnerSpot]? {
        guard view.phase == .play, let run = view.run else { return nil }
        let raced = run.raced || !extra.isEmpty
        if let hit = view.hit {
            if hit.relay != nil { return settledRunners(run, hit: hit, at: time) }
            guard raced else { return nil }
            return runTrace(run, extra: extra, at: time)
        }
        var clock = RunClock()
        if view.throwChoice != nil, let chance = view.chance { clock.release = chance.time + throwRelease }
        return runTrace(run, extra: extra, clock: clock, at: clock.race(time))
    }

    /// The runners of a settled raced play: walked on the race clock of its throw, the ones the throw put out
    /// stopping (out) when the ball beat them there.
    static func settledRunners(_ run: RunPlay, hit: HitRecord, at time: Double) -> [RunnerSpot] {
        var clock = RunClock()
        var outAt: [Double?] = [nil, nil, nil, nil]
        if let base = hit.throwTo, let thrown = hit.throwAt, let chance = hit.chance {
            clock = racedThrowClock(hit) ?? RunClock(release: chance.time + throwRelease, thrown: thrown)
            let arrive = thrown + throwFlight(from: chance.point, to: base)
            for start in 0...3 where hit.runners.indices.contains(start) && hit.runners[start] == 0 {
                // The batter on a double play: out as the drawn relay reaches first (`throwTimeline`).
                outAt[start] = start == 0 && hit.relaysToFirst ? throwTimeline(hit)?.relayArrive ?? arrive : arrive
            }
        }
        var spots = runTrace(run, clock: clock, at: clock.race(time))
        for i in spots.indices {
            let start = spots[i].start
            if let at = outAt[start], time >= at, !(start == 0 && run.caught) { spots[i].out = true }
            // Where the play put them, once they get there (the race can't disagree, but a phone that drew a
            // call the host dropped settles on the host's word).
            if hit.runners.indices.contains(start), hit.runners[start] >= 1, !spots[i].moving,
               spots[i].target != hit.runners[start] {
                spots[i].target = hit.runners[start]
            }
        }
        return spots
    }
}
