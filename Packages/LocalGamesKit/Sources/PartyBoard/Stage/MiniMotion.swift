import Foundation
import GameCore
import RealtimeKit

/// One moment of a minigame in an arena, as the scene draws it: people, things and how much floor is left, in the
/// host's units (the arena is 200 across, centred on 0).
public struct MiniFrame: Equatable, Sendable {
    public struct Body: Equatable, Sendable {
        public var id: PlayerID
        public var p: Vec2
        /// Out of the game (fallen off, no hearts left).
        public var out = false
        /// Just been hit: blinks.
        public var hit = false
        /// Dashing (Bumper Pan), in the air (Cake Climb), on a pepper (Lap Dash) or kicking (Kick-Off).
        public var dashing = false
        /// Tumbling: their legs aren't theirs for a moment.
        public var down = false
        /// The Cake Climb and Lap Dash: first, second and so on at the top or home; 0 until then.
        public var place = 0
        /// Crumbs, hearts, the lap they are on or their share of the biscuit.
        public var count: Int?
    }

    public struct Thing: Equatable, Sendable {
        public var id: Int
        public var p: Vec2
        public var gold = false
        /// How much of its way through the air it has come (Icing Splat), and where it comes down.
        public var part = 0.0
        public var to: Vec2?
        /// Whose colour it is, 1 and up.
        public var side = 0
    }

    public var bodies: [Body] = []
    public var things: [Thing] = []
    /// Bumper Pan: the floor left.
    public var radius = 100.0
    /// Icing Splat: a digit for each patch.
    public var patches = ""
    /// Kick-Off: they are cheering a goal, and nobody's thumb counts.
    public var isStopped = false
    /// Rolling Pin: who is on it.
    public var rider: PlayerID?

    public init(bodies: [Body] = [], things: [Thing] = [], radius: Double = 100, patches: String = "") {
        self.bodies = bodies
        self.things = things
        self.radius = radius
        self.patches = patches
    }

    /// Nil for a minigame with nobody running about (Noodle Tug).
    public init?(_ view: MiniView) {
        func at(_ x: Int, _ y: Int) -> Vec2 { Vec2(Double(x) / 10, Double(y) / 10) }
        switch view {
        case let .crumbGrab(v):
            self.init(bodies: v.bodies.map { Body(id: $0.id, p: at($0.x, $0.y), hit: $0.hit, count: $0.points) },
                      things: v.crumbs.map { Thing(id: $0.id, p: at($0.x, $0.y), gold: $0.gold) })
        case let .plateShove(v):
            self.init(bodies: v.bodies.map { Body(id: $0.id, p: at($0.x, $0.y), out: $0.out, hit: $0.safe, dashing: $0.dashing, count: $0.lives) },
                      radius: Double(v.radius) / 10)
        case let .peaDodge(v):
            self.init(bodies: v.bodies.map { Body(id: $0.id, p: at($0.x, $0.y), out: $0.lives <= 0, hit: $0.safe, count: $0.lives) },
                      things: v.peas.map { Thing(id: $0.id, p: at($0.x, $0.y)) })
        case let .cakeClimb(v):
            self.init(bodies: v.bodies.map { Body(id: $0.id, p: at($0.x, $0.y), hit: $0.safe && !$0.down, dashing: $0.hop, down: $0.down, place: $0.place) },
                      things: v.cherries.map { Thing(id: $0.id, p: at($0.x, $0.y)) })
        case let .lapDash(v):
            func pairs(_ list: [Int], from id: Int, gold: Bool) -> [Thing] {
                stride(from: 0, to: list.count - 1, by: 2).map { Thing(id: id + $0 / 2, p: at(list[$0], list[$0 + 1]), gold: gold) }
            }
            self.init(bodies: v.bodies.map { Body(id: $0.id, p: at($0.x, $0.y), dashing: $0.boost, down: $0.spin, place: $0.place, count: $0.lap) },
                      things: pairs(v.butter, from: 1, gold: false) + pairs(v.peppers, from: 100, gold: true))
        case let .icingSplat(v):
            self.init(bodies: v.bodies.map { Body(id: $0.id, p: at($0.x, $0.y), down: $0.slip, count: v.share(of: $0.side)) },
                      things: v.dollops.map { Thing(id: $0.id, p: at($0.x, $0.y), part: Double($0.part) / 100, to: at($0.toX, $0.toY), side: $0.side) },
                      patches: v.patches)
        case let .kickOff(v):
            self.init(bodies: v.bodies.map { Body(id: $0.id, p: at($0.x, $0.y), dashing: $0.kick) },
                      things: v.ball.count == 2 ? [Thing(id: 0, p: at(v.ball[0], v.ball[1]))] : [])
            isStopped = v.goal != nil
        case let .rollingPin(v):
            let pin = at(v.x, v.y)
            self.init(bodies: v.bodies.map { Body(id: $0.id, p: at($0.x, $0.y), out: $0.hearts <= 0, hit: $0.safe && !$0.down, dashing: $0.hop, down: $0.down, count: $0.hearts) }
                        + (v.solo.map { [Body(id: $0, p: pin, dashing: v.move != .lying)] } ?? []),
                      things: [Thing(id: 0, p: pin, gold: v.move == .shivering)])
            rider = v.solo
        case .noodleTug: return nil
        }
    }

