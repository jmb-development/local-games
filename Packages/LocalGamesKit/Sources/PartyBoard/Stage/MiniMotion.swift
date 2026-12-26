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
        /// Dashing (Bumper Pan) or in the air (Cake Climb).
        public var dashing = false
        /// Tumbling: their legs aren't theirs for a moment.
        public var down = false
        /// The Cake Climb: first, second and so on at the top; 0 while climbing.
        public var place = 0
        /// Crumbs or hearts.
        public var count: Int?
    }

    public struct Thing: Equatable, Sendable {
        public var id: Int
        public var p: Vec2
        public var gold = false
    }

    public var bodies: [Body] = []
    public var things: [Thing] = []
    /// Bumper Pan: the floor left.
    public var radius = 100.0

    public init(bodies: [Body] = [], things: [Thing] = [], radius: Double = 100) {
        self.bodies = bodies
        self.things = things
        self.radius = radius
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
            if let from = a.things.first(where: { $0.id == out.things[i].id }) { out.things[i].p = from.p.lerp(to: out.things[i].p, t) }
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
        /// How far from the middle the floor holds me: a circle, or a box.
        var limit: Double?, box: Vec2?
        /// The cake: candles in the way, and no edge at the top.
        var isCake = false
        /// The button's burst or hop: how often, and how long it lasts.
        var cooldown = PlateShove.dashCooldown, burst = PlateShove.dashHeavy
    }

    let legs: Legs?
    private var buffer = SnapshotBuffer<MiniFrame>(capacity: 24, delay: 0.1, tickInterval: 1 / PartyBoard.ticksPerSecond, adaptive: .standard)
    private var mine: Mover?
    /// Where my character has been drawn lately, oldest first.
    private var trail: [Vec2] = []
    private var dashed = -10.0
    private var isDown = false

    public init(_ kind: MinigameKind) {
        switch kind {
        case .crumbGrab: legs = Legs(maxSpeed: CrumbGrab.maxSpeed, accel: CrumbGrab.accel, limit: CrumbGrab.plateRadius - CrumbGrab.bodyRadius)
        case .peaDodge: legs = Legs(maxSpeed: PeaDodge.maxSpeed, accel: PeaDodge.accel, box: Vec2(PeaDodge.half - PeaDodge.bodyRadius, PeaDodge.half - PeaDodge.bodyRadius))
        case .plateShove: legs = Legs(maxSpeed: PlateShove.maxSpeed, accel: PlateShove.accel, drag: 0.6)
        case .cakeClimb:
            legs = Legs(maxSpeed: CakeClimb.maxSpeed, accel: CakeClimb.accel, box: Vec2(CakeClimb.halfWidth - CakeClimb.bodyRadius, CakeClimb.bottom - CakeClimb.bodyRadius),
                        isCake: true, cooldown: CakeClimb.hopCooldown, burst: CakeClimb.hopSeconds)
        case .noodleTug: legs = nil
        }
    }

    public mutating func insert(_ frame: MiniFrame, tick: Int, at time: Double) {
        buffer.insert(frame, tick: tick, receivedAt: time)
    }

    /// Bumper Pan's Dash and the Cake Climb's Hop, felt at once; the host decides what it hits. False while it is still
    /// recovering.
    public mutating func dash(stick: Vec2, at time: Double) -> Bool {
        guard let legs, time - dashed >= legs.cooldown, let m = mine, !isDown else { return false }
        dashed = time
        if legs.limit == nil, legs.box == nil { mine?.v = PlateShove.dashed(m.v, stick: stick, at: m.p) }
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
        guard !latest.out, latest.place == 0 else {
            frame.bodies[k].p = latest.p
            mine = nil
            trail = []
            return frame
        }
        var m = mine ?? Mover(p: latest.p)
        if latest.down {
            // Knocked down: I go where the host has me going, whatever my thumb says.
            m.v = velocity(of: me)
            m.p += m.v * dt
        } else {
            m.stick = stick.clamped(length: 1)
            m.steer(dt: dt, maxSpeed: legs.maxSpeed, accel: legs.accel)
        }
        m.v *= max(0, 1 - legs.drag * dt)
        if let limit = legs.limit { m.p = m.p.clamped(length: limit) }
        if legs.isCake { CakeClimb.roundCandles(&m) }
        if let box = legs.box { m.p = Vec2(min(max(m.p.x, -box.x), box.x), min(max(m.p.y, legs.isCake ? CakeClimb.top : -box.y), box.y)) }
        // The host is a little behind. Where it has me is fine as long as it is somewhere I have just been; anything else
        // (a bump, a knock) is news, and I ease over to it.
        var near = m.p
        for p in trail where p.distanceSquared(to: latest.p) < near.distanceSquared(to: latest.p) { near = p }
        let off: Vec2 = latest.p - near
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
        frame.bodies[k].dashing = latest.dashing || time - dashed < legs.burst && !latest.down
        frame.bodies[k].count = latest.count
        return frame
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
