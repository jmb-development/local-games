import Foundation
import Dispatch

/// This phone's game time for one match: the uptime clock games stamp their local times with (RealtimeKit's
/// `SystemClock`), less every span the match spent paused, and standing still during a pause. A game view that
/// reads its clock through the timeline (`SystemClock(timeline:)`) never sees paused time: a pitch on its way, a
/// wind-up, a charge, a catch window or a big moment carries on from where it stopped, and nothing it draws moves
/// while the match waits.
///
/// The pause is measured on the same clock the games use, so it is right whether the phone slept, was locked or
/// just showed a "Waiting for …" card. `GameViewContext.matchPaused()` / `matchResumed()` drive it.
public final class MatchTimeline: @unchecked Sendable {
    /// Monotonic seconds, the same source as `SystemClock` (`DispatchTime` uptime). Tests replace it.
    nonisolated(unsafe) public static var uptime: @Sendable () -> Double = {
        Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
    }

    private let lock = NSLock()
    private let rawNow: @Sendable () -> Double
    private var pausedAt: Double?
    private var paused: Double = 0

    /// A timeline over `rawNow` (`MatchTimeline.uptime` by default).
    public init(rawNow: (@Sendable () -> Double)? = nil) {
        self.rawNow = rawNow ?? MatchTimeline.uptime
    }

    /// True while paused: game time stands still.
    public var isPaused: Bool { lock.withLock { pausedAt != nil } }

    /// Seconds spent paused so far (the current pause not included).
    public var pausedTotal: Double { lock.withLock { paused } }

    /// Game time at raw reading `raw`: `raw` less the paused time, held at the pause's start while paused.
    public func time(at raw: Double) -> Double {
        lock.withLock { (pausedAt.map { min($0, raw) } ?? raw) - paused }
    }

    /// Game time now.
    public func now() -> Double { time(at: rawNow()) }

    /// Game time stops. Idempotent.
    public func pause() {
        let raw = rawNow()
        lock.withLock { if pausedAt == nil { pausedAt = raw } }
    }

    /// Game time runs again. Returns how long the pause lasted (0 when it wasn't paused).
    @discardableResult
    public func resume() -> Double {
        let raw = rawNow()
        return lock.withLock {
            guard let start = pausedAt else { return 0 }
            pausedAt = nil
            let span = max(0, raw - start)
            paused += span
            return span
        }
    }
}
