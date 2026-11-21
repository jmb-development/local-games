import Foundation
import GameCore
import RealtimeKit
import AppUI

// MARK: - Stealing (behind its own gate, off in App Store builds)

/// **Stealing**: a steal is a Run at the pitch. While the pitch is on its way, the player running the runners
/// (`chooseRunBy`) may pick runners on the diamond and tap Steal (the Run button, during the pitch): they run for the
/// next base (`Steal`), never before the pitcher lets go (a Go, the steal call, during the wind-up leans them out
/// and they go on the release, `stealStart`). During the pitch only when that player isn't
/// the batter (a side of two: the one waiting their turn), so nobody has to bat and run at once. A batter who runs
/// their own runners (a side of one: the solo player against the computer) calls it before the pitch instead
/// (`stealArmBy`): Steal while the pitcher gets ready, Stay to call it off, and the runners go with the wind-up.
///
/// - The ball is hit: the stealers start the live play already on their way (`stealIntoPlay`), steered like any
///   runner from then on (on a fly that is caught they are off the bag and head back to touch it).
/// - A foul: everyone goes back.
/// - Any other pitch (a ball, a strike, a walk, a strikeout): the catcher has it at the plate and throws to the
///   lead stealer's base (`Steal.release` after it arrives, at `stealThrowSpeed`); that runner is out if the ball
///   gets there first (a tie, within `runnerTie`, goes to the runner), and everyone else makes it. A strikeout for
///   the third out ends it before the throw. On ball four a stealer the walk forces is given the base (no throw at
///   them; an unforced lead stealer still races it). Then the call goes on as ever (a walk forces from where the
///   runners now stand).
///
/// Every phone draws the catcher's throw (`StealThrow`): the catcher pops up and throws, the fielder covering the
/// bag takes it there, and the runner slides in. Computer runners steal by skill (`BaseballBot`).
///
/// Behind its own gate (`baseStealing`), like base running: on in test builds, off in App Store builds until
/// `baseStealingInAppStoreBuilds` is flipped. It needs base running on in the match too (`State.stealOn`).
extension Baseball {
    /// The one switch for shipping stealing in App Store builds. Off: an App Store build's host never offers a
    /// steal (`stealBy` stays nil, nothing new goes on the wire) and turns steal calls away, so the game plays
    /// exactly as before. Xcode (DEBUG) and Labs builds always have it.
    public static let baseStealingInAppStoreBuilds = true

    /// Whether a build offers stealing: every test build, and App Store builds once `baseStealingInAppStoreBuilds`
    /// is on.
    public static func baseStealingOn(testBuild: Bool) -> Bool { testBuild || baseStealingInAppStoreBuilds }

    /// Whether this build offers stealing (`AppModel.isTestBuild` is the build-time Labs flag).
    public static let baseStealing: Bool = baseStealingOverride ?? baseStealingOn(testBuild: AppModel.isTestBuild)

    /// DEBUG builds only: `SPOONBALL_BASE_STEALING=0` (or `1`) in the environment switches the gate for a whole
    /// test run, so the suites can be run both ways.
    static var baseStealingOverride: Bool? {
        #if DEBUG
        guard let flag = ProcessInfo.processInfo.environment["SPOONBALL_BASE_STEALING"] else { return nil }
        return flag != "0"
        #else
        return nil
        #endif
    }

    /// Seconds from the ball reaching the catcher's mitt to it leaving the hand on a steal, on an average throw:
    /// into the mitt, up out of the crouch with it, into the throwing hand and away (never quicker than half a
    /// second, `stealThrowSpread`, so every phone draws the ball in the catcher's hand before the throw).
    public static let stealThrowRelease = 0.6

    // MARK: The race (a choice for the playtest)
    //
    // A stealer can't leave before the pitch is let go (the end of the wind-up, `windup`): a Go during the wind-up
    // leans them out and they go on the release; a Go after it goes at once. Tuned on the pitches computer
    // pitchers really throw (`testAGoodJumpAgainstRealPitching`): a good jump (a Go early in the wind-up) against
    // weak pitching (mostly slow simmers) makes second about 7 times in 10, third about 3 in 10 and home almost
    // never; strong pitching (quick, perfect) still gives up second about 1 in 3. Before this, runners went the
    // instant the Go landed, during the wind-up, and every steal was safe. The levers:

