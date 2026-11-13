import Foundation
import RealtimeKit

// Peas: what one is, and how it flies. `Ballistics` is the flight itself (gravity, sub-stepped motion, bounces),
// shared by the host's pea step, the aim arc on screen, the bots' arc solver and the phones' fly-forward, so all
// four agree. What a pea does when it hits a fighter or splats belongs to the hit pipeline, not here.

public enum ShotKind: Int, Codable, Sendable { case plain = 0, pellet, piece, timed, seed, watermelon, pin, parried }

/// A flying pea (host only). Its behaviour is copied from the shooter's pea slot when it is flicked.
public struct Shot: Codable, Sendable, Equatable {
    public var id: Int
    public var owner: Int
    /// 0 = flicked, 1 = made by a perk (never splits, spawns or counts toward "every Nth").
    public var gen: Int
    public var kind: ShotKind
    public var pos: Vec2
    public var vel: Vec2
    public var radius: Double
    public var gravityMul: Double
    public var damage: Double
    public var knock: Double
    /// 1 pushes away, -1 pulls (Noodle Lasso).
    public var knockSign: Double
    public var joltMul: Double
    public var bouncesLeft: Int
    public var restitution: Double
    /// Terrain contacts so far (free ones too); the pea is removed at `Tuning.maxContacts`.
    public var contacts = 0
    /// Reflections so far, free or paid.
    public var reflections = 0
    public var age = 0.0
    public var life: Double
    public var splitPieces: Int
    public var growPerBounce: Bool
    public var growths = 0
    public var homing: Double
    public var burstRadius: Double
    /// Above 0: an Egg Timer pea, which sticks for this long instead of splatting.
    public var fuse: Double
    public var stuckTo: SurfaceRef?
    public var stuckSeat: Int?
    public var stuckLeft = 0.0
    public var patchTraits: PatchTraits
    public var patchLife: Double
    public var steelBoosts = 0
    public var hitsOwner = false
    public var legendary = false
    /// Seats already hit.
    public var hit: [Int] = []
    /// The flick it came from (pellets and split pieces share it).
    public var volley = 0
    /// Removed at the end of the step (set this instead of removing peas from `state.shots`).
    public var dead = false
    // Package scratch
    public var pea = PerkDuel.PeaShotData()
    public var bodyData = PerkDuel.BodyShotData()
    public var kitchen = PerkDuel.KitchenShotData()
    public var rare = PerkDuel.RareShotData()

    /// A plain pea with the base numbers.
    public init(id: Int, owner: Int, pos: Vec2, vel: Vec2, gen: Int = 0, kind: ShotKind = .plain) {
        typealias T = PerkDuel.Tuning
        self.id = id
        self.owner = owner
        self.gen = gen
        self.kind = kind
        self.pos = pos
        self.vel = vel
        radius = T.shotRadius
        gravityMul = 1
        damage = T.damage
        knock = T.knockback
        knockSign = 1
        joltMul = 1
        bouncesLeft = T.baseBounces
        restitution = T.restitution
        life = T.shotLife
        splitPieces = 0
        growPerBounce = false
        homing = 0
        burstRadius = 0
        fuse = 0
        patchTraits = [.slick]
        patchLife = T.patchLife
    }

    /// The gravity this pea falls under.
    public var gravity: Double { PerkDuel.Tuning.shotGravity * gravityMul }
}

/// A traced flight: sampled points, what ended it and when.
public struct ArcTrace: Sendable {
    public var points: [Vec2]
    /// The terrain contact that ended the flight (nil when it ran out of time or hit a target).
    public var hit: Touch?
    public var time: Double
    /// The target it reached first, if any.
    public var hitsSeat: Int?

    public init(points: [Vec2], hit: Touch?, time: Double, hitsSeat: Int?) {
        self.points = points
        self.hit = hit
        self.time = time
        self.hitsSeat = hitsSeat
    }
}

public enum Ballistics {
    typealias T = PerkDuel.Tuning

    /// One step of free flight. The move uses the average of the speed before and after gravity, so the path is
    /// the true parabola whatever the step length (a 45 degree flick at full power lands 386 u away).
    public static func step(_ pos: inout Vec2, _ vel: inout Vec2, gravity: Double, dt: Double) {
        let before = vel
        vel.y += gravity * dt
        pos += (before + vel) * (0.5 * dt)
    }

