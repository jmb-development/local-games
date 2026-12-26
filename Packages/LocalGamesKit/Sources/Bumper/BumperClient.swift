import Foundation
import GameCore
import RealtimeKit

/// Decides when to send controls (phones and bots): at once when the stick moves or Bonk is pressed, and at least
/// every `heartbeat` seconds otherwise (the host treats a second of silence as "hands off"). Every send carries a
/// new `seq` and the running Bonk counter, so a dropped packet loses nothing: the next one repeats the count.
public struct BumperInputSender: Sendable {
    public static let heartbeat: Double = 0.1
    /// The stick is sent in steps of this size (tiny thumb wobbles don't flood the network)…
    public static let quantum: Double = 0.05
    /// …and in these finer steps while it is short (`fineBelow`), where the phone's response curve puts slow,
    /// precise movement: a 15% push is only about 0.02 long and would otherwise round to nothing.
    public static let fineQuantum: Double = 0.01
    public static let fineBelow: Double = 0.25
    /// The least time between two sends for a plain stick movement (0: none). The host's own phone uses one step: its
    /// input lands in the next step anyway, and every send makes the host send its views again. Bonk, and the stick
    /// starting or stopping, still go at once.
    public var throttle: Double = 0

    public private(set) var seq = 0
    /// Bonk presses so far (never decreases).
    public private(set) var dashCount = 0
    public private(set) var lastStick: Vec2?
    public private(set) var lastTime: Double = -.infinity

    public init() {}

    /// The stick as it goes on the wire: finite, length ≤ 1, quantised (finely while short). Any push past the
    /// phone's dead zone survives, so starting to move and coming back to rest are always a change and go at once.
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

    /// The action to send for `stick` at `now` (plus a Bonk press when `dash`), or `nil` when nothing needs sending.
    public mutating func action(stick: Vec2, dash: Bool, at now: Double) -> Bumper.Action? {
        let wire = Self.wireStick(stick)
        if dash { dashCount += 1 }
        let changed = lastStick.map { $0 != wire } ?? true
        let urgent = dash || lastStick.map { ($0 == .zero) != (wire == .zero) } ?? true
        let since = now - lastTime
        guard urgent || (changed && since >= throttle) || since >= Self.heartbeat else { return nil }
        lastStick = wire
        lastTime = now
        seq += 1
        return .input(x: wire.x, y: wire.y, dash: dashCount, seq: seq)
    }
}

/// The floating thumb stick: wherever the thumb lands is the stick's centre; dragging away from it pushes.
/// Points in screen space (y down), which is also the arena's world orientation.
///
/// The same feel as Splat Pack's `DuelStick` and the Placemat Party minigames' `PartyStick`: a small dead zone,
/// then a response curve that is gentle near the centre (fine, slow nudges) and reaches full push only near the
/// rim. The curve is applied on the phone, so the host's physics and the wire format are unchanged.
public enum Joystick {
    /// Drag distance (points) for a full push.
    public static let travel: Double = 72
    /// Pushes shorter than this share of `travel` count as no push (a resting thumb never creeps).
    public static let deadZone: Double = 0.1
    /// Share of the response that is linear; the rest is quadratic. 0.3 gives about a third of full push at half
    /// travel, and a gentle but immediate start just past the dead zone.
    public static let linearShare: Double = 0.3

    /// Strength (0…1) for a raw deflection `length` (0…1 of travel, longer is clamped).
    public static func response(_ length: Double) -> Double {
        guard length.isFinite, length > deadZone else { return 0 }
        let t = (min(length, 1) - deadZone) / (1 - deadZone)
        return linearShare * t + (1 - linearShare) * t * t
    }

    /// The stick (length 0…1) for a thumb at `touch` on a stick centred at `origin`: the direction of the drag,
    /// with the dead zone and response curve applied to its length.
    public static func vector(origin: Vec2, touch: Vec2, travel: Double = travel) -> Vec2 {
        guard origin.isFinite, touch.isFinite, travel > 0 else { return .zero }
        let d = (touch - origin) / travel
        let len = d.length
        let strength = response(len)
        guard strength > 0 else { return .zero }
        return d / len * strength
    }

    /// The stick's centre after the thumb moved to `touch`: it trails the thumb when dragged past full travel, so
    /// reversing direction responds at once instead of first crossing the whole ring.
    public static func followedOrigin(origin: Vec2, touch: Vec2, travel: Double = travel) -> Vec2 {
        let d = touch - origin
        let len = d.length
        guard len > travel, len.isFinite else { return origin }
        return touch - d / len * travel
    }
}

/// Interpolation between two snapshots (pucks matched by id).
public enum BumperInterpolation {
    /// Pucks that moved further than this between snapshots (a new round's line-up) are not blended.
    public static let teleportDistance: Double = 150

