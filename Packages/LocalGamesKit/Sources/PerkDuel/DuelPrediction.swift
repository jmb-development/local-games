import Foundation
import RealtimeKit

/// Predicts my own fighter from my inputs so moving, jumping and rolling answer the thumb at once (spec 8.4),
/// modelled on Racing's `CarPredictor`.
///
/// Every input sent is kept with its local send time. When a snapshot brings the host's body (`PrivateView.body`),
/// that body is the result of inputs sent up to about one round trip ago, so the predictor re-runs the same
/// `Movement.step` the host runs over the last `min(rtt, maxLead)` seconds, in whole steps, with the inputs that
/// were being sent then. Jump and roll presses are counters, and `Movement.step` acts on one only when it is above
/// the body's `jumpsSeen` / `dodgesSeen`, so a replay never applies a press twice and never loses one.
///
/// Drawing: the prediction runs one step ahead of the frame being drawn, and each frame is drawn between the last
/// two steps, so 60 and 120 Hz screens move smoothly. The jump between the old and the new prediction is kept as
/// an offset that a critically damped spring takes out over `correctionTime`; a jump larger than `snapDistance`,
/// or any change of `warp` (a teleport), snaps.
///
/// Not predicted: knockback and anything else a rival or a perk hook does to me (recoil, a hob hop). Those arrive
/// as a correction, which is meant to feel like being shoved.
public struct FighterPredictor {
    public static let correctionTime = 0.15, snapDistance = 90.0, maxLead = 0.30, defaultRTT = 0.08
    /// Seconds of sent inputs kept.
    public static let historySpan = 1.5
    /// The most velocity (u/s) a correction carries over to keep the drawn motion continuous; more than this is a
    /// shove, which may as well show.
    static let maxVelocityCarry = 120.0
    /// Slack when comparing frame times with step times, so sums of `dt` never add or skip a step.
    static let timeEpsilon = 1e-6
    static let dt = PerkDuel.Tuning.dt

    /// An input as sent, with its `seq` and local send time.
    public struct SentInput: Hashable, Sendable {
        public var seq: Int
        public var time: Double
        public var input: PerkDuel.DuelInput
    }

    /// Measured round trip to the host, seconds (the smallest of the recent samples, at most `maxLead`).
    public private(set) var rtt: Double = FighterPredictor.defaultRTT
    public private(set) var history: [SentInput] = []
    /// The newest input `seq` the host has acknowledged.
    public private(set) var hostSeq = 0
    private var samples: [Double] = []

    /// The predicted body at `stateTime` (local clock), one step ahead of the newest frame drawn.
    public private(set) var state: DuelBody?
    public private(set) var stateTime = 0.0
    /// The predicted body one step before `state`.
    private var previous: DuelBody?
    /// The host's body from the newest snapshot.
    public private(set) var server: DuelBody?
    /// Visual correction still to be blended out, and its rate of change.
    public private(set) var offset: Vec2 = .zero
    private var offsetVelocity: Vec2 = .zero
    private var lastDecay: Double?
    /// The host's round step that `state` stands at (hazard cycles are a function of it).
    private var stateSteps = 0

    public init() {}

    /// True while there is a prediction to show.
    public var isActive: Bool { state != nil }

    // MARK: Inputs

    /// Remembers an input I sent, with its `seq` and when.
    public mutating func record(_ input: PerkDuel.DuelInput, seq: Int, at time: Double) {
        guard time.isFinite else { return }
        if let last = history.last, time < last.time { history.removeAll() }   // the clock went back: start again
        history.append(SentInput(seq: seq, time: time, input: input))
        let cutoff = time - Self.historySpan
        // Keep the newest entry at or before the cutoff: it is still the input in force at the cutoff.
        if let keep = history.lastIndex(where: { $0.time <= cutoff }), keep > 0 { history.removeFirst(keep) }
    }

    /// The host has seen input `seq`, learned at local time `time`. Feeds the round-trip estimate.
    mutating func acknowledge(_ seq: Int, at time: Double) {
        guard seq > 0 else { return }
        // Acks arrive in order (older snapshots are dropped before this), so the newest one is the host's; one
        // below the last is the host taking this screen's fresh numbering after a rebuild.
        hostSeq = seq
        guard let sent = history.last(where: { $0.seq == seq }) else { return }
        let sample = time - sent.time
        guard sample.isFinite, sample >= 0 else { return }
        samples.append(sample)
        if samples.count > 20 { samples.removeFirst(samples.count - 20) }
        rtt = min(samples.min() ?? Self.defaultRTT, Self.maxLead)
    }

