import Foundation
import GameCore
import RealtimeKit

/// Client-side prediction of the local player's car, so steering feels instant on a 20–50 ms network.
///
/// The client records every input it sends (with its local send time). When an authoritative snapshot arrives,
/// the host's car state reflects inputs sent up to about one round trip ago, so the predictor re-simulates from
/// that state over the last `rtt` seconds with the inputs that were active then (same `RacePhysics` as the host,
/// minus car–car collisions). The visual jump between the old and new prediction is kept as an offset that blends
/// out with a critically damped spring (`correctionTime`), and is dropped entirely when it is implausibly large
/// (`snapDistance`). The spring matters for the chase camera, which is pinned to this car: a plain exponential decay
/// changes the car's velocity abruptly at every correction (30 times a second), which shakes the whole view.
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
        /// The Drift button was held.
        public var drift: Bool = false
    }

    /// Longest re-simulation window (seconds), bounding the work and the size of a correction.
    public static let maxLead: Double = 0.35
    /// RTT assumed before any measurement.
    public static let defaultRTT: Double = 0.08
    /// Corrections larger than this (world units) snap instead of blending.
    public static let snapDistance: Double = 150
    /// Roughly how long (seconds) a visual correction takes to blend out. It starts moving gently (no velocity
    /// step when a correction lands) and settles about as fast as the exponential decay at 9/s it replaced.
    public static let correctionTime: Double = 0.2
    /// How much input history is kept (seconds).
    public static let historySpan: Double = 1.5

    public private(set) var history: [SentInput] = []
    public private(set) var nextSeq = 1
    /// Current round-trip estimate (seconds).
    public private(set) var rtt: Double = CarPredictor.defaultRTT
    /// The newest input `seq` the host has acknowledged.
    public private(set) var hostSeq = 0
    private var rttSamples: [Double] = []
    /// Predicted car at `stateTime` (local clock).
    public private(set) var state: CarState?
    /// The predicted kart extras (drift, boosts, spin, knockback) at `stateTime`.
    public private(set) var kart: KartState = .none
    public private(set) var stateTime: Double = 0
    private var segment: Int?
    /// Visual correction still to be blended out.
    public private(set) var offset: Vec2 = .zero
    public private(set) var headingOffset: Double = 0
    /// Rates of change of the correction (carried across corrections, so stacked ones blend smoothly too).
    private var offsetVelocity: Vec2 = .zero
    private var headingOffsetVelocity: Double = 0
    private var lastDecay: Double?

    public init() {}

    /// True while there is a prediction to show.
    public var isActive: Bool { state != nil }

    // MARK: Inputs

    /// Records an input sent at `time` (with the Drift button held or not) and returns the `seq` to send with it.
    @discardableResult
    public mutating func record(_ input: CarInput, drift: Bool = false, at time: Double) -> Int {
        let seq = nextSeq
        nextSeq += 1
        history.append(SentInput(seq: seq, time: time, input: input, drift: drift))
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
        hostSeq = max(hostSeq, seq)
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

    /// The controls (steering and pedal, and the Drift button) that were being sent at local time `time`.
    func controls(at time: Double) -> (input: CarInput, drift: Bool) {
        guard let sent = history.last(where: { $0.time <= time }) else { return (.none, false) }
        return (sent.input, sent.drift)
    }

    /// The input to replay at local time `time` from an authoritative state: as `input(at:)`, except that it is never
    /// older than `hostSeq`, the newest input the host is known to have been using when it sent that state. The
    /// round-trip estimate places the replay start only roughly; anchoring it on the acknowledged input removes the
    /// systematic part of the error (an input that has already turned the host's car is never replayed late).
    func replayInput(at time: Double) -> CarInput {
        replayControls(at: time).input
    }

    /// `replayInput(at:)` with the Drift button that went with it.
    func replayControls(at time: Double) -> (input: CarInput, drift: Bool) {
        func pair(_ s: SentInput) -> (input: CarInput, drift: Bool) { (s.input, s.drift) }
        guard let i = history.lastIndex(where: { $0.time <= time }) else {
            return history.first(where: { $0.seq == hostSeq }).map(pair) ?? (.none, false)
        }
        if history[i].seq >= hostSeq { return pair(history[i]) }
        return history[i...].first(where: { $0.seq == hostSeq }).map(pair) ?? pair(history[i])
    }

    private mutating func trimHistory(now: Double) {
        let cutoff = now - Self.historySpan
        // Keep the newest entry at or before the cutoff: it is still the active input at the cutoff.
        if let keep = history.lastIndex(where: { $0.time <= cutoff }), keep > 0 {
            history.removeFirst(keep)
        }
    }

    // MARK: Reconcile / advance

    /// A new authoritative state for my plain car (no kart extras, no pads) arrived at local time `now`.
    public mutating func reconcile(server: CarState, at now: Double, track: Track) {
        reconcile(server: server, kart: .none, at: now, course: RaceCourse(bare: track))
    }

    /// A new authoritative state for my kart arrived at local time `now`: the host's car and kart state (drift,
    /// boosts, spin, knockback), replayed over the last round trip with the same kart physics the host runs.
    public mutating func reconcile(server: CarState, kart serverKart: KartState, at now: Double, course: RaceCourse) {
        let before = render(at: now)
        let lead = min(max(rtt, 0), Self.maxLead)
        var t = now - lead
        var car = server
        var k = serverKart
        var seg: Int? = nil
        if let segment, let state, state.position.distance(to: server.position) < Self.snapDistance { seg = segment }
        let dt = Racing.dt
        while t + dt <= now + 1e-9 {
            let controls = replayControls(at: t)
            let out = RacePhysics.step(car, kart: k, input: controls.input, drift: controls.drift, course: course,
                                       segment: seg, dt: dt)
            car = out.car
            k = out.kart
            seg = out.segment
            t += dt
        }
        state = car
        kart = k
        stateTime = t
        segment = seg ?? RacePhysics.project(car.position, track: course.track, segment: nil).segmentIndex
        if let before, let after = rawRender(at: now) {
            let jump = before.position - after.position
            if jump.length > Self.snapDistance || !jump.isFinite {
                clearCorrection()
            } else {
                offset = jump
                headingOffset = AngleMath.shortestDifference(from: after.heading, to: before.heading)
            }
        } else {
            clearCorrection()
        }
        lastDecay = now   // the new correction starts fading from now
    }

    /// Runs the prediction forward to local time `now` with the inputs active at each step, and blends out the
    /// visual correction.
    public mutating func advance(to now: Double, track: Track) {
        advance(to: now, course: RaceCourse(bare: track))
    }

    /// As `advance(to:track:)`, for a kart on `course`.
    public mutating func advance(to now: Double, course: RaceCourse) {
        guard var car = state else { return }
        let dt = Racing.dt
        var steps = 0
        var k = kart
        if now - stateTime > 1 { stateTime = now - dt }   // e.g. app was suspended: don't replay a backlog
        while stateTime + dt <= now + 1e-9 && steps < 60 {
            let controls = controls(at: stateTime)
            let out = RacePhysics.step(car, kart: k, input: controls.input, drift: controls.drift, course: course,
                                       segment: segment, dt: dt)
            car = out.car
            k = out.kart
            segment = out.segment
            stateTime += dt
            steps += 1
        }
        state = car
        kart = k
        let elapsed = max(0, now - (lastDecay ?? now))
        lastDecay = now
        offset = SmoothFollow.smoothDamp(current: offset, target: .zero, velocity: &offsetVelocity,
                                         smoothTime: Self.correctionTime, dt: elapsed)
        headingOffset = SmoothFollow.smoothDamp(current: headingOffset, target: 0, velocity: &headingOffsetVelocity,
                                                smoothTime: Self.correctionTime, dt: elapsed)
        if offset.length < 0.01 && offsetVelocity.length < 0.1 {
            offset = .zero
            offsetVelocity = .zero
        }
    }

    /// What to draw at `now`: the prediction extrapolated by the partial step, plus the fading correction.
    public func render(at now: Double, track: Track) -> CarState? {
        render(at: now)
    }

    /// What to draw at `now` (the course is not needed between steps).
    public func render(at now: Double) -> CarState? {
        guard var car = rawRender(at: now) else { return nil }
        car.position += offset
        car.heading = AngleMath.wrap(car.heading + headingOffset)
        return car
    }

    private func rawRender(at now: Double) -> CarState? {
        guard let state else { return nil }
        let partial = now - stateTime
        let params = RacePhysics.tuning(speed: state.speed, kart: kart)
        if partial < 0 {
            // Drawn a hair before the newest predicted step (the frame clock runs a millisecond or two behind the
            // moment a snapshot was reconciled): extrapolate back along the motion instead of freezing the car
            // for a frame, which would show as a judder of the whole chase-cam view.
            let back = max(partial, -Racing.dt)
            var flying = state
            flying.position += state.forward * (state.speed * -back)
            let ahead = kart.isAirborne ? flying
                : CarModel.step(state, input: RaceKart.effectiveInput(input(at: stateTime), kart: kart),
                                params: params, dt: -back)
            var car = state
            car.position = state.position * 2 - ahead.position
            car.heading = AngleMath.wrap(state.heading - AngleMath.shortestDifference(from: state.heading, to: ahead.heading))
            return car
        }
        guard partial > 0 else { return state }
        // Normally under one step, but a snapshot can be reconciled at a moment the last frame hadn't advanced to
        // yet: cover the whole gap (clamping it to one step put `before` in the wrong place and turned every
        // correction into a one-frame jolt).
        var car = state, time = stateTime, left = min(partial, Racing.dt * 4)
        while left > 1e-9 {
            let step = min(left, Racing.dt)
            car = RacePhysics.coast(car, kart: kart, input: input(at: time), dt: step)
            time += step
            left -= step
        }
        return car
    }

    /// My kart's height above the road at `now` (0 on the ground), smooth between steps.
    public func airHeight(at now: Double) -> Double {
        guard state != nil, kart.isAirborne else { return 0 }
        return kart.airHeight(partial: min(max((now - stateTime) / Racing.dt, 0), 1))
    }

    /// Stops predicting (countdown, finished, or my car is gone). Keeps the input history and RTT estimate.
    public mutating func reset() {
        state = nil
        kart = .none
        segment = nil
        clearCorrection()
        lastDecay = nil
    }

    private mutating func clearCorrection() {
        offset = .zero
        headingOffset = 0
        offsetVelocity = .zero
        headingOffsetVelocity = 0
    }
}