    public static func interpolate(_ a: Bumper.PublicView, _ b: Bumper.PublicView, _ t: Double) -> Bumper.PublicView {
        var out = b
        out.radius = Easing.lerp(a.radius, b.radius, t)
        out.pucks = b.pucks.map { pb in
            guard let pa = a.pucks.first(where: { $0.id == pb.id }),
                  pa.position.distance(to: pb.position) < teleportDistance else { return pb }
            var p = pb
            p.x = Easing.lerp(pa.x, pb.x, t)
            p.y = Easing.lerp(pa.y, pb.y, t)
            p.vx = Easing.lerp(pa.vx, pb.vx, t)
            p.vy = Easing.lerp(pa.vy, pb.vy, t)
            p.heading = AngleMath.lerpAngle(pa.heading, pb.heading, t)
            if let fb = pb.fall { p.fall = Easing.lerp(pa.fall ?? 0, fb, t) }
            // The effect ring runs down smoothly (a fresh pickup, a share that went up, starts full at once).
            if let eb = pb.effectShare, let ea = pa.effectShare, ea >= eb, pa.effect == pb.effect {
                p.effectShare = Easing.lerp(ea, eb, t)
            }
            return p
        }
        return out
    }
}

/// Client-side prediction of the local player's puck so the stick feels immediate over FaceTime (50–150 ms), and of
/// the bumps it is about to have, so a hit lands on screen the moment the toys touch.
///
/// Every input the phone sends is recorded with its local time. A snapshot shows the host's puck as it was with
/// inputs up to about one round trip ago, so on each snapshot the predictor re-runs `BumperPhysics.move` (the
/// host's own single-puck motion) over the last RTT with the inputs held then, plus any Bonk the host has not
/// processed yet (from the private view's `dashAck`). The others are carried on beside it (`Rival`), and my puck
/// bounces off them with the host's own collision; the next snapshots show what really happened, and the difference
/// is blended out (or snapped, when large).
public struct PuckPredictor {
    struct Sent: Hashable, Sendable {
        var seq: Int
        var time: Double
        var stick: Vec2
    }

    struct Press: Hashable, Sendable {
        var count: Int
        var time: Double
        /// False when the local cooldown said Bonk wasn't ready (the host may still fire it from its buffer).
        var predicted: Bool
    }

    /// Another toy as my phone pictures it right now: the host's newest snapshot of it, carried on with the push its
    /// player seemed to be giving it.
    public struct Rival: Sendable, Equatable {
        public var id: PlayerID
        public var position: Vec2
        public var velocity: Vec2
        /// The stick its player seems to hold.
        public var stick: Vec2
        public var effect: Bumper.PickupKind?
        /// Seconds of its Bonk still to go.
        public var dashing: Double
        /// It comes before me in the host's list (the order the host resolves a bump in).
        public var isFirst: Bool
    }

    /// A bump my prediction ran into: when (local time) and how hard it threw each of us (units/s).
    public struct Bump: Sendable, Equatable {
        public var rival: PlayerID
        public var time: Double
        public var mine: Double
        public var theirs: Double
    }

    /// My puck and the others at one moment of the prediction.
    private struct Motion {
        var position: Vec2
        var velocity: Vec2
        var dashingUntil: Double = -.infinity
        var rivals: [Rival] = []
        var bumps: [Bump] = []
    }

    /// Longest re-simulation window (seconds).
    public static let maxLead: Double = 0.3
    public static let defaultRTT: Double = 0.1
    /// Visual corrections larger than this snap instead of blending (a big hit landed).
    public static let snapDistance: Double = 200
    /// Rate (1/s) at which a visual correction blends out.
    public static let correctionRate: Double = 9
    public static let historySpan: Double = 1.5
    /// Rivals stop where they are pictured this long after the snapshot they came from, on top of the round trip:
    /// nobody knows what they did since.
    public static let rivalMaxAge: Double = 0.2

    private(set) var history: [Sent] = []
    private(set) var presses: [Press] = []
    public private(set) var rtt: Double = PuckPredictor.defaultRTT
    private var rttSamples: [Double] = []
    private var lastAck = 0
    /// Predicted puck (and the others) at `stateTime`.
    private var motion: Motion?
    public private(set) var stateTime: Double = 0
    /// Visual correction still to blend out.
    public private(set) var offset: Vec2 = .zero
    private var lastDecay: Double?
    private var butter: Vec2 = Vec2(1e6, 1e6)
    private var effect: Bumper.PickupKind?
    /// The live pan radius from the latest snapshot (for rim grip).
    private var radius: Double = .infinity
    /// When the rivals' snapshot arrived.
    private var rivalsAt: Double = -.infinity
    /// The round's clock: the latest snapshot's fight step and the local time my prediction starts it at (for the
    /// cold rim). Nil: no cold rim.
    private var fight: (step: Double, at: Double)?

    /// How cold the pan is at the predicted time `t`.
    private func cold(at t: Double) -> Double {
        guard let fight else { return 0 }
        return BumperPhysics.cold(atFightStep: fight.step + (t - fight.at) / Bumper.dt)
    }

