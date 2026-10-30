import Foundation
import Dispatch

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
public struct SystemClock: GameClock, Sendable {
    /// Creates the system clock.
    public init() {}

    /// Monotonic seconds (`DispatchTime.now().uptimeNanoseconds / 1e9`).
    public func now() -> Double {
        Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
    }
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
