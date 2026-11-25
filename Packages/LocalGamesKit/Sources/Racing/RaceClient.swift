import Foundation
import GameCore
import RealtimeKit

/// Interpolation between two snapshots (cars by id, headings along the shorter arc; flying items and marbles by
/// position in their lists while those line up).
public enum RaceInterpolation {
    /// Cars that moved further than this between snapshots (a respawn) are not blended.
    public static let teleportDistance: Double = 200

    public static func interpolate(_ a: Racing.PublicView, _ b: Racing.PublicView, _ t: Double) -> Racing.PublicView {
        var out = b
        // Seconds of host time between the two snapshots (usually one step).
        let span = Double(max(b.tick - a.tick, 1)) * Racing.dt
        out.cars = b.cars.map { cb in
            guard let ca = a.cars.first(where: { $0.id == cb.id }),
                  ca.position.distance(to: cb.position) < teleportDistance else { return cb }
            var c = cb
            // Along a curve that keeps each kart's motion smooth from one snapshot pair to the next (straight
            // lines turned every 33 ms, a judder right beside my kart); straight when a knock or a wall makes the
            // curve unreliable (`RaceCurve`).
            // Each end's tangent: the move into that snapshot (along its heading at its speed), turned by the
            // pair's turn as `RaceCurve.nodeTangent` does.
            let turn = AngleMath.shortestDifference(from: ca.heading, to: cb.heading)
            let ratio = abs(ca.speed) > 1 ? cb.speed / ca.speed : 1
            let m0 = RaceCurve.nodeTangent(chord: RaceCurve.tangent(heading: ca.heading, speed: ca.speed, push: ca.kart.push, span: span),
                                           turn: turn, speedRatio: ratio)
            let m1 = RaceCurve.nodeTangent(chord: RaceCurve.tangent(heading: cb.heading, speed: cb.speed, push: cb.kart.push, span: span),
                                           turn: turn, speedRatio: ratio)
            let p = RaceCurve.point(ca.position, m0, cb.position, m1, t)
            c.x = p.x
            c.y = p.y
            c.heading = AngleMath.lerpAngle(ca.heading, cb.heading, t)
            c.speed = Easing.lerp(ca.speed, cb.speed, t)
            let ha = ca.kart.airHeight(), hb = cb.kart.airHeight()
            if ha != 0 || hb != 0 { c.airLift = Easing.lerp(ha, hb, t) }
            return c
        }
        // Corks fly at up to ~600 units/s: drawn straight from 30 Hz snapshots they visibly hop. The host keeps
        // them in firing order, so while both snapshots list the same kinds in the same order, entry i is the
        // same item in both and can be blended (a cork that hit something changes the list, so nothing is
        // blended across a change).
        if let sa = a.shots, let sb = b.shots, sa.count == sb.count, zip(sa, sb).allSatisfy({ $0.kind == $1.kind }) {
            out.shots = zip(sa, sb).map { pa, pb in
                guard pa.position.distance(to: pb.position) < teleportDistance else { return pb }
                var s = pb
                s.x = Easing.lerp(pa.x, pb.x, t)
                s.y = Easing.lerp(pa.y, pb.y, t)
                s.heading = AngleMath.lerpAngle(pa.heading, pb.heading, t)
                return s
            }
        }
        // Marbles never move, so they are never blended: the newest snapshot's are where they lie.
        return out
    }
}

/// World ↔ screen mapping for the race view. The race view is a chase camera: the world turns so the followed car
/// always points up the screen, which keeps "left" meaning left whichever way the car faces. The minimap stays
/// north-up (`fit`).
public enum RaceCamera {
    /// Fraction of a lap the screen diagonal should cover.
    public static let visibleFraction: Double = 0.25
    /// Where on screen (fractions of width/height) the camera's focus point sits: a little below centre, so more of
    /// the road ahead is visible.
    public static let anchor = Vec2(0.5, 0.6)
    /// Roughly how long (seconds) the view takes to swing round to the car's heading. The camera follows with a
    /// critically damped spring, so it starts and stops turning smoothly instead of locking rigidly to the car
    /// (which made every steering input feel like a snap); the car visibly turns a little ahead of the view.
    /// Lower is snappier.
    public static let turnSmoothTime: Double = 0.2

    /// The screen rotation (radians) that makes world heading `heading` point straight up.
    public static func rotation(forHeading heading: Double) -> Double { -Double.pi / 2 - heading }

