import Foundation
import GameCore
import RealtimeKit

// MARK: - Package B: pea and hit behaviours (perks 20–24, 26–31, 38–43, 48, 49)
//
// Owned by its package. Implement hooks from `PerkPackage` (PerkDuel+Hooks.swift) inside `PeaPerks`; the enum is
// already registered in `perkPackages`, so nothing else needs editing. Until a perk is implemented here it is
// offered and harmless (a no-op). Keep per-fighter / per-pea / per-table scratch in the three structs below (add
// stored fields freely; they must stay Codable and Equatable). Reset per-round fields in `onRoundStart`.
// The matching drawing lives in DuelCanvas+PeaPerks.swift.
//
// No randomness anywhere in this package: fixed fans, fixed counters, per-seat arrays (no dictionaries).

extension PerkDuel {
    enum PeaPerks: PerkPackage {}

    /// Package scratch on every fighter (`Fighter.pea`). All of it is per round.
    public struct PeaFighterData: Codable, Sendable, Equatable {
        /// Ice Cube, indexed by the target's seat: hits counted, `roundSteps` of the last one, its volley.
        public var iceCount: [Int] = []
        public var iceLast: [Int] = []
        public var iceVolley: [Int] = []
        /// Butterfingers (on the target): seconds already added to the current reload (max 1).
        public var fumbleExtra: Double = 0
        /// Seasoning level 0–5, and this fighter's volleys still in flight (with whether each has hit).
        public var seasoning = 0
        public var volleys: [Int] = []
        public var volleyHit: [Bool] = []
        /// Prickly Pear: seconds until thorns can fly again.
        public var thornWait: Double = 0
        /// Sit-Down Dinner: seconds spent standing still.
        public var still: Double = 0
        /// Pan Parry: seconds until the pan is ready (0 = ready).
        public var panWait: Double = 0
        /// Panic Pickle went off this round.
        public var pickleUsed = false
        /// Sweet Revenge: seat of the last rival whose pea hurt this fighter.
        public var revengeSeat: Int?

        public init() {}
    }

    /// Package scratch on every pea (`Shot.pea`).
    public struct PeaShotData: Codable, Sendable, Equatable {
        /// Long Simmer: the radius factor already applied (1 = none yet).
        public var simmerGrowth: Double = 1
        /// Drying Rack: this pea has already hung.
        public var hung = false
        /// Steam Peas: 0 not used, 1 passing through `steamObstacle` (index in `state.blockers`), 2 used up.
        public var steam = 0
        public var steamObstacle = -1
        /// Crouton Crumble: the last clutter contact (normal and point), for the crumb fan.
        public var contactNormal: Vec2 = .zero
        public var contactPoint: Vec2 = .zero

        public init() {}
    }

    /// Package scratch on the table (`State.pea`).
    public struct PeaStateData: Codable, Sendable, Equatable {
        public init() {}
    }
}

// MARK: - Numbers

extension PerkDuel.PeaPerks {
    typealias Perk = PerkDuel.Perk
    typealias PerkCounts = PerkDuel.PerkCounts

    static let returnSpeed = 0.85
    static let returnLife = 0.9
    static let simmerReach: Double = 300   // px flown for the full bonus (3 × 100; matches the damage text)
    static let simmerGrowth = 0.4
    static let crumbSpread = 50.0 * .pi / 180
    static let steamFactor = 0.7
    static let hangDelay = 0.3
    static let hangTime = 1.2
    static let iceWindowSteps = 60       // 2 s without a hit resets the count
    static let thornSpread = 12.0 * .pi / 180
    static let thornDamage: Double = 8
    static let thornCooldown = 0.3
    static let stillSpeed: Double = 10
    static let parryCone = 0.5           // cos 60°
    static let pickleShove: Double = 40
    static let lassoPull: Double = 10
    static let maxTrackedVolleys = 16

    /// The perks fighter `i` holds this round (including a Copycat loan), without building full `Stats`.
    static func counts(_ state: State, _ i: Int) -> PerkCounts {
        guard state.fighters.indices.contains(i) else { return PerkCounts() }
        let f = state.fighters[i]
        var c = PerkCounts(f.perks)
        if let b = f.borrowed { c.add(b) }
        return c
    }

