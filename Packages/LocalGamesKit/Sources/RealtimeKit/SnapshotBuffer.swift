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
public struct SnapshotBuffer<S> {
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
    public init(capacity: Int = 32, delay: Double = 0.1, tickInterval: Double? = nil) {
        self.capacity = max(2, capacity)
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
        }
        return true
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
        let target = renderTime - delay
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