    /// How many equal moves a step at `vel` is cut into so none is longer than `Tuning.shotSubStep`.
    public static func parts(for vel: Vec2, dt: Double) -> Int {
        max(1, Int((vel.length * dt / T.shotSubStep).rounded(.up)))
    }

    /// The muzzle for a fighter at `pos` aiming along `aim` (any length).
    public static func muzzle(pos: Vec2, aim: Vec2) -> Vec2 { pos + T.muzzleOffset + aim.normalized * T.muzzleReach }

    /// `vel` bounced off a surface with unit `normal`: `restitution` of the speed into the surface comes back,
    /// `tangentKeep` of the speed along it is kept.
    public static func reflect(_ vel: Vec2, normal n: Vec2, restitution: Double, tangentKeep: Double) -> Vec2 {
        let into = vel.dot(n)
        let along = vel - n * into
        return along * tangentKeep - n * (into * restitution)
    }

    /// The restitution of a reflection that spends no bounce: springy terrain and bouncy patches 1.0, steel 0.9,
    /// nil for everything else.
    public static func freeRestitution(_ classes: TerrainClass) -> Double? {
        if classes.contains(.springy) { return T.springyRestitution }
        if classes.contains(.steel) { return T.steelRestitution }
        return nil
    }

    /// One fixed step of a pea through the room: gravity, then the move in equal sub-steps of at most
    /// `Tuning.shotSubStep`. After every sub-step `each(from, to)` may stop the flight (the host tests fighters
    /// there); then, if the pea overlaps terrain it is moving into, it is pushed out and `touch` decides what
    /// happens: change the velocity and return true to fly on, or return false to stop. Returns false when either
    /// closure stopped it.
    @discardableResult
    public static func fly(_ pos: inout Vec2, _ vel: inout Vec2, gravity: Double, radius: Double, world: World, dt: Double,
                           each: (Vec2, Vec2) -> Bool = { _, _ in true },
                           touch: (inout Vec2, inout Vec2, Touch) -> Bool) -> Bool {
        let before = vel
        vel.y += gravity * dt
        vel = vel.clamped(length: T.maxShotSpeed)
        // The step's move uses the average speed (see `step`); after a bounce the rest of it uses the new speed.
        var move = (before.clamped(length: T.maxShotSpeed) + vel) * 0.5
        let parts = parts(for: move, dt: dt)
        let h = dt / Double(parts)
        for _ in 0..<parts {
            let from = pos
            pos += move * h
            if !each(from, pos) { return false }
            if let contact = world.circleTouch(center: pos, radius: radius, previous: from), move.dot(contact.normal) < 0 {
                pos += contact.normal * contact.depth
                if !touch(&pos, &vel, contact) { return false }
                move = vel
            }
        }
        return true
    }

    /// Flies a circle through static terrain (and optional target circles) with the same sub-stepping as the host.
    /// Steel and springy contacts reflect for free; other contacts spend one of `bounces` and then end the flight.
    /// `points` starts at `from` and holds one point every `sample` seconds, then the place it ended.
    public static func trace(from: Vec2, velocity: Vec2, gravity: Double, radius: Double, world: World,
                             bounces: Int, restitution: Double, maxTime: Double, sample: Double = 0.05,
                             targets: [(seat: Int, center: Vec2, radius: Double)] = []) -> ArcTrace {
        let dt = T.dt
        var pos = from, vel = velocity
        var points = [from]
        guard from.isFinite, velocity.isFinite, maxTime > 0, sample > 0 else {
            return ArcTrace(points: points, hit: nil, time: 0, hitsSeat: nil)
        }
        var bouncesLeft = bounces, contacts = 0
        var stopped: Touch?
        var seat: Int?
        var steps = 0, samples = 1
        let limit = Int((maxTime / dt).rounded(.up))
        while steps < limit {
            let before = pos
            let flying = fly(&pos, &vel, gravity: gravity, radius: radius, world: world, dt: dt, each: { a, b in
                for target in targets where Collision.distanceToSegment(target.center, a, b) <= target.radius + radius {
                    seat = target.seat
                    return false
                }
                return true
            }, touch: { _, v, contact in
                contacts += 1
                if let free = freeRestitution(contact.classes) {
                    v = reflect(v, normal: contact.normal, restitution: free, tangentKeep: 1)
                } else if bouncesLeft > 0 {
                    bouncesLeft -= 1
                    v = reflect(v, normal: contact.normal, restitution: restitution, tangentKeep: T.bounceTangentKeep)
                } else {
                    stopped = contact
                    return false
                }
                if contacts >= T.maxContacts {
                    stopped = contact
                    return false
                }
                return true
            })
            steps += 1
            let time = Double(steps) * dt
            if !flying {
                points.append(pos)
                return ArcTrace(points: points, hit: stopped, time: time, hitsSeat: seat)
            }
            while Double(samples) * sample <= time + 1e-9, Double(samples) * sample <= maxTime + 1e-9 {
                let share = (Double(samples) * sample - (time - dt)) / dt
                points.append(before.lerp(to: pos, min(max(share, 0), 1)))
                samples += 1
            }
        }
        return ArcTrace(points: points, hit: nil, time: Double(steps) * dt, hitsSeat: nil)
    }