    /// The input that was being sent at local time `time` (idle before the first one).
    public func input(at time: Double) -> PerkDuel.DuelInput {
        history.last(where: { $0.time <= time + Self.timeEpsilon })?.input ?? .idle
    }

    /// As `input(at:)`, but never older than `hostSeq`, the newest input the host is known to have had when it
    /// made the body being replayed from. The round-trip estimate places the replay start only roughly; anchoring
    /// it on the acknowledged input removes the systematic part of that error.
    func replayInput(at time: Double) -> PerkDuel.DuelInput {
        guard let i = history.lastIndex(where: { $0.time <= time + Self.timeEpsilon }) else {
            return history.first(where: { $0.seq == hostSeq })?.input ?? history.first?.input ?? .idle
        }
        if history[i].seq >= hostSeq { return history[i].input }
        return history[i...].first(where: { $0.seq == hostSeq })?.input ?? history[i].input
    }

    // MARK: Reconcile and advance

    /// Takes the host's body (`PrivateView.body`) and the newest input `seq` it had seen (`ack`), at local time
    /// `time`, and predicts again from it.
    public mutating func reconcile(body: DuelBody, ack: Int, params: MoveParams, world: World, at time: Double) {
        reconcile(body: body, ack: ack, params: params, world: world, at: time, late: 0)
    }

    /// As above. `late` is how long ago (seconds) the snapshot would have arrived on a steady link: the client
    /// passes the arrival jitter here so a late snapshot is replayed further, and peas and my figure stay on the
    /// same moment.
    public mutating func reconcile(body: DuelBody, ack: Int, params: MoveParams, world: World, at time: Double, late: Double) {
        guard time.isFinite, body.pos.isFinite, body.vel.isFinite else { return }
        acknowledge(ack, at: time)
        let warped = server.map { $0.warp != body.warp } ?? true
        // Bring the old prediction (and its fading correction) up to this moment first, so the new one is compared
        // with what is actually on screen now.
        if !warped, state != nil { catchUp(to: time, input: input(at: time), params: params, world: world) }
        let before = warped ? nil : drawn(at: time)
        let rawBefore = warped ? nil : raw(at: time)
        let motionBefore = warped ? nil : rawVelocity(at: time)
        server = body

        let lead = min(max(rtt + max(late, 0), 0), Self.maxLead)
        var t = time - lead
        var b = body
        var prev: DuelBody?
        var steps = world.roundSteps
        // Whole steps up to (and one past) `time`, so the frame drawn at `time` falls inside the last step.
        while t < time - Self.timeEpsilon {
            prev = b
            steps = Self.nextSteps(steps, params)
            _ = Movement.step(&b, input: replayInput(at: t), params: params, world: world.at(steps: steps), dt: Self.dt)
            t += Self.dt
        }
        state = b
        previous = prev
        stateTime = t
        stateSteps = steps

        if let before, let after = raw(at: time) {
            var jump = before.pos - after.pos
            // Ground is ground: a figure standing before and after never floats or sinks while a correction blends.
            if let rawBefore, rawBefore.grounded && b.grounded { jump.y = 0 }
            if b.grounded && jump.y > 0 { jump.y = 0 }
            if !jump.isFinite || jump.length > Self.snapDistance {
                clearCorrection()
            } else {
                offset = jump
                if let old = motionBefore, let new = rawVelocity(at: time) {
                    var kick = old - new
                    if b.grounded { kick.y = 0 }
                    if kick.length > Self.maxVelocityCarry { kick = kick.normalized * Self.maxVelocityCarry }
                    if kick.isFinite { offsetVelocity += kick }
                }
            }
        } else {
            clearCorrection()
        }
        lastDecay = time
    }

    /// Steps the prediction up to `time` with the current `input` (for steps after the last input sent; earlier
    /// steps use what was sent) and returns the body to draw.
    public mutating func advance(to time: Double, input: PerkDuel.DuelInput, params: MoveParams, world: World) -> DuelBody {
        guard let b = state, time.isFinite else { return server ?? DuelBody() }
        catchUp(to: time, input: input, params: params, world: world)
        return drawn(at: time) ?? b
    }