    /// How far off the bag a stealer leans out before going (bases): a quarter of the way, the lead-off at first and
    /// third (`leadOff`); at second they lean out to it from their eighth.
    public static let stealLead = 0.25
    /// A stealer goes from a standing start, up to full stride (`runnerSpeed`) over `2 * stealGetaway` seconds at an
    /// even pace of speeding up, so they reach the base `stealGetaway` later than a runner already in stride would.
    public static let stealGetaway = 0.77
    /// How hard the catcher throws on a steal (field units a second): a snap throw from the crouch, harder than a
    /// fielder's (`throwSpeed`).
    public static let stealThrowSpeed = 65.0
    /// How much the catcher's release varies from steal to steal, either way of `stealThrowRelease` (seconds): rolled
    /// by the host as the runners go (`Steal.release`), the sum of two even rolls, so most throws are near average.
    public static let stealThrowSpread = 0.1
    /// A steal of home: the catcher has the ball at the plate already, so it is only the tag (seconds).
    public static let stealHomeTag = 0.15
    /// How far forward a stealer leans waiting for the release (radians).
    public static let stealLeanTilt = 0.35

    /// A steal: the runners who went (`runners`, bits 1...3 by base), on which pitch and when (pitch-clock seconds),
    /// and once it is decided, where each ended (`ends`, as `HitRecord.runners`: -1 nobody, 0 out, 1...3 a base, 4
    /// home) and when the ball reached the base (`outAt`, pitch clock).
    public struct Steal: Codable, Sendable, Hashable {
        public var pitch: Int
        public var runners: Int
        public var time: Double
        public var ends: [Int]?
        public var outAt: Double?
        /// The catcher's release on this steal, seconds after the catch (`stealThrowRelease` and its spread), rolled
        /// by the host as the runners go so every phone draws the same throw. nil (left out of the message): the
        /// average throw.
        public var release: Double?
        /// The person who throws on this steal for the fielding side (`stealThrowBy`; nil: a computer, whose throw
        /// is rolled), and when they tapped Throw! (pitch clock; nil: not yet, or never: the throw goes by itself).
        public var catcher: PlayerID?
        public var tap: Double?
        enum CodingKeys: String, CodingKey {
            case pitch = "n", runners = "r", time = "t", ends = "e", outAt = "oa", release = "rl", catcher = "cb"
            case tap = "tp"
        }

        public func has(_ base: Int) -> Bool { (1...3).contains(base) && runners & (1 << base) != 0 }
    }

    /// Who may steal on this pitch: the player running the runners, when they aren't the batter and someone is on
    /// base (nil: nobody).
    static func stealBy(_ state: State) -> PlayerID? {
        guard state.runOn, state.stealOn, state.bases != 0, let by = chooseRunBy(state), by != state.batter else {
            return nil
        }
        return by
    }

    /// The runners of `mask` (bits 1...3) who can go: a runner can only run to a base that is empty or whose
    /// runner is going too (the lead runner first).
    static func stealable(_ mask: Int, bases: Int) -> Int {
        var going = 0
        for base in stride(from: 3, through: 1, by: -1) where mask & (1 << base) != 0 && bases & (1 << (base - 1)) != 0 {
            let ahead = base + 1
            if ahead == 4 || bases & (1 << (ahead - 1)) == 0 || going & (1 << ahead) != 0 { going |= 1 << base }
        }
        return going
    }

    /// A Go while the pitch is on its way: a steal, if it is that player's to make (one per pitch; a later or an
    /// impossible one is dropped).
    static func validateSteal(_ state: State, _ call: RunCall, from player: PlayerID) throws -> PitchRecord {
        guard state.runOn, state.stealOn else { throw GameError("There's no stealing in this game") }
        guard let pitch = state.pitch, call.pitch == pitch.number else { throw GameError("That pitch is already over") }
        guard stealBy(state) == player else { throw GameError("You're not running the runners") }
        let elapsed = phaseElapsed(state)
        guard call.go, call.time.isFinite, call.time >= 0, call.time <= elapsed + timingTolerance,
              elapsed - call.time <= maxSwingLag, (1...RunCall.all).contains(call.runners),
              (1...maxChaseSeq).contains(call.seq) else {
            throw GameError("That steal didn't make sense")
        }
        return pitch
    }

    static func applySteal(_ state: inout State, _ call: RunCall, pitch: PitchRecord) -> [GameEffect] {
        guard state.steal == nil, call.time < pitch.plateTime else { return [] }
        let going = stealable(call.runners, bases: state.bases)
        guard going != 0 else { return [] }
        startSteal(&state, runners: going, pitch: pitch.number, at: round(min(call.time, phaseElapsed(state)), 3))
        return []
    }

    /// The runners of `runners` go on pitch `pitch` at pitch-clock second `time`: the catcher's release rolled now
    /// (`Steal.release`), so every phone draws the same throw.
    static func startSteal(_ state: inout State, runners: Int, pitch: Int, at time: Double) {
        var steal = Steal(pitch: pitch, runners: runners, time: time)
        let roll = Double.random(in: 0..<1, using: &state.rng) + Double.random(in: 0..<1, using: &state.rng) - 1
        steal.release = round(stealThrowRelease + stealThrowSpread * roll, 3)
        steal.catcher = stealThrowBy(state)
        state.steal = steal
    }

