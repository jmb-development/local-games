import Foundation
import GameCore
import RealtimeKit

/// Decides when to send the stick (phones and computer players): at once when it changes, and at least every
/// `heartbeat` seconds otherwise (the host treats a second of silence as "hands off"). Every send carries a new
/// `seq`. Buttons are separate (reliable) actions.
public struct FootballInputSender: Sendable {
    public static let heartbeat: Double = 0.1
    public static let quantum: Double = 0.05
    public static let fineQuantum: Double = 0.01
    public static let fineBelow: Double = 0.25

    public private(set) var seq = 0
    public private(set) var lastStick: Vec2?
    public private(set) var lastTime: Double = -.infinity

    public init() {}

    /// The stick as it goes on the wire: finite, length ≤ 1, quantised (finely while short).
    public static func wireStick(_ stick: Vec2) -> Vec2 {
        guard stick.isFinite else { return .zero }
        let s = stick.clamped(length: 1)
        let step = s.length < fineBelow ? fineQuantum : quantum
        func q(_ v: Double) -> Double {
            let r = (v / step).rounded() * step
            return r == 0 ? 0 : (r * 100).rounded() / 100
        }
        return Vec2(q(s.x), q(s.y)).clamped(length: 1)
    }

    /// The action to send for `stick` at `now`, or `nil` when nothing needs sending.
    public mutating func action(stick: Vec2, at now: Double) -> Football.Action? {
        let wire = Self.wireStick(stick)
        let changed = lastStick.map { $0 != wire } ?? true
        guard changed || now - lastTime >= Self.heartbeat else { return nil }
        lastStick = wire
        lastTime = now
        seq += 1
        return .input(x: wire.x, y: wire.y, seq: seq)
    }
}

/// The floating thumb stick's maths, the same feel as Bumper Pan's `Joystick` and Placemat Party's `PartyStick`:
/// a small dead zone, then a response that is gentle near the centre and full only near the rim; the centre
/// trails the thumb when it is dragged past full travel.
public enum FootballStick {
    /// Drag distance (points) for a full push.
    public static let travel: Double = 72
    public static let deadZone: Double = 0.1
    public static let linearShare: Double = 0.3

    /// Strength (0…1) for a raw deflection `length` (0…1 of travel).
    public static func response(_ length: Double) -> Double {
        guard length.isFinite, length > deadZone else { return 0 }
        let t = (min(length, 1) - deadZone) / (1 - deadZone)
        return linearShare * t + (1 - linearShare) * t * t
    }

    /// The stick (length 0…1, screen axes) for a thumb at `touch` on a stick centred at `origin`.
    public static func vector(origin: Vec2, touch: Vec2, travel: Double = travel) -> Vec2 {
        guard origin.isFinite, touch.isFinite, travel > 0 else { return .zero }
        let d = (touch - origin) / travel
        let len = d.length
        let strength = response(len)
        guard strength > 0 else { return .zero }
        return d / len * strength
    }

    public static func followedOrigin(origin: Vec2, touch: Vec2, travel: Double = travel) -> Vec2 {
        let d = touch - origin
        let len = d.length
        guard len > travel, len.isFinite else { return origin }
        return touch - d / len * travel
    }

    /// The broadcast camera looks across the board from the +y sideline, with +x to the right of the screen, so
    /// screen right is world +x and screen down is world +y (toward the camera). The stick maps straight through.
    public static func worldStick(screen: Vec2) -> Vec2 { screen }
}

/// Aiming a shot by dragging: the reticle starts a little below the mouth's centre and moves `travel` points per
/// rim radius. `u` is the shooter's right, `v` up. On screen the aim pad shows the mouth as the shooter sees it.
public enum FootballAimPad {
    public static let travel: Double = 80
    public static let start = Vec2(0, -0.25)

    /// Aim for a drag of `translation` points (screen axes, y down) from where the thumb went down.
    public static func aim(translation: Vec2) -> (u: Double, v: Double) {
        guard translation.isFinite else { return (start.x, start.y) }
        let u = start.x + translation.x / travel
        let v = start.y - translation.y / travel
        let m = Football.maxAim
        return (min(max(u, -m), m), min(max(v, -m), m))
    }

    /// True when that aim would go in (ignoring the shot's wildness).
    public static func isOnTarget(u: Double, v: Double) -> Bool {
        let r = Football.goalRadius - Football.ballRadius
        let floorV = (Football.ballRadius - Football.goalCenterHeight) / r   // the board cuts the mouth
        return u * u + v * v < 1 && v > floorV - 0.001
    }
}

/// Interpolation between two snapshots (figurines by index, the ball).
public enum FootballInterpolation {
    /// Things that moved further than this between snapshots (a kickoff line-up) are not blended.
    public static let teleportDistance: Double = 120

