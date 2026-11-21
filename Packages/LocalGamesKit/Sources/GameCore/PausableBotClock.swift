import Foundation

/// The clock a match's computer players think on, paused with the match the way `MatchTimeline` pauses a phone's
/// game time: `now` stands still while paused and skips the paused time afterwards, work scheduled before the
/// pause waits out only what was left of its delay once play resumes, and work scheduled or finished off the main
/// actor during the pause runs only after it. So a bot that saw a pitch, a fielding chance or a kick just before a
/// pause swings, catches or kicks on the same game-time beat as it would have without one, instead of with the
/// whole pause added (which fails the play).
///
/// Wraps another clock (`LiveBotClock` in the app, `ManualBotClock` in tests), whose time it reads and whose
/// timers it uses. `HostSession` pauses it in `pauseClocks` and resumes it in `resumeClocks`.
///
/// With a `rate` (a game played slower or faster than real time, `GameInfo.timeScale`), `now` and every delay
/// are game seconds: `rate` of them pass each second of the base clock.
@MainActor
public final class PausableBotClock: BotClock {
    private struct Item {
        /// When it is due, in this clock's (game) time.
        let due: TimeInterval
        let work: @MainActor () -> Void
    }

    private let base: any BotClock
    /// The base clock's reading when the pause began.
    private var pausedAt: TimeInterval?
    private var pausedTotal: TimeInterval = 0
    /// Scheduled work not yet run, by order of scheduling.
    private var items: [Int: Item] = [:]
    /// The base clock's timers for the items, while not paused.
    private var armed: [Int: BotTimer] = [:]
    private var nextOrder = 0

    /// Game seconds a second of the base clock (1: the base clock's own time).
    public let rate: Double

    /// A clock over `base`, running, `rate` game seconds a second of it (`GameInfo.clockRate`).
    public init(base: any BotClock, rate: Double = 1) {
        self.base = base
        self.rate = GameInfo.clockRate(rate)
    }

    /// True while paused.
    public var isPaused: Bool { pausedAt != nil }
    /// Seconds of base time spent paused so far (not counting a pause still going on).
    public var pausedSeconds: TimeInterval { pausedTotal }

    /// The base clock's time minus every pause, frozen while paused, at `rate`.
    public var now: TimeInterval { ((pausedAt ?? base.now) - pausedTotal) * rate }

    public func schedule(after delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> BotTimer {
        let order = nextOrder
        nextOrder += 1
        let d = delay.isFinite ? max(0, delay) : 0
        items[order] = Item(due: now + d, work: work)
        if !isPaused { arm(order, after: d) }
        return BotTimer { [weak self] in
            self?.items[order] = nil
            self?.armed.removeValue(forKey: order)?.cancel()
        }
    }

    public func runOffMainActor<T: Sendable>(_ work: @escaping @Sendable () -> T,
                                             completion: @escaping @MainActor (T) -> Void) {
        base.runOffMainActor(work) { [weak self] value in
            guard let self, self.isPaused else { return completion(value) }
            _ = self.schedule(after: 0) { completion(value) }   // held until play resumes
        }
    }

    /// Stops time: nothing scheduled runs until `resume`. Idempotent.
    public func pause() {
        guard pausedAt == nil else { return }
        pausedAt = base.now
        for timer in armed.values { timer.cancel() }
        armed = [:]
    }

    /// Restarts time where it stopped; held work runs once what was left of its delay has passed. Idempotent.
    public func resume() {
        guard let pausedAt else { return }
        pausedTotal += max(0, base.now - pausedAt)
        self.pausedAt = nil
        let now = self.now
        for (order, item) in items.sorted(by: { $0.key < $1.key }) {
            arm(order, after: max(0, item.due - now))
        }
    }

    /// Arms the base clock's timer for `delay` game seconds from now.
    private func arm(_ order: Int, after delay: TimeInterval) {
        armed[order] = base.schedule(after: delay / rate) { [weak self] in
            guard let self, let item = self.items.removeValue(forKey: order) else { return }
            self.armed[order] = nil
            item.work()
        }
    }
}