    static func burnDPS(_ n: Int) -> Double { [0, 5, 7, 9][min(n, 3)] }
    static func burnSeconds(_ n: Int) -> Double { n >= 3 ? 4 : 3 }
    static func iceThreshold(_ n: Int) -> Int { n >= 2 ? 2 : 3 }
    static func markBonus(_ n: Int) -> Double { 0.1 + 0.1 * Double(min(n, 3)) }
    static func simmerPer100(_ n: Int) -> Double { n >= 2 ? 0.35 : 0.25 }
    static func seasoningStep(_ n: Int) -> Double { n >= 2 ? 0.12 : 0.08 }
    static func hangryLine(_ n: Int) -> Double { n >= 2 ? 0.5 : 0.4 }
    static func sitDelay(_ n: Int) -> Double { n >= 2 ? 0.3 : 0.5 }
    static func sitDamage(_ n: Int) -> Double { n >= 2 ? 1.55 : 1.35 }
    static func panRecharge(_ n: Int) -> Double { n >= 2 ? 2.5 : 4 }
    static func pickleRadius(_ n: Int) -> Double { n >= 2 ? 110 : 80 }
    static func pickleDamage(_ n: Int) -> Double { n >= 2 ? 20 : 10 }
    static func scoopAmmo(_ n: Int) -> Int { n >= 2 ? 2 : 1 }
    static func revengeBonus(_ n: Int) -> Double { n >= 2 ? 1.5 : 1.3 }

    /// Long Simmer damage factor for a pea that has flown `travelled` px.
    static func simmerFactor(_ n: Int, travelled: Double) -> Double {
        guard n > 0 else { return 1 }
        let per = simmerPer100(n)
        return 1 + min(per * travelled / 100, per * 3)
    }

    /// Kinds Ladle Return and Crouton Crumble act on (special peas belong to their own perks).
    static func isPlainKind(_ kind: Int) -> Bool {
        kind == PerkDuel.ShotKind.plain.rawValue || kind == PerkDuel.ShotKind.soggy.rawValue
    }

    static func living(_ state: State, _ i: Int) -> Bool {
        state.fighters.indices.contains(i) && state.fighters[i].alive && state.fighters[i].isPresent
    }

    /// A spawned extra made from `base`: no package scratch, no extras of its own.
    static func extra(from base: Shot) -> Shot {
        var s = base
        s.id = 0
        s.age = 0
        s.hit = []
        s.noProc = true
        s.splits = 0
        s.bounces = 0
        s.pierce = 0
        s.homing = 0
        s.splash = 0
        s.travelled = 0
        s.bounced = 0
        s.returning = false
        s.hangLeft = 0
        s.hitsOwner = false
        s.dead = false
        s.tradeOff = PerkDuel.TradeOffShotData()
        s.pea = PerkDuel.PeaShotData()
        s.roll = PerkDuel.RollShotData()
        s.ground = PerkDuel.GroundShotData()
        s.rare = PerkDuel.RareShotData()
        return s
    }

    /// Makes sure the per-seat arrays reach `n` entries.
    static func ensureSeats(_ d: inout PerkDuel.PeaFighterData, _ n: Int) {
        while d.iceCount.count < n { d.iceCount.append(0) }
        while d.iceLast.count < n { d.iceLast.append(-10_000) }
        while d.iceVolley.count < n { d.iceVolley.append(0) }
    }
}

// MARK: - Round flow and fighters

extension PerkDuel.PeaPerks {
    static func onRoundStart(_ state: inout State) {
        for i in state.fighters.indices { state.fighters[i].pea = PerkDuel.PeaFighterData() }
    }

