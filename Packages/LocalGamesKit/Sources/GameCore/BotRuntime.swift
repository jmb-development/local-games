import Foundation

// MARK: - Clocks

/// A cancellable piece of scheduled bot work.
@MainActor
public final class BotTimer {
    private var onCancel: (() -> Void)?

    public init(onCancel: @escaping () -> Void) { self.onCancel = onCancel }

    /// Stops the work from running (no effect if it already ran).
    public func cancel() {
        onCancel?()
        onCancel = nil
    }
}

/// Time and threads for bots. `LiveBotClock` in the app, `ManualBotClock` in tests and `BotArena`.
@MainActor
public protocol BotClock: AnyObject {
    /// Seconds since the clock was created.
    var now: TimeInterval { get }
    /// Runs `work` on the main actor after `delay` seconds unless the returned timer is cancelled.
    func schedule(after delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> BotTimer
    /// Runs `work` off the main actor, then `completion` with its result on the main actor.
    func runOffMainActor<T: Sendable>(_ work: @escaping @Sendable () -> T,
                                      completion: @escaping @MainActor (T) -> Void)
}

/// Real time: `Task.sleep` timers and detached tasks for off-main work.
@MainActor
public final class LiveBotClock: BotClock {
    private let start = ContinuousClock.now

    public init() {}

    public var now: TimeInterval {
        let c = (ContinuousClock.now - start).components
        return Double(c.seconds) + Double(c.attoseconds) / 1e18
    }

    public func schedule(after delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> BotTimer {
        let seconds = delay.isFinite ? min(max(0, delay), 86_400) : 0
        let task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            work()
        }
        return BotTimer { task.cancel() }
    }

    public func runOffMainActor<T: Sendable>(_ work: @escaping @Sendable () -> T,
                                             completion: @escaping @MainActor (T) -> Void) {
        Task { @MainActor in
            let value = await Task.detached(priority: .userInitiated) { work() }.value
            completion(value)
        }
    }
}

/// Fake time for deterministic tests: nothing happens until you advance it. Off-main work runs inline and its
/// completion is queued at the current time.
@MainActor
public final class ManualBotClock: BotClock {
    private struct Item {
        let time: TimeInterval
        let order: Int
        let work: @MainActor () -> Void
    }

    public private(set) var now: TimeInterval = 0
    private var items: [Int: Item] = [:]
    private var nextOrder = 0

    public init() {}

    /// When the earliest pending work is due, if any.
    public var nextDueTime: TimeInterval? { nextItem?.time }

    /// How much work is waiting.
    public var pendingCount: Int { items.count }

    public func schedule(after delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> BotTimer {
        let order = nextOrder
        nextOrder += 1
        let d = delay.isFinite ? max(0, delay) : 0
        items[order] = Item(time: now + d, order: order, work: work)
        return BotTimer { [weak self] in self?.items[order] = nil }
    }

    public func runOffMainActor<T: Sendable>(_ work: @escaping @Sendable () -> T,
                                             completion: @escaping @MainActor (T) -> Void) {
        let value = work()
        _ = schedule(after: 0) { completion(value) }
    }

    /// Runs the earliest pending work (moving `now` to its time). Returns false when nothing is pending.
    @discardableResult
    public func runNext() -> Bool {
        guard let item = nextItem else { return false }
        items[item.order] = nil
        now = max(now, item.time)
        item.work()
        return true
    }

    /// Runs everything due up to `time` in order (including work scheduled meanwhile), then sets `now = time`.
    public func advance(to time: TimeInterval) {
        while let item = nextItem, item.time <= time { runNext() }
        now = max(now, time)
    }

    /// `advance(to: now + seconds)`.
    public func advance(by seconds: TimeInterval) { advance(to: now + seconds) }

    private var nextItem: Item? {
        items.values.min { $0.time == $1.time ? $0.order < $1.order : $0.time < $1.time }
    }
}

// MARK: - Type-erased runtime

/// A computer player as the session layer sees it: views in, JSON actions out. Created by
/// `AnyGame.makeBotRuntime`; the one implementation is `BotDriver`.
///
/// Wiring (what `HostSession` and `BotArena` do): set `sendAction`, call `start()`, then feed every changed view
/// with `receive`, real-time ticks with `tick`, rejections with `actionRejected`, and `stop()` when the match ends.
@MainActor
public protocol BotRuntime: AnyObject {
    /// The bot's seat.
    var me: PlayerID { get }
    /// Its strength.
    var skill: BotSkill { get }
    /// Where the bot's JSON-encoded actions go. Protocol steps (`autoActions`) are sent at once; decisions after
    /// their think delay.
    var sendAction: (Data) -> Void { get set }
    /// Runs the first `autoActions` and (turn-based games) the first decision.
    func start()
    /// New views; either may be nil if unchanged. Throws if a view does not decode.
    func receive(publicView: Data?, privateView: Data?) throws
    /// A host tick of a real-time game (ignored for turn-based games).
    func tick(elapsed: TimeInterval)
    /// The host rejected one of the bot's actions.
    func actionRejected(_ message: String)
    /// Cancels pending work; the bot sends nothing more.
    func stop()
}

/// Runs one `GameBot` for one seat: decodes views, runs `autoActions`, calls `act`, honours think delays and
/// moves off-main bots to a background task. See `GameBot` for when `act` is called.
@MainActor
public final class BotDriver<Bot: GameBot>: BotRuntime {
    public typealias G = Bot.Game

