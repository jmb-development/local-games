import Foundation

/// Client-side snapshot interpolation buffer for real-time games.
///
/// The host broadcasts full snapshots (its `PublicView`, carrying a tick number) over the unreliable channel. Each
/// client inserts them as they arrive and, every rendered frame, samples a state slightly **in the past** (`delay`,
/// default 100 ms) by interpolating between the two buffered snapshots around that moment. Rendering a little
/// behind hides network jitter and lost packets.
///
///     // Client-only: keep it in the game view's @State (never in State or a view sent over the wire).
///     let clock = SystemClock()     // use the same clock for insert and sample
///     var buffer = SnapshotBuffer<RacePublicView>(delay: 0.1, tickInterval: 1.0 / 30)
///     // .onChange(of: context.updateCount) { _, _ in
///     buffer.insert(context.publicView, tick: context.publicView.tick, receivedAt: clock.now())
///     // inside TimelineView(.animation) { _ in ... }
///     let shown = buffer.sample(renderTime: clock.now(), interpolate: RacePublicView.interpolate)
///
/// **Timeline.** With `tickInterval` (seconds of host time per tick number, e.g. `1 / tickRate`, or `FixedStep.dt`
/// when the tick number is `FixedStep.tick`) snapshots are placed on the host's *regular* tick timeline, mapped onto
/// the local clock by the least-delayed recent arrival (see `timeOffset`), so uneven packet arrival does not make
/// motion stutter. The mapping never makes the view jump backwards: if the host's timeline slips (the host stalled
/// and its tick counter lost time) the buffer re-anchors and then eases back to the full `delay` over about a
/// second. Without `tickInterval`, snapshots are placed at their `receivedAt` times (simple, robust when ticks are
/// not evenly spaced in time); a `receivedAt` earlier than the newest entry's is raised to it.
///
/// **Ordering.** Only snapshots newer than the newest buffered tick are accepted; duplicates and out-of-order
/// (older) ticks are dropped. Tick numbers must therefore keep increasing for a whole match — if a game restarts its
/// counter, call `removeAll()` first. At most `capacity` snapshots are kept (oldest evicted).
///
/// **Fallbacks.** Empty → `nil`. One snapshot → that snapshot. Render time before the oldest → the oldest. Render
/// time past the newest (packets late or lost: a gap) → the newest, held still (clamped, never extrapolated).
///
/// **Adaptive delay** (`adaptive`, tick timeline only). A link that stalls for longer than `delay` and then delivers
/// in a burst (peer-to-peer Wi-Fi does, about once a second) runs a fixed-delay buffer dry: the others freeze, then
/// hop. With `adaptive` set, `delay` is the least delay, and the delay used (`currentDelay(at:)`) follows the link:
/// the latest any snapshot arrived (behind the tick timeline) over the last `Adaptive.window` seconds, plus one tick,
/// at most `Adaptive.maxDelay`. It never jumps: it moves toward that target at `riseRate` or `fallRate` seconds per
/// second (the others play briefly a little slower or faster). And when a snapshot arrives after a gap or moves the
/// timeline, the delay takes up the difference, so the view carries on from the moment it was showing instead of
/// hopping to catch up (only a gap longer than `maxDelay` still hops). On a steady link it stays at `delay`.
public struct SnapshotBuffer<S> {
    /// How the delay follows the link (see the type's documentation).
    public struct Adaptive: Hashable, Sendable {
        /// The most delay ever used (seconds); `delay` wins if larger.
        public var maxDelay: Double
        /// Seconds of arrivals the latest-arrival measure looks back over.
        public var window: Double
        /// Seconds of delay added per second while below the target (playback at `1 − riseRate` speed).
        public var riseRate: Double
        /// Seconds of delay removed per second while above the target (playback at `1 + fallRate` speed).
        public var fallRate: Double

        public init(maxDelay: Double = 0.3, window: Double = 3, riseRate: Double = 0.25, fallRate: Double = 0.1) {
            self.maxDelay = maxDelay
            self.window = window
            self.riseRate = min(max(riseRate, 0), 0.9)
            self.fallRate = max(fallRate, 0)
        }

        /// The defaults: up to 0.3 s, a 3 s window, rising at 0.25 s/s and falling at 0.1 s/s.
        public static var standard: Adaptive { Adaptive() }

