import Foundation
import GameCore
import RealtimeKit

// MARK: - The throw meter (optional skill check on the throw pad)

/// An optional skill check on the throw (`throwMeter`, off for now): instead of throwing the moment a pad button is
/// touched, the thumb holds it and a needle runs up a ring round the button and back (`throwNeedle`). Let go
/// while it is in the green band (`throwMeterGreen`) for a strong, accurate throw (exactly today's throw). Outside
/// it the throw is slow (it leaves `slowThrowSeconds` later, in the race and on screen), with a small chance,
/// growing with the miss, of going wide (`wideThrowChance`): then nobody is out at that base and the runner thrown
/// at takes one more base (`wideThrowPlay`).
///
/// The phone sends where the needle was (`ThrowAttempt.release`, an optional field left out without the meter, so
/// the message is the same as ever and `wireVersion` stays 3); the host judges it (`judgeThrow`), rolling its own
/// RNG only for a release outside the green, so a match without the meter draws exactly the numbers it always did.
/// Turning it on is the one line below.
extension Baseball {
    /// Whether the throw pad's buttons are held and let go on a meter (true) or throw on the touch (false).
    public static let throwMeter = false

    /// How the meter judged a throw.
    public enum ThrowStrength: String, Codable, Sendable, Hashable {
        /// Let go in the green: a strong, accurate throw (as without the meter).
        case strong
        /// Outside the green: the throw leaves `slowThrowSeconds` later.
        case slow
        /// Outside the green and unlucky: slow, and wide of the bag (nobody out there, the runner takes a base).
        case wide
    }

    /// Seconds for the needle to run from empty to full (then it runs back, and so on, while the thumb holds).
    public static let throwMeterSweep = 0.9
    /// The green band: let go here for a strong throw. Generous, for 6 to 8 year olds (about 0.18 s each way).
    public static let throwMeterGreen: ClosedRange<Double> = 0.7...0.9
    /// How far outside the green a miss counts as a full miss (the wide chance grows up to there).
    public static let throwMeterSpan = 0.35
    /// How much later a slow throw leaves the hand.
    public static let slowThrowSeconds = 0.45
    /// The chance of a wide throw on a full miss (less for a near one; none in the green).
    public static let wideThrowChance = 0.25
    /// The thumb still down this close to the end of the pick on its phone: the meter lets go for it.
    public static let throwMeterLastCall = 0.05

    /// The needle after the thumb has held for `held` seconds: 0 up to 1 over `throwMeterSweep`, back down to 0,
    /// and again.
    public static func throwNeedle(held: Double) -> Double {
        let u = max(0, held) / throwMeterSweep
        let phase = u.truncatingRemainder(dividingBy: 2)
        return phase <= 1 ? phase : 2 - phase
    }

    /// How far a release missed the green, 0 (in it) to 1 (`throwMeterSpan` or further outside).
    public static func throwMiss(release: Double) -> Double {
        if throwMeterGreen.contains(release) { return 0 }
        let distance = release < throwMeterGreen.lowerBound ? throwMeterGreen.lowerBound - release
            : release - throwMeterGreen.upperBound
        return min(1, distance / throwMeterSpan)
    }

    /// The host's verdict on a release at `release` with the roll `roll` (0..<1): strong in the green; outside,
    /// wide when the roll is under `wideThrowChance` scaled by the miss, slow otherwise.
    public static func judgeThrow(release: Double, roll: Double) -> ThrowStrength {
        let miss = throwMiss(release: release)
        guard miss > 0 else { return .strong }
        return roll < wideThrowChance * miss ? .wide : .slow
    }

    /// Whether a release marked late (`ThrowAttempt.late`) is one: a needle still rising short of the green
    /// (`release` under it) whose hold, at `time` (play clock), began too late to reach the green before the
    /// phone's last call on `choice` (`throwMeterLastCall`). Anything else marked late is judged as usual.
    static func isLateHold(release: Double, time: Double, choice: ThrowChoice) -> Bool {
        guard release < throwMeterGreen.lowerBound else { return false }
        let began = time - release * throwMeterSweep
        return began + throwMeterGreen.lowerBound * throwMeterSweep > choice.lastPick - throwMeterLastCall - lateHoldSlack
    }
    /// Clock slack for `isLateHold` (the phone's play clock and the attempt's rounding).
    static let lateHoldSlack = 0.05

    /// The same with the host's RNG, rolled only for a release outside the green.
    static func judgeThrow(release: Double, rng: inout GameRNG) -> ThrowStrength {
        guard throwMiss(release: release) > 0 else { return .strong }
        let roll = Double(rng.next() >> 11) / Double(UInt64(1) << 53)
        return judgeThrow(release: release, roll: roll)
    }