    /// Consecutive rejections (without a view change) after which the bot waits for new views instead of
    /// re-deciding, so a confused bot cannot spin.
    public static var maxRejectionRetries: Int { 3 }
    /// Pause before re-deciding after a rejection.
    public static var rejectionRetryDelay: TimeInterval { 0.25 }

    public let me: PlayerID
    public let players: [PlayerInfo]
    public let skill: BotSkill
    /// The bot itself (inspect it in tests).
    public private(set) var bot: Bot
    public private(set) var publicView: G.PublicView
    public private(set) var privateView: G.PrivateView
    public private(set) var localState: G.LocalState
    /// Actions sent so far (protocol steps included).
    public private(set) var actionsSent = 0
    /// Times `act` ran.
    public private(set) var decisions = 0
    public var sendAction: (Data) -> Void = { _ in }

    private let clock: any BotClock
    private let isRealtime: Bool
    private var generation = 0
    private var pending: BotTimer?
    private var thinkingSince: TimeInterval?
    private var computing = false
    private var rethinkAfterCompute = false
    private var sending = false
    private var thinkAfterSending = false
    private var lastRejection: String?
    private var rejectionStreak = 0
    private var retryTimer: BotTimer?
    private var started = false
    private var stopped = false
    private var tickElapsed: TimeInterval = 0

    /// Creates a driver from the first views. `background` false (headless runs) passes `wake: nil` to
    /// `prepare`.
    public init(bot: Bot, me: PlayerID, players: [PlayerInfo], skill: BotSkill, clock: any BotClock,
                publicView: G.PublicView, privateView: G.PrivateView, background: Bool = true) {
        self.bot = bot
        self.me = me
        self.players = players
        self.skill = skill
        self.clock = clock
        self.isRealtime = G.info.tickRate != nil
        self.publicView = publicView
        self.privateView = privateView
        self.localState = G.makeLocalState(me: me, players: players)
        var local = localState, prepared = bot
        if background {
            let wake: @Sendable () -> Void = { [weak self] in
                Task { @MainActor in self?.wake() }
            }
            prepared.prepare(local: &local, wake: wake)
        } else {
            prepared.prepare(local: &local, wake: nil)
        }
        self.bot = prepared
        self.localState = local
    }

    public func start() {
        guard !started, !stopped else { return }
        started = true
        runProtocolSteps()
        if !isRealtime { think() }
    }

    public func receive(publicView: Data?, privateView: Data?) throws {
        guard !stopped else { return }
        if let privateView { self.privateView = try GameCoding.decode(G.PrivateView.self, from: privateView) }
        if let publicView { self.publicView = try GameCoding.decode(G.PublicView.self, from: publicView) }
        guard publicView != nil || privateView != nil else { return }
        generation += 1
        lastRejection = nil
        rejectionStreak = 0
        retryTimer?.cancel()
        retryTimer = nil
        guard started else { return }
        runProtocolSteps()
        if !isRealtime { think() }
    }