    /// Launch angles (low, high) to pass through `to`, or nil when out of range. Angles are radians, 0 = right,
    /// negative = up. Closed form; the stepped flight follows the same parabola (see `step`).
    public static func solve(from: Vec2, to: Vec2, speed: Double, gravity: Double) -> (low: Double, high: Double)? {
        guard from.isFinite, to.isFinite, speed > 0, gravity.isFinite else { return nil }
        let dx = to.x - from.x, drop = to.y - from.y
        guard gravity > 1e-9 else {
            let a = atan2(drop, dx)
            return (a, a)
        }
        let reach = abs(dx)
        let side: Double = dx >= 0 ? 1 : -1

        /// The smooth-flight answer for a target `d` below the muzzle: the angle above level and the flight time.
        func smooth(_ d: Double, high: Bool) -> (up: Double, time: Double)? {
            let h = -d
            let v2 = speed * speed
            if reach < 1e-6 {
                // Straight up or down.
                if h > 0 {
                    let disc = v2 - 2 * gravity * h
                    guard disc >= 0 else { return nil }
                    let t = high ? (speed + disc.squareRoot()) / gravity : (speed - disc.squareRoot()) / gravity
                    return (.pi / 2, t)
                }
                if high { return (.pi / 2, (speed + (v2 + 2 * gravity * -h).squareRoot()) / gravity) }
                return (-.pi / 2, (-speed + (v2 + 2 * gravity * -h).squareRoot()) / gravity)
            }
            let disc = v2 * v2 - gravity * (gravity * reach * reach + 2 * h * v2)
            guard disc >= 0 else { return nil }
            let root = disc.squareRoot()
            let up = atan((high ? v2 + root : v2 - root) / (gravity * reach))
            let c = cos(up)
            guard c > 1e-9 else { return nil }
            return (up, reach / (speed * c))
        }

        func solved(high: Bool) -> Double? {
            guard let s = smooth(drop, high: high) else { return nil }
            return atan2(-sin(s.up), side * cos(s.up))
        }

        guard let low = solved(high: false), let high = solved(high: true) else { return nil }
        return (low, high)
    }

    /// A pea's position `lead` seconds on from a snapshot (client fly-forward): gravity, and bounces off terrain
    /// as a plain pea makes them.
    public static func advance(pos: Vec2, vel: Vec2, gravity: Double, radius: Double, world: World, by lead: Double) -> (pos: Vec2, vel: Vec2) {
        guard lead > 0, lead.isFinite, pos.isFinite, vel.isFinite else { return (pos, vel) }
        var p = pos, v = vel
        let dt = T.dt
        let whole = min(Int(lead / dt), 60)
        let rest = min(max(lead - Double(whole) * dt, 0), dt)
        func bounce(_: inout Vec2, _ v: inout Vec2, _ contact: Touch) -> Bool {
            if let free = freeRestitution(contact.classes) {
                v = reflect(v, normal: contact.normal, restitution: free, tangentKeep: 1)
            } else {
                v = reflect(v, normal: contact.normal, restitution: T.restitution, tangentKeep: T.bounceTangentKeep)
            }
            return true
        }
        for _ in 0..<whole { fly(&p, &v, gravity: gravity, radius: radius, world: world, dt: dt, touch: bounce) }
        if rest > 1e-9 { fly(&p, &v, gravity: gravity, radius: radius, world: world, dt: rest, touch: bounce) }
        return (p, v)
    }
}

