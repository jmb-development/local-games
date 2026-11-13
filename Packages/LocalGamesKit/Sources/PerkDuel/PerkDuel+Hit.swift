import Foundation
import GameCore
import RealtimeKit

// MARK: - Statuses, the hit pipeline and the engine verbs (spec 4.3, 5.1, 5.5)
//
// The verbs below are the only way perk code changes the world. They enforce every cap, so no combination of
// perks can overrun the simulation or the snapshot.

extension PerkDuel {
    /// Burn, slow and freeze on one fighter.
    public struct StatusBlock: Codable, Sendable, Equatable {
        /// One burn per fighter: the strongest dps wins, the timer refreshes. A roll puts it out.
        public var burnDPS = 0.0
        public var burnTime = 0.0
        public var burnOwner: Int?
        /// Slowed: run speed times `Tuning.slowRunFactor`.
        public var slowTime = 0.0
        /// Frozen: no control, no friction, knockback taken times `Tuning.frozenKnockMul`.
        public var freezeTime = 0.0

        public init() {}

        public var burning: Bool { burnTime > 0 && burnDPS > 0 }
        public var slowed: Bool { slowTime > 0 }
        public var frozen: Bool { freezeTime > 0 }

        /// Counts every timer down by `dt`.
        mutating func tick(_ dt: Double) {
            burnTime = max(0, burnTime - dt)
            if burnTime <= 1e-9 { burnTime = 0; burnDPS = 0; burnOwner = nil }
            slowTime = max(0, slowTime - dt)
            if slowTime <= 1e-9 { slowTime = 0 }
            freezeTime = max(0, freezeTime - dt)
            if freezeTime <= 1e-9 { freezeTime = 0 }
        }
    }

    /// `fl` bits in the snapshot (spec 8.3). The core sets grounded, facingLeft, rolling, untouchable, stunned,
    /// burning, frozen, slowed, hanging, carryingPea, onWall and bubbleUp; packages set gliding, sneezing and
    /// parryReady in `decorate`.
    public enum FighterFlag {
        public static let grounded = 1
        public static let facingLeft = 2
        public static let rolling = 4
        public static let untouchable = 8
        public static let stunned = 16
        public static let burning = 32
        public static let frozen = 64
        public static let slowed = 128
        public static let hanging = 256
        public static let gliding = 512
        public static let sneezing = 1024
        public static let parryReady = 2048
        public static let carryingPea = 4096
        public static let onWall = 8192
        public static let bubbleUp = 16384
    }

    // MARK: World plumbing

    /// Every living fighter as the room sees it (who stands where, how heavy, which way they push).
    static func riders(_ state: State) -> [Rider] {
        state.fighters.indices.compactMap { i in
            let f = state.fighters[i]
            guard f.alive else { return nil }
            let stats = f.stats
            return Rider(seat: i, pos: f.body.pos, weight: stats.weight, support: f.body.grounded ? f.body.support : nil,
                         drive: f.body.stun > 0 || f.status.frozen ? 0 : f.input.mx * Tuning.runSpeed * stats.runMul)
        }
    }

    /// Runs `body` on the room and copies moving terrain, patches and objects back into the state.
    @discardableResult
    static func withWorld<T>(_ state: inout State, _ body: (inout World) -> T) -> T {
        var world = state.world
        let out = body(&world)
        state.dyn = world.dyn
        state.patches = world.patches
        state.objects = world.objects
        return out
    }

    /// Applies what moving terrain did: launches, crumbs, broken pieces.
    static func apply(_ events: WorldEvents, to state: inout State) {
        for launch in events.launches where state.fighters.indices.contains(launch.seat) && state.fighters[launch.seat].alive {
            guard state.fighters[launch.seat].untouchable <= 0 else { continue }
            let from = state.fighters[launch.seat].body.pos
            Movement.launch(&state.fighters[launch.seat].body, velocity: launch.velocity)
            state.fighters[launch.seat].body.rollTime = 0
            addPop(&state, at: from, launch.catapult ? .catapult : .launch, data: launch.seat)
        }
        for crumb in events.crumbs { dropCrumb(&state, at: crumb) }
        let map = state.mapBuild
        for i in events.broken where map.dynamic.indices.contains(i) {
            addPop(&state, at: map.dynamic[i].home, .breakPiece, data: i)
        }
    }