    // MARK: Defending a steal (the fielding side's one tap)
    //
    // A steal used to be thrown on by the host with no say from the fielding side. Now, when a person fields, it is
    // one clear beat: the view says a steal is on (`Steal.catcher` is me: "Stealing!" up top), one tap on Throw!
    // throws down, its release timed like a short ring from the catch (`stealTapRelease`: a tap right as the ball
    // reaches the mitt is the quickest throw there is, one well off it slower than the computer's average), and with
    // no tap the throw goes by itself as before (the rolled `Steal.release`).

    /// The best moment to tap, after the pitch reaches the mitt (pitch clock), and how far either side of it is
    /// still the best throw.
    public static let stealTapIdeal = 0.05
    public static let stealTapPerfect = 0.06
    /// How early before the catch a tap counts (pitch clock seconds before `plateTime`).
    public static let stealTapEarliest = 0.35
    /// The quickest release (seconds after the catch), how much each second off the best moment adds, and the
    /// slowest (a tap well off: still a throw).
    public static let stealTapBest = 0.45
    public static let stealTapSlope = 0.9
    public static let stealTapWorst = 0.85

    /// A steal's race as it was first decided (host only): the bases and outs before it, the pitch's ending, and
    /// the pitch clock it was decided at (the call's clock starts there).
    public struct StealSettled: Codable, Sendable, Hashable {
        public var bases: Int
        public var outs: Int
        public var strikeout: Bool
        public var walk: Bool
        public var clock: Double
    }

    /// The catcher's release for a tap `off` seconds from the best moment (`stealTapIdeal` after the catch).
    public static func stealTapRelease(off: Double) -> Double {
        min(stealTapWorst, stealTapBest + max(0, abs(off) - stealTapPerfect) * stealTapSlope)
    }

    /// The person who throws on a steal for the fielding side: whoever runs its fielders (`fieldBy`), else its
    /// pitcher, if a person. Nil: a computer throws (rolled).
    static func stealThrowBy(_ state: State) -> PlayerID? {
        guard state.teams.indices.contains(1 - state.half) else { return nil }
        let side = state.teams[1 - state.half]
        return [state.fieldBy, state.pitcher].compactMap { $0 }.first {
            side.contains($0) && !state.bots.contains($0) && !state.left.contains($0)
        }
    }

    /// The pitch clock on the host now: the pitch's own phase, or after its call (`stealCallClock`).
    static func stealPitchClock(_ state: State) -> Double? {
        if state.phase == .pitch { return phaseElapsed(state) }
        guard state.phase == .play, let at = state.stealCallClock else { return nil }
        return at + phaseElapsed(state)
    }

    /// Whether `attempt` (a `.throwTo` from `player`) is the throw down on a steal rather than a fielder's throw.
    static func isStealThrow(_ state: State, _ attempt: ThrowAttempt, from player: PlayerID) -> Bool {
        guard let steal = state.steal, steal.catcher == player, attempt.pitch == steal.pitch,
              state.chance == nil, state.throwChoice == nil, state.hit == nil else { return false }
        return state.phase == .pitch || state.phase == .play
    }

    /// The throw down on a steal (`isStealThrow`): its release from the tap's moment (`stealTapRelease`), never
    /// before the tap reached the host, and only while the rolled throw hasn't gone yet (then it is too late, and the
    /// throw is as it went). Made before the race is decided, it is the race's release; made just after (the call on
    /// a swing and a miss can come first), the race is run again and the board put right (never on ball four, whose
    /// forces were made from where the stealers ended).
    static func applyStealThrow(_ state: inout State, _ attempt: ThrowAttempt) -> [GameEffect] {
        guard var steal = state.steal, steal.tap == nil, let pitch = state.pitch,
              let now = stealPitchClock(state), attempt.time.isFinite else { return [] }
        let auto = pitch.plateTime + stealRelease(steal)
        let t = min(attempt.time, now)
        guard t >= pitch.plateTime - stealTapEarliest, now < auto else { return [] }
        let release = max(stealTapRelease(off: t - pitch.plateTime - stealTapIdeal), now - pitch.plateTime)
        steal.tap = round(t, 3)
        steal.release = round(release, 3)
        guard let ends = steal.ends, let settled = state.stealSettled else {
            state.steal = steal
            return []
        }
        // Decided already (a whiff's call came first): the race again with this release.
        guard !settled.walk, let lead = (1...3).last(where: { steal.has($0) }) else { return [] }
        var plan = steal
        plan.ends = nil
        let race = stealRace(plan, pitch: pitch, bases: settled.bases, outs: settled.outs, strikeout: settled.strikeout)
        steal.ends = race.ends
        steal.outAt = race.outAt
        state.steal = steal
        let was = ends[lead], now2 = race.ends[lead]
        guard was != now2 else {
            holdForStealThrow(&state, pitchClock: settled.clock)
            return []
        }
        let bag = lead + 1
        var effects: [GameEffect] = []
        if was == 0 {
            state.outs -= 1
            if bag == 4 { effects += score(&state, 1, battedIn: false) } else { state.bases |= 1 << (bag - 1) }
        } else {
            state.outs += 1
            if bag == 4 {
                state.runs[state.half] -= 1
                state.halfRuns -= 1
            } else {
                state.bases &= ~(1 << (bag - 1))
            }
            effects.append(.haptic(.success, players: state.teams[1 - state.half]))
        }
        holdForStealThrow(&state, pitchClock: settled.clock)
        return effects
    }