    /// A wide throw to `base`: nobody is out there. On a ground ball everyone forced moves up, as on a throw that
    /// is too late; on a tag-up, as when the runner beats the throw home (or the cut-off at second lets them
    /// score). Then the ball gets away: the runner thrown at (the one ending on `base`) takes one more base,
    /// pushing on anyone in the way (a run, past third). Thrown wide to home, the run is in and nobody else moves.
    public static func wideThrowPlay(chance: FieldChance, choice: ThrowChoice, to base: Int, bases: Int, outs: Int)
        -> (kind: HitKind, runners: [Int]) {
        var ends: [Int]
        let kind: HitKind
        if choice.isTagUp {
            ends = base == 4 ? [0, 2, 3, 4] : [0, 1, 2, 4]
            kind = .flyOut
        } else {
            let forced = forcedBases(bases)
            ends = [1, 1, 2, 3]
            for b in 1...3 where forced.contains(b + 1) { ends[b] = b + 1 }
            kind = .fieldersChoice
        }
        for b in 1...3 where bases & (1 << (b - 1)) == 0 { ends[b] = -1 }
        guard (1...3).contains(base), ends.contains(base) else { return (kind, ends) }
        // The runners standing on `base` and the bases straight after it move up one each, the top one first.
        var top = base
        while top < 3, ends.contains(top + 1) { top += 1 }
        for b in stride(from: top, through: base, by: -1) {
            if let i = ends.firstIndex(of: b) { ends[i] = b + 1 }
        }
        return (kind, ends)
    }
}

/// The thumb holding a throw pad button with the meter on (`Baseball.throwMeter`), on the thrower's phone: which
/// base and since when. The pad presses and lets go through it; `releaseIfDue` lets go for a thumb still down at
/// the end of the pick, so a held throw is never lost to the auto-throw. Platform-free, so it is tested.
public struct SpoonBallThrowMeter: Sendable, Equatable {
    public private(set) var base: Int?
    public private(set) var start: Double?
    /// The hold began in time for the needle to reach the green before the pick closes. A hold that began later is
    /// sent marked late and judged slow but never wide, so a late thumb isn't gambled on for the clock.
    public private(set) var reachesGreen = true

    public init() {}

    public var isHolding: Bool { start != nil }

    /// Seconds of holding before the needle first reaches the green.
    public static var secondsToGreen: Double { Baseball.throwMeterGreen.lowerBound * Baseball.throwMeterSweep }

    /// A thumb went down on the button for `base` (at `now`, the touch-down): start the needle, if a throw there is
    /// live now (the same checks as a tap: mine, open, past the pad's fresh-touch guard, not thrown yet, a play at
    /// that base).
    public mutating func press(_ base: Int, client: BaseballClient, at now: Double) -> Bool {
        guard start == nil, client.showsThrowPad else { return false }
        client.notePadTouch(at: now)
        guard client.canThrow(at: now),
              let choice = client.view?.throwChoice, client.takesThrow(base, choice: choice) else { return false }
        self.base = base
        start = now
        // The last moment this phone lets go for the thumb (`releaseIfDue`).
        let lastCall = choice.lastPick - Baseball.throwMeterLastCall
        reachesGreen = client.playTime(at: now) + Self.secondsToGreen <= lastCall
        return true
    }

    /// The needle now (nil when nothing is held).
    public func needle(at now: Double) -> Double? {
        start.map { Baseball.throwNeedle(held: now - $0) }
    }

    /// The thumb let go: the throw, with where the needle was (nil if nothing was held or it is too late). A hold
    /// that began too late to reach the green (`reachesGreen`) is marked late: the host judges it slow, never wide.
    public mutating func release(client: BaseballClient, at now: Double) -> Baseball.Action? {
        guard let base, let start else { return nil }
        let late = !reachesGreen
        cancel()
        return client.throwTo(base: base, at: now, touchBegan: start, release: Baseball.throwNeedle(held: now - start),
                              late: late)
    }

    /// Lets go for a thumb still down as the pick is about to close on this phone (call every frame), and forgets a
    /// hold whose throw choice has gone.
    public mutating func releaseIfDue(client: BaseballClient, at now: Double) -> Baseball.Action? {
        guard start != nil else { return nil }
        guard let choice = client.view?.throwChoice, client.showsThrowPad else {
            cancel()
            return nil
        }
        guard client.playTime(at: now) >= choice.lastPick - Baseball.throwMeterLastCall else { return nil }
        return release(client: client, at: now)
    }

    /// Forgets the hold without throwing: the pad calls it when the system cancels the touch (a notification, a
    /// gesture the system took), so the next touch-down starts afresh.
    public mutating func cancel() {
        base = nil
        start = nil
        reachesGreen = true
    }
}