    // MARK: Peas

    /// Takes the next pea id (1...`Tuning.maxShotID`, wrapping).
    static func takeShotID(_ state: inout State) -> Int {
        let id = state.nextShotID
        state.nextShotID = id >= Tuning.maxShotID ? 1 : id + 1
        return id
    }

    /// Takes the next volley number (one per flick; pellets and split pieces share it).
    static func takeVolley(_ state: inout State) -> Int {
        let v = state.nextVolley
        state.nextVolley = v >= 9999 ? 1 : v + 1
        return v
    }

    /// A pea with fighter `i`'s pea slot applied, leaving `from` (default: the muzzle) along `aim` at `power`.
    /// It has no id yet (`spawnShot` gives it one) and is not in the world until `spawnShot` is called.
    /// `gen` 0 is a flicked pea; perk code passes 1, which never splits and bursts at 60% radius.
    public static func makeShot(_ state: State, _ i: Int, stats: Stats, aim: Vec2, power: Double, from: Vec2? = nil, gen: Int = 0) -> Shot {
        let f = state.fighters[i]
        var dir = aim.normalized
        if dir == .zero || !dir.isFinite { dir = f.aim.normalized }
        if dir == .zero { dir = Vec2(Double(f.body.facing), 0) }
        let speed = min(Tuning.shotSpeed * stats.shotSpeedMul * min(max(power, 0.05), 2), Tuning.maxShotSpeed)
        var shot = Shot(id: 0, owner: i, pos: from ?? Ballistics.muzzle(pos: f.body.pos, aim: dir), vel: dir * speed, gen: gen)
        shot.radius = stats.shotRadius
        shot.gravityMul = stats.shotGravityMul
        shot.damage = stats.damage
        shot.knock = stats.knock
        shot.knockSign = stats.knockSign
        shot.joltMul = stats.joltMul
        shot.bouncesLeft = stats.bounces
        shot.restitution = stats.restitution
        shot.splitPieces = gen == 0 ? stats.splitPieces : 0
        shot.growPerBounce = stats.growPerBounce
        shot.homing = stats.homing
        shot.burstRadius = stats.burstRadius * (gen == 0 ? 1 : Tuning.burstGenOneRadius)
        shot.fuse = stats.fuse
        shot.patchTraits = stats.patchTraits
        shot.patchLife = stats.patchLife
        return shot
    }

    /// Puts a pea into the world (it joins `state.shots` at the next flush and starts moving then). Gives it an id
    /// when it has none. Returns the id, or nil at a cap (48 in the world, 16 per owner). A flicked (gen 0) pea
    /// at a cap makes room by removing the oldest perk-made pea, so the trigger finger never goes dead.
    @discardableResult
    public static func spawnShot(_ state: inout State, _ shot: Shot) -> Int? {
        guard shot.pos.isFinite, shot.vel.isFinite, state.fighters.indices.contains(shot.owner) else { return nil }
        var s = shot
        s.radius = min(max(s.radius, 1), Tuning.maxShotRadius)
        s.damage = min(max(s.damage, 0), s.legendary ? Tuning.maxLegendaryDamage : Tuning.maxShotDamage)
        s.vel = s.vel.clamped(length: Tuning.maxShotSpeed)
        s.knock = s.knock.isFinite ? min(max(s.knock, 0), Tuning.maxKnock) : 0
        s.bouncesLeft = min(max(s.bouncesLeft, 0), Tuning.maxBounces)

        /// Removes the oldest live pea matching `test`: perk-made (gen 1) ones first, then flicked ones unless
        /// `perkMadeOnly`.
        func retire(perkMadeOnly: Bool, _ test: (Shot) -> Bool) -> Bool {
            for perkMade in perkMadeOnly ? [true] : [true, false] {
                if let k = state.shots.firstIndex(where: { !$0.dead && test($0) && ($0.gen >= 1) == perkMade }) {
                    state.shots[k].dead = true
                    return true
                }
                if let k = state.spawned.firstIndex(where: { test($0) && ($0.gen >= 1) == perkMade }) {
                    state.spawned.remove(at: k)
                    return true
                }
            }
            return false
        }
        func live(_ test: (Shot) -> Bool) -> Int {
            state.shots.reduce(0) { $0 + (!$1.dead && test($1) ? 1 : 0) } + state.spawned.reduce(0) { $0 + (test($1) ? 1 : 0) }
        }

        if live({ $0.owner == s.owner }) >= Tuning.maxShotsPerOwner {
            guard s.gen == 0, retire(perkMadeOnly: false, { $0.owner == s.owner && ($0.volley != s.volley || s.volley == 0) }) else { return nil }
        }
        if live({ _ in true }) >= Tuning.maxShots {
            guard s.gen == 0, retire(perkMadeOnly: true, { _ in true }) else { return nil }
        }
        if s.id == 0 { s.id = takeShotID(&state) }
        state.spawned.append(s)
        return s.id
    }