    public init() {}

    public var position: Vec2? { motion?.position }
    public var velocity: Vec2 { motion?.velocity ?? .zero }
    public var isActive: Bool { motion != nil }
    /// The others as pictured at `stateTime`.
    public var rivals: [Rival] { motion?.rivals ?? [] }
    /// Bumps of the last moments (`Bump.time`), newest last.
    public var bumps: [Bump] { motion?.bumps ?? [] }

    /// Whether my Bonk is under way at `time`.
    public func isDashing(at time: Double) -> Bool { time < (motion?.dashingUntil ?? -.infinity) }

    public mutating func reset() {
        motion = nil
        offset = .zero
        lastDecay = nil
        presses.removeAll()
    }

    /// An input about to be sent.
    public mutating func record(stick: Vec2, seq: Int, at time: Double) {
        history.append(Sent(seq: seq, time: time, stick: stick))
        history.removeAll { $0.time < time - Self.historySpan }
    }

    /// A Bonk press about to be sent (counter value `count`); `predicted` when the local cooldown says it fires.
    public mutating func recordPress(count: Int, predicted: Bool, at time: Double) {
        presses.append(Press(count: count, time: time, predicted: predicted))
        presses.removeAll { $0.time < time - Self.historySpan }
    }

    /// The host has seen inputs up to `ack`: one round-trip sample when it is new.
    public mutating func acknowledge(_ ack: Int, at time: Double) {
        guard ack > lastAck else {
            if ack < lastAck { lastAck = ack }   // a restarted sequence
            return
        }
        lastAck = ack
        guard let sent = history.first(where: { $0.seq == ack }) else { return }
        rttSamples.append(time - sent.time)
        if rttSamples.count > 12 { rttSamples.removeFirst(rttSamples.count - 12) }
        rtt = min(max(rttSamples.min() ?? Self.defaultRTT, 0.01), Self.maxLead)
    }

    /// The stick held at `time`.
    func stick(at time: Double) -> Vec2 {
        history.last(where: { $0.time <= time })?.stick ?? .zero
    }

    /// Runs the pucks from `t0` to `t1` with the recorded sticks; applies predicted presses in `dashes` on the way.
    private func simulate(_ m: inout Motion, from t0: Double, to t1: Double, dashes: [Press]) {
        var t = t0
        var pending = dashes.sorted { $0.time < $1.time }
        var guardSteps = 0
        while t < t1 - 1e-9, guardSteps < 64 {
            guardSteps += 1
            let h = min(Bumper.dt, t1 - t)
            let s = stick(at: t)
            while let first = pending.first, first.time <= t + h {
                pending.removeFirst()
                let dir = BumperPhysics.dashDirection(stick: s, velocity: m.velocity, heading: m.velocity.angle)
                m.velocity += dir * Bumper.dashBoost
                m.dashingUntil = max(t, first.time) + Double(Bumper.dashSteps) * Bumper.dt
            }
            var c = BumperPhysics.Conditions(onButter: BumperPhysics.isOnButter(m.position, butter: butter),
                                             heavy: effect == .iron, dashing: t < m.dashingUntil, radius: radius,
                                             cold: cold(at: t))
            BumperPhysics.move(position: &m.position, velocity: &m.velocity, stick: s, conditions: c, dt: h)
            if !m.rivals.isEmpty {
                carryRivals(&m, cold: c.cold, dt: h)
                bump(&m, dashing: t < m.dashingUntil, at: t + h)
                c.dashing = false
                BumperPhysics.holdOnColdPan(position: &m.position, velocity: &m.velocity, conditions: c)
            }
            t += h
        }
    }

    private func carryRivals(_ m: inout Motion, cold: Double, dt: Double) {
        for i in m.rivals.indices {
            var r = m.rivals[i]
            let c = BumperPhysics.Conditions(onButter: BumperPhysics.isOnButter(r.position, butter: butter),
                                             heavy: r.effect == .iron, dashing: r.dashing > 0, radius: radius, cold: cold)
            BumperPhysics.move(position: &r.position, velocity: &r.velocity, stick: r.stick, conditions: c, dt: dt)
            r.dashing = max(0, r.dashing - dt)
            m.rivals[i] = r
        }
    }