    /// Screen position of world point `p` for a chase camera at `camera` facing `heading`.
    public static func toScreen(_ p: Vec2, camera: Vec2, heading: Double, scale: Double, viewSize: Vec2) -> Vec2 {
        (p - camera).rotated(by: rotation(forHeading: heading)) * scale
            + Vec2(viewSize.x * anchor.x, viewSize.y * anchor.y)
    }

    /// Points per world unit so the screen diagonal spans about a quarter of the lap.
    public static func scale(viewSize: Vec2, trackLength: Double) -> Double {
        let diagonal = viewSize.length
        guard diagonal > 0, trackLength > 0 else { return 1 }
        return min(max(diagonal / (trackLength * visibleFraction), 0.3), 2.5)
    }

    /// A transform fitting `bounds` inside a square of side `side` with `padding`: screen = (p - origin) * scale + pad.
    public static func fit(bounds: AABB, side: Double, padding: Double) -> (origin: Vec2, scale: Double, inset: Vec2) {
        let usable = max(1, side - padding * 2)
        let scale = usable / max(bounds.width, bounds.height, 1)
        let inset = Vec2((side - bounds.width * scale) / 2, (side - bounds.height * scale) / 2)
        return (bounds.min, scale, inset)
    }
}

/// Eases button steering in and out so the car's turn builds and settles progressively instead of snapping,
/// without swallowing taps.
///
/// - Press: the instant a button goes down the wheel jumps to `pressLock` (so a press visibly registers and even a
///   quick tap nudges the car), then builds to full lock along an eased curve (half linear, half smoothstep) over
///   `rampUpTime`. Short taps therefore make small corrections; holding still reaches full lock.
/// - Release: straightens up at a steady rate, `releaseTime` from full lock.
/// - Switching sides: unwinds through straight at the quicker `switchTime` rate, then presses the other way.
/// - Speed: `lockScale(speed:)` trims full lock at racing speed so a held button doesn't whip the nose round.
///
/// Tilt steering is already analog and skips this.
public struct SteerRamp: Sendable {
    /// Lock applied the instant a button goes down, before any easing.
    public static let pressLock: Double = 0.25
    /// Seconds a held button takes to build from `pressLock` to full lock (along the S-curve).
    public static let rampUpTime: Double = 0.3
    /// Seconds from full lock back to straight after letting go.
    public static let releaseTime: Double = 0.1
    /// Seconds from full lock back to straight when the other side is pressed (it then presses that way).
    public static let switchTime: Double = 0.06
    /// Full lock is trimmed to this fraction at top speed (it was 0.85 before the kart physics itself lost grip
    /// at speed, `RacePhysics.grip`; the two together still leave a wider circle than before)...
    public static let highSpeedLock: Double = 0.9
    /// ...starting from this speed (units/s), easing in linearly up to `RacePhysics.params.maxSpeed`.
    public static let trimFromSpeed: Double = 120

    public private(set) var value: Double = 0

    public init() {}

    /// Lock magnitude at `fraction` (0…1) of the way through a held press: half linear, half smoothstep, so the
    /// build starts moving at once (a pure smoothstep sits flat for the first ~50 ms, which reads as hesitation)
    /// yet still eases into full lock.
    public static func heldLock(_ fraction: Double) -> Double {
        let f = min(max(fraction, 0), 1)
        return pressLock + (1 - pressLock) * (0.5 * f + 0.5 * Easing.smoothStep(f))
    }

    /// The largest steering magnitude to use at `speed` (1 when slow, `highSpeedLock` at top speed).
    public static func lockScale(speed: Double) -> Double {
        let top = RacePhysics.params.maxSpeed
        guard speed.isFinite, top > trimFromSpeed else { return 1 }
        let x = min(max((abs(speed) - trimFromSpeed) / (top - trimFromSpeed), 0), 1)
        return 1 - (1 - highSpeedLock) * x
    }

    /// Moves toward `target` (-1…1) over `dt` seconds and returns the new steering value.
    public mutating func update(target: Double, dt: Double) -> Double {
        let target = CarInput.clampAxis(target)
        guard dt > 0, dt.isFinite else { return value }
        var time = min(dt, 0.1)
        // The other side is held: unwind toward straight first (quicker than a plain release).
        if target != 0, value != 0, (value > 0) != (target > 0) {
            let needed = abs(value) * Self.switchTime
            if time < needed {
                value -= (value > 0 ? 1 : -1) * time / Self.switchTime
                return value
            }
            value = 0
            time -= needed
        }
        let sign: Double = target > 0 ? 1 : (target < 0 ? -1 : (value >= 0 ? 1 : -1))
        let want = abs(target)
        var magnitude = abs(value)
        if want > magnitude {
            // Building: a fresh press (or one below the press lock) registers at once, then follows the S-curve.
            magnitude = max(magnitude, min(Self.pressLock, want))
            if magnitude < want {
                let next = Self.heldLock(Self.curveFraction(of: magnitude) + time / Self.rampUpTime)
                magnitude = min(next, want)
            }
        } else {
            magnitude = max(magnitude - time / Self.releaseTime, want)
        }
        value = sign * magnitude
        return value
    }