        /// For the phone that runs the match, whose snapshots come straight from its own steps: nothing to add on a
        /// steady host, and up to 80 ms in all when its step timer fires late (a busy main thread), so the others
        /// don't stop for it.
        public static var hostPhone: Adaptive { Adaptive(maxDelay: 0.08) }
    }

    /// The delay in force from `time` on, heading for `target`.
    private struct DelayLine: Equatable, Sendable {
        var time: Double
        var value: Double
        var target: Double
    }

    /// How late (seconds behind the tick timeline) the snapshot arriving at `at` was.
    private struct Lateness: Equatable, Sendable {
        var at: Double
        var late: Double
    }

    /// One buffered snapshot.
    public struct Entry {
        /// The host tick the snapshot describes.
        public var tick: Int
        /// Local clock time (seconds) when it arrived.
        public var receivedAt: Double
        /// The snapshot itself.
        public var snapshot: S

        /// Creates an entry.
        public init(tick: Int, receivedAt: Double, snapshot: S) {
            self.tick = tick
            self.receivedAt = receivedAt
            self.snapshot = snapshot
        }
    }

    /// The pair of entries a render time falls between, and how far between them it is.
    public struct Sample {
        /// The older bracketing entry (equal to `to` when clamped).
        public var from: Entry
        /// The newer bracketing entry (equal to `from` when clamped).
        public var to: Entry
        /// Interpolation factor in `[0, 1]` from `from` to `to`.
        public var t: Double
        /// True when the render time was outside the buffered range and the result was clamped to the oldest or
        /// newest snapshot. A clamp at the newest end means the client is starved of fresh snapshots.
        public var isClamped: Bool

        /// Creates a sample.
        public init(from: Entry, to: Entry, t: Double, isClamped: Bool) {
            self.from = from
            self.to = to
            self.t = t
            self.isClamped = isClamped
        }

        /// The fractional tick being shown, e.g. `41.5` halfway between ticks 41 and 42.
        public var tick: Double { Double(from.tick) + Double(to.tick - from.tick) * t }
    }

    /// Maximum number of buffered snapshots (at least 2).
    public let capacity: Int
    /// How far behind the render time the sampled moment is, in seconds. 2–3 tick intervals is typical.
    /// Negative and non-finite values are stored as 0.
    public var delay: Double {
        didSet { delay = Self.sanitizedDelay(delay) }
    }
    /// Seconds of host time per tick number (e.g. `1 / tickRate`), or `nil` to place snapshots at `receivedAt`.
    public let tickInterval: Double?
    /// Whether and how the delay follows the link (tick timeline only; `nil`: always `delay`).
    public var adaptive: Adaptive?
    /// The adaptive delay's current course (`nil`: `delay`).
    private var delayLine: DelayLine?
    /// Recent arrivals' lateness, oldest first, for the adaptive delay.
    private var lateness: [Lateness] = []
    /// Buffered snapshots, oldest first, strictly increasing `tick`.
    public private(set) var entries: [Entry] = []
    /// Tick-timeline mode only: the estimated local time of tick 0, tracking the least-delayed recent arrival
    /// (`receivedAt − tick × tickInterval`). Delayed packets never move it and a faster route is adopted at once.
    /// When the fastest arrivals leave the window it drifts later by at most 0.1 s per second of arrivals
    /// (playback briefly runs up to 10 % slower instead of jumping back). If a snapshot arrives already more than
    /// `delay` behind the timeline (the host's tick clock slipped), it is re-anchored so that snapshot plays on arrival.
    /// `nil` when empty or without `tickInterval`.
    public private(set) var timeOffset: Double?
    /// Entries with a tick below this are ignored when looking for the least-delayed arrival (set on a re-anchor).
    private var floorFromTick = Int.min

    /// The fastest the timeline mapping drifts later (seconds per second of arrivals): a 10 % slow-down at most.
    static var maxDriftRate: Double { 0.1 }

    private static func sanitizedDelay(_ value: Double) -> Double {
        value >= 0 && value.isFinite ? value : 0
    }

