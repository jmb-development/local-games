import Foundation
import GameCore
import RealtimeKit

// MARK: - Stealing (behind its own gate, off)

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
/// Off in every build (`baseStealing`): the host takes it, but the phones don't draw the catcher's throw yet.
extension Baseball {
    /// The switch for stealing, in every build (tests turn it on per match).
    public static let baseStealing = false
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