    static func onFighterTick(_ state: inout State, _ i: Int, _ stats: Stats, _ effects: inout [GameEffect]) {
        var d = state.fighters[i].pea
        let f = state.fighters[i]
        let dt = PerkDuel.dt
        d.thornWait = max(0, d.thornWait - dt)
        d.panWait = max(0, d.panWait - dt)
        if f.reload <= 0 { d.fumbleExtra = 0 }
        if stats.counts.has(.sitDown) {
            d.still = !f.isRolling && f.vel.length < stillSpeed ? d.still + dt : 0
        }
        state.fighters[i].pea = d
    }

    static func isSitting(_ state: State, _ i: Int, _ c: PerkCounts) -> Bool {
        let n = c[.sitDown]
        guard n > 0 else { return false }
        let f = state.fighters[i]
        return !f.isRolling && f.pea.still >= sitDelay(n) - 1e-9
    }

    static func isHangry(hp: Double, maxHP: Double, _ c: PerkCounts) -> Bool {
        let n = c[.hangry]
        return n > 0 && maxHP > 0 && hp < hangryLine(n) * maxHP
    }

    // Hangry: run 15% faster (speed cap applies).
    static func adjustMove(_ state: State, _ i: Int, _ stats: Stats, _ move: inout PerkDuel.MoveTuning) {
        if isHangry(hp: state.fighters[i].hp, maxHP: stats.maxHP, stats.counts) {
            move.speed = max(move.speed, min(move.speed * 1.15, PerkDuel.Tuning.maxMoveSpeed))
        }
    }

    // Situational flick bonuses: Seasoning, Sit-Down Dinner, Bottom Scoop, Hangry.
    static func onFire(_ state: inout State, _ i: Int, _ stats: Stats, _ shot: inout Shot,
                       _ ctx: inout PerkDuel.FireContext) {
        let c = stats.counts
        let f = state.fighters[i]
        if c.has(.seasoning) && f.pea.seasoning > 0 {
            shot.damage *= 1 + seasoningStep(c[.seasoning]) * Double(f.pea.seasoning)
        }
        if isSitting(state, i, c) {
            shot.damage *= sitDamage(c[.sitDown])
            shot.vel *= 1.2
        }
        if c.has(.bottomOfTheBowl) && f.ammo <= scoopAmmo(c[.bottomOfTheBowl]) {
            shot.damage *= 2.2
            shot.radius = max(shot.radius, min(shot.radius * 1.7, PerkDuel.Tuning.maxShotRadius))
            shot.shove += 8
        }
        if isHangry(hp: f.hp, maxHP: stats.maxHP, c) && stats.fireInterval > 0 {
            let floor = PerkDuel.Tuning.minFireInterval / stats.fireInterval
            ctx.cooldownMul = min(ctx.cooldownMul, max(ctx.cooldownMul * 0.7, floor))
        }
    }

    // Seasoning: follow every launched volley until all its peas are gone.
    static func afterFire(_ state: inout State, _ i: Int, _ stats: Stats, _ shot: Shot) {
        guard stats.counts.has(.seasoning), shot.id != 0, shot.volley != 0 else { return }
        var d = state.fighters[i].pea
        guard !d.volleys.contains(shot.volley) else { return }
        d.volleys.append(shot.volley)
        d.volleyHit.append(false)
        if d.volleys.count > maxTrackedVolleys {
            d.volleys.removeFirst()
            d.volleyHit.removeFirst()
        }
        state.fighters[i].pea = d
    }
}

// MARK: - Peas in flight

extension PerkDuel.PeaPerks {
    static func onShotTick(_ state: inout State, _ shot: inout Shot) {
        let owner = shot.owner
        // Ladle Return: steer at the owner's current spot.
        if shot.returning, living(state, owner) {
            let to = state.fighters[owner].pos - shot.pos
            if to.lengthSquared > 1e-9 { shot.vel = to.normalized * shot.vel.length }
        }
        guard !shot.noProc else { return }
        let c = counts(state, owner)
        // Long Simmer: the pea grows with distance (up to +40%, not past the pea-size cap unless already there).
        if c.has(.longSimmer) {
            let frac = min(shot.travelled / simmerReach, 1)
            let g = 1 + simmerGrowth * frac
            let base = shot.radius / max(shot.pea.simmerGrowth, 1e-6)
            shot.radius = max(base, min(base * g, PerkDuel.Tuning.maxShotRadius))
            shot.pea.simmerGrowth = shot.radius / base
        }
        // Drying Rack: hang once, 0.3 s after the flick.
        if c.has(.dryingRack) && !shot.pea.hung && !shot.returning && shot.age >= hangDelay - 1e-9 {
            shot.pea.hung = true
            shot.hangLeft = hangTime
        }
        // Steam Peas: out of the clutter it passed through.
        if shot.pea.steam == 1 {
            let blockers = state.blockers
            let k = shot.pea.steamObstacle
            if !blockers.indices.contains(k) || blockers[k].contact(center: shot.pos, radius: shot.radius) == nil {
                shot.pea.steam = 2
            }
        }
    }