    /// Where along the press curve (0…1) the lock `magnitude` sits (inverse of `heldLock`).
    static func curveFraction(of magnitude: Double) -> Double {
        guard magnitude > pressLock else { return 0 }
        guard magnitude < 1 else { return 1 }
        var lo = 0.0, hi = 1.0
        for _ in 0..<30 {
            let mid = (lo + hi) / 2
            if heldLock(mid) < magnitude { lo = mid } else { hi = mid }
        }
        return (lo + hi) / 2
    }

    public mutating func reset() { value = 0 }
}

/// The time to draw each frame at, paced by the display instead of by when the frame callback happened to run.
///
/// Reading the wall clock inside a per-frame callback picks up a millisecond or two of scheduling noise every
/// frame. With a chase camera that noise moves the whole world back and forth (a car at 240 units/s covers
/// 0.5 units per 2 ms), which reads as judder or "tearing", worse at 120 Hz where each frame is shorter.
/// This clock advances by the display's frame interval instead and only leans gently toward the wall clock, so
/// frame-to-frame steps are even while the long-run time still matches the wall clock exactly.
public struct RenderClock: Sendable {
    /// Fraction of the remaining wall-clock error removed each frame (small, so it never shows as a step).
    public static let correction: Double = 0.05
    /// Off by more than this (a hitch, the app was suspended), jump straight to the wall clock.
    public static let snapError: Double = 0.05

    public private(set) var time: Double?

    public init() {}

    /// The render time for a frame whose callback read `wall`, `frameDelta` seconds after the previous frame
    /// (the display's interval, e.g. RealityKit's `SceneEvents.Update.deltaTime`; `nil` when unknown). Never
    /// goes backwards.
    public mutating func time(wall: Double, frameDelta: Double?) -> Double {
        guard wall.isFinite else { return time ?? 0 }
        guard let last = time, let delta = frameDelta, delta > 0, delta < 0.25, delta.isFinite else {
            time = max(wall, time ?? wall)
            return time!
        }
        var next = last + delta
        let error = wall - next
        if abs(error) > Self.snapError {
            next = wall
        } else {
            next += error * Self.correction
        }
        next = max(next, last)
        time = next
        return next
    }

    public mutating func reset() { time = nil }
}

/// Decides when to send controls: immediately on a change, and at least every `heartbeat` seconds otherwise
/// (the host treats a second of silence as "hands off").
public struct RaceInputSender: Sendable {
    public static let heartbeat: Double = 0.1
    public private(set) var lastSent: CarInput?
    public private(set) var lastTime: Double = -.infinity

    public init() {}

    /// The "use item" press count sent last.
    public private(set) var lastUses = 0
    /// The Drift button as sent last.
    public private(set) var lastDrift = false

    /// Returns true (and remembers it) when `input` (with `uses` item presses so far, and the Drift button held or
    /// not) should be sent at `now`: a new press, or the Drift button going down or up, always goes out at once.
    public mutating func shouldSend(_ input: CarInput, uses: Int = 0, drift: Bool = false, at now: Double) -> Bool {
        let changed = lastSent.map { abs($0.steer - input.steer) > 0.02 || abs($0.throttle - input.throttle) > 0.02 } ?? true
        guard changed || uses != lastUses || drift != lastDrift || now - lastTime >= Self.heartbeat else { return false }
        lastSent = input
        lastUses = uses
        lastDrift = drift
        lastTime = now
        return true
    }
}

/// A coaching message for the local driver.
public enum RaceHint: String, Sendable, Hashable {
    /// Driving the wrong way round the track.
    case wrongWay
    /// Out on the grass with the road off to the left.
    case offRoadSteerLeft
    /// Out on the grass with the road off to the right.
    case offRoadSteerRight

    /// Below this speed a car facing backwards is just turning round, so no hint.
    public static let wrongWaySpeed: Double = 20

    /// Out on the grass (either side).
    public var isOffRoad: Bool { self != .wrongWay }