    /// Every pair that touches, as the host's `BumperSimulation.collide` has it: my puck against the others, and the
    /// others against each other (their bumps are only for the picture; they show with the host's word).
    private func bump(_ m: inout Motion, dashing: Bool, at time: Double) {
        var mine = Rival(id: PlayerID(""), position: m.position, velocity: m.velocity, stick: .zero, effect: effect,
                         dashing: dashing ? 1 : 0, isFirst: false)
        for i in m.rivals.indices {
            var r = m.rivals[i]
            let hit = r.isFirst ? meet(&r, &mine).map { (mine: $0.b, theirs: $0.a, closing: $0.closing) }
                : meet(&mine, &r).map { (mine: $0.a, theirs: $0.b, closing: $0.closing) }
            m.rivals[i] = r
            if let hit, hit.closing >= Bumper.feltHitSpeed {
                m.bumps.append(Bump(rival: r.id, time: time, mine: hit.mine, theirs: hit.theirs))
            }
        }
        for i in m.rivals.indices {
            for j in m.rivals.indices where j > i {
                var a = m.rivals[i], b = m.rivals[j]
                _ = meet(&a, &b)
                m.rivals[i] = a
                m.rivals[j] = b
            }
        }
        m.position = mine.position
        m.velocity = mine.velocity
    }

    /// Separates and bounces two toys that touch; how fast they came together and how hard each was thrown, if they
    /// were still closing.
    private func meet(_ a: inout Rival, _ b: inout Rival) -> (a: Double, b: Double, closing: Double)? {
        // One on its way off the pan is out of it.
        guard a.position.length <= radius, b.position.length <= radius else { return nil }
        let massA = a.effect == .iron ? Bumper.heavyMass : 1, massB = b.effect == .iron ? Bumper.heavyMass : 1
        guard let contact = Collision.resolveCircles(&a.position, radiusA: Bumper.puckRadius, massA: massA,
                                                     &b.position, radiusB: Bumper.puckRadius, massB: massB) else { return nil }
        let closing = (a.velocity - b.velocity).dot(contact.normal)
        guard closing > 0 else { return nil }
        let hit = BumperPhysics.hitImpulses(closing: closing, massA: massA, massB: massB, aDashing: a.dashing > 0,
                                            bDashing: b.dashing > 0, aJelly: a.effect == .jelly, bJelly: b.effect == .jelly)
        a.velocity = (a.velocity - contact.normal * hit.deltaA).clamped(length: Bumper.maxSpeed)
        b.velocity = (b.velocity + contact.normal * hit.deltaB).clamped(length: Bumper.maxSpeed)
        // Just hit: taken to coast.
        a.stick = .zero
        b.stick = .zero
        return (hit.deltaA, hit.deltaB, closing)
    }

    /// A snapshot of my puck arrived at `time`: re-predict from it.
    public mutating func reconcile(position server: Vec2, velocity serverVelocity: Vec2, dashAck: Int, butter: Vec2,
                                   effect: Bumper.PickupKind? = nil, radius: Double = .infinity, fightStep: Int? = nil,
                                   rivals: [Rival] = [], at time: Double) {
        self.butter = butter
        self.effect = effect
        self.radius = radius
        rivalsAt = time
        let start = time - rtt
        fight = fightStep.map { (Double($0), start) }
        var m = Motion(position: server, velocity: serverVelocity, rivals: rivals)
        // Presses the host has not processed yet, fired where they happened (or at the window start if older).
        let unapplied = presses.filter { $0.count > dashAck && $0.predicted }.map { press -> Press in
            var copy = press
            copy.time = max(press.time, start)
            return copy
        }
        // The snapshot may show my Bonk under way already: its time left is counted from the press I remember.
        if let last = presses.last(where: { $0.count <= dashAck && $0.predicted }) {
            m.dashingUntil = last.time + Double(Bumper.dashSteps) * Bumper.dt
        }
        presses.removeAll { $0.count <= dashAck && $0.time < start - 0.5 }
        simulate(&m, from: start, to: time, dashes: unapplied)
        if var old = motion {
            // Bring the old prediction to the same moment, then keep its drawn position for continuity.
            if stateTime < time { simulate(&old, from: stateTime, to: time, dashes: []) }
            let jump = old.position + offset - m.position
            offset = jump.length > Self.snapDistance ? .zero : jump
            // What was bumped before stays bumped: the replay only covers the last round trip.
            m.bumps = old.bumps.filter { b in
                b.time > time - 1 && !m.bumps.contains { $0.rival == b.rival && abs($0.time - b.time) < 0.25 }
            } + m.bumps
        } else {
            offset = .zero
        }
        motion = m
        stateTime = time
        // A press made after the snapshot's window is already in flight: it stays in `presses` for the next one.
    }

    /// A local Bonk the player just pressed: show it at once (if predicted).
    public mutating func applyPress(at time: Double) {
        guard var m = motion else { return }
        if stateTime < time { simulate(&m, from: stateTime, to: time, dashes: []) }
        let dir = BumperPhysics.dashDirection(stick: stick(at: time), velocity: m.velocity, heading: m.velocity.angle)
        m.velocity += dir * Bumper.dashBoost
        m.dashingUntil = time + Double(Bumper.dashSteps) * Bumper.dt
        motion = m
        stateTime = max(stateTime, time)
    }