    static func onShotContact(_ state: inout State, _ shot: inout Shot, _ contact: Contact, isEdge: Bool) -> Bool {
        let c = counts(state, shot.owner)
        if c.has(.croutonCrumble) {
            shot.pea.contactNormal = contact.normal
            shot.pea.contactPoint = contact.point
        }
        guard c.has(.steamPeas), !isEdge, !shot.noProc else { return false }
        let blockers = state.blockers
        switch shot.pea.steam {
        case 0:
            // First clutter contact: pass through this one piece, 30% softer.
            var best = -1
            var depth = -1.0
            for (k, o) in blockers.enumerated() {
                if let hit = o.contact(center: shot.pos, radius: shot.radius), hit.depth > depth {
                    best = k
                    depth = hit.depth
                }
            }
            guard best >= 0 else { return false }
            shot.pea.steam = 1
            shot.pea.steamObstacle = best
            shot.damage *= steamFactor
            return true
        case 1:
            // Still inside it: only a second piece of clutter stops the pea.
            for (k, o) in blockers.enumerated() where k != shot.pea.steamObstacle {
                if o.contact(center: shot.pos, radius: shot.radius) != nil { return false }
            }
            return true
        default:
            return false
        }
    }

    static func onShotEnd(_ state: inout State, _ shot: inout Shot, _ reason: PerkDuel.ShotEnd) -> Bool {
        let owner = shot.owner
        switch reason {
        case .expired:
            // Ladle Return: a pea that ran out of life flies back.
            guard !shot.noProc, !shot.returning, isPlainKind(shot.kind), living(state, owner) else { return false }
            let n = counts(state, owner)[.ladleReturn]
            guard n > 0 else { return false }
            let to = state.fighters[owner].pos - shot.pos
            let speed = max(shot.vel.length, 1) * returnSpeed
            shot.returning = true
            shot.hit = []
            shot.homing = 0
            shot.hitsOwner = false
            shot.hangLeft = 0
            shot.life = returnLife
            shot.vel = (to.lengthSquared > 1e-9 ? to.normalized : -shot.vel.normalized) * speed
            if n < 2 { shot.damage *= 0.7 }
            return true
        case .wall:
            // Crouton Crumble: a fixed fan of crumbs around the bounce-off direction.
            guard !shot.noProc, isPlainKind(shot.kind) else { return false }
            let n = counts(state, owner)[.croutonCrumble]
            guard n > 0 else { return false }
            let normal = shot.pea.contactNormal
            let point = normal == .zero ? shot.pos : shot.pea.contactPoint
            let out = normal == .zero ? -shot.vel.normalized : shot.vel.reflected(normal: normal).normalized
            let pieces = n >= 2 ? 5 : 3
            let speed = shot.vel.length * 0.75
            var crumb = extra(from: shot)
            crumb.radius = 2.5
            crumb.damage = shot.damage * 0.4
            crumb.life = 0.35
            crumb.shove = 0
            crumb.kind = PerkDuel.ShotKind.plain.rawValue
            for k in 0..<pieces {
                let a = out.angle - crumbSpread + 2 * crumbSpread * Double(k) / Double(pieces - 1)
                var piece = crumb
                piece.vel = Vec2(angle: a, length: speed)
                piece.pos = point + (normal == .zero ? .zero : normal * 3.5)
                PerkDuel.spawnShot(&state, piece)
            }
            PerkDuel.addPop(&state, at: point, .crumble)
            return false
        case .spent:
            return false
        }
    }
}