    /// Which way the driver should steer: -1 left, +1 right, 0 for "turn around".
    public var steerSide: Int {
        switch self {
        case .wrongWay: return 0
        case .offRoadSteerLeft: return -1
        case .offRoadSteerRight: return 1
        }
    }

    public var text: String {
        switch self {
        case .wrongWay: return "Wrong way. Turn around"
        case .offRoadSteerLeft: return "Steer left to get back on the road"
        case .offRoadSteerRight: return "Steer right to get back on the road"
        }
    }

    /// SF Symbol shown with the text.
    public var symbol: String {
        switch self {
        case .wrongWay: return "arrow.uturn.left"
        case .offRoadSteerLeft: return "arrow.turn.up.left"
        case .offRoadSteerRight: return "arrow.turn.up.right"
        }
    }
}

/// How far one rival is drawn toward my timeline: `weight` 0 as the snapshots show it, 1 where my prediction
/// pictures it now (`shift`, `turn` and `speed` from the snapshots' picture, the last ones known), easing at `rate`.
struct RivalBlend {
    var weight = 0.0
    var rate = 0.0
    var shift = Vec2.zero
    var turn = 0.0
    var speed = 0.0
}

/// What to draw this frame.
public struct RaceFrame {
    /// Snapshot to draw: other cars interpolated ~100 ms behind (those close to mine brought up to "now"), my car
    /// predicted at "now".
    public var view: Racing.PublicView
    /// The newest snapshot (for HUD numbers that should never lag).
    public var latest: Racing.PublicView
    /// World point the camera is focused on (drawn at `RaceCamera.anchor`).
    public var camera: Vec2
    /// World heading the camera faces (smoothed toward the followed car's heading).
    public var cameraHeading: Double
    public var trackID: RaceTrackID { circuit.id }
    /// The circuit being raced (the host's copy once it has arrived) and its course.
    public var circuit: RaceCircuit
    public var course: RaceCourse
    /// On a scene track: which scene events are on (from my private view).
    public var events: RaceSceneMoment = .none
}

/// Everything the race screen keeps between frames on a client: the snapshot buffer, my car's predictor and the
/// camera. A plain class (not observable) so the view can mutate it from inside `TimelineView`/`Canvas` without
/// triggering SwiftUI updates. Keep one per view in `@State`; feed it with the same clock for receive and frame.
public final class RaceClient {
    public let me: PlayerID
    /// Rivals are drawn at least 0.15 s in the past, more when the link delivers late or in bursts (adaptive, up
    /// to 0.3 s): peer-to-peer Wi-Fi often delivers updates in bursts a tenth of a second or more apart, and a
    /// delay shorter than the gaps ran the buffer dry (rivals stopped, then hopped). Near my kart they are drawn on
    /// my own timeline anyway (`bringRivalsToMyTime`), so contact is unaffected.
    public private(set) var buffer = SnapshotBuffer<Racing.PublicView>(capacity: 32, delay: 0.15, tickInterval: Racing.dt,
                                                                       adaptive: .standard)
    public private(set) var predictor = CarPredictor()
    public private(set) var trackID: RaceTrackID?
    public private(set) var track: Track?
    /// The circuit with its boost pads and item boxes.
    public private(set) var course: RaceCourse?
    /// The circuit being raced: the host's copy once all of it has arrived, this phone's own build of the same
    /// track id until then (identical when both run the same build).
    public private(set) var circuit: RaceCircuit?
    /// True once `circuit` is the host's copy.
    public private(set) var hasHostCircuit = false
    private var assembler = RaceCircuitAssembler()
    /// "Use item" taps so far (sent with every input once `itemsSynced`).
    public private(set) var itemPresses = 0
    /// True once a private view has told us how many presses the host has already seen from this player. Until
    /// then taps are only counted (a rebuilt race screen starts from 0, and a count below the host's would be
    /// taken as a fresh baseline and the tap lost).
    public private(set) var itemsSynced = false
    private var follow: SmoothFollow?
    private var cameraHeading: Double?
    /// The camera heading spring's angular velocity (rad/s).
    private var cameraTurnRate: Double = 0
    private var lastFrame: Double?
    /// Which side my kart is drawn touching each rival from (see `clearOfOthers`).
    private var contactSides: [PlayerID: ContactSide] = [:]
    /// How far my kart is drawn from its prediction right now (see `easedContactPush`).
    private var contactPush = Vec2.zero
    private var lastContactFrame: Double?
    /// How far each rival is drawn toward my timeline (see `bringRivalsToMyTime`).
    private(set) var rivalBlend: [PlayerID: RivalBlend] = [:]
    private var lastBlendFrame: Double?
    private var renderClock = RenderClock()
    private var lastDisplayTime: Double?
    private var lastAck = 0
    private var sender = RaceInputSender()
    private var steerRamp = SteerRamp()
    private var lastSteerTime: Double?
    private var lastSteerTarget: Double = 0
    private var finishedRecorded = false