    /// Moves the prediction forward to `time` and returns where to draw my puck.
    public mutating func render(at time: Double) -> Vec2? {
        guard var m = motion else { return nil }
        if time > stateTime {
            if time - rivalsAt > Self.rivalMaxAge {
                for i in m.rivals.indices {
                    m.rivals[i].velocity = .zero
                    m.rivals[i].stick = .zero
                }
            }
            simulate(&m, from: stateTime, to: time, dashes: [])
            motion = m
            stateTime = time
        }
        let dt = min(max(time - (lastDecay ?? time), 0), 0.1)
        lastDecay = time
        offset *= exp(-Self.correctionRate * dt)
        // Frames are drawn at evenly paced times (`RenderClock`), which can sit a hair before the last snapshot came.
        let early = max(min(time - stateTime, 0), -RenderClock.snapError)
        return m.position + m.velocity * early + offset
    }
}

/// What to draw this frame.
public struct BumperFrame {
    /// Snapshot to draw: my puck predicted at "now", the others near it on the same timeline (so a hit lands when we
    /// touch), and everyone else interpolated a little behind.
    public var view: Bumper.PublicView
    /// The newest snapshot (HUD numbers that should never lag).
    public var latest: Bumper.PublicView
    /// Bonk recharge still to go: 1 just used … 0 ready.
    public var cooldown: Double
    /// The latest hit to show on each puck. A new `serial` is a new hit.
    public var hits: [PlayerID: Hit] = [:]

    public struct Hit: Sendable, Equatable {
        public var serial: Int
        /// How hard it threw the puck (units/s).
        public var speed: Double
    }
}

/// Everything the arena screen keeps between frames: snapshot buffer, my puck's prediction, input sending and
/// the Bonk cooldown. A plain class (not observable) so the 3D scene can read it from
/// RealityKit's update event every frame without triggering SwiftUI updates. Feed it with one clock for receiving, sending and drawing.
public final class BumperClient {
    /// How far behind "now" a phone draws the others, at least: 100 ms covers FaceTime jitter, and the buffer draws
    /// further behind (adaptive, up to 0.3 s) on a link that delivers in bursts.
    public static let networkDelay = 0.1
    /// On the host's own phone the snapshots come straight from its own steps: one step plus a display frame of slack
    /// is enough, up to 80 ms while steps come late (as in Table Kickabout, `FootballClient.hostDelay`).
    public static let hostDelay = Bumper.dt + 0.017
    /// The host's own phone sends a moving stick no more often than this: a little under a step, because the controls'
    /// own loop runs at one.
    static let hostThrottle = Bumper.dt * 0.9
    /// A rival this close to my puck is drawn where my prediction has it, on my own puck's timeline; further away than
    /// `farRival` it is drawn from the snapshots; between, part of the way.
    public static let nearRival = 130.0
    public static let farRival = 260.0
    /// About how long (seconds) a drawn rival takes to move from one to the other, or to a corrected picture.
    static let leadTime = 0.06

    public let me: PlayerID
    /// True on the phone that runs the match.
    public let isHost: Bool
    public private(set) var buffer = SnapshotBuffer<Bumper.PublicView>(capacity: 32, delay: BumperClient.networkDelay,
                                                                        tickInterval: Bumper.dt, adaptive: .standard)
    public private(set) var predictor = PuckPredictor()
    public private(set) var sender = BumperInputSender()
    /// Local time when Bonk is ready again.
    public private(set) var cooldownEnd: Double = 0
    /// Ignore the host's "ready" until this time after a local press (its snapshot may predate the press).
    private var trustLocalCooldownUntil: Double = 0
    private var latestStick: Vec2 = .zero

    private var renderClock = RenderClock()
    /// When the latest snapshot came, and the longest wait between two of late (which ended at `gapAt`).
    private var latestArrival = 0.0
    private var arrivalGap = 0.0
    private var gapAt = 0.0

    /// One rival's drawing between the snapshots and my prediction.
    private struct Lead {
        /// Drawn position minus the interpolated snapshots' position.
        var shift = Vec2.zero
        var speed = Vec2.zero
        /// 1 on my timeline, 0 on the snapshots'.
        var weight = 0.0
        /// The snapshots showed it hit on the last frame.
        var wasHit = false
        /// The last time it was drawn on my timeline rather than theirs.
        var ledAt = -Double.infinity
    }
    private var leads: [PlayerID: Lead] = [:]
    private var lastLeadTime: Double?
    /// The last hit shown on each puck: when, how hard, and whether it is my prediction's, still without the host's word.
    private struct ShownHit {
        var hit: BumperFrame.Hit
        var time: Double
        var awaitsHost: Bool
    }
    private var shownHits: [PlayerID: ShownHit] = [:]
    /// How hard the latest snapshot's hits threw each puck, from its change of speed.
    private var hitSpeeds: [PlayerID: Double] = [:]
    /// How far along each fall was when it was first drawn.
    private var fallStarts: [PlayerID: Double] = [:]