    /// Creates a buffer.
    /// - Parameters:
    ///   - capacity: snapshots kept; at least 2. 32 is ~1 s at 30 Hz.
    ///   - delay: interpolation delay in seconds (default 0.1).
    ///   - tickInterval: seconds per tick on the host (e.g. `1.0 / 30`) to interpolate on the host's regular
    ///     timeline; `nil` (default) to use arrival times. Non-positive values count as `nil`.
    ///   - adaptive: let the delay grow above `delay` on a link that delivers late or in bursts (tick timeline only).
    public init(capacity: Int = 32, delay: Double = 0.1, tickInterval: Double? = nil, adaptive: Adaptive? = nil) {
        self.capacity = max(2, capacity)
        self.adaptive = adaptive
        self.delay = Self.sanitizedDelay(delay)
        if let tickInterval, tickInterval > 0, tickInterval.isFinite {
            self.tickInterval = tickInterval
        } else {
            self.tickInterval = nil
        }
    }

    /// Number of buffered snapshots.
    public var count: Int { entries.count }
    /// True when nothing is buffered.
    public var isEmpty: Bool { entries.isEmpty }
    /// The newest buffered entry.
    public var latest: Entry? { entries.last }
    /// The oldest buffered entry.
    public var oldest: Entry? { entries.first }

    /// Adds a snapshot. Returns `false` (and changes nothing) when `tick` is not newer than the newest buffered tick
    /// or `receivedAt` is not finite.
    @discardableResult
    public mutating func insert(_ snapshot: S, tick: Int, receivedAt: Double) -> Bool {
        guard receivedAt.isFinite else { return false }
        let previous = entries.last
        if let previous, tick <= previous.tick { return false }
        // What the view shows at this moment, before the snapshot changes anything (for the adaptive delay).
        // (A lone snapshot, or one held at the oldest, is not a moment to keep: the delay has not run out yet.)
        let shown = adaptive != nil && entries.count >= 2 ? samplePair(renderTime: receivedAt) : nil
        let shownTick = shown.flatMap { $0.isClamped && $0.t == 0 ? nil : $0.tick }
        var arrival = receivedAt
        if tickInterval == nil, let previous {
            // Arrival timeline: playback times must never decrease (the sample search relies on it).
            arrival = Swift.max(arrival, previous.receivedAt)
        }
        let entry = Entry(tick: tick, receivedAt: arrival, snapshot: snapshot)
        entries.append(entry)
        if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
        if let interval = tickInterval {
            updateTimeOffset(newest: entry, previousArrival: previous?.receivedAt, interval: interval)
            if let adaptive { adapt(newest: entry, shownTick: shownTick, interval: interval, adaptive) }
        }
        return true
    }

    /// The delay in use at `time` (local clock seconds): `delay`, or with `adaptive` the delay on its way to the
    /// link's target, never below 0.
    public func currentDelay(at time: Double) -> Double {
        guard adaptive != nil, let line = delayLine else { return delay }
        let elapsed = time.isFinite ? Swift.max(0, time - line.time) : 0
        let a = adaptive!
        if line.target > line.value { return Swift.min(line.target, line.value + a.riseRate * elapsed) }
        return Swift.max(line.target, line.value - a.fallRate * elapsed)
    }

    /// Measures how late `newest` arrived and sets the delay's course from its arrival on: starting from the delay
    /// that keeps showing `shownTick` (what was on screen just before), heading for the latest lateness in the
    /// window plus one tick.
    private mutating func adapt(newest: Entry, shownTick: Double?, interval: Double, _ a: Adaptive) {
        guard let offset = timeOffset else { return }
        let now = newest.receivedAt
        let ceiling = Swift.max(delay, a.maxDelay)
        let late = now - playbackTime(of: newest)
        if late.isFinite { lateness.append(Lateness(at: now, late: Swift.max(0, late))) }
        if let stale = lateness.firstIndex(where: { $0.at >= now - a.window }), stale > 0 {
            lateness.removeFirst(stale)
        }
        let worst = lateness.reduce(0) { Swift.max($0, $1.late) }
        let target = Swift.min(Swift.max(delay, worst + interval), ceiling)
        var start = currentDelay(at: now)
        if let shownTick {
            // Keep the moment on screen where it was: a burst after a gap, or the timeline moving, is taken up by
            // the delay instead of a hop.
            let keep = now - offset - shownTick * interval
            if keep.isFinite { start = Swift.min(Swift.max(keep, 0), ceiling) }
        }
        delayLine = DelayLine(time: now, value: start, target: target)
    }

