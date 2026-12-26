import Foundation
import GameCore
import RealtimeKit

/// Decides when to send the input (phones and computer players): at least every `heartbeat` seconds (the host
/// treats a second of silence as "hands off"); a press, a let-go, or the stick starting or stopping at once; any
/// other stick or aim change at most every `minInterval` (a thumb moves the stick at the screen's 60-120 Hz, which
/// is more than the 30 Hz host can use). Every send carries a new `seq`.
public struct FootballInputSender: Sendable {
    public static let heartbeat: Double = 0.1
    public static let minInterval: Double = 1.0 / 40
    public static let quantum: Double = 0.05
    public static let fineQuantum: Double = 0.01
    public static let fineBelow: Double = 0.25
    /// Aim values go out in steps of this size.
    public static let aimQuantum: Double = 0.02

    /// The gap between two sends for a plain stick or aim change (`minInterval`; the host's own phone uses one
    /// step, since its input lands in the very next step anyway and every send makes the host re-send its views).
    public var throttle: Double = FootballInputSender.minInterval
    public private(set) var seq = 0
    public private(set) var lastStick: Vec2?
    public private(set) var lastButtons: Football.Buttons?
    public private(set) var lastTime: Double = -.infinity

    public init() {}

    /// An aim value as it goes on the wire.
    public static func wireAim(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        let m = Football.maxAim
        let r = (min(max(value, -m), m) / aimQuantum).rounded() * aimQuantum
        return r == 0 ? 0 : (r * 100).rounded() / 100
    }

    /// The input to send for `stick` and `buttons` at `now` (buttons nil: computer players and tests), or `nil`
    /// when nothing needs sending yet.
    public mutating func action(stick: Vec2, buttons: Football.Buttons?, at now: Double) -> Football.Action? {
        let wire = Self.wireStick(stick)
        var b = buttons
        if var held = b {
            if held.isHeld || held.u != nil || held.v != nil {
                held.u = held.u.map(Self.wireAim)
                held.v = held.v.map(Self.wireAim)
            }
            b = held
        }
        let urgent: Bool
        if let last = lastStick {
            let pressed = b.map { n in
                lastButtons.map { $0.pass != n.pass || $0.tackle != n.tackle || $0.swap != n.swap
                    || $0.shots != n.shots || $0.isHeld != n.isHeld || $0.lobs != n.lobs || $0.slides != n.slides } ?? true
            } ?? false
            urgent = pressed || (last == .zero) != (wire == .zero)
        } else {
            urgent = true
        }
        let changed = lastStick != wire || lastButtons != b
        let due = now - lastTime >= Self.heartbeat
        guard urgent || due || (changed && now - lastTime >= throttle) else { return nil }
        lastStick = wire
        lastButtons = b
        lastTime = now
        seq += 1
        return .input(x: wire.x, y: wire.y, seq: seq, buttons: b)
    }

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

    /// The stick-only input (computer players): at once when it changes, else on the heartbeat.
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