    // MARK: Stealing when I bat too

    /// Who may call a steal before the pitch (`.aim`, while the pitcher gets ready): a batter who runs their own
    /// runners (a side of one, the solo player against the computer), who can't tap Steal during the pitch with
    /// both thumbs on the swing. A person only (a computer batter's runners steal as ever, never), and only with
    /// someone on base. Nil: nobody.
    static func stealArmBy(_ state: State) -> PlayerID? {
        guard state.phase == .aim, state.runOn, state.stealOn, state.bases != 0, !state.finished,
              let batter = state.batter, chooseRunBy(state) == batter, !state.bots.contains(batter) else { return nil }
        return batter
    }

    /// A Steal (`go`) or a Stay before the pitch, for the coming pitch (`call.pitch`, one more than the last).
    static func validateStealArm(_ state: State, _ call: RunCall, from player: PlayerID) throws {
        guard state.runOn, state.stealOn else { throw GameError("There's no stealing in this game") }
        guard stealArmBy(state) == player else { throw GameError("You're not running the runners") }
        guard call.pitch == state.pitchNumber + 1, (1...RunCall.all).contains(call.runners),
              (1...maxChaseSeq).contains(call.seq) else {
            throw GameError("That steal didn't make sense")
        }
    }

    /// Steal sends every runner it picks who can go (`stealable`) on the coming pitch; Stay calls it off.
    static func applyStealArm(_ state: inout State, _ call: RunCall) -> [GameEffect] {
        guard call.go else {
            state.stealArm = nil
            return []
        }
        let going = stealable(call.runners & ~1, bases: state.bases)
        guard going != 0 else { return [] }
        state.stealArm = Steal(pitch: call.pitch, runners: going, time: 0)
        return []
    }

    /// The pitch is on its way (`throwPitch`, the pitch numbered): a steal called before it goes at the wind-up's
    /// first instant (they lean, and go as the pitcher lets go: the best jump there is, as a Go that early during
    /// the pitch would be). One called for another pitch (the pitch was started over) is dropped.
    static func armedSteal(_ state: inout State) {
        defer { state.stealArm = nil }
        guard let arm = state.stealArm, arm.pitch == state.pitchNumber, stealArmBy(state) != nil else { return }
        let going = stealable(arm.runners, bases: state.bases)
        guard going != 0 else { return }
        startSteal(&state, runners: going, pitch: arm.pitch, at: 0)
    }

    /// When the stealers go (pitch clock): on the release if the Go came during the wind-up, else at the Go.
    public static func stealStart(_ steal: Steal) -> Double { max(steal.time, windup) }

    /// The spot a stealer from `base` goes from: leaned out to `stealLead` (never back from their lead-off).
    public static func stealFrom(base: Int) -> Double { Double(base) + max(leadOff(base: base), stealLead) }

    /// How far (bases) stealers have run from their lean by pitch-clock `time`: nothing before they go, then a
    /// standing start up to full stride over `2 * stealGetaway`.
    public static func stealRunDistance(_ steal: Steal, at time: Double) -> Double {
        let run = max(0, time - stealStart(steal))
        let ramp = 2 * stealGetaway
        return run < ramp ? runnerSpeed * run * run / (2 * ramp) : runnerSpeed * (run - stealGetaway)
    }

    /// When a stealer from `base` reaches the next base if nobody stops them (pitch clock).
    public static func stealArrive(_ steal: Steal, base: Int) -> Double {
        stealStart(steal) + stealGetaway + (Double(base + 1) - stealFrom(base: base)) / runnerSpeed
    }

    /// The catcher's release on `steal`, seconds after the catch.
    public static func stealRelease(_ steal: Steal) -> Double { steal.release ?? stealThrowRelease }

    /// The catcher's throw to `base` on a steal (seconds; home is only the tag, `stealHomeTag`).
    public static func stealThrowFlight(to base: Int) -> Double {
        base % 4 == 0 ? stealHomeTag : (basePosition(base) - fielderHomes[1]).length / stealThrowSpeed
    }

    /// The least wait for the release a stealer leans out in standing (seconds). With less (a Go late in the
    /// wind-up, or after the release) the lean-out is blended into their first strides instead
    /// (`stealLeanOut`), so they never jump forward.
    public static let stealLeanWait = 0.5