    public init(me: PlayerID, isHost: Bool = false) {
        self.me = me
        self.isHost = isHost
        if isHost {
            buffer.delay = Self.hostDelay
            buffer.adaptive = .hostPhone
            sender.throttle = Self.hostThrottle
        }
    }

    public static var cooldownSeconds: Double { Double(Bumper.dashCooldownSteps) * Bumper.dt }

    /// Both views of one host update arrived (private first: its ack and dash ack describe the same moment).
    public func receive(_ view: Bumper.PublicView, _ priv: Bumper.PrivateView, at time: Double) {
        if let latest = buffer.latest, view.tick < latest.tick - 300 {
            buffer.removeAll()   // a new match restarted the step counter
            predictor.reset()
        }
        predictor.acknowledge(priv.ack, at: time)
        if time >= trustLocalCooldownUntil || priv.cooldown > 0 {
            cooldownEnd = time + priv.cooldown
        }
        let previous = buffer.latest
        guard buffer.insert(view, tick: view.tick, receivedAt: time) else { return }
        // The longest wait of the last moments: after a stall the held-up snapshots come in a burst.
        let gap = min(time - latestArrival, 0.5)
        if gap >= arrivalGap || time - gapAt > 0.3 { (arrivalGap, gapAt) = (gap, time) }
        latestArrival = time
        for puck in view.pucks where puck.isActive { fallStarts[puck.id] = nil }
        for puck in view.pucks where puck.hit == true {
            guard let before = previous?.snapshot.puck(puck.id) else { continue }
            let thrown = (puck.velocity - before.velocity).length
            if before.hit != true || thrown > hitSpeeds[puck.id] ?? 0 { hitSpeeds[puck.id] = thrown }
            // Mine, and those drawn on my timeline, show at once: unless my prediction has shown this one already.
            if before.hit != true, puck.isActive, puck.id == me || (leads[puck.id]?.weight ?? 0) > 0.5 {
                hostHit(puck.id, speed: thrown, at: time)
            }
        }
        if view.phase == .fight, let mine = view.puck(me), mine.isActive {
            predictor.reconcile(position: mine.position, velocity: mine.velocity, dashAck: priv.dashAck,
                                butter: view.butter, effect: mine.effect, radius: view.radius,
                                fightStep: view.fightStep,
                                rivals: rivals(in: view, after: previous?.snapshot, steps: view.tick - (previous?.tick ?? 0)),
                                at: time)
        } else {
            predictor.reset()
        }
    }

    /// The others still in play, each with the stick its player seems to hold: what, on top of the grip, would have
    /// changed its speed the way the last two snapshots show. A toy that was just hit is taken to coast.
    private func rivals(in view: Bumper.PublicView, after before: Bumper.PublicView?, steps: Int) -> [PuckPredictor.Rival] {
        let mine = view.pucks.firstIndex { $0.id == me } ?? 0
        return view.pucks.enumerated().compactMap { i, p in
            guard i != mine, p.isActive else { return nil }
            var stick = Vec2.zero
            if let old = before?.puck(p.id), old.isActive, (1...4).contains(steps), p.hit != true, !p.isDashing, !old.isDashing {
                let push = Bumper.accel * (p.effect == .iron ? Bumper.heavyControl : 1)
                let change = (p.velocity - old.velocity) / (Double(steps) * Bumper.dt)
                stick = ((change + p.velocity * Bumper.friction) / push).clamped(length: 1)
            }
            return PuckPredictor.Rival(id: p.id, position: p.position, velocity: p.velocity, stick: stick, effect: p.effect,
                                       dashing: p.isDashing ? Double(Bumper.dashSteps) * Bumper.dt / 2 : 0, isFirst: i < mine)
        }
    }

    /// The action to send for the stick held at `time`, or `nil` when nothing needs sending yet. Call it on every
    /// stick change and from a ~30 Hz loop.
    public func input(stick: Vec2, at time: Double) -> Bumper.Action? {
        latestStick = BumperInputSender.wireStick(stick)
        guard let action = sender.action(stick: stick, dash: false, at: time) else { return nil }
        predictor.record(stick: latestStick, seq: sender.seq, at: time)
        return action
    }

    /// A Bonk press: always returns the action to send now.
    public func dash(stick: Vec2, at time: Double) -> Bumper.Action {
        latestStick = BumperInputSender.wireStick(stick)
        let ready = isReady(at: time)
        let action = sender.action(stick: stick, dash: true, at: time)!
        predictor.record(stick: latestStick, seq: sender.seq, at: time)
        predictor.recordPress(count: sender.dashCount, predicted: ready && predictor.isActive, at: time)
        if ready, let latest = buffer.latestSnapshot, latest.phase == .fight {
            predictor.applyPress(at: time)
            cooldownEnd = time + Self.cooldownSeconds
            trustLocalCooldownUntil = time + predictor.rtt + 0.15
        }
        return action
    }