    /// True when that aim would go in (ignoring the shot's wildness): between the posts and under the bar (an aim
    /// below the board just skims along it).
    public static func isOnTarget(u: Double, v: Double) -> Bool {
        abs(u) < 1 && v < 1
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

/// Client-side prediction of the figurine I control, so the stick and Tackle feel immediate over FaceTime
/// (50-150 ms).
///
/// Like Bumper Pan's `PuckPredictor`: inputs are recorded with their local time; each snapshot shows my figurine
/// as the host had it about one round trip ago, so the predictor re-runs `FootballPhysics.move` over the last RTT
/// with the sticks held then (at the snapshot's time scale). A Tackle press starts a local lunge at once (the host
/// starts the same lunge when the press arrives). While the snapshot shows me dizzy or planted for a shot, the
/// stick is ignored. Small disagreements are blended away (`offset`) rather than snapped.
public struct FigurePredictor {
    struct Sent: Hashable, Sendable {
        var seq: Int
        var time: Double
        var stick: Vec2
    }

    /// How my figurine moves right now, from the latest snapshot.
    public enum Motion: Sendable, Equatable {
        case free
        /// Dizzy, stumbling, or planted while charging a shot: no steering.
        case planted
        /// Lunging (a tackle).
        case lunge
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
    public private(set) var motion: Motion = .free
    /// A lunge this phone started (local time, heading, a slide or a standing tackle), replayed in every
    /// re-prediction while it is recent.
    public private(set) var lunge: (start: Double, heading: Double, sliding: Bool)?
    private var lastDecay: Double?
    private var carrying = false
    private var scale: Double = 1
    /// Sprint stamina as predicted for `stateTime` (nil: the host has no sprinting), and whether it ran dry.
    public private(set) var stamina: Double?
    public private(set) var winded = false

    public init() {}

    public var isActive: Bool { position != nil }

    public mutating func reset() {
        position = nil
        figure = nil
        velocity = .zero
        offset = .zero
        lastDecay = nil
        lunge = nil
        motion = .free
    }

    public mutating func record(stick: Vec2, seq: Int, at time: Double) {
        history.append(Sent(seq: seq, time: time, stick: stick))
        if let first = history.first, first.time < time - Self.historySpan {
            history.removeAll { $0.time < time - Self.historySpan }
        }
    }

    public mutating func acknowledge(_ ack: Int, at time: Double) {
        guard ack > lastAck else {
            if ack < lastAck { lastAck = ack }
            return
        }
        lastAck = ack
        guard let sent = history.last(where: { $0.seq == ack }) else { return }
        rttSamples.append(time - sent.time)
        if rttSamples.count > 12 { rttSamples.removeFirst(rttSamples.count - 12) }
        rtt = min(max(rttSamples.min() ?? Self.defaultRTT, 0.01), Self.maxLead)
    }

    func stick(at time: Double) -> Vec2 {
        history.last(where: { $0.time <= time })?.stick ?? .zero
    }

    /// Real seconds a lunge lasts at the current time scale.
    private func lungeDuration(sliding: Bool) -> Double {
        (sliding ? Football.slideSeconds : Football.lungeSeconds) / max(scale, 0.05)
    }
    private var lungeDuration: Double { lungeDuration(sliding: lunge?.sliding ?? false) }

    /// Starts a lunge now (the Tackle or Slide press), heading `heading`. Ignored unless free to move.
    public mutating func startLunge(heading: Double, sliding: Bool = false, at time: Double) {
        guard isActive, motion == .free, heading.isFinite else { return }
        // A second tap while the last lunge (or its cooldown) runs: the host ignores it, so this phone does too.
        if let l = lunge, time - l.start < lungeDuration + Football.tackleCooldownSeconds / max(scale, 0.05) { return }
        lunge = (time, heading, sliding)
    }

    private func simulate(_ p: inout Vec2, _ v: inout Vec2, _ facing: inout Double, _ stamina: inout Double?,
                          _ winded: inout Bool, from t0: Double, to t1: Double) {
        var t = t0
        var guardSteps = 0
        while t < t1 - 1e-9, guardSteps < 64 {
            guardSteps += 1
            let step = min(Football.dt, t1 - t)
            let h = step * scale
            var sprinting = false
            // Like the host: resting goes by the stick alone, whatever the figurine is doing.
            let resting = stamina != nil && stick(at: t).length < FootballPhysics.steerThreshold
            if let l = lunge, t >= l.start - 1e-9, t < l.start + lungeDuration {
                facing = l.heading
                v = Vec2(angle: l.heading) * FootballPhysics.lungeSpeed(sliding: l.sliding)
                p += v * h
                FootballPhysics.keepOnBoard(&p, &v)
                if t + step >= l.start + lungeDuration { v *= 0.3 }
            } else if motion == .planted || motion == .lunge {
                FootballPhysics.move(position: &p, velocity: &v, stick: .zero, carrying: carrying, h: h)
                v *= exp(-6 * h)
            } else {
                let s = stick(at: t)
                if let st = stamina { sprinting = FootballPhysics.isSprinting(stick: s, stamina: st, winded: winded) }
                facing = FootballPhysics.turn(facing, toward: s, h: h)
                FootballPhysics.move(position: &p, velocity: &v, stick: s, carrying: carrying, h: h, sprint: sprinting)
            }
            if var st = stamina {
                FootballPhysics.updateStamina(&st, winded: &winded, sprinting: sprinting, resting: resting, h: h)
                stamina = st
            }
            t += step
        }
    }

    /// A snapshot of my figurine (index `figure`) arrived at `time`: re-predict from it.
    public mutating func reconcile(figure: Int, position server: Vec2, velocity serverVelocity: Vec2, facing serverFacing: Double,
                                   carrying: Bool, scale: Double, motion: Motion = .free, stamina serverStamina: Double? = nil,
                                   winded serverWinded: Bool = false, sliding serverSliding: Bool = false, at time: Double) {
        if self.figure != figure { reset() }
        self.figure = figure
        self.carrying = carrying
        self.scale = scale
        self.motion = motion
        if let l = lunge, time - l.start > lungeDuration + Self.maxLead + 0.1 { lunge = nil }
        var p = server, v = serverVelocity, f = serverFacing
        var st = serverStamina.map { min(max($0, 0), 1) }, wd = serverWinded
        if motion == .lunge, lunge == nil {
            // The host lunged without a local press (an older phone, or a late press): carry on its lunge.
            lunge = (time - rtt, serverFacing, serverSliding)
        }
        simulate(&p, &v, &f, &st, &wd, from: time - rtt, to: time)
        if let old = position {
            var oldP = old, oldV = velocity, oldF = facing, oldS = stamina, oldW = winded
            if stateTime < time { simulate(&oldP, &oldV, &oldF, &oldS, &oldW, from: stateTime, to: time) }
            let jump = oldP + offset - p
            offset = jump.length > Self.snapDistance ? .zero : jump
        } else {
            offset = .zero
        }
        position = p
        velocity = v
        facing = f
        stamina = st
        winded = wd
        stateTime = time
    }

    /// Moves the prediction forward to `time` and returns where to draw my figurine and which way it faces.
    public mutating func render(at time: Double) -> (position: Vec2, facing: Double)? {
        guard var p = position else { return nil }
        if time > stateTime {
            var v = velocity, f = facing, st = stamina, wd = winded
            simulate(&p, &v, &f, &st, &wd, from: stateTime, to: time)
            position = p
            velocity = v
            facing = f
            stamina = st
            winded = wd
            stateTime = time
        }
        let dt = min(max(time - (lastDecay ?? time), 0), 0.1)
        lastDecay = time
        offset *= exp(-Self.correctionRate * dt)
        return (p + offset, facing)
    }

    /// True while a locally started lunge is still running at `time`.
    public func isLunging(at time: Double) -> Bool {
        guard let l = lunge else { return false }
        return time >= l.start && time < l.start + lungeDuration
    }
}

/// Smooths a drawn point across a change of source (my figurine handing over between prediction and
/// interpolation, the ball being picked up or kicked): the jump becomes an offset that fades in about 0.15 s.
/// A real teleport (a kickoff line-up) is not smoothed.
public struct DrawSmoother: Sendable {
    public static let rate: Double = 16
    public static let snapDistance: Double = 140

    public private(set) var offset: Vec2 = .zero
    private var lastDrawn: Vec2?
    private var lastTarget: Vec2?
    private var source: Int?

    public init() {}

    public mutating func reset() { self = DrawSmoother() }

    /// Where to draw for `target` from `source`, `dt` seconds after the last call.
    public mutating func draw(_ target: Vec2, source: Int, dt: Double) -> Vec2 {
        guard target.isFinite else { return target }
        if let previous = lastTarget, previous.distance(to: target) > FootballInterpolation.teleportDistance {
            offset = .zero
        } else if let old = lastDrawn, self.source != source {
            let jump = old - target
            offset = jump.length < Self.snapDistance ? jump : .zero
        }
        self.source = source
        offset *= exp(-Self.rate * min(max(dt, 0), 0.1))
        if offset.length < 0.05 { offset = .zero }
        lastTarget = target
        let out = target + offset
        lastDrawn = out
        return out
    }
}

/// `DrawSmoother` for the ball's height: picked up out of the air (a chip arriving) or handed between sources, the
/// drawn height eases down instead of dropping to the board in one frame. Never below the board.
public struct HeightSmoother: Sendable {
    public static let snapHeight: Double = 120

    public private(set) var offset: Double = 0
    private var lastDrawn: Double?
    private var source: Int?

    public init() {}

    /// Where to draw for `target` from `source`, `dt` seconds after the last call.
    public mutating func draw(_ target: Double, source: Int, dt: Double) -> Double {
        guard target.isFinite else { return target }
        if let old = lastDrawn, self.source != nil, self.source != source {
            let jump = old - target
            offset = abs(jump) < Self.snapHeight ? jump : 0
        }
        self.source = source
        offset *= exp(-DrawSmoother.rate * min(max(dt, 0), 0.1))
        if abs(offset) < 0.05 { offset = 0 }
        let out = max(0, target + offset)
        lastDrawn = out
        return out
    }
}

/// Which figurines start their kick pose each frame. A figurine kicks when the ball leaves its feet (the host's
/// word), but my own starts the moment I press Pass or Lob or let go of Shoot, and does not start again when the
/// ball then goes. Drawing only: the ball itself still waits for the host.
public struct KickPoses: Sendable {
    public struct Start: Sendable, Equatable {
        public var figure: Int
        /// Seconds until the ball is expected to go (0: it just went), so the foot can draw back first and come
        /// through with it.
        public var ballIn: Double
    }

    /// The ball leaving within this long of a press is that press's kick, already shown (longer than a slow link's
    /// answer takes).
    public static let answerTime: Double = 1

    private var mine: (figure: Int, time: Double)?
    private var pending: Start?
    private var lastOwner: Int?

    public init() {}

    /// My press or let-go at `time`, with the ball at `figure`'s feet; the host's answer is about `ballIn` seconds
    /// away. A second one while the pose still plays (a double tap) does nothing.
    public mutating func press(figure: Int, ballIn: Double, at time: Double) {
        if let mine, mine.figure == figure, time - mine.time < Double(KickaboutFigure.kickSeconds) { return }
        mine = (figure, time)
        pending = Start(figure: figure, ballIn: ballIn)
    }

    /// The kicks starting this frame. `isStunned`: whether that figurine is dizzy (it was tackled off the ball, which
    /// is no kick).
    public mutating func update(owner: Int?, at time: Double, isStunned: (Int) -> Bool) -> [Start] {
        var out: [Start] = []
        if let pending { out.append(pending) }
        pending = nil
        if let last = lastOwner, last != owner {
            if let mine, mine.figure == last, time - mine.time < Self.answerTime {
                self.mine = nil
                if !out.isEmpty { out[0].ballIn = 0 }   // pressed and answered within one frame (the host's phone)
            } else if !isStunned(last) {
                out.append(Start(figure: last, ballIn: 0))
            }
        }
        lastOwner = owner
        return out
    }
}

/// What to draw this frame.
public struct FootballFrame {
    /// Others interpolated ~100 ms behind, my figurine predicted at "now" (and the ball with it when I dribble,
    /// or brought forward to "now" while it is loose near me).
    public var view: Football.PublicView
    /// The newest snapshot (HUD numbers that should never lag).
    public var latest: Football.PublicView
    /// The figurine I control.
    public var mine: Int?
    /// The figurines whose kick pose starts with this frame.
    public var kicks: [KickPoses.Start] = []
}

/// Everything the match screen keeps between frames: the snapshot buffer, my figurine's prediction, the button
/// press counts and input sending. A plain class so the 3D scene can read it every rendered frame without
/// SwiftUI updates.
public final class FootballClient {
    public enum Press: Sendable { case pass, lob, tackle, slide, swap }

    /// A loose ball within `nearBall` of my figurine is drawn fully in my (predicted) time; beyond
    /// `nearBall + nearBallBlend` it is drawn interpolated like everything else.
    public static let nearBall: Double = 110
    public static let nearBallBlend: Double = 150
    /// The furthest a loose ball is brought forward (seconds).
    public static let maxBallLead: Double = 0.4
    /// The most the near-ball blend changes per second while the ball stays in the same hands.
    public static let ballLeadRate: Double = 8

    /// How far behind "now" a phone draws the snapshots, at least: 100 ms covers FaceTime jitter, and the buffer
    /// draws further behind (adaptive, up to 0.3 s) on a link that delivers in bursts, such as peer-to-peer Wi-Fi.
    public static let networkDelay: Double = 0.1
    /// On the host's own phone the snapshots come straight from its own steps (no network): one step plus a
    /// display frame of slack for the main thread is enough, so the ball and the other figurines are drawn about
    /// 50 ms behind instead of 100. While steps come later than that slack the buffer draws a little further behind,
    /// up to 80 ms (`SnapshotBuffer.Adaptive.hostPhone`).
    public static let hostDelay: Double = Football.dt + 0.017

    public let me: PlayerID
    /// True on the phone that runs the match.
    public let isHost: Bool
    public private(set) var buffer = SnapshotBuffer<Football.PublicView>(capacity: 32, delay: FootballClient.networkDelay,
                                                                          tickInterval: Football.dt, adaptive: .standard)
    public private(set) var predictor = FigurePredictor()
    public private(set) var sender = FootballInputSender()
    public private(set) var buttons = Football.Buttons()
    /// False once a private view shows the host doesn't read `Buttons` (an older host): the one-shot actions are
    /// sent as well then.
    public private(set) var hostReadsButtons = true
    /// Seconds until my Tackle works again, as of `tackleInAt` (nil: ready).
    public private(set) var tackleIn: Double?
    public private(set) var tackleInAt: Double = 0
    private var latestStick: Vec2 = .zero
    /// My stamina as the host last reported it (nil: a host without sprinting, or not playing).
    private var hostStamina: (value: Double, winded: Bool)?
    private var figureSmooth = [DrawSmoother](repeating: DrawSmoother(), count: 4)
    private var ballSmooth = DrawSmoother()
    private var ballHeight = HeightSmoother()
    /// The near-ball blend drawn last frame (see `ballLeadWeight`) and the ball's source then.
    public private(set) var ballLead: Double = 0
    private var lastBallSource: Int?
    private var lastFrame: Double?
    private var renderClock = RenderClock()
    private var kicks = KickPoses()
    private var latestArrival: Double = 0

    public init(me: PlayerID, isHost: Bool = false) {
        self.me = me
        self.isHost = isHost
        if isHost {
            buffer.delay = Self.hostDelay
            buffer.adaptive = .hostPhone
            sender.throttle = Football.dt
        }
    }

    public func receive(_ view: Football.PublicView, _ priv: Football.PrivateView, at time: Double) {
        if let latest = buffer.latest, view.tick < latest.tick - 300 {
            buffer.removeAll()   // a new match restarted the step counter
            predictor.reset()
            buttons = Football.Buttons()
            kicks = KickPoses()
        }
        hostReadsButtons = priv.presses != nil
        tackleIn = priv.tackleIn
        hostStamina = priv.stamina.map { (min(max($0, 0), 1), priv.winded == true) }
        tackleInAt = time
        predictor.acknowledge(priv.ack, at: time)
        guard buffer.insert(view, tick: view.tick, receivedAt: time) else { return }
        latestArrival = time
        if view.phase == .play, let f = view.figure(controlledBy: me) {
            let fig = view.figures[f]
            let motion: FigurePredictor.Motion = fig.isLunging ? .lunge : (fig.isStunned || fig.isAiming ? .planted : .free)
            predictor.reconcile(figure: f, position: fig.position, velocity: fig.velocity, facing: fig.facing,
                                carrying: view.ball.owner == f, scale: view.scale, motion: motion,
                                stamina: priv.stamina, winded: priv.winded == true, sliding: fig.isSliding, at: time)
        } else {
            predictor.reset()
        }
    }

    /// The action to send for the stick (world axes) held at `time`, or `nil` when nothing needs sending yet.
    public func input(stick: Vec2, at time: Double) -> Football.Action? {
        latestStick = FootballInputSender.wireStick(stick)
        guard let action = sender.action(stick: stick, buttons: hostReadsButtons ? buttons : nil, at: time) else {
            return nil
        }
        predictor.record(stick: latestStick, seq: sender.seq, at: time)
        return action
    }

    /// Counts a button press. Returns the one-shot action to send as well (only for an older host); send the
    /// next `input` at once too.
    public func press(_ kind: Press, at time: Double) -> Football.Action? {
        switch kind {
        case .pass:
            buttons.pass += 1
            startLocalKick(at: time)
        case .lob:
            buttons.lob = buttons.lobs + 1
            startLocalKick(at: time)
        case .tackle:
            buttons.tackle += 1
            startLocalLunge(at: time)
        case .slide:
            buttons.slide = buttons.slides + 1
            startLocalLunge(sliding: true, at: time)
        case .swap: buttons.swap += 1
        }
        guard !hostReadsButtons else { return nil }
        switch kind {
        case .pass: return .pass
        case .lob: return .lob
        case .tackle: return .tackle
        case .slide: return .slide
        case .swap: return .switchPlayer
        }
    }

    /// Shoot went down with this aim. Returns the one-shot actions for an older host.
    public func shootBegan(u: Double, v: Double) -> [Football.Action] {
        buttons.shots += 1
        buttons.held = true
        buttons.u = u
        buttons.v = v
        return hostReadsButtons ? [] : [.shootStart, .aim(u: u, v: v)]
    }

    /// The aim moved while Shoot is held.
    public func shootAim(u: Double, v: Double) {
        guard buttons.isHeld else { return }
        buttons.u = u
        buttons.v = v
    }

    /// Shoot was let go at this aim. Returns the one-shot action for an older host. `isShot` false: the charge was
    /// dropped (the ball was lost, or the host let the shot go by itself), so no kick starts here.
    public func shootEnded(u: Double, v: Double, isShot: Bool = true, at time: Double) -> Football.Action? {
        guard buttons.isHeld else { return nil }
        if isShot { startLocalKick(shot: true, at: time) }
        buttons.held = nil
        buttons.u = u
        buttons.v = v
        return hostReadsButtons ? nil : .shoot(u: u, v: v)
    }

    /// My sprint stamina (0…1) as drawn now, and whether I ran dry; nil when the host has no sprinting. Predicted
    /// along with my figurine while it is, so the ring drains the moment I push out.
    public func stamina() -> (value: Double, winded: Bool)? {
        if predictor.isActive, let st = predictor.stamina { return (st, predictor.winded) }
        return hostStamina
    }

    /// True when a struck shot (a fast loose ball) is coming at my figurine near enough to dive at: Tackle then
    /// reads "Dive".
    public func diveChance(in view: Football.PublicView) -> Bool {
        guard view.phase == .play, view.ball.owner == nil, view.ball.isShot, let f = view.figure(controlledBy: me),
              f < view.figures.count, !view.figures[f].isBusy else { return false }
        return FootballPhysics.assistedDive(from: view.figures[f].position, aim: nil, ball: view.ball.position,
                                            z: view.ball.z, velocity: view.ball.velocity) != nil
    }

    /// Fraction (0…1) of the Tackle wait still to run at `time` (0: ready).
    public func tackleWait(at time: Double) -> Double {
        guard let wait = tackleIn else { return 0 }
        let left = wait - (time - tackleInAt)
        let full = predictor.lunge?.sliding == true ? Football.slideSeconds + Football.slideMissSeconds
            : Football.lungeSeconds + Football.whiffStunSeconds
        return min(max(left / full, 0), 1)
    }

    /// My lunge starts on this phone at once, toward the stick (or where I face), bending toward a nearby
    /// opposing carrier like the host's.
    private func startLocalLunge(sliding: Bool = false, at time: Double) {
        guard let latest = buffer.latestSnapshot, latest.phase == .play, tackleIn == nil,
              let f = latest.figure(controlledBy: me), latest.ball.owner != f, predictor.isActive,
              predictor.figure == f, let drawn = predictor.position else { return }
        var heading = predictor.facing
        if latestStick.length > FootballPhysics.steerThreshold { heading = latestStick.angle }
        if let o = latest.ball.owner, Football.team(ofFigure: o) != Football.team(ofFigure: f), o < latest.figures.count {
            let carrier = latest.figures[o]
            if let assisted = FootballPhysics.assistedLunge(from: drawn, aim: heading, carrier: carrier.position,
                                                            carrierVelocity: carrier.velocity, slide: sliding) {
                heading = assisted
            }
        } else if !sliding, latest.ball.owner == nil, latest.ball.isShot,
                  let dive = FootballPhysics.assistedDive(from: drawn, aim: heading, ball: latest.ball.position,
                                                          z: latest.ball.z, velocity: latest.ball.velocity) {
            heading = dive
        }
        predictor.startLunge(heading: heading, sliding: sliding, at: time)
    }

    /// My figurine's kick pose starts on this phone at once, when the host will plainly take the press for a kick: the
    /// ball is at my feet in open play. While I charge a shot, Pass and Lob do nothing.
    private func startLocalKick(shot: Bool = false, at time: Double) {
        guard let latest = buffer.latestSnapshot, latest.phase == .play, let f = latest.figure(controlledBy: me),
              f < latest.figures.count, latest.ball.owner == f, !latest.figures[f].isStunned,
              shot || (latest.aim?.figure != f && !buttons.isHeld) else { return }
        kicks.press(figure: f, ballIn: predictor.rtt, at: time)
    }

    /// The frame for a display refresh: `displayTime` is the display's own frame timestamp (RealityKit's summed
    /// `deltaTime`), `wall` the match clock read in the callback. Drawn at `RenderClock` time, so motion advances by
    /// the display's frame interval however late the callback ran.
    public func frame(wall: Double, displayTime: Double) -> FootballFrame? {
        frame(at: renderClock.time(wall: wall, displayTime: displayTime))
    }

    public func frame(at time: Double) -> FootballFrame? {
        guard let latest = buffer.latestSnapshot else { return nil }
        let dt = min(max(time - (lastFrame ?? time), 0), 0.1)
        lastFrame = time
        var view = buffer.sample(renderTime: time, interpolate: FootballInterpolation.interpolate) ?? latest
        view.phase = latest.phase
        view.scores = latest.scores
        view.aim = latest.aim
        view.lastGoal = latest.lastGoal
        view.decided = latest.decided
        view.ball.owner = latest.ball.owner
        view.ball.shot = latest.ball.shot
        view.timeScale = latest.timeScale
        let mine = latest.figure(controlledBy: me)
        var predicted: Int?
        if let f = mine, f < view.figures.count {
            view.figures[f].controller = me
            // My own charge ends when I let go (the kick pose starts then): the snapshots still show it for a round
            // trip and the drawing delay, which would draw the foot back a second time after the kick.
            if !buttons.isHeld, let flags = view.figures[f].flags { view.figures[f].flags = flags & ~4 }
            if predictor.isActive, predictor.figure == f, latest.phase == .play, let drawn = predictor.render(at: time) {
                view.figures[f].x = drawn.position.x
                view.figures[f].y = drawn.position.y
                view.figures[f].vx = predictor.velocity.x
                view.figures[f].vy = predictor.velocity.y
                view.figures[f].facing = drawn.facing
                if predictor.isLunging(at: time) {
                    view.figures[f].flags = ((view.figures[f].flags ?? 0) | 2) & ~1
                    // My own slide shows as a slide straight away, not a snapshot later.
                    if predictor.lunge?.sliding == true { view.figures[f].flags = (view.figures[f].flags ?? 0) | 32 }
                }
                predicted = f
            }
        }
        // Smooth hand-overs between prediction and interpolation (passing hands me the other figurine).
        for i in view.figures.indices where i < figureSmooth.count {
            let p = figureSmooth[i].draw(view.figures[i].position, source: predicted == i ? 1 : 0, dt: dt)
            view.figures[i].x = p.x
            view.figures[i].y = p.y
        }
        // A dribbled ball sits at its carrier's feet; a loose one near me is brought forward to my time.
        var ballTarget = view.ball.position
        if let o = view.ball.owner, o < view.figures.count {
            ballTarget = FootballPhysics.dribbleSpot(position: view.figures[o].position, facing: view.figures[o].facing)
            view.ball.z = 0
        }
        let ballSource = view.ball.owner.map { 1 + $0 } ?? 0
        let present = view.ball.owner == nil && (latest.phase == .play || latest.phase == .goal)
            ? presentBall(latest, at: time) : nil
        let w = ballLeadWeight(latest, view: view, predicted: predicted, present: present, source: ballSource, dt: dt)
        if let present, w > 0 {
            ballTarget = view.ball.position + (present.position - view.ball.position) * w
            view.ball.z += (present.z - view.ball.z) * w
        }
        let drawnBall = ballSmooth.draw(ballTarget, source: ballSource, dt: dt)
        view.ball.x = drawnBall.x
        view.ball.y = drawnBall.y
        view.ball.z = ballHeight.draw(view.ball.z, source: ballSource, dt: dt)
        let starting = kicks.update(owner: latest.ball.owner, at: time) {
            $0 < latest.figures.count && latest.figures[$0].isStunned
        }
        return FootballFrame(view: view, latest: latest, mine: mine, kicks: starting)
    }

    /// How much of a loose ball near me to draw in my (predicted) time this frame: by its distance from my
    /// figurine, changing at most `ballLeadRate` per second unless the ball changed hands this frame (the draw
    /// smoother covers that jump), and held through the goal card. Dropping it at once (my prediction stops when
    /// the goal card goes up, or control moves to the other figurine) pulled the ball back along its path by up
    /// to a fifth of a second of flight, so a close-range goal was seen to go in twice.
    func ballLeadWeight(_ latest: Football.PublicView, view: Football.PublicView, predicted: Int?,
                        present: (position: Vec2, z: Double)?, source: Int, dt: Double) -> Double {
        var target = 0.0
        if let present {
            if latest.phase == .goal {
                target = ballLead
            } else if latest.phase == .play, let f = predicted, f < view.figures.count {
                let d = present.position.distance(to: view.figures[f].position)
                target = min(max((Self.nearBall + Self.nearBallBlend - d) / Self.nearBallBlend, 0), 1)
            }
        }
        if source != lastBallSource || present == nil {
            ballLead = target
        } else {
            let step = Self.ballLeadRate * dt
            ballLead += min(max(target - ballLead, -step), step)
        }
        lastBallSource = source
        return ballLead
    }

    /// The loose ball of the newest snapshot moved forward by the time since it arrived plus a round trip (the
    /// time my predicted figurine is drawn at). Contacts with figurines are left to the host.
    func presentBall(_ latest: Football.PublicView, at time: Double) -> (position: Vec2, z: Double)? {
        guard latest.ball.owner == nil else { return nil }
        let lead = min(max(time - latestArrival + predictor.rtt, 0), Self.maxBallLead)
        var p = latest.ball.position, z = latest.ball.z, v = latest.ball.velocity, vz = latest.ball.vz
        var t = 0.0
        while t < lead - 1e-9 {
            let step = min(Football.dt, lead - t)
            if case .goal = FootballPhysics.moveBall(position: &p, z: &z, velocity: &v, vz: &vz, h: step * latest.scale) {
                break
            }
            t += step
        }
        return (p, z)
    }
}