    /// Moves this step's new peas into `shots` and drops the dead ones.
    static func flushSpawned(_ state: inout State) {
        if state.shots.contains(where: \.dead) { state.shots.removeAll(where: \.dead) }
        guard !state.spawned.isEmpty else { return }
        state.shots.append(contentsOf: state.spawned)
        state.spawned.removeAll(keepingCapacity: true)
        if state.shots.count > Tuning.maxShots { state.shots.removeFirst(state.shots.count - Tuning.maxShots) }
    }

    // MARK: Damage and shoves

    /// An area burst: every rival of `owner` within `radius` (measured to the hurt circle) takes `damage` and is
    /// knocked outward by `knock`; terrain in the radius is jolted at strength 1. `skip` is left out (the fighter
    /// a pea hit directly). Bursts never set off other bursts.
    public static func burst(_ state: inout State, at p: Vec2, radius: Double, damage: Double, knock: Double, owner: Int, skip: Int? = nil) {
        guard radius > 0, p.isFinite else { return }
        addPop(&state, at: p, .burst, data: Int(radius.rounded()))
        for j in state.fighters.indices where j != owner && j != skip && state.fighters[j].alive {
            let away = state.fighters[j].body.pos - p
            guard away.length <= radius + Tuning.hurtRadius else { continue }
            hurt(&state, j, Hit(source: .burst, shooter: owner, amount: damage, dir: away, knock: knock))
        }
        jolt(&state, at: p, radius: radius, strength: 1, owner: owner)
    }

    /// Lays (or refreshes) a splat. `x` is the distance along the surface (`Touch.along`). Returns its index in
    /// `state.patches`, or nil when the surface is gone. Caps: 16 in the world, 6 per owner.
    @discardableResult
    public static func addPatch(_ state: inout State, on surface: SurfaceRef, x: Double, traits: PatchTraits, owner: Int, life: Double) -> Int? {
        guard x.isFinite, life > 0 else { return nil }
        let index: Int? = withWorld(&state) { world in
            guard world.exists(surface) else { return nil }
            return world.addPatch(on: surface, x: x, traits: traits, owner: owner, life: min(life, 30))
        }
        guard let index else { return nil }
        state.patchesChangedAt = state.clock.tick
        for p in perkPackages where index < state.patches.count { p.onPatchMade(&state, index, by: owner) }
        return index < state.patches.count ? index : nil
    }

    /// Shakes the map (spec 6.3): tippables snap, loose pieces are pushed away, crumbly pieces lose hit points.
    public static func jolt(_ state: inout State, at p: Vec2, radius: Double, strength: Double, owner: Int) {
        guard p.isFinite, radius > 0, strength > 0 else { return }
        let riders = riders(state)
        let events = withWorld(&state) { $0.jolt(at: p, radius: radius, strength: strength, owner: owner, riders: riders) }
        apply(events, to: &state)
    }