    /// How far through leaning out from the lead-off to `stealFrom` stealers are at pitch-clock `time` (0 ... 1):
    /// eased in and out over the wait for the release when there is time for it (`stealLeanWait`), else over their
    /// first strides (`2 * stealGetaway`), slowing as they speed up so lean and run together are never quicker than
    /// full stride.
    public static func stealLeanOut(_ steal: Steal, at time: Double) -> Double {
        let wait = stealStart(steal) - steal.time
        let u = Easing.clamp01((time - steal.time) / (wait >= stealLeanWait ? wait : 2 * stealGetaway))
        // The integral of 12 u (1 - u)^2: no faster than (1 - u) * full stride's worth over the strides.
        return u * u * (6 - 8 * u + 3 * u * u)
    }

    /// Where a stealing runner from `base` is on the base path at pitch-clock second `time` (and whether they are
    /// out by then): at their lead-off until the Go, leaning out to `stealLead` (`stealLeanOut`), and running from
    /// a standing start once they go (on the release, or at once after it).
    public static func stealSpot(_ steal: Steal, base: Int, at time: Double) -> (s: Double, out: Bool) {
        let lead = Double(base) + leadOff(base: base)
        func spot(_ t: Double) -> Double {
            let lean = (stealFrom(base: base) - lead) * stealLeanOut(steal, at: t)
            return min(Double(base + 1), lead + lean + stealRunDistance(steal, at: t))
        }
        if let ends = steal.ends, ends.indices.contains(base), ends[base] == 0, let at = steal.outAt, time >= at {
            return (spot(at), true)
        }
        return (spot(time), false)
    }

    /// How far forward a stealer from `base` leans at pitch-clock `time` (0 upright ... 1 fully): over as the Go
    /// lands, held until they go on the release, and up again as they get into stride. Upright once out.
    public static func stealLean(_ steal: Steal, base: Int, at time: Double) -> Double {
        guard steal.has(base), time >= steal.time else { return 0 }
        if let ends = steal.ends, ends.indices.contains(base), ends[base] == 0, let at = steal.outAt, time >= at {
            return 0
        }
        let start = stealStart(steal)
        let over = Easing.easeOut(Easing.clamp01((time - steal.time) / 0.15))
        if time < start { return over }
        return over * (1 - Easing.clamp01((time - start) / (2 * stealGetaway)))
    }

    /// Whether stealers called on `steal` are still waiting for the release at pitch-clock `time`.
    public static func stealWaiting(_ steal: Steal, at time: Double) -> Bool { time < stealStart(steal) }

    /// The race on a pitch nobody put in play: where every stealer ends, and when the ball reached the base. A
    /// strikeout for the third out (`strikeout`) leaves the board as it was. On ball four (`walk`) a stealer the walk
    /// forces (every base behind them taken, `bases`) is given the base with no throw; the catcher throws only at an
    /// unforced lead stealer (nobody, when every stealer is forced).
    static func stealRace(_ steal: Steal, pitch: PitchRecord, bases: Int, outs: Int, strikeout: Bool,
                          walk: Bool = false) -> (ends: [Int], outAt: Double?) {
        var ends = [-1, -1, -1, -1]
        guard !(strikeout && outs + 1 >= outsPerHalf) else {
            for base in 1...3 where steal.has(base) { ends[base] = base }
            return (ends, nil)
        }
        for base in 1...3 where steal.has(base) { ends[base] = base + 1 }
        guard let lead = (1...3).last(where: { steal.has($0) }) else { return (ends, nil) }
        // (If the lead stealer is forced, so is everyone behind them: then nobody is thrown at.)
        if walk, stealForced(lead, bases: bases) { return (ends, nil) }
        let target = lead + 1
        // Decided on the time as it goes on the wire (`Steal.outAt`), so a phone working it out again agrees.
        let ballAt = round(pitch.plateTime + stealRelease(steal) + stealThrowFlight(to: target), 3)
        if stealArrive(steal, base: lead) > ballAt + runnerTie { ends[lead] = 0 }
        return (ends, ballAt)
    }

    /// Whether a walk forces the runner on `base`: every base behind them is taken (`bases`).
    static func stealForced(_ base: Int, bases: Int) -> Bool {
        (1..<base).allSatisfy { bases & (1 << ($0 - 1)) != 0 }
    }