    /// True when Bonk looks ready at `time` (the host buffers a press made just before it is).
    public func isReady(at time: Double) -> Bool {
        cooldownEnd - time <= Double(Bumper.dashBufferSteps) * Bumper.dt * 0.5
    }

    /// Bonk recharge still to go at `time`: 1 just used … 0 ready.
    public func cooldownFraction(at time: Double) -> Double {
        min(max((cooldownEnd - time) / Self.cooldownSeconds, 0), 1)
    }

    /// The time to draw a frame at, evenly paced (`RenderClock`): `wall` is the clock read while drawing, `frameDelta`
    /// the display's interval since the last frame. Pass it to `frame(at:)`.
    public func renderTime(wall: Double, frameDelta: Double?) -> Double {
        renderClock.time(wall: wall, frameDelta: frameDelta)
    }

    /// The frame to draw at local time `time`.
    public func frame(at time: Double) -> BumperFrame? {
        guard let latest = buffer.latestSnapshot else { return nil }
        var view = buffer.sample(renderTime: time, interpolate: BumperInterpolation.interpolate) ?? latest
        view.phase = latest.phase
        view.roundWinner = latest.roundWinner
        view.matchDecided = latest.matchDecided
        if let i = view.pucks.firstIndex(where: { $0.id == me }) {
            let predicted: Bool
            if predictor.isActive, latest.phase == .fight, let p = predictor.render(at: time) {
                view.pucks[i].x = p.x
                view.pucks[i].y = p.y
                view.pucks[i].vx = predictor.velocity.x
                view.pucks[i].vy = predictor.velocity.y
                if latestStick.length > BumperPhysics.steerThreshold { view.pucks[i].heading = latestStick.angle }
                view.pucks[i].dashing = predictor.isDashing(at: time) ? true : nil
                predicted = true
            } else {
                if let mine = latest.puck(me) {
                    view.pucks[i] = falling(mine, at: time) ?? mine   // no prediction: the freshest snapshot, never the delayed one
                }
                predicted = false
            }
            let drawn = blendHandoff(view.pucks[i].position, predicted: predicted, at: time)
            view.pucks[i].x = drawn.x
            view.pucks[i].y = drawn.y
        } else {
            lastDrawnMine = nil
        }
        showPredictedBumps()
        leadRivals(&view, latest: latest, at: time)
        return BumperFrame(view: view, latest: latest, cooldown: cooldownFraction(at: time), hits: shownHits.mapValues(\.hit))
    }

    // MARK: Hits

    /// The host's word of a predicted hit comes within a round trip and this long (seconds).
    static let hostWord = 0.15

    private func show(_ id: PlayerID, speed: Double, at time: Double, awaitsHost: Bool) {
        let serial = (shownHits[id]?.hit.serial ?? 0) + 1
        shownHits[id] = ShownHit(hit: .init(serial: serial, speed: speed), time: time, awaitsHost: awaitsHost)
    }

    /// The host says `id` was hit. Shown now, unless my prediction ran into it first.
    private func hostHit(_ id: PlayerID, speed: Double, at time: Double) {
        if let last = shownHits[id], last.awaitsHost, time - last.time < predictor.rtt + Self.hostWord + arrivalGap {
            shownHits[id]?.awaitsHost = false
        } else {
            show(id, speed: speed, at: time, awaitsHost: false)
        }
    }

    /// Shows the bumps my prediction ran into, each once: a snapshot's replay runs into the same one again, a little
    /// earlier or later.
    private func showPredictedBumps() {
        for bump in predictor.bumps {
            for (id, speed) in [(me, bump.mine), (bump.rival, bump.theirs)] {
                if let last = shownHits[id], bump.time < last.time + 0.12 { continue }
                show(id, speed: speed, at: bump.time, awaitsHost: true)
            }
        }
    }

    /// A puck the newest snapshot shows on its way off the pan, as it is by now on my timeline: carried on over the
    /// edge the way the host carries it. Nil when it isn't falling.
    private func falling(_ puck: Bumper.PuckView, at time: Double) -> Bumper.PuckView? {
        guard puck.status == .falling else { return nil }
        let steps = max(time - latestArrival + predictor.rtt, 0) / Bumper.dt
        var p = puck
        // The host's own fall: each step a slide of `velocity * dt`, then a tenth of the speed gone.
        let slid = puck.position + puck.velocity * (Bumper.dt * (1 - pow(0.9, steps)) / 0.1)
        p.x = slid.x
        p.y = slid.y
        let fall = (puck.fall ?? 0) + steps / Double(Bumper.fallSteps)
        // On a call the host's word comes when the fall is under way: it starts from the edge all the same, a little
        // faster, and lands when the host's does.
        let start = fallStarts[puck.id] ?? min(fall, 0.6)
        fallStarts[puck.id] = start
        p.fall = min(max((fall - start) / (1 - start), 0), 1)
        if fall >= 1 { p.status = .out }
        return p
    }