    /// Sends fighter `i` off with `velocity` and stuns it. The one place a fighter is shoved: it ends a roll,
    /// leaves the ground and credits `owner` for a fall that follows.
    static func shove(_ state: inout State, _ i: Int, velocity: Vec2, by owner: Int?, stun: Double) {
        guard velocity.isFinite else { return }
        Movement.launch(&state.fighters[i].body, velocity: velocity)
        state.fighters[i].body.rollTime = 0
        state.fighters[i].body.stun = max(state.fighters[i].body.stun, stun)
        if let owner, owner != i {
            state.fighters[i].lastHitBy = owner
            state.fighters[i].lastHitAt = state.roundSteps
        }
    }

    /// Knocks fighter `i` by `impulse` (a velocity). The kettle, the fighter's weight and being frozen scale it,
    /// and it is capped at `Tuning.maxKnock`. No damage. Does nothing to an untouchable fighter.
    public static func knock(_ state: inout State, _ i: Int, impulse: Vec2, by owner: Int?, stun: Double = Tuning.hitstun) {
        guard state.fighters.indices.contains(i), impulse.isFinite else { return }
        let f = state.fighters[i]
        guard f.alive, f.untouchable <= 0 else { return }
        let scale = state.kettleMul / f.stats.weight * (f.status.frozen ? Tuning.frozenKnockMul : 1)
        let v = (impulse * scale).clamped(length: Tuning.maxKnock)
        shove(&state, i, velocity: f.body.vel * Tuning.knockKeep + v, by: owner, stun: stun)
    }

    /// The hit pipeline: parry, bubble, `adjustHit`, damage, knockback, `onHit`, `onHurt`. A fighter at 0 health
    /// is knocked out at the end of the step, not here.
    @discardableResult
    public static func hurt(_ state: inout State, _ i: Int, _ hit: Hit) -> HitResult {
        guard state.phase == .combat, state.fighters.indices.contains(i), state.fighters[i].alive,
              hit.amount.isFinite, hit.dir.isFinite, hit.knock.isFinite else { return .ignored }
        if hit.source.isDodgeable {
            let f = state.fighters[i]
            if f.untouchable > 0 { return .ignored }
            if hit.source != .hazard && hit.source != .stomp && (f.body.isRolling || f.rollGrace > 0) { return .ignored }
        }
        let at = state.fighters[i].body.pos
        if hit.source == .pea {
            for p in perkPackages where p.tryParry(&state, i, hit) {
                addPop(&state, at: at, .parry, data: i)
                return .parried
            }
        }
        if hit.source.isBlockable, state.fighters[i].shield > 0 {
            state.fighters[i].shield -= 1
            addPop(&state, at: at, .shield, data: i)
            return .blocked
        }
        var hit = hit
        for p in perkPackages { p.adjustHit(state, &hit, target: i) }
        var amount = hit.amount.isFinite ? max(0, hit.amount) : 0
        if hit.source.isBlockable { amount = min(amount, hit.legendary ? Tuning.maxLegendaryDamage : Tuning.maxShotDamage) }

        let stats = state.fighters[i].stats
        state.fighters[i].hp = max(0, state.fighters[i].hp - amount)
        if let s = hit.shooter, s != i {
            state.fighters[i].lastHitBy = s
            state.fighters[i].lastHitAt = state.roundSteps
        }
        if hit.knock > 0, hit.knock.isFinite {
            let f = state.fighters[i]
            var impulse = hit.knock * (1 + Tuning.lowHealthKnock * (1 - f.hp / max(stats.maxHP, 1))) * state.kettleMul / stats.weight
            if f.status.frozen { impulse *= Tuning.frozenKnockMul }
            impulse = min(impulse, Tuning.maxKnock)
            var d = (hit.dir.normalized + Vec2(0, -Tuning.knockLift)).normalized
            if d == .zero { d = Vec2(0, -1) }
            d.x *= hit.knockSign.isFinite ? hit.knockSign : 1
            var vel = f.body.vel * Tuning.knockKeep + d * impulse
            if f.body.grounded { vel.y = min(vel.y, -Tuning.knockGroundLift * impulse) }
            shove(&state, i, velocity: vel, by: hit.shooter, stun: Tuning.hitstun)
        }
        if hit.source.isBlockable { addPop(&state, at: at, .hit, data: hit.shooter) }
        if let s = hit.shooter, s != i {
            for p in perkPackages { p.onHit(&state, hit, target: i, dealt: amount) }
        }
        for p in perkPackages { p.onHurt(&state, i, hit, dealt: amount) }
        return .dealt(amount)
    }

