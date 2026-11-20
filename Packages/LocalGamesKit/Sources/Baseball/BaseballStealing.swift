import Foundation
import GameCore
import RealtimeKit
import AppUI

// MARK: - Stealing (behind its own gate, off in App Store builds)

/// **Stealing**: while the pitch is on its way, the player running the runners (`chooseRunBy`) may pick runners on
/// the diamond and tap Go: they run for the next base (`Steal`). Only when that player isn't the batter (a side of
/// two: the one waiting their turn), so nobody has to bat and run at once.
///
/// - The ball is hit: the stealers are already on their way (`RunPlay.steal`, `RunPlay.jump`), and the play is
///   decided by races (on a fly that is caught they are off the bag and head back).
/// - A foul: everyone goes back.
/// - Any other pitch (a ball, a strike, a walk, a strikeout): the catcher has it at the plate and throws to the
///   lead stealer's base (`stealThrowRelease` after it arrives, at `throwSpeed`); that runner is out if the ball
///   gets there first (a tie, within `runnerTie`, goes to the runner), and everyone else makes it. A strikeout for
///   the third out ends it before the throw. Then the call goes on as ever (a walk forces from where the runners
///   now stand).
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
    public static let baseStealingInAppStoreBuilds = false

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

    /// Seconds from the ball reaching the catcher's mitt to it leaving the hand on a steal.
    public static let stealThrowRelease = 0.35

    /// A steal: the runners who went (`runners`, bits 1...3 by base), on which pitch and when (pitch-clock seconds),
    /// and once it is decided, where each ended (`ends`, as `HitRecord.runners`: -1 nobody, 0 out, 1...3 a base, 4
    /// home) and when the ball reached the base (`outAt`, pitch clock).
    public struct Steal: Codable, Sendable, Hashable {
        public var pitch: Int
        public var runners: Int
        public var time: Double
        public var ends: [Int]?
        public var outAt: Double?
        enum CodingKeys: String, CodingKey { case pitch = "n", runners = "r", time = "t", ends = "e", outAt = "oa" }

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
        state.steal = Steal(pitch: pitch.number, runners: going, time: round(min(call.time, phaseElapsed(state)), 3))
        return []
    }

    /// Where a stealing runner from `base` is on the base path at pitch-clock second `time` (and whether they are
    /// out by then).
    public static func stealSpot(_ steal: Steal, base: Int, at time: Double) -> (s: Double, out: Bool) {
        let from = Double(base) + leadOff(base: base)
        if let ends = steal.ends, ends.indices.contains(base), ends[base] == 0, let at = steal.outAt, time >= at {
            return (min(Double(base + 1), from + (at - steal.time) * runnerSpeed), true)
        }
        return (min(Double(base + 1), from + max(0, time - steal.time) * runnerSpeed), false)
    }

    /// The race on a pitch nobody put in play: where every stealer ends, and when the ball reached the base. A
    /// strikeout for the third out (`strikeout`) leaves the board as it was.
    static func stealRace(_ steal: Steal, pitch: PitchRecord, bases: Int, outs: Int, strikeout: Bool)
        -> (ends: [Int], outAt: Double?) {
        var ends = [-1, -1, -1, -1]
        guard !(strikeout && outs + 1 >= outsPerHalf) else {
            for base in 1...3 where steal.has(base) { ends[base] = base }
            return (ends, nil)
        }
        for base in 1...3 where steal.has(base) { ends[base] = base + 1 }
        guard let lead = (1...3).last(where: { steal.has($0) }) else { return (ends, nil) }
        let target = lead + 1
        let ballAt = pitch.plateTime + stealThrowRelease + throwFlight(from: fielderHomes[1], to: target % 4)
        let from = Double(lead) + leadOff(base: lead)
        let arrive = steal.time + (Double(target) - from) / runnerSpeed
        if arrive > ballAt + runnerTie { ends[lead] = 0 }
        return (ends, round(ballAt, 3))
    }

    /// The pitch is over without the ball in play: a foul sends the stealers back; anything else is the catcher's
    /// throw (`stealRace`), put on the board before the call.
    static func settleSteal(_ state: inout State, foul: Bool, strikeout: Bool) -> [GameEffect] {
        guard var steal = state.steal, let pitch = state.pitch, steal.ends == nil else { return [] }
        if foul {
            state.steal = nil
            return []
        }
        let race = stealRace(steal, pitch: pitch, bases: state.bases, outs: state.outs, strikeout: strikeout)
        steal.ends = race.ends
        steal.outAt = race.outAt
        state.steal = steal
        var bases = state.bases
        var runs = 0
        for base in 1...3 where steal.has(base) {
            bases &= ~(1 << (base - 1))
        }
        for base in 1...3 where steal.has(base) {
            switch race.ends[base] {
            case 0: state.outs += 1
            case 4: runs += 1
            case let end where (1...3).contains(end): bases |= 1 << (end - 1)
            default: break
            }
        }
        state.bases = bases
        var effects: [GameEffect] = []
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

    /// The ball is in play with stealers running: they start the play already on their way, and the play is
    /// decided by races from the start.
    static func stealIntoPlay(_ state: inout State, swing: Swing) -> [GameEffect] {
        guard let steal = state.steal, var run = state.run else { return [] }
        run.steal = steal.runners
        run.jump = round(max(0, swing.time - steal.time), 3)
        run.calls = run.calls ?? []
        state.run = run
        state.steal = nil
        if state.chance == nil, state.hit != nil, state.runBoard != nil { return reopenRun(&state) }
        return []
    }
}

