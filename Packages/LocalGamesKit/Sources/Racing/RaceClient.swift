import Foundation
import GameCore
import RealtimeKit

/// Interpolation between two snapshots (by car id; headings along the shorter arc).
public enum RaceInterpolation {
    /// Cars that moved further than this between snapshots (a respawn) are not blended.
    public static let teleportDistance: Double = 200

    public static func interpolate(_ a: Racing.PublicView, _ b: Racing.PublicView, _ t: Double) -> Racing.PublicView {
        var out = b
        out.cars = b.cars.map { cb in
            guard let ca = a.cars.first(where: { $0.id == cb.id }),
                  ca.position.distance(to: cb.position) < teleportDistance else { return cb }
            var c = cb
            c.x = Easing.lerp(ca.x, cb.x, t)
            c.y = Easing.lerp(ca.y, cb.y, t)
            c.heading = AngleMath.lerpAngle(ca.heading, cb.heading, t)
            c.speed = Easing.lerp(ca.speed, cb.speed, t)
            return c
        }
        return out
    }
}

/// World ↔ screen mapping for the race view (north-up, fixed rotation).
public enum RaceCamera {
    /// Fraction of a lap the screen diagonal should cover.
    public static let visibleFraction: Double = 0.25

    /// Points per world unit so the screen diagonal spans about a quarter of the lap.
    public static func scale(viewSize: Vec2, trackLength: Double) -> Double {
        let diagonal = viewSize.length
        guard diagonal > 0, trackLength > 0 else { return 1 }
        return min(max(diagonal / (trackLength * visibleFraction), 0.3), 2.5)
    }

    /// Screen position of world point `p` with the camera centred on `camera`.
    public static func toScreen(_ p: Vec2, camera: Vec2, scale: Double, viewSize: Vec2) -> Vec2 {
        (p - camera) * scale + viewSize * 0.5
    }

    /// A transform fitting `bounds` inside a square of side `side` with `padding`: screen = (p - origin) * scale + pad.
    public static func fit(bounds: AABB, side: Double, padding: Double) -> (origin: Vec2, scale: Double, inset: Vec2) {
        let usable = max(1, side - padding * 2)
        let scale = usable / max(bounds.width, bounds.height, 1)
        let inset = Vec2((side - bounds.width * scale) / 2, (side - bounds.height * scale) / 2)
        return (bounds.min, scale, inset)
    }
}

/// Decides when to send controls: immediately on a change, and at least every `heartbeat` seconds otherwise
/// (the host treats a second of silence as "hands off").
public struct RaceInputSender: Sendable {
    public static let heartbeat: Double = 0.1
    public private(set) var lastSent: CarInput?
    public private(set) var lastTime: Double = -.infinity

    public init() {}

    /// Returns true (and remembers it) when `input` should be sent at `now`.
    public mutating func shouldSend(_ input: CarInput, at now: Double) -> Bool {
        let changed = lastSent.map { abs($0.steer - input.steer) > 0.02 || abs($0.throttle - input.throttle) > 0.02 } ?? true
        guard changed || now - lastTime >= Self.heartbeat else { return false }
        lastSent = input
        lastTime = now
        return true
    }
}

/// A coaching message for the local driver.
public enum RaceHint: String, Sendable, Hashable {
    /// Driving the wrong way round the track.
    case wrongWay
    /// Out on the grass.
    case offRoad

    /// Below this speed a car facing backwards is just turning round, so no hint.
    public static let wrongWaySpeed: Double = 20

    public var text: String {
        switch self {
        case .wrongWay: return "Wrong way! Turn around"
        case .offRoad: return "Back onto the road!"
        }
    }

    /// SF Symbol shown with the text.
    public var symbol: String {
        switch self {
        case .wrongWay: return "arrow.uturn.left"
        case .offRoad: return "arrow.uturn.backward"
        }
    }
}

/// What to draw this frame.
public struct RaceFrame {
    /// Snapshot to draw: other cars interpolated ~100 ms behind, my car predicted at "now".
    public var view: Racing.PublicView
    /// The newest snapshot (for HUD numbers that should never lag).
    public var latest: Racing.PublicView
    /// World point at the centre of the screen.
    public var camera: Vec2
    public var trackID: Int
}