// MARK: - The hit pipeline

extension PerkDuel.PeaPerks {
    // Pan Parry: bat a front hit back at its shooter.
    static func tryParry(_ state: inout State, _ i: Int, _ hit: PerkDuel.Hit) -> Bool {
        guard hit.source == .pea, let shot = hit.shot, let s = hit.shooter, s != i else { return false }
        let n = counts(state, i)[.panParry]
        let f = state.fighters[i]
        guard n > 0, f.pea.panWait <= 0, !f.isRolling else { return false }
        let from = shot.vel.lengthSquared > 1e-9 ? -shot.vel.normalized : (shot.pos - f.pos).normalized
        guard from.dot(Vec2(angle: f.aim)) >= parryCone - 1e-9 else { return false }
        let stats = f.stats
        let aimAt = living(state, s) ? state.fighters[s].pos : f.pos + from * 100
        var dir = (aimAt - f.pos).normalized
        if dir.lengthSquared < 0.5 { dir = from }
        var back = extra(from: shot)
        back.owner = f.seat
        back.kind = PerkDuel.ShotKind.parried.rawValue
        back.volley = 0
        back.pos = f.pos + dir * (stats.radius + shot.radius + 1)
        back.vel = dir * stats.shotSpeed
        back.life = stats.shotLife
        back.slow = 0
        back.lifesteal = 0
        back.cutsBlocks = false
        PerkDuel.spawnShot(&state, back)
        state.fighters[i].pea.panWait = panRecharge(n)
        PerkDuel.addPop(&state, at: f.pos + dir * stats.radius, .parry)
        return true
    }

    // Shooter bonuses: Long Simmer, Sweet Revenge; Noodle Lasso turns the push into a pull.
    static func adjustHit(_ state: State, _ hit: inout PerkDuel.Hit, target: Int) {
        guard let s = hit.shooter, s != target, hit.source.isPea, state.fighters.indices.contains(s),
              hit.shot?.rare.plain != true else { return }   // Sous Chef / Salt Mill peas: no perk effects
        let c = counts(state, s)
        let shot = hit.shot
        let isThorn = shot?.kind == PerkDuel.ShotKind.thorn.rawValue
        if let shot, !shot.noProc, c.has(.longSimmer) {
            hit.amount *= simmerFactor(c[.longSimmer], travelled: shot.travelled)
        }
        if c.has(.sweetRevenge), !isThorn, state.fighters[s].pea.revengeSeat == target {
            hit.amount *= revengeBonus(c[.sweetRevenge])
        }
        if c.has(.noodleLasso), hit.source == .pea, state.fighters.indices.contains(target) {
            let to = state.fighters[s].pos - state.fighters[target].pos
            let gap = to.length - state.fighters[s].stats.radius - state.fighters[target].stats.radius
            hit.dir = to.normalized
            hit.knock = 0
            hit.shove = max(0, min(lassoPull + max(0, hit.shove), gap))
        }
    }

    // On-hit statuses: Hot Sauce, Ice Cube, Taste Test, Butterfingers; Seasoning's volley bookkeeping.
    static func onHit(_ state: inout State, _ hit: PerkDuel.Hit, target: Int, dealt: Double) {
        guard let s = hit.shooter, hit.source.isPea, state.fighters.indices.contains(s),
              hit.shot?.rare.plain != true else { return }   // Sous Chef / Salt Mill peas: no perk effects
        let c = counts(state, s)
        let volley = hit.volley

        if c.has(.seasoning), volley != 0, let k = state.fighters[s].pea.volleys.firstIndex(of: volley),
           !state.fighters[s].pea.volleyHit[k] {
            state.fighters[s].pea.volleyHit[k] = true
            state.fighters[s].pea.seasoning = min(5, state.fighters[s].pea.seasoning + 1)
        }
        guard state.fighters.indices.contains(target) else { return }
        if c.has(.hotSauce) {
            let n = c[.hotSauce]
            PerkDuel.applyBurn(&state, target, dps: burnDPS(n), seconds: burnSeconds(n), owner: s)
        }
        if c.has(.tasteTest) {
            PerkDuel.applyMark(&state, target, bonus: markBonus(c[.tasteTest]), seconds: 3)
        }
        if c.has(.iceCube) { iceHit(&state, shooter: s, target: target, volley: volley, n: c[.iceCube]) }
        if c.has(.butterfingers) && state.fighters[target].alive {
            fumble(&state, target, n: c[.butterfingers])
        }
    }