    public init(me: PlayerID) { self.me = me }

    /// Rivals' delay follows the link (off only to measure what that brings, in tests).
    var adaptsDelay: Bool {
        get { buffer.adaptive != nil }
        set { buffer.adaptive = newValue ? .standard : nil }
    }

    /// My kart's prediction bumps into rivals (off only to measure what that brings, in tests).
    var predictsBumps: Bool {
        get { predictor.predictsBumps }
        set { predictor.predictsBumps = newValue }
    }

    /// A new public view arrived at local time `time`.
    public func receive(_ view: Racing.PublicView, at time: Double) {
        if trackID != view.trackID {
            // A new circuit: the host's copy if we already have it (a race screen rebuilt mid-race), otherwise our
            // own build until the host's arrives.
            if let received = RaceCircuit.received(view.trackID) {
                adopt(received, fromHost: true)
            } else {
                adopt(RaceCircuit.local(view.trackID), fromHost: false)
            }
        } else if let latest = buffer.latest, view.tick < latest.tick - 300 {
            buffer.removeAll()   // a new match restarted the step counter
            predictor.reset()
            finishedRecorded = false
        }
        if let chunk = view.circuit, let built = assembler.add(chunk) {
            RaceCircuit.remember(built)
            if built.id == view.trackID { adopt(built, fromHost: true) }
        }
        guard buffer.insert(view, tick: view.tick, receivedAt: time), let track else { return }
        if view.phase == .racing, let mine = view.car(me) {
            if mine.isFinished && !finishedRecorded {
                // The host coasts finished cars with no input (and they no longer collide), so keep predicting
                // with "hands off" — the car glides on smoothly instead of jumping back to the delayed snapshot.
                finishedRecorded = true
                predictor.record(.none, at: time)
            }
            var kart = mine.kart
            kart.lift = myLift
            predictor.moment = RaceSceneMoment(on: myEvents.on, step: Int((view.raceTime / Racing.dt).rounded()),
                                               lap: mine.lap)
            predictor.reconcile(server: mine.carState, kart: kart, at: time,
                                course: course ?? RaceCourse(bare: track),
                                others: view.cars, me: me, tick: view.tick,
                                shielded: mine.isShielded, finished: mine.isFinished)
        } else {
            predictor.reset()
        }
    }

    /// Switches to `circuit`: a new track starts afresh; a different layout of the same track (the host's copy
    /// replacing our own build) just restarts the prediction on the new road.
    private func adopt(_ new: RaceCircuit, fromHost: Bool) {
        if let circuit, circuit == new {
            hasHostCircuit = hasHostCircuit || fromHost
            return
        }
        let newTrack = trackID != new.id
        circuit = new
        hasHostCircuit = fromHost
        trackID = new.id
        let built = RaceCourse.course(for: new)
        course = built
        track = built.track
        predictor.reset()
        if newTrack {
            cameraHeading = nil
            buffer.removeAll()
            finishedRecorded = false
        }
    }

    /// Counts a tap on the item button. The count rides on every input from now on (`action(for:at:)`), so the
    /// press reaches the host even if a packet or two goes missing.
    public func useItem() {
        itemPresses += 1
    }

    /// My slipstream and catch-up from the latest private view (`KartState.lift`), for predicting my top speed.
    private var myLift = 0
    /// The scene events from the latest private view (when each is on), for the prediction and the 3D view.
    public private(set) var myEvents = RaceSceneMoment.none

    /// Both views of one host update arrived. The private view goes first, so my car's snapshot is reconciled
    /// knowing exactly which of my inputs the host had at that moment.
    public func receive(_ view: Racing.PublicView, _ priv: Racing.PrivateView, at time: Double) {
        receive(priv, at: time)
        receive(view, at: time)
    }

    /// A private view arrived (its `ack` measures the round trip).
    public func receive(_ priv: Racing.PrivateView, at time: Double) {
        predictor.continueSequence(after: priv.ack)
        myLift = min(max(priv.lift ?? 0, 0), RaceKart.maxLift)
        myEvents = RaceSceneMoment(wire: priv.events)
        // A rebuilt race screen keeps counting item presses from where the host has got to (plus any taps made
        // before it heard from the host).
        if !itemsSynced {
            itemsSynced = true
            itemPresses += priv.uses ?? 0
        } else if let uses = priv.uses, uses > itemPresses {
            itemPresses = uses
        }
        guard priv.ack != lastAck else { return }
        lastAck = priv.ack
        predictor.acknowledge(priv.ack, at: time)
    }

