import Foundation

/// How this phone steers a kart. A local, per-device choice (kept in `UserDefaults` under `storageKey`); it never
/// goes over the wire: both schemes end up as the same steer / throttle / drift input (`Racing.Action.input`).
public enum RaceSteering: String, CaseIterable, Sendable {
    /// Hold the left or right half of the screen to steer; both halves brake, or drift when one was already
    /// steering (`HalvesSteering`). The kart drives itself and a small item button sits at the bottom centre.
    case halves
    /// Steering arrows under the left thumb; Drift, Brake and the item button under the right.
    case buttons

    /// `UserDefaults` key of this phone's choice (`rawValue`).
    public static let storageKey = "racing.steering"

    /// What a phone that has never chosen uses. The halves: the biggest targets, nothing to look down for, and
    /// what new players (and kids) reach for on a phone held sideways. Drift and the rocket start are still there.
    public static let defaultScheme: RaceSteering = .halves

    /// The stored choice, or `defaultScheme` for an unknown or missing value.
    public init(stored: String?) {
        self = stored.flatMap(RaceSteering.init(rawValue:)) ?? Self.defaultScheme
    }

    /// The short name on the setting's segmented picker.
    public var title: String {
        switch self {
        case .halves: return "Simple"
        case .buttons: return "Buttons"
        }
    }

    /// One line under the picker saying how the scheme works.
    public var explanation: String {
        switch self {
        case .halves: return "Hold a side of the screen to steer. Add your other thumb to drift."
        case .buttons: return "Arrows steer. Drift and Brake buttons sit under your right thumb."
        }
    }
}

/// The "left half, right half" steering scheme as a small state machine, fed the two halves' touch state on every
/// change and every input tick. It turns two plain touches into the kart's three controls:
///
/// - One half held: steer that way (full on; the client's `SteerRamp` eases it in as for the arrows).
/// - Both halves put down together (or the first one only just before the second): brake, and keep holding to
///   back up. Holding both during the countdown (in any order) and letting go at Go is the rocket start.
/// - Steering for at least `driftGap` seconds and *then* adding the other thumb: drift toward the side that was
///   steering, once the second thumb has stayed down `driftArm` seconds (so a thumb brushing the other half doesn't
///   start a slide). Lifting either thumb lets the drift go (the mini-boost) and the one still down steers.
///
/// Whatever the pair was doing, when one thumb lifts the other counts as freshly pressed, so putting the lifted
/// thumb straight back down brakes rather than drifting by surprise.
public struct HalvesSteering: Sendable {
    /// Seconds one half must be held before adding the other means "drift" rather than "brake".
    public static let driftGap: Double = 0.2
    /// Seconds the second thumb must stay down before the drift is asked for. Long enough that the overlap of a
    /// quick thumb swap (right thumb down a moment before the left one lifts) never starts a slide.
    public static let driftArm: Double = 0.12
    /// Slack for clock arithmetic, so a wait of exactly `driftArm` counts.
    private static let epsilon: Double = 1e-6

    /// What the halves ask for right now.
    public struct Output: Equatable, Sendable {
        /// -1 left, 0 straight, +1 right.
        public var steer: Int = 0
        /// Brake (and reverse when held).
        public var brake = false
        /// The Drift control is held.
        public var drift = false

        public init(steer: Int = 0, brake: Bool = false, drift: Bool = false) {
            self.steer = steer; self.brake = brake; self.drift = drift
        }
    }

    private enum Mode: Equatable {
        case idle
        case steer(Int)
        case brake
        /// Steering `side`; the other thumb went down at `since` and must stay a moment to become a drift.
        case arming(side: Int, since: Double)
        case drift(Int)
    }

    private var mode: Mode = .idle
    private var leftSince: Double?
    private var rightSince: Double?

    public init() {}

    /// The output for the halves held at `now` (seconds, any monotonic clock). While `starting` (the countdown,
    /// when nothing can steer or drift yet) both halves held always brake, however they went down, so holding both
    /// through the countdown reliably arms the rocket start.
    public mutating func update(left: Bool, right: Bool, at now: Double, starting: Bool = false) -> Output {
        if left { leftSince = leftSince ?? now } else { leftSince = nil }
        if right { rightSince = rightSince ?? now } else { rightSince = nil }

        switch (left, right) {
        case (false, false):
            mode = .idle
        case (true, false), (false, true):
            let side = left ? -1 : 1
            switch mode {
            case .brake, .arming, .drift:
                // The pair broke up: the thumb still down starts afresh.
                if left { leftSince = now } else { rightSince = now }
            case .idle, .steer:
                break
            }
            mode = .steer(side)
        case (true, true) where starting:
            if case .drift = mode {} else { mode = .brake }
        case (true, true):
            switch mode {
            case .brake, .drift:
                break
            case .arming(let side, let since):
                if now - since >= Self.driftArm - Self.epsilon { mode = .drift(side) }
            case .idle, .steer:
                let l = leftSince ?? now, r = rightSince ?? now
                let first = l <= r ? -1 : 1
                let second = max(l, r)
                if second - min(l, r) >= Self.driftGap - Self.epsilon {
                    mode = .arming(side: first, since: second)
                    if now - second >= Self.driftArm - Self.epsilon { mode = .drift(first) }
                } else {
                    mode = .brake
                }
            }
        }
        return output
    }

    /// Forgets every touch (the controls went away mid-press).
    public mutating func reset() {
        mode = .idle
        leftSince = nil
        rightSince = nil
    }

    private var output: Output {
        switch mode {
        case .idle: return Output()
        case .steer(let side): return Output(steer: side)
        case .brake: return Output(brake: true)
        case .arming(let side, _): return Output(steer: side)
        case .drift(let side): return Output(steer: side, drift: true)
        }
    }
}