/// Everything the race screen keeps between frames on a client: the snapshot buffer, my car's predictor and the
/// camera. A plain class (not observable) so the view can mutate it from inside `TimelineView`/`Canvas` without
/// triggering SwiftUI updates. Keep one per view in `@State`; feed it with the same clock for receive and frame.
public final class RaceClient {
    public let me: PlayerID
    public private(set) var buffer = SnapshotBuffer<Racing.PublicView>(capacity: 32, delay: 0.1, tickInterval: Racing.dt)
    public private(set) var predictor = CarPredictor()
    public private(set) var trackID: Int?
    public private(set) var track: Track?
    private var follow: SmoothFollow?
    private var lastFrame: Double?
    private var lastAck = 0
    private var sender = RaceInputSender()
    private var finishedRecorded = false

    public init(me: PlayerID) { self.me = me }

    /// A new public view arrived at local time `time`.
    public func receive(_ view: Racing.PublicView, at time: Double) {
        if trackID != view.trackID {
            trackID = view.trackID
            track = RaceTracks.track(view.trackID)
            buffer.removeAll()
            predictor.reset()
            finishedRecorded = false
        } else if let latest = buffer.latest, view.tick < latest.tick - 300 {
            buffer.removeAll()   // a new match restarted the step counter
            predictor.reset()
            finishedRecorded = false
        }
        guard buffer.insert(view, tick: view.tick, receivedAt: time), let track else { return }
        if view.phase == .racing, let mine = view.car(me) {
            if mine.isFinished && !finishedRecorded {
                // The host coasts finished cars with no input (and they no longer collide), so keep predicting
                // with "hands off" — the car glides on smoothly instead of jumping back to the delayed snapshot.
                finishedRecorded = true
                predictor.record(.none, at: time)
            }
            predictor.reconcile(server: mine.carState, at: time, track: track)
        } else {
            predictor.reset()
        }
    }

    /// A private view arrived (its `ack` measures the round trip).
    public func receive(_ priv: Racing.PrivateView, at time: Double) {
        predictor.continueSequence(after: priv.ack)
        guard priv.ack != lastAck else { return }
        lastAck = priv.ack
        predictor.acknowledge(priv.ack, at: time)
    }

    /// Records an input about to be sent and returns its `seq`.
    @discardableResult
    public func recordInput(_ input: CarInput, at time: Double) -> Int {
        predictor.record(input, at: time)
    }

    /// The action to send for the controls held at `time`, or `nil` when nothing needs sending yet (unchanged and
    /// sent less than `RaceInputSender.heartbeat` ago). Call it on every control change and from a ~30 Hz loop.
    public func action(for input: CarInput, at time: Double) -> Racing.Action? {
        guard sender.shouldSend(input, at: time) else { return nil }
        let seq = recordInput(input, at: time)
        return .input(steer: input.steer, throttle: input.throttle, seq: seq)
    }

    /// True when my car is on the road (for the "back on the road!" hint); `true` when unknown.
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
        if proj.distance > track.halfWidth { return .offRoad }
        return nil
    }

    /// The frame to draw at local time `time`.
    public func frame(at time: Double) -> RaceFrame? {
        guard let latest = buffer.latestSnapshot, let track, let trackID else { return nil }
        var view = buffer.sample(renderTime: time, interpolate: RaceInterpolation.interpolate) ?? latest
        view.phase = latest.phase
        var focus: Racing.CarView?
        if let idx = view.cars.firstIndex(where: { $0.id == me }) {
            if predictor.isActive {
                predictor.advance(to: time, track: track)
                if let p = predictor.render(at: time, track: track) {
                    view.cars[idx].x = p.position.x
                    view.cars[idx].y = p.position.y
                    view.cars[idx].heading = p.heading
                    view.cars[idx].speed = p.speed
                }
            }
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
        return RaceFrame(view: view, latest: latest, camera: camera, trackID: trackID)
    }
}