    /// Records an input about to be sent and returns its `seq`.
    @discardableResult
    public func recordInput(_ input: CarInput, drift: Bool = false, at time: Double) -> Int {
        predictor.record(input, drift: drift, at: time)
    }

    /// The action to send for the controls held at `time` (`drift`: the Drift button is held), or `nil` when
    /// nothing needs sending yet (unchanged and sent less than `RaceInputSender.heartbeat` ago). Call it on every
    /// control change and from a ~30 Hz loop.
    public func action(for input: CarInput, drift: Bool = false, at time: Double) -> Racing.Action? {
        let uses = itemsSynced ? itemPresses : 0
        guard sender.shouldSend(input, uses: uses, drift: drift, at: time) else { return nil }
        let seq = recordInput(input, drift: drift, at: time)
        return .input(steer: input.steer, throttle: input.throttle, seq: seq, uses: uses > 0 ? uses : nil,
                      drift: drift ? true : nil)
    }

    /// Button steering eased through `SteerRamp` and trimmed at speed (`SteerRamp.lockScale`, using my predicted
    /// car's speed): pass the held direction (-1, 0, +1) on every control change and input tick, and send the
    /// returned value.
    public func rampedSteer(target: Double, at time: Double) -> Double {
        var dt = lastSteerTime.map { time - $0 } ?? 0
        // A press arrives between input ticks, often a hair after the last one: give it at least a frame so the
        // touch-down itself sends a real steer instead of waiting for the next tick.
        if target != lastSteerTarget { dt = max(dt, 1.0 / 60) }
        lastSteerTime = time
        lastSteerTarget = target
        let steer = steerRamp.update(target: target, dt: dt)
        return steer * SteerRamp.lockScale(speed: predictor.state?.speed ?? 0)
    }

    /// True when my car is on the road (for the off-road hint); `true` when unknown.
    public func isOnRoad(_ car: Racing.CarView) -> Bool {
        guard let track else { return true }
        return track.closestPoint(to: car.position).distance <= track.halfWidth
    }

    /// What, if anything, the driver should be told right now: turned around, or out on the grass.
    public func hint(for car: Racing.CarView) -> RaceHint? {
        guard let track, !car.isFinished else { return nil }
        let proj = track.closestPoint(to: car.position)
        let along = track.direction(atDistance: proj.distanceAlong)
        // Facing backwards along the road and actually rolling that way (reversing out of a wall is fine).
        if car.speed > RaceHint.wrongWaySpeed && Vec2(angle: car.heading).dot(along) < -0.5 { return .wrongWay }
        if proj.distance > track.halfWidth {
            // Which side of the car's nose the road is on (y-down, so a positive cross product is to the right).
            let side = Vec2(angle: car.heading).cross(proj.point - car.position)
            return side < 0 ? .offRoadSteerLeft : .offRoadSteerRight
        }
        return nil
    }

    /// The frame for a display refresh: `displayTime` is the display's own monotonic frame timestamp (a
    /// `TimelineView` date, or RealityKit's summed `deltaTime`), `wall` the game clock read in the callback. Frames are
    /// drawn at `RenderClock` time, evenly paced at the display rate (see `RenderClock` for why).
    public func frame(wall: Double, displayTime: Double) -> RaceFrame? {
        let delta = lastDisplayTime.map { displayTime - $0 }
        lastDisplayTime = displayTime
        return frame(at: renderClock.time(wall: wall, frameDelta: delta))
    }

    /// The side of a rival my kart is drawn touching it from, and whether that is now held for the whole contact.
    struct ContactSide: Equatable {
        var normal: Vec2
        var held = false
    }