    private mutating func updateTimeOffset(newest: Entry, previousArrival: Double?, interval: Double) {
        func tickZeroTime(_ e: Entry) -> Double { e.receivedAt - Double(e.tick) * interval }
        let implied = tickZeroTime(newest)
        guard let current = timeOffset, let previousArrival else {
            timeOffset = implied
            floorFromTick = newest.tick
            return
        }
        var floor = implied
        for e in entries where e.tick >= floorFromTick { floor = Swift.min(floor, tickZeroTime(e)) }
        var offset = current
        if floor < offset {
            offset = floor                                  // a faster route: adopt at once (view skips ahead)
        } else if floor > offset {
            // The fastest arrivals left the window: move later gradually so the view slows rather than rewinds.
            let allowed = Self.maxDriftRate * Swift.max(0, newest.receivedAt - previousArrival)
            offset = Swift.min(floor, offset + allowed)
        }
        let delay = currentDelay(at: newest.receivedAt)
        if implied - delay > offset {
            // The newest snapshot is already behind the render point as it arrives: the host's tick timeline has
            // slipped (e.g. the host stalled). Re-anchor so it plays now. The view was holding the previous newest
            // snapshot, so this only moves it forward; the drift above then restores the full delay.
            offset = implied - delay
            floorFromTick = newest.tick
        }
        timeOffset = offset
    }

    /// Empties the buffer and forgets the timeline estimate (e.g. new round with restarted tick numbers).
    public mutating func removeAll() {
        entries.removeAll()
        timeOffset = nil
        floorFromTick = .min
        delayLine = nil
        lateness = []
    }

    /// Where `entry` sits on the local playback timeline, in local clock seconds.
    public func playbackTime(of entry: Entry) -> Double {
        if let interval = tickInterval, let offset = timeOffset {
            return Double(entry.tick) * interval + offset
        }
        return entry.receivedAt
    }

    /// The bracketing entries and interpolation factor for `renderTime − delay`, or `nil` when empty.
    /// Use this instead of `sample(renderTime:interpolate:)` to handle teleports/spawns yourself.
    public func samplePair(renderTime: Double) -> Sample? {
        guard let first = entries.first, let last = entries.last else { return nil }
        if entries.count == 1 { return Sample(from: last, to: last, t: 1, isClamped: true) }
        let target = renderTime - currentDelay(at: renderTime)
        if !(target > playbackTime(of: first)) {   // also catches NaN render times
            return Sample(from: first, to: first, t: 0, isClamped: target < playbackTime(of: first) || target.isNaN)
        }
        if target >= playbackTime(of: last) {
            return Sample(from: last, to: last, t: 1, isClamped: target > playbackTime(of: last))
        }
        // Binary search for the last entry with time <= target (exists: first.time < target < last.time).
        var lo = 0, hi = entries.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if playbackTime(of: entries[mid]) <= target { lo = mid } else { hi = mid }
        }
        let a = entries[lo], b = entries[hi]
        let ta = playbackTime(of: a), tb = playbackTime(of: b)
        let span = tb - ta
        let t = span > 0 ? min(max((target - ta) / span, 0), 1) : 1
        return Sample(from: a, to: b, t: t, isClamped: false)
    }

    /// The snapshot to show at `renderTime` (local clock seconds): interpolated `delay` seconds in the past with
    /// `interpolate(older, newer, t)`, or clamped to the oldest/newest snapshot. `nil` only when empty.
    /// `interpolate` is not called when the result is a single buffered snapshot.
    public func sample(renderTime: Double, interpolate: (S, S, Double) -> S) -> S? {
        guard let s = samplePair(renderTime: renderTime) else { return nil }
        if s.from.tick == s.to.tick { return s.from.snapshot }
        if s.t <= 0 { return s.from.snapshot }
        if s.t >= 1 { return s.to.snapshot }
        return interpolate(s.from.snapshot, s.to.snapshot, s.t)
    }

    /// The newest snapshot, ignoring the delay (e.g. for HUD numbers that should never lag).
    public var latestSnapshot: S? { entries.last?.snapshot }
}

extension SnapshotBuffer.Entry: Equatable where S: Equatable {}
extension SnapshotBuffer.Entry: Sendable where S: Sendable {}
extension SnapshotBuffer.Sample: Equatable where S: Equatable {}
extension SnapshotBuffer.Sample: Sendable where S: Sendable {}
extension SnapshotBuffer: Equatable where S: Equatable {}
extension SnapshotBuffer: Sendable where S: Sendable {}