    static func iceHit(_ state: inout State, shooter s: Int, target t: Int, volley: Int, n: Int) {
        var d = state.fighters[s].pea
        ensureSeats(&d, max(state.fighters.count, t + 1))
        if volley != 0 && d.iceVolley[t] == volley { return }   // one count per volley
        let now = state.roundSteps
        if now - d.iceLast[t] > iceWindowSteps { d.iceCount[t] = 0 }
        d.iceCount[t] += 1
        d.iceLast[t] = now
        d.iceVolley[t] = volley
        if d.iceCount[t] >= iceThreshold(n) {
            if PerkDuel.applyFreeze(&state, t, seconds: 0.5) {
                d.iceCount[t] = 0
                PerkDuel.addPop(&state, at: state.fighters[t].pos, .crack, data: 1)
            } else {
                d.iceCount[t] = iceThreshold(n) - 1   // immune for now: the next hit tries again
            }
        }
        state.fighters[s].pea = d
    }

    static func fumble(_ state: inout State, _ t: Int, n: Int) {
        var f = state.fighters[t]
        var dropped = false
        if f.reload > 0 {
            let add = min(0.25, 1 - f.pea.fumbleExtra)
            if add > 1e-9 {
                f.reload += add
                f.pea.fumbleExtra += add
                dropped = true
            }
        } else if f.ammo > 0 {
            f.ammo = max(0, f.ammo - n)
            if f.ammo == 0 { f.reload = f.stats.reloadTime }
            dropped = true
        }
        state.fighters[t] = f
        if dropped { PerkDuel.addPop(&state, at: f.pos, .drop) }
    }

    // On-hurt: Sweet Revenge remembers the shooter; Prickly Pear throws thorns back.
    static func onHurt(_ state: inout State, _ i: Int, _ hit: PerkDuel.Hit, dealt: Double) {
        guard hit.source.isPea, let s = hit.shooter, s != i, state.fighters.indices.contains(s) else { return }
        let c = counts(state, i)
        if c.has(.sweetRevenge) { state.fighters[i].pea.revengeSeat = s }
        guard c.has(.pricklyPear), hit.source == .pea, state.fighters[i].alive,
              state.fighters[i].pea.thornWait <= 0,
              hit.shot?.kind != PerkDuel.ShotKind.thorn.rawValue else { return }
        let f = state.fighters[i]
        let stats = f.stats
        let aimAt = state.fighters[s].pos
        let base = (aimAt - f.pos).lengthSquared > 1e-9 ? (aimAt - f.pos).angle : f.aim
        let count = c[.pricklyPear] >= 2 ? 5 : 3
        for k in 0..<count {
            let a = base - thornSpread + 2 * thornSpread * Double(k) / Double(count - 1)
            var thorn = extra(from: PerkDuel.makeShot(state, i, stats: stats, angle: a))
            thorn.kind = PerkDuel.ShotKind.thorn.rawValue
            thorn.radius = 2
            thorn.pos = f.pos + Vec2(angle: a, length: stats.radius + 3)
            thorn.vel = Vec2(angle: a, length: stats.shotSpeed * 1.4)
            thorn.damage = thornDamage
            thorn.life = 0.6
            thorn.slow = 0
            thorn.lifesteal = 0
            thorn.shove = 0
            thorn.knock = 0
            thorn.volley = 0
            PerkDuel.spawnShot(&state, thorn)
        }
        state.fighters[i].pea.thornWait = thornCooldown
    }
}

// MARK: - World