    /// The pitch is over without the ball in play: a foul sends the stealers back; anything else is the catcher's
    /// throw (`stealRace`; on ball four, `walk`, only at a stealer the walk doesn't force), put on the board before
    /// the call. A run the walk forces home (the bases loaded) is batted in, as it is with nobody stealing; a steal
    /// of home is not.
    static func settleSteal(_ state: inout State, foul: Bool, strikeout: Bool, walk: Bool = false) -> [GameEffect] {
        guard var steal = state.steal, let pitch = state.pitch, steal.ends == nil else { return [] }
        if foul {
            state.steal = nil
            return []
        }
        let race = stealRace(steal, pitch: pitch, bases: state.bases, outs: state.outs, strikeout: strikeout,
                             walk: walk)
        // Kept for a throw-down tap that lands just after (`applyStealThrow`); the call's clock starts here.
        let clock = phaseElapsed(state)
        state.stealSettled = StealSettled(bases: state.bases, outs: state.outs, strikeout: strikeout, walk: walk,
                                          clock: clock)
        state.stealCallClock = clock
        steal.ends = race.ends
        steal.outAt = race.outAt
        state.steal = steal
        var bases = state.bases
        // Runs stolen, and runs the walk forced home (the runner from third with the bases loaded: batted in, as
        // they would be without the steal).
        var runs = 0, forcedRuns = 0
        for base in 1...3 where steal.has(base) {
            bases &= ~(1 << (base - 1))
        }
        for base in 1...3 where steal.has(base) {
            switch race.ends[base] {
            case 0: state.outs += 1
            case 4:
                if walk, stealForced(base, bases: state.bases) { forcedRuns += 1 } else { runs += 1 }
            case let end where (1...3).contains(end): bases |= 1 << (end - 1)
            default: break
            }
        }
        state.bases = bases
        var effects: [GameEffect] = []
        if forcedRuns > 0, state.outs < outsPerHalf { effects += score(&state, forcedRuns, battedIn: true) }
        if runs > 0, state.outs < outsPerHalf { effects += score(&state, runs, battedIn: false) }
        if race.ends.contains(0) { effects.append(.haptic(.success, players: state.teams[1 - state.half])) }
        return effects
    }

    /// Seconds the call stays up after the catcher's throw reaches the bag, for the tag (or the slide) to be seen.
    static let stealTagSeconds = 0.8

    /// Keeps the call on a pitch with a throw up until the throw is at the bag and `stealTagSeconds` after, so every
    /// phone draws it through. `pitchClock`: the pitch clock when the call began (the play clock's zero).
    static func holdForStealThrow(_ state: inout State, pitchClock: Double) {
        guard let outAt = state.steal?.outAt, state.phase == .play else { return }
        let need = outAt + stealTagSeconds - pitchClock
        state.phaseSteps = max(state.phaseSteps, Int((need * stepRate).rounded(.up)))
    }

    /// The ball is in play with stealers running: a steal is a Run at the pitch, so they start the live play
    /// already on their way to the next base, from where they were drawn as the spoon met the ball (on a fly that
    /// is caught they are off the bag, and head back to it). A ball in play with no running play (a home run:
    /// everyone scores) ends the steal there all the same, so no phone draws a throw for it (the catcher stays
    /// down, and the cover carries on into the play from where it was, `BaseballClient.stealCoverOffset`).
    static func stealIntoPlay(_ state: inout State, swing: Swing) -> [GameEffect] {
        guard let steal = state.steal else { return [] }
        guard var run = state.run else {
            state.steal = nil
            return []
        }
        run.steal = steal.runners
        for base in 1...3 where steal.has(base) {
            guard let i = run.index(base) else { continue }
            let spot = stealSpot(steal, base: base, at: swing.time)
            run.runners[i] = LiveRunner(start: base, s: min(Double(base) + 0.95, spot.s), target: base + 1,
                                        touched: base)
        }
        state.run = run
        state.steal = nil
        return []
    }
}

// MARK: - Drawing the catcher's throw

extension Baseball {
    /// The catcher's throw on a steal, the same on every phone, from the pitch and the steal alone: the pitch into
    /// the mitt at the plate (`caught`), the catcher popping up out of the crouch (`popUp`) with the ball into its
    /// hands, the throw (`release`, `stealThrowRelease` after the catch) on an arc from where the catcher is drawn
    /// (`stealHand`) into the glove of the fielder covering the bag (`coverer`), and the tag there as the ball
    /// arrives (`arrive`: when the race says it gets there, `Steal.outAt` once it is decided). The lead stealer
    /// (`runner`, by the base they left) is the one it is thrown at; `out` once decided (nil before). A steal of
    /// home is the catcher's own tag: it takes the pitch crouched, pops up and reaches to the plate.
    public struct StealThrow: Sendable, Hashable {
        public var runner: Int
        public var base: Int
        public var caught: Double
        public var popUp: Double
        public var release: Double
        public var arrive: Double
        public var coverer: Int
        public var out: Bool?
        /// Where the catcher throws from in the race (its spot, `fielderHomes[1]`), and the bag it goes to. The
        /// throw is drawn from where the catcher is drawn instead (`stealHand`).
        public var from: Vec2 { Baseball.fielderHomes[1] }
        public var bag: Vec2 { Baseball.basePosition(base % 4) }
    }

    /// The beat after the ball reaches the plate before the catcher is up out of the crouch with it.
    public static let stealPopUp = 0.2
    /// How long the ball takes from the mitt into the popped-up catcher's hands (it is held there until the
    /// release, which is always a while later, `stealThrowRelease`).
    public static let stealToHand = 0.15