    /// `puck` as it is by now, when the newest snapshot has it on its way off the pan or gone.
    private func fallen(_ puck: Bumper.PuckView?, at time: Double) -> Bumper.PuckView? {
        guard let puck else { return nil }
        return puck.status == .out ? puck : falling(puck, at: time)
    }

    /// Draws the rivals near my puck where my prediction has them, so that what I see touch is what bumps. They ease
    /// over from the snapshots' timeline as we get closer, and back.
    private func leadRivals(_ view: inout Bumper.PublicView, latest: Bumper.PublicView, at time: Double) {
        let dt = min(max(time - (lastLeadTime ?? time), 0), 0.1)
        lastLeadTime = time
        let mine = predictor.position
        for i in view.pucks.indices where view.pucks[i].id != me {
            view.pucks[i] = led(view.pucks[i], in: view.phase, now: latest.puck(view.pucks[i].id), near: mine, dt: dt, at: time)
        }
    }

    /// One rival to draw: `puck` is the snapshots' (a little behind), `now` the newest one's.
    private func led(_ puck: Bumper.PuckView, in phase: Bumper.Phase, now: Bumper.PuckView?, near mine: Vec2?, dt: Double,
                     at time: Double) -> Bumper.PuckView {
        var drawn = puck
        var lead = leads[puck.id] ?? Lead()
        if now == nil, lead.weight > 0.5 { drawn.status = .out }   // left the match: gone, not back on the pan
        if phase == .countdown {
            (lead.shift, lead.speed, lead.weight) = (.zero, .zero, 0)   // a new round's line-up: nothing to ease
        } else {
            var goal = Vec2.zero, weight = 0.0
            if now == nil {
                // Left the match: stays gone (below) until the snapshots' timeline has caught up.
                (goal, weight) = (lead.shift, lead.weight)
            } else if let fallen = fallen(now, at: time) {
                // Knocked off near me, it goes over the edge on my timeline too, however the round went on: back on
                // the snapshots' it would slide back onto the pan first.
                weight = lead.weight
                goal = lead.shift
                if fallen.status == .falling { goal = (fallen.position - puck.position) * weight }
                if weight > 0.5 {
                    drawn.status = fallen.status
                    drawn.fall = fallen.fall
                }
            } else if let mine, let rival = predictor.rivals.first(where: { $0.id == puck.id }) {
                let away = rival.position.distance(to: mine)
                weight = min(max((Self.farRival - away) / (Self.farRival - Self.nearRival), 0), 1)
                goal = (rival.position - puck.position) * weight
            }
            lead.shift = SmoothFollow.smoothDamp(current: lead.shift, target: goal, velocity: &lead.speed,
                                                 smoothTime: Self.leadTime, dt: dt)
            lead.weight += (weight - lead.weight) * (1 - exp(-dt / Self.leadTime))
        }
        drawn.x += lead.shift.x
        drawn.y += lead.shift.y
        // Drawn with the snapshots, it shows its hits with them: but none twice when it has just come over.
        let hit = puck.hit == true && puck.isActive
        if lead.weight > 0.5 { lead.ledAt = time }
        if hit, !lead.wasHit, lead.weight <= 0.5,
           time - lead.ledAt > 0.5 || time - (shownHits[puck.id]?.time ?? -.infinity) > 0.5 {
            show(puck.id, speed: hitSpeeds[puck.id] ?? 0, at: time, awaitsHost: false)
        }
        lead.wasHit = hit
        leads[puck.id] = lead
        return drawn
    }

    // MARK: Handoff between prediction and snapshots

    /// Where my puck was drawn last frame, and whether it came from the prediction.
    private var lastDrawnMine: Vec2?
    private var lastDrawnPredicted = false
    private var lastDrawTime: Double?
    /// The jump still to blend out after my puck switched between the prediction and the snapshots (the
    /// prediction runs about one round trip ahead, so a knockout or the round's end would otherwise pop it back).
    public private(set) var handoffOffset: Vec2 = .zero

    /// Blends my puck across a switch of source: keeps the drawn position continuous and lets the difference
    /// fade at the predictor's correction rate. Jumps larger than a snap (a new round's line-up) are not blended.
    private func blendHandoff(_ position: Vec2, predicted: Bool, at time: Double) -> Vec2 {
        let dt = min(max(time - (lastDrawTime ?? time), 0), 0.1)
        lastDrawTime = time
        handoffOffset *= exp(-PuckPredictor.correctionRate * dt)
        if let last = lastDrawnMine, predicted != lastDrawnPredicted {
            let jump = last - position
            handoffOffset = jump.length > PuckPredictor.snapDistance ? .zero : jump
        }
        if handoffOffset.length > PuckPredictor.snapDistance { handoffOffset = .zero }
        let drawn = position + handoffOffset
        lastDrawnMine = drawn
        lastDrawnPredicted = predicted
        return drawn
    }
}