    /// Where to draw my kart so it never sits inside another one on my screen. The prediction bumps my kart off
    /// rivals itself and rivals near my kart are drawn where it meets them (`bringRivalsToMyTime`), so this is a
    /// safety net now: what is left to catch is a drawn rival a little off where the prediction met it (a
    /// correction still blending out, a rival only part way onto my timeline, or one whose snapshots stopped
    /// coming). Drawing my kart pushed out of whatever it overlaps (by exactly the overlap, so it slides along the
    /// other kart and lets go smoothly) keeps contact looking solid. Drawing only: the prediction itself is
    /// untouched. Karts in the air, finished karts and ones that left don't collide.
    ///
    /// `sides` remembers which side of each rival my kart touched it from. In a shallow contact on that side it
    /// slides round the rival's edge; once a prediction runs deeper (inside 0.6 of the reach) the side is held for
    /// the rest of the contact, so a kart driving through a rival stays drawn on the side it hit from, never
    /// creeping round or flipping to the far side, until the karts part. With bumps predicted and near rivals drawn
    /// in my time a contact is normally shallow and lets go as soon as the prediction knocks my kart off; a deep one
    /// is left for when the host's result disagrees with the prediction (a rival that did something else).
    static func clearOfOthers(_ mine: Racing.CarView, in cars: [Racing.CarView],
                              sides: inout [PlayerID: ContactSide]) -> Vec2 {
        let p = mine.position
        guard mine.finishTime == nil, (mine.airLift ?? 0) <= 0, (mine.air ?? 0) == 0 else {
            sides = [:]
            return p
        }
        let reach = 2 * RacePhysics.carRadius
        var push = Vec2.zero
        var touching = Set<PlayerID>()
        for other in cars where other.id != mine.id && other.finishTime == nil && (other.air ?? 0) == 0 {
            let away = p - other.position
            let d = away.length
            guard d < reach, d.isFinite else { continue }
            touching.insert(other.id)
            var contact: ContactSide
            if var known = sides[other.id] {
                if d < reach * 0.6 || known.held || away.dot(known.normal) <= 0 {
                    known.held = true
                } else {
                    known.normal = away * (1 / d)
                }
                contact = known
            } else if d > 1e-6 {
                contact = ContactSide(normal: away * (1 / d), held: d < reach * 0.6)
            } else {
                contact = ContactSide(normal: Vec2(angle: mine.heading + .pi), held: true)
            }
            sides[other.id] = contact
            let side = contact.normal
            let depth = reach - away.dot(side)
            if depth > 0 { push += side * min(depth, 2 * reach) }
        }
        for id in sides.keys where !touching.contains(id) { sides[id] = nil }
        return p + push
    }

    /// The push to draw my kart with this frame: a bigger one (a new or deeper contact) at once, a smaller one (a
    /// contact letting go, above all a prediction that ran through a rival and out of the far side) eased in over
    /// about a tenth of a second, so the kart never jumps when a contact ends.
    static func easedContactPush(_ target: Vec2, from previous: Vec2, dt: Double) -> Vec2 {
        guard target.length < previous.length else { return target }
        let keep = exp(-12 * dt)
        return target + (previous - target) * keep
    }

    /// Rivals within this distance (world units, centre to centre) of my kart are drawn fully on my timeline...
    static let nearRival: Double = 70
    /// ...and ones beyond this fully as the snapshots show them, easing between the two.
    static let farRival: Double = 170
    /// Roughly how long (seconds) a rival takes to ease between the two pictures as it comes near or drops away.
    static let rivalBlendTime: Double = 0.25

    /// Draws rivals close to my kart where my kart actually meets them. My kart is predicted (where it is now) and
    /// the snapshots show the others in the past, by a round trip plus the buffer's delay (about 0.35 s on a
    /// FaceTime call, 60 units at racing speed), so a rival beside me was drawn well behind where my prediction
    /// bumps into it: I would be knocked by nothing, or drive through a kart that isn't really there. Near my kart
    /// a rival is drawn where my prediction pictures it now (`CarPredictor.rivalStates`); further off it is drawn
    /// as before (smooth, and in step with the corks and marbles around it). Each rival eases between the two as
    /// it comes near or drops away, so it never hops.
    ///
    /// When my phone has no picture of a rival now (its snapshots stopped coming for longer than `Rival.drawAge`,
    /// or the prediction restarted), it eases back to the snapshots along the last shift it was drawn with, and
    /// eases forward again once there is a picture: it never jumps either way.
    private func bringRivalsToMyTime(_ cars: inout [Racing.CarView], mine: Vec2, at time: Double) {
        let dt = min(max(time - (lastBlendFrame ?? time), 0), 0.1)
        lastBlendFrame = time
        let present = predictor.rivalStates(at: time)
        var seen = Set<PlayerID>()
        for i in cars.indices where cars[i].id != me {
            let id = cars[i].id
            seen.insert(id)
            var blend = rivalBlend[id] ?? RivalBlend()
            var target = 0.0
            if let now = present[id] {
                let d = now.position.distance(to: mine)
                let x = min(max((d - Self.nearRival) / (Self.farRival - Self.nearRival), 0), 1)
                target = 1 - Easing.smoothStep(x)
                blend.shift = now.position - cars[i].position
                blend.turn = AngleMath.shortestDifference(from: cars[i].heading, to: now.heading)
                blend.speed = now.speed - cars[i].speed
            }
            blend.weight = min(max(SmoothFollow.smoothDamp(current: blend.weight, target: target, velocity: &blend.rate,
                                                           smoothTime: Self.rivalBlendTime, dt: dt), 0), 1)
            rivalBlend[id] = blend
            let w = blend.weight
            guard w > 1e-4 else { continue }
            cars[i].x += blend.shift.x * w
            cars[i].y += blend.shift.y * w
            cars[i].heading = AngleMath.wrap(cars[i].heading + blend.turn * w)
            cars[i].speed += blend.speed * w
        }
        for id in Array(rivalBlend.keys) where !seen.contains(id) { rivalBlend[id] = nil }
    }