    /// Where the steal's throw is drawn from: the popped-up catcher's hands (`SpoonBallFigure.catcherThrowSpot`),
    /// as a field point and a height the way a ball in play is drawn (`SpoonBallFraming.drawnHeight`, the tomato's
    /// middle in the hands). Near the plate at every size of the people, since the crouch is drawn there
    /// (`SpoonBallFraming.catcherSpot`), not at the rules' spot 5.5 behind it.
    public static var stealHand: (position: Vec2, height: Double) {
        let w = SpoonBallFigure.catcherThrowSpot
        let up = (w.y - SpoonBallFraming.boardTop - SpoonBallFraming.ballRadius) / SpoonBallFraming.flightHeightScale
        return (Vec2(Double(w.x), -Double(w.z)), Double(up))
    }

    /// The throw on a steal (nil: nobody is stealing, or it was settled with no throw: strike three for the third
    /// out). It is known as soon as the runners go, so the fielder covering can set off then.
    public static func stealThrow(_ steal: Steal, pitch: PitchRecord) -> StealThrow? {
        guard let lead = (1...3).last(where: { steal.has($0) }) else { return nil }
        let base = lead + 1
        let release = pitch.plateTime + stealRelease(steal)
        var arrive = release + stealThrowFlight(to: base)
        if steal.ends != nil {
            guard let at = steal.outAt else { return nil }
            arrive = at
        }
        return StealThrow(runner: lead, base: base, caught: pitch.plateTime,
                          popUp: min(pitch.plateTime + stealPopUp, release), release: release, arrive: arrive,
                          coverer: coverer(of: base, fielder: 1), out: steal.ends.map { $0[lead] == 0 })
    }

    /// The ball on a steal's throw at pitch-clock second `time`: nil until the catcher pops up (the pitch is still
    /// drawn going into the mitt); then the field point and height, and how much of the drawn pitch's spot in the
    /// mitt is still in it (`mitt`: 1 at the pop-up, 0 once it is in the throwing hand), on the arc to the bag, and
    /// held in the glove there.
    public static func stealBall(_ t: StealThrow, at time: Double) -> (position: Vec2, height: Double, mitt: Double)? {
        guard time >= t.popUp else { return nil }
        let hand = stealHand
        if time < t.release {
            let k = Easing.easeOut(Easing.clamp01((time - t.popUp) / max(min(stealToHand, t.release - t.popUp), 0.01)))
            return (hand.position, hand.height, 1 - k)
        }
        if time < t.arrive {
            let (p, h) = arc(from: hand.position, hand.height, to: t.bag, flight: t.arrive - t.release,
                             elapsed: time - t.release)
            return (p, h, 0)
        }
        return (t.bag, gloveHeight, 0)
    }

    /// Whether the catcher is up out of the crouch (drawn as a fielder, throwing) at pitch-clock `time`.
    public static func stealCatcherUp(_ t: StealThrow, at time: Double) -> Bool { time >= t.popUp }

    /// Where fielder `index` stands at pitch-clock `time` on a steal (nil: as ever): the fielder covering the bag
    /// sets off from their spot as the runner goes (`Steal.time`) and is on the bag, glove out, a beat before the
    /// ball gets there. The catcher covering home stays put: it takes the pitch in the crouch and tags from there.
    public static func stealFielderSpot(_ index: Int, steal: Steal, throw t: StealThrow, at time: Double) -> Vec2? {
        guard index == t.coverer, index != 1 else { return nil }
        let start = fielderHomes[index]
        let end = coverSpot(t.base)
        let leave = min(stealStart(steal), t.arrive - 0.6)
        let u = Easing.clamp01((time - leave) / max(t.arrive - 0.15 - leave, 0.1))
        return Vec2.lerp(start, end, u * u * (3 - 2 * u))
    }

    /// Where fielder `index` stands at pitch-clock `time` on `steal` (nil: as ever), however it was settled: on its
    /// way to cover and on the bag for the catcher's throw (`stealFielderSpot`); and if it was settled with no throw
    /// (strike three for the third out, or ball four forcing every stealer) the cover walks back to its spot from
    /// wherever it had got to as the pitch reached the plate, instead of jumping back.
    public static func stealCoverSpot(_ index: Int, steal: Steal, pitch: PitchRecord, at time: Double) -> Vec2? {
        if steal.ends == nil || steal.outAt != nil {
            guard let thrown = stealThrow(steal, pitch: pitch) else { return nil }
            return stealFielderSpot(index, steal: steal, throw: thrown, at: time)
        }
        var plan = steal
        plan.ends = nil
        guard let planned = stealThrow(plan, pitch: pitch),
              let from = stealFielderSpot(index, steal: plan, throw: planned, at: min(time, planned.caught)) else {
            return nil
        }
        let u = Easing.clamp01((time - planned.caught - stealPopUp) / stealCoverBack)
        return Vec2.lerp(from, fielderHomes[index], u * u * (3 - 2 * u))
    }

