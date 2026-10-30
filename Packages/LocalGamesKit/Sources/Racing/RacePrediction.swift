import Foundation
import GameCore
import RealtimeKit

/// Client-side prediction of the local player's car, so steering feels instant on a 20–50 ms network.
///
/// The client records every input it sends (with its local send time). When an authoritative snapshot arrives,
/// the host's car state reflects inputs sent up to about one round trip ago, so the predictor re-simulates from
/// that state over the last `rtt` seconds with the inputs that were active then (same `RacePhysics` as the host,
/// minus car–car collisions). The visual jump between the old and new prediction is kept as an offset that decays
/// smoothly (`correctionRate`), and is dropped entirely when it is implausibly large (`snapDistance`).
///
/// The round-trip time comes from the `ack` in the private view: the host echoes the latest input `seq` it has
/// received, and the time from sending that input to seeing its ack is one RTT. The minimum of recent samples
/// is used, which ignores queueing spikes.
public struct CarPredictor {
    /// An input as sent, with its local send time.
    public struct SentInput: Hashable, Sendable {
        public var seq: Int
        public var time: Double
        public var input: CarInput
    }

    /// Longest re-simulation window (seconds), bounding the work and the size of a correction.
    public static let maxLead: Double = 0.35
    /// RTT assumed before any measurement.
    public static let defaultRTT: Double = 0.08
    /// Corrections larger than this (world units) snap instead of blending.
    public static let snapDistance: Double = 150
    /// Exponential decay rate (per second) of the visual correction.
    public static let correctionRate: Double = 9
    /// How much input history is kept (seconds).
    public static let historySpan: Double = 1.5

    public private(set) var history: [SentInput] = []
    public private(set) var nextSeq = 1
    /// Current round-trip estimate (seconds).
    public private(set) var rtt: Double = CarPredictor.defaultRTT
    private var rttSamples: [Double] = []
    /// Predicted car at `stateTime` (local clock).
    public private(set) var state: CarState?
    public private(set) var stateTime: Double = 0
    private var segment: Int?
    /// Visual correction still to be blended out.
    public private(set) var offset: Vec2 = .zero
    public private(set) var headingOffset: Double = 0
    private var lastDecay: Double?

    public init() {}

    /// True while there is a prediction to show.
    public var isActive: Bool { state != nil }

    // MARK: Inputs

    /// Records an input sent at `time` and returns the `seq` to send with it.
    @discardableResult
    public mutating func record(_ input: CarInput, at time: Double) -> Int {
        let seq = nextSeq
        nextSeq += 1
        history.append(SentInput(seq: seq, time: time, input: input))
        trimHistory(now: time)
        return seq
    }

    /// Makes sure the next `seq` is above `ack`, the newest number the host has seen from this player. A rebuilt
    /// race screen starts a fresh predictor mid-race; numbering from 1 again would make its inputs look stale.
    public mutating func continueSequence(after ack: Int) {
        if ack >= nextSeq && ack < Int.max { nextSeq = ack + 1 }
    }

    /// The host has received input `seq`; seen at `time`. Feeds the RTT estimate.
    public mutating func acknowledge(_ seq: Int, at time: Double) {
        guard let sent = history.last(where: { $0.seq == seq }) else { return }
        let sample = time - sent.time
        guard sample.isFinite, sample >= 0 else { return }
        rttSamples.append(sample)
        if rttSamples.count > 20 { rttSamples.removeFirst(rttSamples.count - 20) }
        rtt = min(rttSamples.min() ?? Self.defaultRTT, Self.maxLead)
    }

    /// The input that was being sent at local time `time` (neutral before the first one).
    public func input(at time: Double) -> CarInput {
        history.last(where: { $0.time <= time })?.input ?? .none
    }

    private mutating func trimHistory(now: Double) {
        let cutoff = now - Self.historySpan
        // Keep the newest entry at or before the cutoff: it is still the active input at the cutoff.
        if let keep = history.lastIndex(where: { $0.time <= cutoff }), keep > 0 {
            history.removeFirst(keep)
        }
    }

    // MARK: Reconcile / advance

    /// A new authoritative state for my car arrived at local time `now`.
    public mutating func reconcile(server: CarState, at now: Double, track: Track) {
        let before = render(at: now, track: track)
        let lead = min(max(rtt, 0), Self.maxLead)
        var t = now - lead
        var car = server
        var seg: Int? = nil
        if let segment, let state, state.position.distance(to: server.position) < Self.snapDistance { seg = segment }
        let dt = Racing.dt
        while t + dt <= now + 1e-9 {
            let out = RacePhysics.step(car, input: input(at: t), track: track, segment: seg, dt: dt)
            car = out.car
            seg = out.segment
            t += dt
        }
        state = car
        stateTime = t
        segment = seg ?? RacePhysics.project(car.position, track: track, segment: nil).segmentIndex
        if let before, let after = rawRender(at: now, track: track) {
            let jump = before.position - after.position
            if jump.length > Self.snapDistance || !jump.isFinite {
                offset = .zero
                headingOffset = 0
            } else {
                offset = jump
                headingOffset = AngleMath.shortestDifference(from: after.heading, to: before.heading)
            }
        } else {
            offset = .zero
            headingOffset = 0
        }
        lastDecay = now   // the new correction starts fading from now
    }

    /// Runs the prediction forward to local time `now` with the inputs active at each step, and blends out the
    /// visual correction.
    public mutating func advance(to now: Double, track: Track) {
        guard var car = state else { return }
        let dt = Racing.dt
        var steps = 0
        if now - stateTime > 1 { stateTime = now - dt }   // e.g. app was suspended: don't replay a backlog
        while stateTime + dt <= now + 1e-9 && steps < 60 {
            let out = RacePhysics.step(car, input: input(at: stateTime), track: track, segment: segment, dt: dt)
            car = out.car
            segment = out.segment
            stateTime += dt
            steps += 1
        }
        state = car
        let elapsed = max(0, now - (lastDecay ?? now))
        lastDecay = now
        offset = Easing.damp(offset, toward: .zero, rate: Self.correctionRate, dt: elapsed)
        headingOffset = Easing.damp(headingOffset, toward: 0, rate: Self.correctionRate, dt: elapsed)
        if offset.length < 0.01 { offset = .zero }
    }

    /// What to draw at `now`: the prediction extrapolated by the partial step, plus the fading correction.
    public func render(at now: Double, track: Track) -> CarState? {
        guard var car = rawRender(at: now, track: track) else { return nil }
        car.position += offset
        car.heading = AngleMath.wrap(car.heading + headingOffset)
        return car
    }

    private func rawRender(at now: Double, track: Track) -> CarState? {
        guard let state else { return nil }
        let partial = now - stateTime
        guard partial > 0 else { return state }
        return CarModel.step(state, input: input(at: stateTime), params: RacePhysics.params, dt: min(partial, Racing.dt))
    }

    /// Stops predicting (countdown, finished, or my car is gone). Keeps the input history and RTT estimate.
    public mutating func reset() {
        state = nil
        segment = nil
        offset = .zero
        headingOffset = 0
        lastDecay = nil
    }
}