// MARK: - Drawing the catcher's throw

extension Baseball {
    /// The catcher's throw on a steal, the same on every phone, from the pitch and the steal alone: the pitch into
    /// the mitt at the plate (`caught`), the catcher popping up out of the crouch (`popUp`) with the ball into the
    /// throwing hand (`release`, `stealThrowRelease` after the catch), the throw on an arc from the catcher's spot
    /// into the glove of the fielder covering the bag (`coverer`), and the tag there as the ball arrives
    /// (`arrive`: when the race says it gets there, `Steal.outAt` once it is decided). The lead stealer (`runner`,
    /// by the base they left) is the one it is thrown at; `out` once decided (nil before).
    public struct StealThrow: Sendable, Hashable {
        public var runner: Int
        public var base: Int
        public var caught: Double
        public var popUp: Double
        public var release: Double
        public var arrive: Double
        public var coverer: Int
        public var out: Bool?
        /// Where the catcher throws from, and the bag it goes to.
        public var from: Vec2 { Baseball.fielderHomes[1] }
        public var bag: Vec2 { Baseball.basePosition(base % 4) }
    }

    /// The beat after the ball reaches the plate before the catcher is up out of the crouch with it.
    public static let stealPopUp = 0.2

    /// The throw on a steal (nil: nobody is stealing, or it was settled with no throw: strike three for the third
    /// out). It is known as soon as the runners go, so the fielder covering can set off then.
    public static func stealThrow(_ steal: Steal, pitch: PitchRecord) -> StealThrow? {
        guard let lead = (1...3).last(where: { steal.has($0) }) else { return nil }
        let base = lead + 1
        let release = pitch.plateTime + stealThrowRelease
        var arrive = release + throwFlight(from: fielderHomes[1], to: base % 4)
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
        if time < t.release {
            let k = Easing.easeOut(Easing.clamp01((time - t.popUp) / max(t.release - t.popUp, 0.01)))
            return (t.from, throwHeight, 1 - k)
        }
        if time < t.arrive {
            let (p, h) = arc(from: t.from, throwHeight, to: t.bag, flight: t.arrive - t.release,
                             elapsed: time - t.release)
            return (p, h, 0)
        }
        return (t.bag, gloveHeight, 0)
    }

    /// Whether the catcher is up out of the crouch (drawn as a fielder, throwing) at pitch-clock `time`.
    public static func stealCatcherUp(_ t: StealThrow, at time: Double) -> Bool { time >= t.popUp }

    /// Where fielder `index` stands at pitch-clock `time` on a steal (nil: as ever): the fielder covering the bag
    /// sets off from their spot as the runner goes (`Steal.time`) and is on the bag, glove out, a beat before the
    /// ball gets there.
    public static func stealFielderSpot(_ index: Int, steal: Steal, throw t: StealThrow, at time: Double) -> Vec2? {
        guard index == t.coverer else { return nil }
        let start = fielderHomes[index]
        let end = coverSpot(t.base)
        let leave = min(steal.time, t.arrive - 0.6)
        let u = Easing.clamp01((time - leave) / max(t.arrive - 0.15 - leave, 0.1))
        return Vec2.lerp(start, end, u * u * (3 - 2 * u))
    }

    /// How far into a slide a stealer from `base` is at pitch-clock `time` (0 running ... 1 down on the bag), and
    /// back up once they've been on it a moment. A runner the ball beat is tagged standing up: no slide.
    public static func stealSlide(_ steal: Steal, base: Int, at time: Double) -> Double {
        guard steal.has(base) else { return 0 }
        let spot = stealSpot(steal, base: base, at: time)
        guard !spot.out, steal.ends?[base] != 0 else { return 0 }
        let bag = Double(base + 1)
        let down = Easing.clamp01((spot.s - (bag - stealSlideLength)) / stealSlideLength)
        let from = Double(base) + leadOff(base: base)
        let there = steal.time + (bag - from) / runnerSpeed
        let up = Easing.clamp01((time - there - 0.6) / 0.3)
        return down * (1 - up)
    }

    /// The last stretch of base path a stealer slides (bases), and how far back they lean in it (radians).
    public static let stealSlideLength = 0.25
    public static let stealSlideTilt = 1.0
}