    /// Steps the prediction on to `time` (one step past it) and lets the correction fade for the time gone by.
    private mutating func catchUp(to time: Double, input: PerkDuel.DuelInput, params: MoveParams, world: World) {
        guard var b = state else { return }
        if time - stateTime > 1 {
            // The app was suspended: no backlog, and no line drawn across the gap.
            stateTime = time - Self.dt
            previous = nil
        }
        let lastSent = history.last?.time ?? -.infinity
        var n = 0
        while stateTime < time - Self.timeEpsilon && n < 60 {
            let use = stateTime >= lastSent - Self.timeEpsilon ? input : self.input(at: stateTime)
            previous = b
            stateSteps = Self.nextSteps(stateSteps, params)
            _ = Movement.step(&b, input: use, params: params, world: world.at(steps: stateSteps), dt: Self.dt)
            stateTime += Self.dt
            n += 1
        }
        state = b
        let elapsed = max(0, time - (lastDecay ?? time))
        lastDecay = time
        if elapsed > 0 {
            offset = SmoothFollow.smoothDamp(current: offset, target: .zero, velocity: &offsetVelocity,
                                             smoothTime: Self.correctionTime, dt: elapsed)
        }
        if offset.length < 0.01 && offsetVelocity.length < 0.1 {
            offset = .zero
            offsetVelocity = .zero
        }
    }

    /// The body to draw at `time`: the prediction between its last two steps, plus the fading correction.
    public func drawn(at time: Double) -> DuelBody? {
        guard var b = raw(at: time) else { return nil }
        b.pos += offset
        return b
    }

    /// Stops predicting (not in play). Keeps the input history and the round-trip estimate.
    public mutating func reset() {
        state = nil
        previous = nil
        server = nil
        lastDecay = nil
        clearCorrection()
    }

    // MARK: Internals

    private mutating func clearCorrection() {
        offset = .zero
        offsetVelocity = .zero
    }

    /// Round steps advance only while the fight is on (the host holds them at 0 through the countdown).
    private static func nextSteps(_ steps: Int, _ params: MoveParams) -> Int {
        params.canMove ? steps + 1 : steps
    }

    /// Where `time` falls in the newest step: 0 at `previous`, 1 at `state`.
    private func fraction(at time: Double) -> Double { 1 - (stateTime - time) / Self.dt }

    /// The prediction at `time` without the correction.
    func raw(at time: Double) -> DuelBody? {
        guard let state else { return nil }
        guard let previous else { return state }
        let u = min(max(fraction(at: time), 0), 1)
        var b = state
        b.pos = Self.between(previous, state, u)
        if u < 0.5 { b.facing = previous.facing }
        return b
    }

    /// The raw prediction's velocity at `time`, from two points 4 ms apart.
    private func rawVelocity(at time: Double) -> Vec2? {
        let h = 0.004
        guard let a = raw(at: time - h), let b = raw(at: time) else { return nil }
        let v = (b.pos - a.pos) * (1 / h)
        return v.isFinite ? v : nil
    }

    /// A point between two steps. Free flight (only gravity changed the velocity) follows the true curve through
    /// both ends; anything else (a landing, a wall, a roll starting) is a straight line, which cannot overshoot.
    static func between(_ a: DuelBody, _ b: DuelBody, _ u: Double) -> Vec2 {
        let chord = b.pos - a.pos
        let dv = b.vel - a.vel
        let smooth = !a.grounded && !b.grounded && !a.isRolling && !b.isRolling && !a.hanging && !b.hanging
            && dv.length < 90 && a.vel.isFinite && b.vel.isFinite && chord.length < 60
        guard smooth else { return a.pos.lerp(to: b.pos, u) }
        // Cubic Hermite with the end velocities as tangents (exact for constant acceleration).
        let m0 = a.vel * dt, m1 = b.vel * dt
        let u2 = u * u, u3 = u2 * u
        let h00 = 2 * u3 - 3 * u2 + 1, h10 = u3 - 2 * u2 + u, h01 = -2 * u3 + 3 * u2, h11 = u3 - u2
        let p = a.pos * h00 + m0 * h10 + b.pos * h01 + m1 * h11
        return p.isFinite ? p : a.pos.lerp(to: b.pos, u)
    }
}

extension World {
    /// The same room at another round step (hazard cycles depend on it).
    func at(steps: Int) -> World {
        guard steps != roundSteps else { return self }
        var w = self
        w.roundSteps = steps
        return w
    }
}
