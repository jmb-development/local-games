import Foundation
import GameCore
import RealtimeKit

/// Client-side prediction of the local player's car, so steering feels instant on a 20–50 ms network.
///
/// The client records every input it sends (with its local send time). When an authoritative snapshot arrives,
/// the host's car state reflects inputs sent up to about one round trip ago, so the predictor re-simulates from
/// that state over the last `rtt` seconds with the inputs that were active then (same `RacePhysics` as the host).
/// Each replayed step uses the controls sent by the end of that step: the host steps on whatever has arrived by
/// its tick, and on this timeline its tick falls at the end of the step (using the controls from the start, as
/// before, turned the kart one step late, a few units of correction on every sharp steer).
///
/// Bumps are predicted too: each step, my kart meets every rival where that rival is *now* (the host's newest
/// snapshot of it carried on along its own motion, a `Rival`), through the same contact maths and masses as the
/// host (`RaceSimulation.bump`), so a bump knocks my kart at once instead of a round trip later, and the host's
/// result lands as a small correction. The same picture of the rivals is what `RaceClient` draws near my kart.
///
/// The visual jump between the old and new prediction is kept as an offset that blends out with a critically
/// damped spring (`correctionTime`), and is dropped entirely when it is implausibly large
/// (`snapDistance`). The spring matters for the chase camera, which is pinned to this car: a plain exponential decay
/// changes the car's velocity abruptly at every correction (30 times a second), which shakes the whole view. For
/// the same reason the correction also carries the difference in velocity between the old and new prediction, so
/// the drawn motion stays continuous where a correction lands.
///
/// Drawing: the prediction runs one simulation step ahead of the frame being drawn, and each frame is drawn on a
/// smooth curve between the last two steps (`RaceCurve`). Coasting on from the newest step and then jumping onto
/// the next one (as before) bent the drawn path at every step, 30 times a second, and the camera with it.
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

    /// On a scene track: which scene events are on and my laps, so my prediction drives on the same road surface
    /// as the host's (`RaceSceneMoment`). Set by `RaceClient` from each snapshot.
    public var moment: RaceSceneMoment = .none
    /// The race step `state` is at (the snapshot's step plus the steps replayed and advanced since), so platforms
    /// and events move on step by step in my prediction as they do on the host.
    private var stepAtState = 0

    /// `moment` at race step `step`.
    private func moment(at step: Int) -> RaceSceneMoment {
        var m = moment
        m.step = step
        return m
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
    /// Predicted car at `stateTime` (local clock). The prediction runs one step ahead of the newest frame drawn,
    /// so a frame always falls between `previous` and `state` and is drawn on a smooth curve between them (see
    /// `RaceCurve`).
    public private(set) var state: CarState?
    /// The predicted kart extras (drift, boosts, spin, knockback) at `stateTime`.
    public private(set) var kart: KartState = .none
    public private(set) var stateTime: Double = 0
    private var segment: Int?
    /// The predicted car one step before `state`, its kart extras, and the curve's tangent there (units per step,
    /// `RaceCurve.nodeTangent`).
    private var previous: CarState?
    private var previousKart: KartState = .none
    private var previousTangent: Vec2?
    /// Visual correction still to be blended out.
    public private(set) var offset: Vec2 = .zero
    public private(set) var headingOffset: Double = 0
    /// Rates of change of the correction (carried across corrections, so stacked ones blend smoothly too).
    private var offsetVelocity: Vec2 = .zero
    private var headingOffsetVelocity: Double = 0
    private var lastDecay: Double?

    /// Rivals as my prediction pictures them, at `stateTime` (and one step earlier, for drawing).
    public private(set) var rivals: [Rival] = []
    private var previousRivals: [Rival] = []
    /// The drawn rivals' fading corrections (`rivalStates`).
    private var rivalCorrections: [PlayerID: RivalCorrection] = [:]
    /// Predicted time of the host snapshot the rivals were taken from: they are only trusted for
    /// `Rival.maxAge` after it.
    private var rivalsFrom: Double = 0
    /// My kart is shielded (heavier in a bump) or finished (a ghost that bumps nobody), as the host last said.
    private var shielded = false
    private var finished = false
    /// The host tick and the rivals of the previous snapshot (for how fast each is turning and speeding up).
    private var lastRivalTick: Int?
    private var lastRivals: [Rival] = []
    /// Bumps are predicted (off only to measure what they bring, in tests).
    var predictsBumps = true
    /// The road the rivals are carried on (its outer wall stops them as it stops every kart).
    private var track: Track?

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
    ///
    /// `others` are the karts in the same snapshot (host step `tick`), in the snapshot's order, which is the order
    /// the host meets them in; my own kart (`me`) may be among them and is skipped. My prediction bumps into them
    /// where they are by now (`Rival`). `shielded` and `finished` are my kart's own Jelly Shield and finish, as the
    /// snapshot shows them.
    public mutating func reconcile(server: CarState, kart serverKart: KartState, at now: Double, course: RaceCourse,
                                   others: [Racing.CarView] = [], me: PlayerID? = nil, tick: Int? = nil,
                                   shielded: Bool = false, finished: Bool = false) {
        let before = render(at: now)
        let motionBefore = rawMotion(at: now)
        let rivalsBefore = rivalStates(at: now), rivalsBeforeEarly = rivalStates(at: now - Self.motionProbe)
        let lead = min(max(rtt, 0), Self.maxLead)
        var t = now - lead
        var car = server
        var k = serverKart
        var seg: Int? = nil
        if let segment, let state, state.position.distance(to: server.position) < Self.snapDistance { seg = segment }
        let dt = Racing.dt
        var prev: CarState?, prevKart = KartState.none, prevTangent: Vec2?
        // The rivals start where this snapshot shows them, at the moment it shows my kart.
        self.shielded = shielded
        self.finished = finished
        rivalsFrom = t
        track = course.track
        let myOrder = me.flatMap { id in others.firstIndex { $0.id == id } }
        var others = !predictsBumps ? [] : others.enumerated().compactMap { i, view -> Rival? in
            guard view.id != me, var rival = Rival(view) else { return nil }
            // The host meets two karts in its own order, which decides which way they are pushed apart when they
            // sit exactly on top of each other.
            rival.first = myOrder.map { i < $0 } ?? false
            // Where along the road it is, carried over from my picture of it (so the wall is the one beside it).
            if let old = rivals.first(where: { $0.id == view.id }), old.car.position.distance(to: rival.car.position) < 100 {
                rival.segment = old.segment
            }
            return rival
        }
        // How fast each rival is turning and speeding up, from the snapshot before this one (a step or two back),
        // so it is carried on round a bend and up to speed rather than straight on at a steady speed.
        if let tick, let last = lastRivalTick, tick > last, tick - last <= 3 {
            let span = Double(tick - last) * dt
            for i in others.indices {
                guard let before = lastRivals.first(where: { $0.id == others[i].id }) else { continue }
                others[i].setTrend(after: before, span: span)
            }
        }
        if let tick {
            lastRivalTick = tick
            lastRivals = others
        }
        var prevOthers = others
        // Up to (and one step past) `now`, so the frame being drawn falls inside the last step.
        var raceStep = moment.step
        while t < now - Self.timeEpsilon {
            let controls = replayControls(at: t + dt - Self.timeEpsilon)
            raceStep += 1
            let out = RacePhysics.step(car, kart: k, input: controls.input, drift: controls.drift, course: course,
                                       segment: seg, dt: dt, moment: moment(at: raceStep))
            prevTangent = prev.map { Self.nodeTangent(car, after: $0) }
            prev = car
            prevKart = k
            car = out.car
            k = out.kart
            seg = out.segment
            t += dt
            prevOthers = others
            bumpRivals(&car, &k, &others, at: t)
        }
        rivals = others
        previousRivals = prevOthers
        state = car
        kart = k
        stateTime = t
        stepAtState = raceStep
        previous = prev
        previousKart = prevKart
        previousTangent = prevTangent
        segment = seg ?? RacePhysics.project(car.position, track: course.track, segment: nil).segmentIndex
        carryRivalCorrections(before: rivalsBefore, beforeEarly: rivalsBeforeEarly, at: now)
        if let before, let after = rawRender(at: now) {
            let jump = before.position - after.position
            if jump.length > Self.snapDistance || !jump.isFinite {
                clearCorrection()
            } else {
                offset = jump
                headingOffset = AngleMath.shortestDifference(from: after.heading, to: before.heading)
                // Keep the drawn velocity continuous too: the new prediction may be moving a little differently
                // from the old one (a different heading, a touch more speed), and a velocity step at every snapshot
                // shakes a camera pinned to the kart. The difference rides on the correction and eases out with it.
                if let old = motionBefore, let new = rawMotion(at: now) {
                    var kick = old.velocity - new.velocity
                    if kick.length > Self.maxVelocityCarry { kick = kick.normalized * Self.maxVelocityCarry }
                    if kick.isFinite { offsetVelocity += kick }
                    let turn = old.turnRate - new.turnRate
                    if turn.isFinite { headingOffsetVelocity += min(max(turn, -3), 3) }
                }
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
        track = course.track
        let dt = Racing.dt
        var steps = 0
        var k = kart
        if now - stateTime > 1 {
            // e.g. the app was suspended: don't replay a backlog, and don't draw a curve across the gap. The rivals
            // are long out of date too.
            stateTime = now - dt
            previous = nil
            previousTangent = nil
            rivals = []
            previousRivals = []
        }
        var others = rivals
        // One step past `now` (see `state`): the frame at `now` is drawn between `previous` and `state`.
        while stateTime < now - Self.timeEpsilon && steps < 60 {
            let controls = controls(at: stateTime + dt - Self.timeEpsilon)
            stepAtState += 1
            let out = RacePhysics.step(car, kart: k, input: controls.input, drift: controls.drift, course: course,
                                       segment: segment, dt: dt, moment: moment(at: stepAtState))
            previousTangent = previous.map { Self.nodeTangent(car, after: $0) }
            previous = car
            previousKart = k
            car = out.car
            k = out.kart
            segment = out.segment
            stateTime += dt
            steps += 1
            previousRivals = others
            bumpRivals(&car, &k, &others, at: stateTime)
        }
        state = car
        kart = k
        rivals = others
        let elapsed = max(0, now - (lastDecay ?? now))
        lastDecay = now
        offset = SmoothFollow.smoothDamp(current: offset, target: .zero, velocity: &offsetVelocity,
                                         smoothTime: Self.correctionTime, dt: elapsed)
        headingOffset = SmoothFollow.smoothDamp(current: headingOffset, target: 0, velocity: &headingOffsetVelocity,
                                                smoothTime: Self.correctionTime, dt: elapsed)
        decayRivalCorrections(elapsed)
        if offset.length < 0.01 && offsetVelocity.length < 0.1 {
            offset = .zero
            offsetVelocity = .zero
        }
    }

    /// What to draw at `now`: the prediction on the curve between its last two steps, plus the fading correction.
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

    /// Slack (seconds) when comparing frame times with step times, so floating-point sums of `Racing.dt` never add
    /// or skip a step.
    static let timeEpsilon: Double = 1e-6
    /// The most velocity (units/s) a correction carries over to keep the drawn motion continuous; a bigger
    /// difference is a knock or a wall, which may as well show.
    static let maxVelocityCarry: Double = 60

    /// The curve's tangent at step `car`, reached from step `before` one step earlier (`RaceCurve.nodeTangent`).
    static func nodeTangent(_ car: CarState, after before: CarState) -> Vec2 {
        let ratio = abs(before.speed) > 1 ? car.speed / before.speed : 1
        return RaceCurve.nodeTangent(chord: car.position - before.position,
                                     turn: AngleMath.shortestDifference(from: before.heading, to: car.heading),
                                     speedRatio: ratio)
    }

    /// The raw prediction's velocity (units/s) and turn rate (rad/s) at `now`, from two points 4 ms apart.
    private func rawMotion(at now: Double) -> (velocity: Vec2, turnRate: Double)? {
        let h = 0.004
        guard let a = rawRender(at: now - h), let b = rawRender(at: now) else { return nil }
        return ((b.position - a.position) * (1 / h), AngleMath.shortestDifference(from: a.heading, to: b.heading) / h)
    }

    /// Where `now` falls in the newest step: 0 at `previous`, 1 at `state` (below 0 for a frame drawn a hair before
    /// `previous`, above 1 before `advance` has caught up).
    private func stepFraction(at now: Double) -> Double {
        1 - (stateTime - now) / Racing.dt
    }

    private func rawRender(at now: Double) -> CarState? {
        guard let state else { return nil }
        let u = stepFraction(at: now)
        if let previous, u <= 1 + Self.timeEpsilon / Racing.dt {
            // The usual case: between the last two predicted steps, on a curve that keeps the motion smooth across
            // steps (`RaceCurve`). The tangent at `state` is worked out from `state` and `previous` alone, and the
            // next step reuses exactly that value at its start (`previousTangent`), so there is no kink at a step.
            let left = previousTangent
                ?? RaceCurve.tangent(heading: previous.heading, speed: previous.speed, push: previousKart.push,
                                     span: Racing.dt)
            let right = Self.nodeTangent(state, after: previous)
            var car = state
            if u >= 0 {
                car.position = RaceCurve.point(previous.position, left, state.position, right, u)
                car.heading = AngleMath.lerpAngle(previous.heading, state.heading, u)
                car.speed = Easing.lerp(previous.speed, state.speed, u)
            } else {
                // Drawn a hair before `previous` (the frame clock runs a millisecond or two behind the moment a
                // snapshot was reconciled): extrapolate back along the motion instead of freezing the car for a
                // frame, which would show as a judder of the whole chase-cam view.
                let back = max(u, -1)
                car.position = previous.position + left * back
                car.heading = AngleMath.wrap(previous.heading
                    + AngleMath.shortestDifference(from: previous.heading, to: state.heading) * back)
                car.speed = previous.speed
            }
            return car
        }
        let partial = now - stateTime
        let params = RacePhysics.tuning(speed: state.speed, kart: kart)
        if partial < 0 {
            // No earlier step to curve from (a fresh prediction): extrapolate back along the motion.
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
        // Past the newest step (a snapshot reconciled at a moment the last frame hadn't advanced to yet): coast on
        // over the whole gap (clamping it to one step put `before` in the wrong place and turned every correction
        // into a one-frame jolt).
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
        guard state != nil else { return 0 }
        if previous != nil {
            // Between the last two steps: the flight as it stood at the earlier one, `u` of a step on (so the
            // landing step reaches the road exactly as the next one starts).
            let u = stepFraction(at: now)
            if u <= 1 + Self.timeEpsilon / Racing.dt {
                guard previousKart.isAirborne || previousKart.isFalling else { return 0 }
                return previousKart.airHeight(partial: min(max(u, 0), 1))
            }
        }
        guard kart.isAirborne || kart.isFalling else { return 0 }
        return kart.airHeight(partial: min(max((now - stateTime) / Racing.dt, 0), 1))
    }

    /// Stops predicting (countdown, finished, or my car is gone). Keeps the input history and RTT estimate.
    public mutating func reset() {
        state = nil
        kart = .none
        segment = nil
        previous = nil
        previousKart = .none
        previousTangent = nil
        rivals = []
        previousRivals = []
        rivalCorrections = [:]
        clearCorrection()
        lastDecay = nil
    }

    private mutating func clearCorrection() {
        offset = .zero
        headingOffset = 0
        offsetVelocity = .zero
        headingOffsetVelocity = 0
    }

    // MARK: Bumps

    /// One prediction step's bumps, after my kart has moved to time `t`: every rival moves on a step too, and my
    /// kart meets each one exactly as the host's `RaceSimulation.collide` would (same maths, same masses; a kart in
    /// the air, a finished kart and one that left never bump). The rival takes its share of the bump as well, but
    /// only in my phone's picture of it (so a rival I have shoved aside doesn't stay in my way and keep shoving
    /// back); the host's next snapshots show where it really went. Rivals older than `Rival.maxAge` are not trusted
    /// to be anywhere in particular and are left alone.
    func bumpRivals(_ car: inout CarState, _ kart: inout KartState, _ rivals: inout [Rival], at t: Double) {
        guard !rivals.isEmpty else { return }
        for i in rivals.indices { rivals[i].step(Racing.dt, track: track) }
        guard t - rivalsFrom <= Rival.maxAge, !finished, !kart.isAirborne, !kart.isFalling else { return }
        for i in rivals.indices where rivals[i].bumps {
            Self.bump(&car, &kart, shielded: shielded, against: &rivals[i])
        }
    }

    /// My kart (`car`, `kart`) meets one rival, as the host's `collide` would have them meet: in the host's order
    /// (`Rival.first`), so even two karts exactly on top of each other are pushed apart the way the host pushes them.
    static func bump(_ car: inout CarState, _ kart: inout KartState, shielded: Bool, against rival: inout Rival) {
        let mine = BumpBody(car: car, kart: kart, mass: RaceSimulation.bumpMass(kart: kart, shielded: shielded))
        guard let hit = rival.first ? RaceSimulation.bump(rival.body, mine) : RaceSimulation.bump(mine, rival.body)
        else { return }
        let (me, them) = rival.first ? (hit.b, hit.a) : (hit.a, hit.b)
        car.position = me.position
        me.knock(&car, &kart)
        rival.car.position = them.position
        them.knock(&rival.car, &rival.kart)
        guard hit.isHard else { return }
        // Both noses wobble, as on the host (the rival's sends it off on a slightly different line).
        if kart.rocket == 0 && kart.spin == 0 { kart.wobble = RaceKart.wobbleSteps }
        if rival.kart.rocket == 0 && rival.kart.spin == 0 {
            rival.kart.wobble = RaceKart.wobbleSteps
            rival.turnRate = 0
        }
    }

    /// Where my phone pictures each rival at `now`, on my kart's timeline (where my kart meets it), for drawing
    /// the rivals close to my kart there (`RaceClient`). Like my own kart it carries a correction that blends out
    /// when a new snapshot moves the picture a little, so the drawn rival never hops.
    public func rivalStates(at now: Double) -> [PlayerID: CarState] {
        var out = rawRivalStates(at: now)
        for (id, c) in rivalCorrections {
            guard var car = out[id] else { continue }
            car.position += c.offset
            car.heading = AngleMath.wrap(car.heading + c.heading)
            out[id] = car
        }
        return out
    }

    /// The rivals at `now` without their corrections: between the prediction's last two steps, moved on from the
    /// earlier one along their own motion (so the drawn path bends smoothly round a turn), with whatever my kart's
    /// bump did to them in the newest step blended in across it.
    private func rawRivalStates(at now: Double) -> [PlayerID: CarState] {
        // Carried on too long without a snapshot, they could be anywhere: draw them as the snapshots show them
        // (`RaceClient` eases them back there).
        guard state != nil, !rivals.isEmpty, stateTime - rivalsFrom <= Rival.drawAge else { return [:] }
        // Usually inside the newest step; a moment either side of it when a snapshot is reconciled between frames
        // (carried on along the rival's motion then, as my kart is in `rawRender`, so its correction is measured
        // from where it really was drawn).
        let u = min(max(stepFraction(at: now), -1), 4)
        var out: [PlayerID: CarState] = [:]
        for r in rivals {
            guard let p = previousRivals.first(where: { $0.id == r.id }) else {
                out[r.id] = r.car
                continue
            }
            var car = r.car
            if u > 1 {
                var ahead = r
                ahead.step(Racing.dt * (u - 1), track: track)
                car = ahead.car
            } else if u >= 0 {
                var part = p, whole = p
                part.step(Racing.dt * u, track: track)
                whole.step(Racing.dt, track: track)
                car.position = part.car.position + (r.car.position - whole.car.position) * u
                car.heading = AngleMath.lerpAngle(p.car.heading, r.car.heading, u)
                car.speed = part.car.speed
            } else {
                car = p.car
                car.position += (p.car.velocity + p.kart.push) * (Racing.dt * u)
            }
            out[r.id] = car
        }
        return out
    }

    /// Takes over the drawn rivals' corrections when a snapshot has just replaced the rivals: `before` (and
    /// `beforeEarly`, a moment earlier) is how they were drawn just before.
    private mutating func carryRivalCorrections(before: [PlayerID: CarState], beforeEarly: [PlayerID: CarState],
                                                at now: Double) {
        let after = rawRivalStates(at: now), afterEarly = rawRivalStates(at: now - Self.motionProbe)
        var next: [PlayerID: RivalCorrection] = [:]
        for (id, a) in after {
            guard let b = before[id] else { continue }
            let jump = b.position - a.position
            guard jump.isFinite, jump.length < Rival.snapDistance else { continue }
            var c = rivalCorrections[id] ?? RivalCorrection()
            c.offset = jump
            c.heading = AngleMath.shortestDifference(from: a.heading, to: b.heading)
            if let b0 = beforeEarly[id], let a0 = afterEarly[id] {
                var kick = ((b.position - b0.position) - (a.position - a0.position)) * (1 / Self.motionProbe)
                if kick.length > Self.maxVelocityCarry { kick = kick.normalized * Self.maxVelocityCarry }
                if kick.isFinite { c.velocity += kick }
            }
            next[id] = c
        }
        rivalCorrections = next
    }

    /// Eases the drawn rivals' corrections out over `elapsed` seconds (as my kart's).
    private mutating func decayRivalCorrections(_ elapsed: Double) {
        for id in Array(rivalCorrections.keys) {
            guard var c = rivalCorrections[id] else { continue }
            c.offset = SmoothFollow.smoothDamp(current: c.offset, target: .zero, velocity: &c.velocity,
                                               smoothTime: Self.correctionTime, dt: elapsed)
            var spin = 0.0
            c.heading = SmoothFollow.smoothDamp(current: c.heading, target: 0, velocity: &spin,
                                                smoothTime: Self.correctionTime, dt: elapsed)
            if c.offset.length < 0.01 && c.velocity.length < 0.1 && abs(c.heading) < 1e-4 {
                rivalCorrections[id] = nil
            } else {
                rivalCorrections[id] = c
            }
        }
    }

    /// How far apart (seconds) the two looks are that give a drawn motion's velocity.
    static let motionProbe: Double = 0.004
}

/// A drawn rival's fading correction (see `CarPredictor.rivalStates`).
struct RivalCorrection: Sendable, Equatable {
    var offset: Vec2 = .zero
    var velocity: Vec2 = .zero
    var heading: Double = 0
}

/// A rival kart as my phone's prediction pictures it right now: the host's newest snapshot of it carried on for up
/// to `maxAge` seconds, turning and speeding up as it was between its last two snapshots (its controls are not
/// known here), with any wobble, spin-out and knockback playing out as `RacePhysics` plays them. Over a call that
/// snapshot is about a round trip older than my predicted kart, and my kart has to bump into where the rival is by
/// now, not where it was.
public struct Rival: Sendable, Equatable {
    /// How long (seconds) a snapshot of a rival is carried on before it is no longer trusted for bumps (it covers
    /// the longest prediction, `CarPredictor.maxLead`, plus a few lost snapshots).
    public static let maxAge: Double = 0.5
    /// ...and how long it is still drawn where my phone pictures it (a little longer: a snapshot or two lost on a
    /// slow call shouldn't send it sliding back to where the snapshots show it and forward again a moment later).
    public static let drawAge: Double = 1
    /// A drawn rival that a new snapshot moves further than this (a respawn, or a long gap) jumps there instead of
    /// blending.
    static let snapDistance: Double = 60

    public var id: PlayerID
    public var car: CarState
    /// Its kart extras (only the knockback, build, boosts and air matter here).
    public var kart: KartState
    public var shielded: Bool
    /// How fast it is turning (rad/s), from its last two snapshots; 0 when unknown or not to be trusted.
    public var turnRate: Double = 0
    /// It comes before my kart in the host's order (`RaceSimulation.collide` meets it as A, my kart as B).
    public var first = false
    /// Its nearest centreline segment (the wall beside it), once known.
    var segment: Int?

    /// The fastest turn (rad/s) a rival is carried on round; a kart's own steering tops out around here.
    static let maxTurnRate: Double = 3

    /// A rival from a snapshot; `nil` for a finished kart (a ghost that never bumps).
    init?(_ view: Racing.CarView) {
        guard view.finishTime == nil else { return nil }
        id = view.id
        car = view.carState
        kart = view.kart
        shielded = view.isShielded
    }

    /// It takes part in bumps (not flying over everyone off a spoon ramp).
    var bumps: Bool { !kart.isAirborne && !kart.isFalling }

    var body: BumpBody {
        BumpBody(car: car, kart: kart, mass: RaceSimulation.bumpMass(kart: kart, shielded: shielded))
    }

    /// How fast it is speeding up (units/s², negative when slowing), from its last two snapshots; 0 when unknown.
    public var acceleration: Double = 0

    /// Sets how it is turning and speeding up from how it moved since `before`, its previous snapshot `span`
    /// seconds earlier. No turn while it spins or wobbles (its nose swings about then, which says nothing about
    /// where it is going), no change of speed across a knock (that is the bump, not the driver), and nothing from
    /// numbers that are no good.
    mutating func setTrend(after before: Rival, span: Double) {
        guard span > 0 else { return }
        let rate = AngleMath.shortestDifference(from: before.car.heading, to: car.heading) / span
        if rate.isFinite && kart.spin == 0 && kart.wobble == 0 && before.kart.wobble == 0 {
            turnRate = min(max(rate, -Self.maxTurnRate), Self.maxTurnRate)
        }
        let speeding = (car.speed - before.car.speed) / span
        if speeding.isFinite && kart.push == .zero && before.kart.push == .zero && kart.spin == 0 {
            acceleration = min(max(speeding, -RacePhysics.params.brake), RacePhysics.params.acceleration * 2)
        }
    }

    /// Carries it on by `dt` as `RacePhysics` moves a kart whose controls are unknown: speeding up or slowing as it
    /// was and round its turn, then the nose swing of a spin-out or a bump wobble (as the host swings it, step by
    /// step; a wobble alone turns a kart's path by several units over a round trip), then its knockback, fading,
    /// then the outer wall of `track` (the host's own wall maths: it is never carried through the grass divider
    /// between two close stretches of road, onto my kart's side).
    mutating func step(_ dt: Double, track: Track? = nil) {
        if kart.isFalling { return }
        if acceleration != 0 {
            let next = car.speed + acceleration * dt
            // Slowing stops at a standstill; speeding up stops at the fastest any kart goes.
            car.speed = car.speed > 0 && next < 0 ? 0 : min(next, RaceKart.topSpeed)
        }
        car.heading = AngleMath.wrap(car.heading + turnRate * dt)
        car.position += car.forward * (car.speed * dt)
        if kart.spin > 0 {
            let floor = RaceKart.spinFloorSpeed, slow = RaceKart.spinDeceleration * dt
            if car.speed > floor { car.speed = max(floor, car.speed - slow) }
            car.heading = AngleMath.wrap(car.heading + RacePhysics.swing(left: kart.spin, total: RaceKart.spinSteps,
                                                                         amplitude: RaceKart.spinWobble, cycles: 2))
            kart.spin -= 1
        }
        if kart.wobble > 0 {
            car.heading = AngleMath.wrap(car.heading + RacePhysics.swing(left: kart.wobble, total: RaceKart.wobbleSteps,
                                                                         amplitude: RaceKart.bumpWobble, cycles: 1.5))
            kart.wobble -= 1
        }
        if kart.push != .zero {
            car.position += kart.push * dt
            kart.push = kart.push * RaceKart.pushDecay
            if !kart.push.isFinite || kart.push.length < 2 { kart.push = .zero }
        }
        if let track {
            let proj = RacePhysics.project(car.position, track: track, segment: segment)
            segment = proj.segmentIndex
            RacePhysics.wall(&car, &kart, proj: proj, track: track)
        }
        if kart.air > 0 { kart.air -= 1 }
        if kart.boost > 0 { kart.boost -= 1 }
        if kart.rocket > 0 { kart.rocket -= 1 }
    }
}