    public static func interpolate(_ a: Football.PublicView, _ b: Football.PublicView, _ t: Double) -> Football.PublicView {
        var out = b
        if a.figures.count == b.figures.count {
            for i in b.figures.indices {
                let fa = a.figures[i], fb = b.figures[i]
                guard fa.position.distance(to: fb.position) < teleportDistance else { continue }
                out.figures[i].x = Easing.lerp(fa.x, fb.x, t)
                out.figures[i].y = Easing.lerp(fa.y, fb.y, t)
                out.figures[i].vx = Easing.lerp(fa.vx, fb.vx, t)
                out.figures[i].vy = Easing.lerp(fa.vy, fb.vy, t)
                out.figures[i].facing = AngleMath.lerpAngle(fa.facing, fb.facing, t)
            }
        }
        if a.ball.position.distance(to: b.ball.position) < teleportDistance {
            out.ball.x = Easing.lerp(a.ball.x, b.ball.x, t)
            out.ball.y = Easing.lerp(a.ball.y, b.ball.y, t)
            out.ball.z = Easing.lerp(a.ball.z, b.ball.z, t)
        }
        return out
    }
}

/// Client-side prediction of the figurine I control, so the stick feels immediate over FaceTime (50-150 ms).
///
/// Like Bumper Pan's `PuckPredictor`: inputs are recorded with their local time; each snapshot shows my figurine
/// as the host had it about one round trip ago, so the predictor re-runs `FootballPhysics.move` over the last RTT
/// with the sticks held then (at the snapshot's time scale). Lunges, dizziness, charging and bumps are not
/// predicted: while any of them is on, the snapshot is drawn as is and the prediction restarts after.
public struct FigurePredictor {
    struct Sent: Hashable, Sendable {
        var seq: Int
        var time: Double
        var stick: Vec2
    }

    public static let maxLead: Double = 0.3
    public static let defaultRTT: Double = 0.1
    public static let snapDistance: Double = 70
    public static let correctionRate: Double = 12
    public static let historySpan: Double = 1.5

    private(set) var history: [Sent] = []
    public private(set) var rtt: Double = FigurePredictor.defaultRTT
    private var rttSamples: [Double] = []
    private var lastAck = 0
    public private(set) var figure: Int?
    public private(set) var position: Vec2?
    public private(set) var velocity: Vec2 = .zero
    public private(set) var facing: Double = 0
    public private(set) var stateTime: Double = 0
    public private(set) var offset: Vec2 = .zero
    private var lastDecay: Double?
    private var carrying = false
    private var scale: Double = 1

    public init() {}

    public var isActive: Bool { position != nil }

    public mutating func reset() {
        position = nil
        figure = nil
        velocity = .zero
        offset = .zero
        lastDecay = nil
    }

    public mutating func record(stick: Vec2, seq: Int, at time: Double) {
        history.append(Sent(seq: seq, time: time, stick: stick))
        history.removeAll { $0.time < time - Self.historySpan }
    }

    public mutating func acknowledge(_ ack: Int, at time: Double) {
        guard ack > lastAck else {
            if ack < lastAck { lastAck = ack }
            return
        }
        lastAck = ack
        guard let sent = history.first(where: { $0.seq == ack }) else { return }
        rttSamples.append(time - sent.time)
        if rttSamples.count > 12 { rttSamples.removeFirst(rttSamples.count - 12) }
        rtt = min(max(rttSamples.min() ?? Self.defaultRTT, 0.01), Self.maxLead)
    }

    func stick(at time: Double) -> Vec2 {
        history.last(where: { $0.time <= time })?.stick ?? .zero
    }

    private func simulate(_ p: inout Vec2, _ v: inout Vec2, _ facing: inout Double, from t0: Double, to t1: Double) {
        var t = t0
        var guardSteps = 0
        while t < t1 - 1e-9, guardSteps < 64 {
            guardSteps += 1
            let step = min(Football.dt, t1 - t)
            let s = stick(at: t)
            let h = step * scale
            facing = FootballPhysics.turn(facing, toward: s, h: h)
            FootballPhysics.move(position: &p, velocity: &v, stick: s, carrying: carrying, h: h)
            t += step
        }
    }

    /// A snapshot of my figurine (index `figure`) arrived at `time`: re-predict from it.
    public mutating func reconcile(figure: Int, position server: Vec2, velocity serverVelocity: Vec2, facing serverFacing: Double,
                                   carrying: Bool, scale: Double, at time: Double) {
        if self.figure != figure { reset() }
        self.figure = figure
        self.carrying = carrying
        self.scale = scale
        var p = server, v = serverVelocity, f = serverFacing
        simulate(&p, &v, &f, from: time - rtt, to: time)
        if let old = position {
            var oldP = old, oldV = velocity, oldF = facing
            if stateTime < time { simulate(&oldP, &oldV, &oldF, from: stateTime, to: time) }
            let jump = oldP + offset - p
            offset = jump.length > Self.snapDistance ? .zero : jump
        } else {
            offset = .zero
        }
        position = p
        velocity = v
        facing = f
        stateTime = time
    }