// MARK: - Hits and splats (the host's pea step)
//
// What a pea does when it reaches a fighter or terrain (spec 4.2 to 4.4). The core handles what every pea does:
// bounces, free reflections, the contact and life caps, the splat and its patch, jolting the piece it touched,
// the direct hit, sticking when it has a fuse, and the burst from `burstRadius`. Everything else a perk adds
// (split, growth, homing, steel boosts) is done by that perk's package in the pea hooks.

extension PerkDuel {
    /// Moves every pea one step. Peas made on the way wait in `state.spawned` until the next flush.
    static func stepShots(_ state: inout State) {
        guard !state.shots.isEmpty else { return }
        var world = state.world
        for k in state.shots.indices where !state.shots[k].dead {
            var shot = state.shots[k]
            let changed = stepShot(&state, &shot, world)
            // A hook may have retired this very pea to make room for another.
            if state.shots[k].dead { shot.dead = true }
            state.shots[k] = shot
            if changed { world = state.world }
        }
    }

    /// One pea's step. Returns true when it may have changed the room (so the caller rebuilds its `World`).
    private static func stepShot(_ state: inout State, _ shot: inout Shot, _ world: World) -> Bool {
        if shot.stuckLeft > 0 {
            // Stuck (Egg Timer): it rides whatever carries it, then pops. While stuck, `vel` is its offset from
            // the carrier's centre.
            if let seat = shot.stuckSeat {
                if state.fighters.indices.contains(seat), state.fighters[seat].alive { shot.pos = state.fighters[seat].body.pos + shot.vel }
            } else if let ref = shot.stuckTo, let centre = world.ball(ref)?.center ?? world.box(ref)?.center {
                shot.pos = centre + shot.vel
            }
            shot.stuckLeft -= dt
            guard shot.stuckLeft <= 1e-9 else { return false }
            shot.stuckLeft = 0
            shot.vel = .zero
            endShot(&state, &shot, at: shot.pos, skip: nil)
            return true
        }

        shot.age += dt
        if shot.age >= shot.life || !shot.pos.isFinite || !shot.vel.isFinite {
            // Its time ran out: it drops out without a splat.
            shot.dead = true
            if shot.pos.isFinite { for p in perkPackages { p.onShotEnd(&state, shot, at: shot.pos) } }
            return false
        }
        for p in perkPackages { p.onShotTick(&state, &shot) }
        guard !shot.dead, shot.stuckLeft <= 0, shot.vel.isFinite, shot.pos.isFinite else { return false }

        var pos = shot.pos, vel = shot.vel
        var struck: Int?
        var touched = false
        let reach = Tuning.hurtRadius + shot.radius
        Ballistics.fly(&pos, &vel, gravity: shot.gravity, radius: shot.radius, world: world, dt: dt, each: { a, b in
            for j in state.fighters.indices {
                let f = state.fighters[j]
                guard f.alive, !f.isPassThrough, j != shot.owner || shot.hitsOwner, !shot.hit.contains(j) else { continue }
                if Collision.distanceToSegment(f.body.pos, a, b) <= reach {
                    struck = j
                    return false
                }
            }
            return true
        }, touch: { p, v, contact in
            touched = true
            shot.pos = p
            shot.vel = v
            let flying = terrainContact(&state, &shot, contact)
            p = shot.pos
            v = shot.vel
            return flying
        })
        if !touched || struck != nil || (!shot.dead && shot.stuckLeft <= 0) {
            shot.pos = pos
            shot.vel = vel
        }
        if let j = struck, !shot.dead { directHit(&state, &shot, j) }
        if !shot.dead, state.mapBuild.hasFallen(pos: shot.pos, half: .zero) {
            shot.dead = true
            for p in perkPackages { p.onShotEnd(&state, shot, at: shot.pos) }
        }
        return touched || struck != nil
    }

    /// The pea reached fighter `j`.
    private static func directHit(_ state: inout State, _ shot: inout Shot, _ j: Int) {
        shot.hit.append(j)
        let hit = Hit(source: .pea, shooter: shot.owner, amount: shot.damage, dir: shot.vel, knock: shot.knock,
                      knockSign: shot.knockSign, legendary: shot.legendary, shot: shot)
        switch hurt(&state, j, hit) {
        case .ignored:
            return   // it flies on
        case .parried:
            shot.dead = true
            for p in perkPackages { p.onShotEnd(&state, shot, at: shot.pos) }
        case .blocked, .dealt:
            if shot.fuse > 0, state.fighters[j].alive {
                // A timed pea sticks to whoever it hit and rides along.
                shot.stuckSeat = j
                shot.stuckTo = nil
                shot.stuckLeft = min(shot.fuse, Tuning.maxStuckTime)
                shot.vel = (shot.pos - state.fighters[j].body.pos).clamped(length: Tuning.hurtRadius)
            } else {
                endShot(&state, &shot, at: shot.pos, skip: j)
            }
        }
    }