extension PerkDuel.PeaPerks {
    static func onTick(_ state: inout State, _ stats: [Stats], _ effects: inout [GameEffect]) {
        catchReturningPeas(&state, stats)
        settleVolleys(&state)
        panicPickles(&state, stats)
    }

    /// Ladle Return: a pea flying back that reaches its owner goes back in the bowl.
    static func catchReturningPeas(_ state: inout State, _ stats: [Stats]) {
        for k in state.shots.indices where state.shots[k].returning && !state.shots[k].dead {
            let o = state.shots[k].owner
            guard living(state, o), stats.indices.contains(o) else { continue }
            let reach = stats[o].radius + state.shots[k].radius + 2
            guard state.shots[k].pos.distance(to: state.fighters[o].pos) <= reach else { continue }
            state.shots[k].dead = true
            var f = state.fighters[o]
            f.ammo = min(stats[o].magazine, f.ammo + 1)
            if f.ammo >= stats[o].magazine { f.reload = 0 }
            state.fighters[o] = f
        }
    }

    /// Seasoning: a volley with no peas left that never hit resets the level.
    static func settleVolleys(_ state: inout State) {
        for i in state.fighters.indices where !state.fighters[i].pea.volleys.isEmpty {
            var d = state.fighters[i].pea
            var k = 0
            while k < d.volleys.count {
                let v = d.volleys[k]
                let flying = state.shots.contains { $0.volley == v && !$0.dead && $0.owner == i }
                    || state.spawned.contains { $0.volley == v && $0.owner == i }
                if flying {
                    k += 1
                } else {
                    if !d.volleyHit[k] { d.seasoning = 0 }
                    d.volleys.remove(at: k)
                    d.volleyHit.remove(at: k)
                }
            }
            state.fighters[i].pea = d
        }
    }

    /// Panic Pickle: the first drop under 30% health in a round blasts rivals and rival peas away.
    static func panicPickles(_ state: inout State, _ stats: [Stats]) {
        for i in state.fighters.indices where living(state, i) && stats.indices.contains(i) {
            let n = stats[i].counts[.panicPickle]
            let f = state.fighters[i]
            guard n > 0, !f.pea.pickleUsed, f.hp > 0, f.hp < 0.3 * stats[i].maxHP else { continue }
            state.fighters[i].pea.pickleUsed = true
            let r = pickleRadius(n)
            let center = f.pos
            for j in state.fighters.indices where j != i && living(state, j) && stats.indices.contains(j) {
                let g = state.fighters[j]
                guard !g.isRolling, g.untouchable <= 0, g.pos.distance(to: center) <= r + stats[j].radius else { continue }
                var hit = PerkDuel.Hit(source: .blast, shooter: i, amount: pickleDamage(n))
                let away = g.pos - center
                hit.dir = away.lengthSquared > 1e-9 ? away.normalized : Vec2(angle: f.aim)
                hit.shove = pickleShove
                PerkDuel.hurt(&state, j, hit)
            }
            for k in state.shots.indices where state.shots[k].owner != f.seat && !state.shots[k].dead
                && state.shots[k].pos.distance(to: center) <= r {
                state.shots[k].dead = true
            }
            state.spawned.removeAll { $0.owner != f.seat && $0.pos.distance(to: center) <= r }
            PerkDuel.addPop(&state, at: center, .pickle)
        }
    }

    // Clean Plate: a credited splat heals, fills the bowl and readies the roll.
    static func onKnockout(_ state: inout State, _ victim: Int, credited: Int?, _ effects: inout [GameEffect]) {
        guard let k = credited, living(state, k) else { return }
        let n = counts(state, k)[.cleanPlate]
        guard n > 0 else { return }
        let stats = state.fighters[k].stats
        PerkDuel.heal(&state, k, n >= 2 ? 60 : 40)
        state.fighters[k].ammo = stats.magazine
        state.fighters[k].reload = 0
        state.fighters[k].rollCharges = stats.rollCharges
        state.fighters[k].dodgeCooldown = 0
        PerkDuel.addPop(&state, at: state.fighters[k].pos, .pickle, data: 1)
    }
}