    public func body(_ id: PlayerID) -> Body? { bodies.first { $0.id == id } }

    /// Between two moments: everything the later one has, gliding from where it was.
    static func between(_ a: MiniFrame, _ b: MiniFrame, _ t: Double) -> MiniFrame {
        var out = b
        for i in out.bodies.indices {
            // Nobody glides in from where they went over the edge.
            if let from = a.body(out.bodies[i].id), from.out == out.bodies[i].out, from.place == out.bodies[i].place { out.bodies[i].p = from.p.lerp(to: out.bodies[i].p, t) }
        }
        for i in out.things.indices {
            if let from = a.things.first(where: { $0.id == out.things[i].id }) {
                out.things[i].p = from.p.lerp(to: out.things[i].p, t)
                out.things[i].part = from.part + (out.things[i].part - from.part) * t
            }
        }
        out.radius = a.radius + (b.radius - a.radius) * t
        return out
    }
}

/// Turns a minigame's 20 snapshots a second into smooth motion: everyone else a tenth of a second in the past, gliding
/// from snapshot to snapshot, and my own character right under my thumb, run here by the host's own rules and eased
/// back wherever the host disagrees.
public struct MiniMotion: Sendable {
    /// How my character runs, by the game's own numbers.
    struct Legs: Sendable {
        var maxSpeed: Double, accel: Double, drag = 0.0
        /// Keeps me on the floor, out of what is in the way.
        var hold: @Sendable (inout Mover) -> Void = { _ in }
        /// While the host has me on a pepper.
        var boost: (maxSpeed: Double, accel: Double)?
        /// The button: how often it works, how long it shows on me, and whether it throws me forward.
        var cooldown = PlateShove.dashCooldown, burst = PlateShove.dashHeavy, lunges = false

        static func box(_ x: Double, _ y: Double) -> @Sendable (inout Mover) -> Void {
            { m in m.p = Vec2(min(max(m.p.x, -x), x), min(max(m.p.y, -y), y)) }
        }
    }

    private(set) var legs: Legs?
    /// The other side's, for whoever everyone plays against.
    private var soloLegs: Legs?
    /// I am that one: my "body" is the pin, which only goes side to side under my thumb and rolls when the host says.
    public var isSolo = false {
        didSet { if isSolo, let own = soloLegs { (legs, soloLegs) = (own, nil) } }
    }
    /// I have just sent the pin off: it stays put until the host has it going.
    private var stillUntil = -10.0
    private var buffer = SnapshotBuffer<MiniFrame>(capacity: 24, delay: 0.1, tickInterval: 1 / PartyBoard.ticksPerSecond, adaptive: .standard)
    private var mine: Mover?
    /// Where my character has been drawn lately, oldest first.
    private var trail: [Vec2] = []
    private var dashed = -10.0
    private var isDown = false, wasStopped = false
    /// The one thing everyone goes by, Kick-Off's tomato or the rolling pin: drawn where it is now like I am, not where it was.
    /// How far it can go in a second, and where it was last drawn.
    private var chase: Double?
    private var ball: Vec2?