    public static func heal(_ state: inout State, _ i: Int, _ amount: Double) {
        guard state.fighters.indices.contains(i), state.fighters[i].alive, amount.isFinite, amount > 0 else { return }
        state.fighters[i].hp = min(state.fighters[i].stats.maxHP, state.fighters[i].hp + amount)
    }

    public static func giveAmmo(_ state: inout State, _ i: Int, _ peas: Int) {
        guard state.fighters.indices.contains(i), state.fighters[i].alive, peas > 0 else { return }
        let magazine = state.fighters[i].stats.magazine
        state.fighters[i].ammo = min(magazine, state.fighters[i].ammo + peas)
        if state.fighters[i].ammo >= magazine { state.fighters[i].reload = 0 }
    }

    /// Sets fighter `i` burning: the strongest dps wins, the timer refreshes.
    public static func applyBurn(_ state: inout State, _ i: Int, dps: Double, seconds: Double, owner: Int?) {
        guard state.fighters.indices.contains(i), state.fighters[i].alive, dps > 0, seconds > 0, dps.isFinite, seconds.isFinite else { return }
        var s = state.fighters[i].status
        if dps >= s.burnDPS || !s.burning {
            s.burnDPS = min(dps, 40)
            s.burnOwner = owner
        }
        s.burnTime = min(max(s.burnTime, seconds), 10)
        state.fighters[i].status = s
    }

    public static func applySlow(_ state: inout State, _ i: Int, seconds: Double) {
        guard state.fighters.indices.contains(i), state.fighters[i].alive, seconds > 0, seconds.isFinite else { return }
        state.fighters[i].status.slowTime = min(max(state.fighters[i].status.slowTime, seconds), 6)
    }

    public static func applyFreeze(_ state: inout State, _ i: Int, seconds: Double) {
        guard state.fighters.indices.contains(i), state.fighters[i].alive, seconds > 0, seconds.isFinite else { return }
        state.fighters[i].status.freezeTime = min(max(state.fighters[i].status.freezeTime, seconds), 3)
        state.fighters[i].body.rollTime = 0
        addPop(&state, at: state.fighters[i].body.pos, .freeze, data: i)
    }

    // MARK: Things in the world

    /// How many of one kind an owner may have (vents count with their warnings).
    static func ownerCap(_ kind: ObjectKind) -> Int { kind == .board ? Tuning.boardsPerOwner : 1 }

    static func sameFamily(_ a: ObjectKind, _ b: ObjectKind) -> Bool {
        let vents: [ObjectKind] = [.vent, .ventWarning]
        return a == b || (vents.contains(a) && vents.contains(b))
    }

    static func isLooseKind(_ kind: ObjectKind) -> Bool { kind == .perkTomato || kind == .pinRoller }

