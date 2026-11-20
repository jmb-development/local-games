import Foundation
import Dispatch
import GameCore

/// A source of "now" in seconds, so time-dependent code (snapshot interpolation, client prediction) can be driven
/// by a fake clock in tests. Only differences between readings are meaningful.
///
/// Named `GameClock` rather than `Clock` so it never shadows or collides with the standard library's
/// `Clock` protocol (`ContinuousClock`, `SuspendingClock`).
public protocol GameClock {
    /// Current time in seconds on a monotonic timeline.
    func now() -> Double
}

/// The real clock: monotonic seconds since boot (`DispatchTime`), unaffected by wall-clock changes.
/// Use one clock for both `SnapshotBuffer.insert(receivedAt:)` and `sample(renderTime:)`.
///
/// Made with a match's timeline (`SystemClock(timeline: context.timeline)`) it reads that match's game time
/// instead: it stands still while the match is paused and never counts paused time, so everything a game stamps
/// and draws with it carries on from where it stopped.
public struct SystemClock: GameClock, Sendable {
    /// The match's timeline, if this clock follows one.
    public let timeline: MatchTimeline?

    /// Creates the system clock; with `timeline`, a clock of that match's game time.
    public init(timeline: MatchTimeline? = nil) {
        self.timeline = timeline
    }

    /// Monotonic seconds (`DispatchTime.now().uptimeNanoseconds / 1e9`), less any paused time of the timeline.
    public func now() -> Double {
        let raw = Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
        return timeline?.time(at: raw) ?? raw
    }

    /// True while the match this clock follows is paused: controls ignore touches.
    public var isPaused: Bool { timeline?.isPaused ?? false }
}

/// A clock that only moves when told to. For tests and deterministic replays. Thread-safe.
public final class ManualClock: GameClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Double

    /// Creates a clock reading `start` seconds.
    public init(_ start: Double = 0) {
        current = start
    }

    /// The current reading.
    public func now() -> Double {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    /// The current reading; settable (it may go backwards — tests only).
    public var time: Double {
        get { now() }
        set {
            lock.lock(); defer { lock.unlock() }
            current = newValue
        }
    }

    /// Moves the clock forward by `seconds` and returns the new reading.
    @discardableResult
    public func advance(by seconds: Double) -> Double {
        lock.lock(); defer { lock.unlock() }
        current += seconds
        return current
    }
}