    public init(_ kind: MinigameKind) {
        switch kind {
        case .crumbGrab: legs = Legs(maxSpeed: CrumbGrab.maxSpeed, accel: CrumbGrab.accel, hold: { $0.p = $0.p.clamped(length: CrumbGrab.plateRadius - CrumbGrab.bodyRadius) })
        case .peaDodge: legs = Legs(maxSpeed: PeaDodge.maxSpeed, accel: PeaDodge.accel, hold: Legs.box(PeaDodge.half - PeaDodge.bodyRadius, PeaDodge.half - PeaDodge.bodyRadius))
        case .plateShove: legs = Legs(maxSpeed: PlateShove.maxSpeed, accel: PlateShove.accel, drag: 0.6, lunges: true)
        case .cakeClimb:
            legs = Legs(maxSpeed: CakeClimb.maxSpeed, accel: CakeClimb.accel, hold: CakeClimb.hold, cooldown: CakeClimb.hopCooldown, burst: CakeClimb.hopSeconds)
        case .lapDash:
            legs = Legs(maxSpeed: LapDash.maxSpeed, accel: LapDash.accel, hold: LapDash.hold, boost: (LapDash.boostSpeed, LapDash.accel * 1.8))
        case .icingSplat:
            legs = Legs(maxSpeed: IcingSplat.maxSpeed, accel: IcingSplat.accel, hold: Legs.box(IcingSplat.half - IcingSplat.bodyRadius, IcingSplat.half - IcingSplat.bodyRadius),
                        cooldown: IcingSplat.throwCooldown, burst: 0.3)
        case .kickOff:
            legs = Legs(maxSpeed: KickOff.maxSpeed, accel: KickOff.accel, hold: { KickOff.hold(&$0, radius: KickOff.bodyRadius, bounce: 0) },
                        cooldown: KickOff.cooldown, burst: 0.3)
            chase = KickOff.power
        case .rollingPin:
            legs = Legs(maxSpeed: RollingPin.maxSpeed, accel: RollingPin.accel, hold: RollingPin.holdRunner, cooldown: RollingPin.hopCooldown, burst: RollingPin.hopSeconds)
            soloLegs = Legs(maxSpeed: RollingPin.slideSpeed, accel: RollingPin.slideAccel, hold: RollingPin.holdPin, cooldown: 0.3, burst: 0)
            chase = RollingPin.rollSpeed * (1 + RollingPin.hurry)
        case .noodleTug: legs = nil
        }
    }

    public mutating func insert(_ frame: MiniFrame, tick: Int, at time: Double) {
        buffer.insert(frame, tick: tick, receivedAt: time)
    }

    /// Bumper Pan's Dash, the Cake Climb's Hop, Icing Splat's Splat and Kick-Off's Kick, felt at once; the host decides what it hits. False while it is still
    /// recovering.
    public mutating func dash(stick: Vec2, at time: Double) -> Bool {
        guard let legs, time - dashed >= legs.cooldown, let m = mine, !isDown, !wasStopped else { return false }
        dashed = time
        if isSolo { stillUntil = time + 0.5 }
        if legs.lunges { mine?.v = PlateShove.dashed(m.v, stick: stick, at: m.p) }
        return true
    }