    /// The pea touched terrain (it has already been pushed out of it). Returns true when it flies on.
    private static func terrainContact(_ state: inout State, _ shot: inout Shot, _ touch: Touch) -> Bool {
        shot.contacts += 1
        let incoming = shot.vel
        let free = Ballistics.freeRestitution(touch.classes)
        if free != nil || shot.bouncesLeft > 0 {
            if let free {
                shot.vel = Ballistics.reflect(incoming, normal: touch.normal, restitution: free, tangentKeep: 1)
            } else {
                shot.bouncesLeft -= 1
                shot.vel = Ballistics.reflect(incoming, normal: touch.normal, restitution: shot.restitution,
                                              tangentKeep: Tuning.bounceTangentKeep)
            }
            shot.reflections += 1
            peaJolt(&state, shot, touch, velocity: incoming)
            // Bounce marks give way to everything else when the list is busy.
            if state.pops.count < Tuning.maxPops / 2 { addPop(&state, at: touch.point, .bounce, data: shot.owner) }
            for p in perkPackages { p.onShotReflect(&state, &shot, touch, free: free != nil) }
            if !shot.dead, shot.contacts >= Tuning.maxContacts {
                // No combination bounces for ever.
                shot.dead = true
                for p in perkPackages { p.onShotEnd(&state, shot, at: shot.pos) }
            }
            return !shot.dead && shot.stuckLeft <= 0
        }

        var kept = false
        for p in perkPackages where p.onShotSplat(&state, &shot, touch) { kept = true }
        if shot.dead { return false }
        if kept { return shot.stuckLeft <= 0 }
        if shot.fuse > 0 {
            // A timed pea sticks where it landed instead of splatting.
            let world = state.world
            shot.stuckTo = touch.surface
            shot.stuckSeat = nil
            shot.stuckLeft = min(shot.fuse, Tuning.maxStuckTime)
            let centre = world.ball(touch.surface)?.center ?? world.box(touch.surface)?.center
            shot.vel = centre.map { shot.pos - $0 } ?? .zero
            return false
        }
        peaJolt(&state, shot, touch, velocity: incoming)
        addPatch(&state, on: touch.surface, x: touch.along, traits: shot.patchTraits, owner: shot.owner, life: shot.patchLife)
        if state.fighters.indices.contains(shot.owner) { state.fighters[shot.owner].splatCount += 1 }
        addPop(&state, at: touch.point, .splat, data: shot.owner)
        endShot(&state, &shot, at: shot.pos, skip: nil)
        return false
    }

    /// Removes a pea that reached something: its burst (when it has a radius), then `onShotEnd`.
    static func endShot(_ state: inout State, _ shot: inout Shot, at point: Vec2, skip: Int?) {
        shot.dead = true
        if shot.burstRadius > 0 {
            burst(&state, at: point, radius: shot.burstRadius, damage: shot.damage * Tuning.burstDamageShare,
                  knock: shot.knock * Tuning.burstKnockShare, owner: shot.owner, skip: skip)
        }
        for p in perkPackages { p.onShotEnd(&state, shot, at: point) }
    }

    /// A pea that bounces or splats on a moving piece jolts that piece only (spec 6.3).
    static func peaJolt(_ state: inout State, _ shot: Shot, _ touch: Touch, velocity: Vec2) {
        switch touch.surface {
        case .dynamic, .loose: break
        default: return
        }
        guard state.fighters.indices.contains(shot.owner) else { return }
        let stats = state.fighters[shot.owner].stats
        let events = withWorld(&state) {
            $0.peaJolt(touch, velocity: velocity, radius: shot.radius, joltMul: shot.joltMul, owner: shot.owner,
                       pushMul: stats.loosePushMul, shatter: stats.crumblyShatter, extraCrumbs: stats.crumblyExtraCrumbs)
        }
        apply(events, to: &state)
    }
}