    /// The frame to draw at local time `time`.
    public func frame(at time: Double) -> RaceFrame? {
        guard let latest = buffer.latestSnapshot, let track, let circuit, let course else { return nil }
        var view = buffer.sample(renderTime: time, interpolate: RaceInterpolation.interpolate) ?? latest
        view.phase = latest.phase
        var focus: Racing.CarView?
        if let idx = view.cars.firstIndex(where: { $0.id == me }) {
            var brought = false
            if predictor.isActive {
                predictor.advance(to: time, course: course)
                if let p = predictor.render(at: time) {
                    view.cars[idx].x = p.position.x
                    view.cars[idx].y = p.position.y
                    view.cars[idx].heading = p.heading
                    view.cars[idx].speed = p.speed
                    // Sparks and flames follow my thumb at once, not a round trip later.
                    view.cars[idx].kart = predictor.kart
                    view.cars[idx].airLift = predictor.airHeight(at: time)
                    // Rivals near my kart drawn where my prediction meets them, so what touches on screen is what
                    // bumps.
                    bringRivalsToMyTime(&view.cars, mine: p.position, at: time)
                    brought = true
                    let predicted = view.cars[idx].position
                    let clear = Self.clearOfOthers(view.cars[idx], in: view.cars, sides: &contactSides)
                    let gap = time - (lastContactFrame ?? time)
                    lastContactFrame = time
                    // Not drawn for a while (a pause, the app in the background): nothing to ease out of.
                    if gap > 0.25 || gap < 0 { contactPush = .zero }
                    let dt = min(max(gap, 0), 0.1)
                    contactPush = Self.easedContactPush(clear - predicted, from: contactPush, dt: dt)
                    let drawn = predicted + contactPush
                    view.cars[idx].x = drawn.x
                    view.cars[idx].y = drawn.y
                }
            }
            // No prediction this frame (it restarted, or the race is over): rivals drawn on my timeline ease back.
            if !brought { bringRivalsToMyTime(&view.cars, mine: view.cars[idx].position, at: time) }
            focus = view.cars[idx]
        } else {
            focus = view.cars.min { $0.place < $1.place }
        }
        let target: Vec2
        if let focus {
            let lookAhead = min(max(focus.speed, 0) * 0.3, 70)
            target = focus.position + Vec2(angle: focus.heading) * lookAhead
        } else {
            target = track.point(atDistance: 0)
        }
        let dt = min(max(time - (lastFrame ?? time), 0), 0.1)
        lastFrame = time
        if follow == nil || (follow.map { $0.position.distance(to: target) > 600 } ?? false) {
            follow = SmoothFollow(position: target, smoothTime: 0.18)
        }
        let camera = follow?.update(target: target, dt: dt) ?? target
        let wantHeading = focus?.heading ?? track.pose(atDistance: 0).heading
        let heading: Double
        if let current = cameraHeading {
            // Spring toward the heading along the shorter arc (current is kept wrapped, the target unwrapped near it).
            let target = current + AngleMath.shortestDifference(from: current, to: wantHeading)
            heading = AngleMath.wrap(SmoothFollow.smoothDamp(current: current, target: target, velocity: &cameraTurnRate,
                                                             smoothTime: RaceCamera.turnSmoothTime, dt: dt))
        } else {
            heading = wantHeading
            cameraTurnRate = 0
        }
        cameraHeading = heading
        return RaceFrame(view: view, latest: latest, camera: camera, cameraHeading: heading, circuit: circuit,
                         course: course, events: myEvents)
    }
}