    /// Everything as it should be drawn at `time`, my own character led by `stick`.
    public mutating func frame(at time: Double, dt: Double, me: PlayerID?, stick: Vec2) -> MiniFrame? {
        guard var frame = buffer.sample(renderTime: time, interpolate: MiniFrame.between) else { return nil }
        guard let me, let legs, let latest = buffer.latestSnapshot?.body(me),
              let k = frame.bodies.firstIndex(where: { $0.id == me }) else {
            mine = nil
            return frame
        }
        // Mine is drawn as it is now, not a tenth of a second ago.
        frame.bodies[k].out = latest.out
        frame.bodies[k].place = latest.place
        frame.bodies[k].down = latest.down
        isDown = latest.down
        if let chase, !isSolo {
            drawBall(&frame, top: chase, dt: dt)
            if let rider = frame.rider, let p = ball {
                // Its warning, whoever is on it, and who hops it or doesn't go with it.
                if let now = buffer.latestSnapshot?.things.first, !frame.things.isEmpty { frame.things[0].gold = now.gold }
                for i in frame.bodies.indices {
                    let id = frame.bodies[i].id
                    if id == rider { frame.bodies[i].p = p }
                    guard let now = buffer.latestSnapshot?.body(id) else { continue }
                    (frame.bodies[i].down, frame.bodies[i].dashing) = (now.down, now.dashing)
                }
            }
        }
        let isStopped = buffer.latestSnapshot?.isStopped ?? false
        if wasStopped, !isStopped {
            // Everyone has lined up again.
            mine = nil
            trail = []
        }
        wasStopped = isStopped
        guard !latest.out, latest.place == 0 else {
            mine = nil
            trail = []
            return frame
        }
        var m = mine ?? Mover(p: latest.p)
        if latest.down || isStopped {
            // Knocked down, or a goal: I go where the host has me going, whatever my thumb says.
            m.v = velocity(of: me)
            m.p += m.v * dt
        } else {
            m.stick = isSolo ? Vec2(stick.clamped(length: 1).x, 0) : stick.clamped(length: 1)
            let pace = (latest.dashing ? legs.boost : nil) ?? (legs.maxSpeed, legs.accel)
            m.steer(dt: dt, maxSpeed: pace.maxSpeed, accel: pace.accel)
        }
        m.v *= max(0, 1 - legs.drag * dt)
        if isSolo {
            if time < stillUntil { (m.p, m.v) = (mine?.p ?? m.p, .zero) }
            m.p.y = frame.bodies[k].p.y
            if latest.dashing {
                m.p.x = latest.p.x
                m.v = .zero
            }
        }
        legs.hold(&m)
        // The host is a little behind. Where it has me is fine as long as it is somewhere I have just been; anything else
        // (a bump, a knock) is news, and I ease over to it.
        var near = m.p
        for p in trail where p.distanceSquared(to: latest.p) < near.distanceSquared(to: latest.p) { near = p }
        let off: Vec2 = isSolo ? Vec2(latest.p.x - near.x, 0) : latest.p - near
        if off.length > 40 {
            m.p = latest.p
            m.v = Vec2(0, 0)
            trail = []
        } else if off.length > 0.6 {
            let ease = 1 - exp(-(off.length > 8 ? 14 : 7) * dt)
            m.p += off * ease
            // The trail moves with me, so the same news isn't told twice.
            for i in trail.indices { trail[i] += off * ease }
            if off.length > 5 { m.v += (velocity(of: me).clamped(length: legs.maxSpeed * 1.4) - m.v) * ease }
        }
        trail.append(m.p)
        if trail.count > 24 { trail.removeFirst(trail.count - 24) }
        mine = m
        frame.bodies[k].p = m.p
        frame.bodies[k].hit = latest.hit
        frame.bodies[k].dashing = latest.dashing || legs.boost == nil && time - dashed < legs.burst && !latest.down
        frame.bodies[k].count = latest.count
        // The pin goes where whoever is on it goes.
        if isSolo, !frame.things.isEmpty { frame.things[0].p = m.p }
        return frame
    }

    /// Carries the tomato or the pin on from the tenth-of-a-second-old moment the others are drawn at to now, easing over its bounces.
    private mutating func drawBall(_ frame: inout MiniFrame, top: Double, dt: Double) {
        let last = buffer.entries.suffix(2)
        guard let i = frame.things.indices.first, last.count == 2, let a = last.first, let b = last.last, b.tick > a.tick,
              let from = a.snapshot.things.first?.p, let to = b.snapshot.things.first?.p else { return ball = nil }
        let v = (to - from) / (Double(b.tick - a.tick) / PartyBoard.ticksPerSecond)
        // Back on the spot after a goal: straight there.
        guard v.length < top * 1.5 else { return ball = to }
        let goal = to + v * 0.03, was = ball ?? goal
        ball = was.distance(to: goal) > 60 ? goal : was + v * dt + (goal - was - v * dt) * (1 - exp(-16 * dt))
        if let ball { frame.things[i].p = ball }
    }

    /// How fast the host's last two snapshots have someone going.
    private func velocity(of id: PlayerID) -> Vec2 {
        let last = buffer.entries.suffix(2)
        guard last.count == 2, let a = last.first, let b = last.last, b.tick > a.tick, let from = a.snapshot.body(id),
              let to = b.snapshot.body(id) else { return Vec2(0, 0) }
        let seconds = Double(b.tick - a.tick) / PartyBoard.ticksPerSecond
        return (to.p - from.p) / seconds
    }
}