    /// How long a cover takes to walk back to its spot when there was no throw (seconds).
    public static let stealCoverBack = 0.8

    /// When the ball is hit with stealers going, how far fielder `index` is from where the play has it at play
    /// clock `playTime` (field units; nil: nowhere): the fielder covering the steal was on its way to the bag as the
    /// spoon met the ball (`swingTime`, pitch clock), so it carries on from there and eases onto the play's path over
    /// `stealCoverCarry`, instead of snapping back to its spot.
    public static func stealCoverOffset(_ index: Int, steal: Steal, pitch: PitchRecord, swingTime: Double,
                                        playTime: Double) -> Vec2? {
        guard steal.ends == nil, let thrown = stealThrow(steal, pitch: pitch),
              let there = stealFielderSpot(index, steal: steal, throw: thrown, at: swingTime) else { return nil }
        let u = Easing.clamp01(playTime / stealCoverCarry)
        let left = 1 - u * u * (3 - 2 * u)
        guard left > 0 else { return nil }
        return (there - fielderHomes[index]) * left
    }

    /// How long a fielder who was covering a steal takes to ease onto the play when the ball is hit (seconds).
    public static let stealCoverCarry = 0.6

    /// How far into a slide a stealer from `base` is at pitch-clock `time` (0 running ... 1 down on the bag), and
    /// back up once they've been on it a moment. A runner the ball beat is tagged standing up: no slide.
    public static func stealSlide(_ steal: Steal, base: Int, at time: Double) -> Double {
        guard steal.has(base) else { return 0 }
        let spot = stealSpot(steal, base: base, at: time)
        guard !spot.out, steal.ends?[base] != 0 else { return 0 }
        let bag = Double(base + 1)
        let down = Easing.clamp01((spot.s - (bag - stealSlideLength)) / stealSlideLength)
        let there = stealArrive(steal, base: base)
        let up = Easing.clamp01((time - there - 0.6) / 0.3)
        return down * (1 - up)
    }

    /// The last stretch of base path a stealer slides (bases), and how far back they lean in it (radians).
    public static let stealSlideLength = 0.25
    public static let stealSlideTilt = 1.0
}

// MARK: - Defending a steal on my phone

extension BaseballClient {
    /// A steal is on and its throw down is mine to make (`Baseball.Steal.catcher`): the Throw! button is up, from
    /// the steal until the throw has gone (tapped, or by itself). No ball in play.
    public var stealThrowIsMine: Bool {
        guard let view, let steal = view.steal, steal.catcher == me, steal.pitch == view.pitchNumber,
              view.hit == nil, view.chance == nil, view.phase == .pitch || view.phase == .play else { return false }
        return steal.tap == nil && myStealThrow?.pitch != steal.pitch
    }

    /// Whether a steal is on against my side right now (the runners going, the throw not decided yet): what the
    /// play line's "Stealing!" says, on every phone of the fielding side.
    public var stealIsOn: Bool {
        guard let view, view.phase == .pitch, let steal = view.steal, steal.ends == nil,
              let team = view.team(of: me), team != view.battingTeam else { return false }
        return true
    }

    /// The Throw! ring at `now`: how far through the tap's window it is (0 ... 1), the gold window's span (the best
    /// throws), and whether a tap now counts. Nil when the throw isn't mine (`stealThrowIsMine`).
    public func stealThrowRing(at now: Double) -> (progress: Double, gold: ClosedRange<Double>, live: Bool)? {
        guard stealThrowIsMine, let view, let pitch = view.pitch, let steal = view.steal else { return nil }
        let start = pitch.plateTime - Baseball.stealTapEarliest
        let end = pitch.plateTime + Baseball.stealRelease(steal)
        let span = max(end - start, 0.1)
        let t = pitchTime(at: now)
        let best = pitch.plateTime + Baseball.stealTapIdeal
        let lo = min(max((best - Baseball.stealTapPerfect - start) / span, 0), 1)
        let hi = max(lo, min((best + Baseball.stealTapPerfect - start) / span, 1))
        return (min(max((t - start) / span, 0), 1), lo...hi, t >= start && t < end)
    }

    /// A tap on Throw!: the throw down to send (once a steal), or nil when it isn't mine or doesn't count now.
    public func throwOnSteal(at now: Double) -> Baseball.Action? {
        guard let ring = stealThrowRing(at: now), ring.live, let view, let steal = view.steal,
              let lead = (1...3).last(where: { steal.has($0) }) else { return nil }
        let t = pitchTime(at: now)
        myStealThrow = (steal.pitch, t)
        return .throwTo(Baseball.ThrowAttempt(pitch: steal.pitch, base: lead + 1, time: t))
    }
}