    /// Moves the prediction forward to `time` and returns where to draw my figurine and which way it faces.
    public mutating func render(at time: Double) -> (position: Vec2, facing: Double)? {
        guard var p = position else { return nil }
        if time > stateTime {
            var v = velocity, f = facing
            simulate(&p, &v, &f, from: stateTime, to: time)
            position = p
            velocity = v
            facing = f
            stateTime = time
        }
        let dt = min(max(time - (lastDecay ?? time), 0), 0.1)
        lastDecay = time
        offset *= exp(-Self.correctionRate * dt)
        return (p + offset, facing)
    }
}

/// What to draw this frame.
public struct FootballFrame {
    /// Others interpolated ~100 ms behind, my figurine predicted at "now" (and the ball with it when I dribble).
    public var view: Football.PublicView
    /// The newest snapshot (HUD numbers that should never lag).
    public var latest: Football.PublicView
    /// The figurine I control.
    public var mine: Int?
}

/// Everything the match screen keeps between frames: the snapshot buffer, my figurine's prediction and input
/// sending. A plain class so the 3D scene can read it every rendered frame without SwiftUI updates.
public final class FootballClient {
    public let me: PlayerID
    public private(set) var buffer = SnapshotBuffer<Football.PublicView>(capacity: 32, delay: 0.1,
                                                                          tickInterval: Football.dt)
    public private(set) var predictor = FigurePredictor()
    public private(set) var sender = FootballInputSender()
    private var latestStick: Vec2 = .zero

    public init(me: PlayerID) { self.me = me }

    public func receive(_ view: Football.PublicView, _ priv: Football.PrivateView, at time: Double) {
        if let latest = buffer.latest, view.tick < latest.tick - 300 {
            buffer.removeAll()   // a new match restarted the step counter
            predictor.reset()
        }
        predictor.acknowledge(priv.ack, at: time)
        guard buffer.insert(view, tick: view.tick, receivedAt: time) else { return }
        if view.phase == .play, let f = view.figure(controlledBy: me), !view.figures[f].isBusy,
           !view.figures[f].isAiming {
            let fig = view.figures[f]
            predictor.reconcile(figure: f, position: fig.position, velocity: fig.velocity, facing: fig.facing,
                                carrying: view.ball.owner == f, scale: view.scale, at: time)
        } else {
            predictor.reset()
        }
    }

    /// The action to send for the stick (world axes) held at `time`, or `nil` when nothing needs sending yet.
    public func input(stick: Vec2, at time: Double) -> Football.Action? {
        latestStick = FootballInputSender.wireStick(stick)
        guard let action = sender.action(stick: stick, at: time) else { return nil }
        predictor.record(stick: latestStick, seq: sender.seq, at: time)
        return action
    }

    public func frame(at time: Double) -> FootballFrame? {
        guard let latest = buffer.latestSnapshot else { return nil }
        var view = buffer.sample(renderTime: time, interpolate: FootballInterpolation.interpolate) ?? latest
        view.phase = latest.phase
        view.scores = latest.scores
        view.aim = latest.aim
        view.lastGoal = latest.lastGoal
        view.decided = latest.decided
        view.ball.owner = latest.ball.owner
        let mine = latest.figure(controlledBy: me)
        if let f = mine, f < view.figures.count {
            view.figures[f].controller = me
            if predictor.isActive, predictor.figure == f, latest.phase == .play, let drawn = predictor.render(at: time) {
                view.figures[f].x = drawn.position.x
                view.figures[f].y = drawn.position.y
                view.figures[f].vx = predictor.velocity.x
                view.figures[f].vy = predictor.velocity.y
                view.figures[f].facing = drawn.facing
            } else if f < latest.figures.count {
                view.figures[f] = latest.figures[f]
            }
            if view.ball.owner == f {
                let spot = FootballPhysics.dribbleSpot(position: view.figures[f].position, facing: view.figures[f].facing)
                view.ball.x = spot.x
                view.ball.y = spot.y
                view.ball.z = 0
            }
        }
        // A dribbled ball sits at its carrier's feet (snapshots of both may be blended differently).
        if let o = view.ball.owner, o != mine, o < view.figures.count {
            let spot = FootballPhysics.dribbleSpot(position: view.figures[o].position, facing: view.figures[o].facing)
            view.ball.x = spot.x
            view.ball.y = spot.y
            view.ball.z = 0
        }
        return FootballFrame(view: view, latest: latest, mine: mine)
    }
}