// MARK: - Snapshot

extension PerkDuel.PeaPerks {
    static func decorate(_ view: inout PerkDuel.FighterView, _ state: State, _ i: Int) {
        let c = counts(state, i)
        let f = state.fighters[i]
        var fl = view.flags ?? 0
        if c.has(.panParry) && f.pea.panWait <= 0 && f.alive { fl |= PerkDuel.FighterFlag.panReady }
        if isSitting(state, i, c) && f.alive { fl |= PerkDuel.FighterFlag.sitting }
        if c.has(.seasoning) {
            fl &= ~PerkDuel.FighterFlag.seasoningMask
            fl |= (min(max(f.pea.seasoning, 0), 5) << PerkDuel.FighterFlag.seasoningShift) & PerkDuel.FighterFlag.seasoningMask
        }
        view.flags = fl == 0 ? nil : fl
    }
}

// MARK: - Bots

extension PerkDuel.PeaPerks {
    static func botMoveTerm(_ scene: PerkDuel.BotScene, probe: Vec2) -> Double {
        guard let target = scene.target else { return 0 }
        let c = scene.myPerks
        let me = scene.me.position
        let now = me.distance(to: target.position)
        let then = probe.distance(to: target.position)
        var score = 0.0
        // Long Simmer: keep 160–240 px away.
        if c.has(.longSimmer) {
            let off = max(0, abs(then - 200) - 40)
            score += off == 0 ? 0.5 : -min(off, 120) / 120 * 0.5
        }
        // Noodle Lasso and an active Hangry close in.
        let hangry = isHangry(hp: Double(scene.me.hp), maxHP: Double(scene.me.maxHP), c)
        if c.has(.noodleLasso) || hangry {
            score += (now - then) / 26 * (hangry ? 0.4 : 0.3)
        }
        // Sit-Down Dinner: stand still with a clear line in range (incoming peas still push the bot away).
        if c.has(.sitDown), probe.distance(to: me) < 1 {
            let range = scene.stats.shotSpeed * scene.stats.shotLife * 0.9
            if now < range, PerkDuel.Arena.clearLine(me, target.position, inflate: scene.stats.shotRadius,
                                                    obstacles: scene.view.blockers) {
                score += 0.7
            }
        }
        return score
    }

    /// Steam Peas fire through one piece of clutter; Drying Rack fires close with no lead; Bottom Scoop keeps
    /// the last pea for a clear line; a ready Pan Parry stands its ground instead of rolling.
    static func botAdjustFire(_ scene: PerkDuel.BotScene, _ fire: inout Bool, _ lead: inout Double,
                              _ suppressRoll: inout Bool) {
        let c = scene.myPerks
        if c.has(.panParry) && scene.me.has(PerkDuel.FighterFlag.panReady) { suppressRoll = true }
        guard let target = scene.target else { return }
        let me = scene.me.position
        let dist = me.distance(to: target.position)
        let range = scene.stats.shotSpeed * scene.stats.shotLife * 0.9
        let blockers = scene.view.blockers
        let blocking = blockers.filter { $0.blocks(me, target.position, inflate: scene.stats.shotRadius) }.count
        if c.has(.steamPeas) && !fire && dist < range && blocking == 1 { fire = true }
        if c.has(.dryingRack) {
            lead = 0
            fire = fire && dist <= 120
        }
        let scoop = c[.bottomOfTheBowl]
        if scoop > 0 && fire && scene.me.ammo <= scoopAmmo(scoop)
            && blocking > (c.has(.steamPeas) ? 1 : 0) {
            fire = false
        }
    }

    static func botTargetTerm(_ scene: PerkDuel.BotScene, rival: PerkDuel.FighterView, seat: Int) -> Double {
        // Steam Peas: one piece of clutter in the way is no cover.
        guard scene.myPerks.has(.steamPeas) else { return 0 }
        let me = scene.me.position
        let blocking = scene.view.blockers.filter { $0.blocks(me, rival.position, inflate: 0) }.count
        return blocking == 1 ? -100 : 0
    }
}