    /// Adds a perk object and returns its serial (the number `SurfaceRef.object` and `.loose` carry), or nil when
    /// it could not be placed. Caps: 10 in the world; boards 2 per owner and 6 in the world; one vent, whirlpool,
    /// cloud, tomato and roller per owner. At a cap the oldest one of that kind goes.
    @discardableResult
    public static func addObject(_ state: inout State, _ object: WorldObject) -> Int? {
        guard object.pos.isFinite, object.vel.isFinite, object.life > 0, object.life.isFinite else { return nil }
        var o = object
        func drop(where test: (WorldObject) -> Bool) {
            if let k = state.objects.firstIndex(where: test) { state.objects.remove(at: k) }
        }
        while state.objects.filter({ $0.owner == o.owner && sameFamily($0.kind, o.kind) }).count >= ownerCap(o.kind) {
            drop { $0.owner == o.owner && sameFamily($0.kind, o.kind) }
        }
        if o.kind == .board, state.objects.filter({ $0.kind == .board }).count >= Tuning.maxBoards { drop { $0.kind == .board } }
        if isLooseKind(o.kind) {
            let mapLoose = state.mapBuild.dynamic.filter(\.isLoose).count
            while mapLoose + state.objects.filter({ isLooseKind($0.kind) }).count >= Tuning.maxLoose {
                guard state.objects.contains(where: { isLooseKind($0.kind) }) else { return nil }
                drop { isLooseKind($0.kind) }
            }
        }
        while state.objects.count >= Tuning.maxObjects { state.objects.removeFirst() }
        var serial = min(max(state.nextObjectSerial, 1), Tuning.maxObjectSerial)
        for _ in 0..<Tuning.maxObjectSerial where state.objects.contains(where: { $0.serial == serial }) {
            serial = serial >= Tuning.maxObjectSerial ? 1 : serial + 1
        }
        state.nextObjectSerial = serial >= Tuning.maxObjectSerial ? 1 : serial + 1
        o.serial = serial
        state.objects.append(o)
        return serial
    }

    /// Adds a perk-made loose body (a Fruit Bowl tomato, a rolling pin) and returns its serial. Loose bodies in
    /// the world are capped at 8 with the map's own; perk-made ones are removed first.
    @discardableResult
    public static func spawnLoose(_ state: inout State, _ body: LooseBody) -> Int? {
        guard isLooseKind(body.kind) else { return nil }
        // `data` holds the seat that last pushed it (the owner to begin with).
        return addObject(&state, WorldObject(kind: body.kind, owner: body.owner, pos: body.pos, vel: body.vel,
                                             life: body.life, data: body.owner))
    }

    /// Drops a crumb (at most 8 in the world; the oldest goes first).
    public static func dropCrumb(_ state: inout State, at p: Vec2) {
        guard p.isFinite else { return }
        while state.crumbs.count >= Tuning.maxCrumbs, !state.crumbs.isEmpty {
            state.crumbs.removeFirst()
            state.crumbLife.removeFirst()
        }
        state.crumbs.append(p)
        state.crumbLife.append(Tuning.crumbLife)
    }

    /// Shows a short effect on every phone (at most 8 at once; the oldest goes first).
    public static func addPop(_ state: inout State, at p: Vec2, _ kind: PopKind, data: Int? = nil, by: Int? = nil) {
        guard p.isFinite else { return }
        while state.pops.count >= Tuning.maxPops, !state.pops.isEmpty { state.pops.removeFirst() }
        state.pops.append(Pop(pos: p, kind: kind, data: data, by: by))
    }

    /// Moves fighter `i` so its feet are at `feet`, at rest, and counts a teleport (`DuelBody.warp`). The body is
    /// pushed out of anything solid; if it still overlaps, it goes to the nearest spawn. `restore` also gives
    /// back its roll charges and air jumps (a set-back after a fall); pass false to keep them (Plate Swap).
    public static func teleport(_ state: inout State, _ i: Int, feet: Vec2, restore: Bool = true) {
        guard state.fighters.indices.contains(i), feet.isFinite else { return }
        let f = state.fighters[i]
        let params = f.stats.moveParams(seat: i, status: f.status)
        var body = f.body
        Movement.place(&body, feet: feet, params: params)
        if !restore {
            body.airJumpsLeft = f.body.airJumpsLeft
            body.airRollUsed = f.body.airRollUsed
            body.rollCooldown = f.body.rollCooldown
            body.rollCharges = f.body.rollCharges
        }
        let world = state.world
        world.resolve(&body.pos, half: params.half)
        if world.solidTouch(center: body.pos, half: params.half) != nil,
           let spawn = world.map.spawns.min(by: { $0.distanceSquared(to: feet) < $1.distanceSquared(to: feet) }) {
            body.pos = Vec2(spawn.x, spawn.y - params.half.y - 0.5)
        }
        body.peakFeetY = body.pos.y + params.half.y
        state.fighters[i].body = body
    }
}