    public func tick(elapsed: TimeInterval) {
        guard started, !stopped, isRealtime else { return }
        tickElapsed = elapsed
        think()
        tickElapsed = 0
    }

    public func actionRejected(_ message: String) {
        guard started, !stopped else { return }
        lastRejection = message
        rejectionStreak += 1
        guard rejectionStreak <= Self.maxRejectionRetries, !isRealtime else { return }
        retryTimer?.cancel()
        retryTimer = clock.schedule(after: Self.rejectionRetryDelay) { [weak self] in
            self?.retryTimer = nil
            self?.think()
        }
    }

    public func stop() {
        stopped = true
        pending?.cancel()
        pending = nil
        retryTimer?.cancel()
        retryTimer = nil
        sendAction = { _ in }
    }

    /// Re-runs `autoActions` and `act` (what `prepare`'s `wake` does).
    public func wake() {
        guard started, !stopped else { return }
        runProtocolSteps()
        think()
    }

    // MARK: - Internals

    /// The game's `autoActions`, exactly like a phone runs them (bounded at 32 rounds), sent at once.
    private func runProtocolSteps() {
        var out: [G.Action] = []
        for _ in 0..<32 {
            let batch = G.autoActions(local: &localState, me: me, publicView: publicView, privateView: privateView)
            if batch.isEmpty { break }
            out += batch
        }
        send(out)
    }

    private func makeContext() -> BotContext<G> {
        BotContext(me: me, players: players, publicView: publicView, privateView: privateView,
                   localState: localState, skill: skill, now: clock.now, tickElapsed: tickElapsed,
                   viewGeneration: generation, lastRejection: lastRejection)
    }

    private func think() {
        guard started, !stopped else { return }
        if sending { thinkAfterSending = true; return }
        if computing { rethinkAfterCompute = true; return }
        let context = makeContext()
        if Bot.computesOffMainActor {
            // A decision still waiting was made for older views: drop it now rather than when the new
            // computation finishes, or it could fire meanwhile. `thinkingSince` stays, so the think time
            // still counts from when the bot first started on this decision.
            pending?.cancel()
            pending = nil
            computing = true
            if thinkingSince == nil { thinkingSince = clock.now }
            let startGeneration = generation
            let snapshot = bot
            clock.runOffMainActor({ () -> Outcome in
                var b = snapshot
                let decision = b.act(context)
                return Outcome(bot: b, decision: decision)
            }, completion: { [weak self] outcome in
                guard let self else { return }
                self.computing = false
                guard !self.stopped else { return }
                self.decisions += 1
                if self.rethinkAfterCompute || self.generation != startGeneration {
                    // Decided on views that are already stale: drop it and think again with the newest ones.
                    self.rethinkAfterCompute = false
                    self.think()
                    return
                }
                self.bot = outcome.bot
                self.schedule(outcome.decision)
            })
        } else {
            decisions += 1
            schedule(bot.act(context))
        }
    }

    private struct Outcome: Sendable {
        let bot: Bot
        let decision: BotDecision<G.Action>
    }

    /// Replaces any waiting decision. The think delay counts from when the bot started on this decision.
    private func schedule(_ decision: BotDecision<G.Action>) {
        pending?.cancel()
        pending = nil
        guard !decision.actions.isEmpty else {
            thinkingSince = nil
            return
        }
        let since = thinkingSince ?? clock.now
        thinkingSince = since
        let remaining = since + decision.delay - clock.now
        if remaining <= 0 {
            thinkingSince = nil
            send(decision.actions)
            return
        }
        let actions = decision.actions
        pending = clock.schedule(after: remaining) { [weak self] in
            guard let self, !self.stopped else { return }
            self.pending = nil
            self.thinkingSince = nil
            self.send(actions)
        }
    }

    private func send(_ actions: [G.Action]) {
        guard !actions.isEmpty, !stopped else { return }
        // Sending may deliver new views synchronously (in-memory sessions); think about them after the batch.
        let wasSending = sending
        sending = true
        for action in actions {
            guard !stopped else { break }
            do {
                let data = try GameCoding.encode(action)
                actionsSent += 1
                sendAction(data)
            } catch {
                continue
            }
        }
        sending = wasSending
        if !wasSending && thinkAfterSending {
            thinkAfterSending = false
            think()
        }
    }
}
