import Foundation
import GameCore
import RealtimeKit

// MARK: - Statuses, the hit pipeline and shared helpers (Foundation)

extension PerkDuel {
    /// Burn, freeze, mark and soggy on one fighter. Iron Stomach (`Stats.statusImmune`) ignores all of them.
    public struct StatusBlock: Codable, Sendable, Equatable {
        /// One burn per fighter: the strongest dps wins, the timer refreshes. Blocks regen; a roll clears it.
        public var burnDPS: Double = 0
        public var burnTime: Double = 0
        public var burnOwner: Int?
        /// Frozen: can't move or flick. A roll breaks it.
        public var freezeTime: Double = 0
        /// No new freeze while this runs (0.5 s freeze + 3 s).
        public var freezeImmune: Double = 0
        /// Extra damage taken from every source (0.2 = +20%); only the highest active mark counts.
        public var markBonus: Double = 0
        public var markTime: Double = 0
        /// The next `soggyCount` flicks (within `soggyTime`) are soggy: 50% damage, 80% speed.
        public var soggyCount = 0
        public var soggyTime: Double = 0

        public init() {}

        public var burning: Bool { burnTime > 0 && burnDPS > 0 }
        public var frozen: Bool { freezeTime > 0 }
        public var marked: Bool { markTime > 0 && markBonus > 0 }
        public var soggy: Bool { soggyCount > 0 && soggyTime > 0 }

        /// Counts every timer down by `dt`.
        mutating func tick(_ dt: Double) {
            burnTime = max(0, burnTime - dt)
            if burnTime == 0 { burnDPS = 0; burnOwner = nil }
            freezeTime = max(0, freezeTime - dt)
            freezeImmune = max(0, freezeImmune - dt)
            markTime = max(0, markTime - dt)
            if markTime == 0 { markBonus = 0 }
            soggyTime = max(0, soggyTime - dt)
            if soggyTime == 0 { soggyCount = 0 }
        }
    }

    /// `fl` bits (spec §3.1). Foundation sets 0, 1, 3, 7, 8, 11, 17; packages set the rest in `decorate`.
    public enum FighterFlag {
        public static let dodging = 1 << 0
        public static let slowed = 1 << 1
        public static let hidden = 1 << 2
        public static let burning = 1 << 3
        public static let timeBubble = 1 << 4
        public static let melonReady = 1 << 5
        public static let toasting = 1 << 6
        public static let frozen = 1 << 7
        public static let marked = 1 << 8
        public static let panReady = 1 << 9
        public static let sitting = 1 << 10
        public static let secondRoll = 1 << 11
        public static let shavePrimed = 1 << 12
        /// Seasoning level 0–5 in bits 13–15.
        public static let seasoningShift = 13
        public static let seasoningMask = 0b111 << 13
        public static let hotPotato = 1 << 16
        public static let soggy = 1 << 17
    }

    // MARK: Status helpers (all no-ops on Iron Stomach)

    static func immune(_ state: State, _ i: Int) -> Bool { state.fighters[i].stats.statusImmune }

    /// Sets fighter `i` burning. Returns false when immune.
    @discardableResult
    static func applyBurn(_ state: inout State, _ i: Int, dps: Double, seconds: Double, owner: Int?) -> Bool {
        guard !immune(state, i) else { return false }
        var s = state.fighters[i].status
        if dps >= s.burnDPS || !s.burning {
            s.burnDPS = dps
            s.burnOwner = owner
        }
        s.burnTime = max(s.burnTime, seconds)
        state.fighters[i].status = s
        return true
    }

    /// Freezes fighter `i` unless immune or inside the 3 s freeze immunity. Returns true when frozen.
    @discardableResult
    static func applyFreeze(_ state: inout State, _ i: Int, seconds: Double = 0.5) -> Bool {
        guard !immune(state, i), state.fighters[i].status.freezeImmune <= 0 else { return false }
        state.fighters[i].status.freezeTime = seconds
        state.fighters[i].status.freezeImmune = seconds + 3
        return true
    }

    /// Marks fighter `i` (+`bonus` damage taken). A weaker mark never replaces a stronger live one.
    @discardableResult
    static func applyMark(_ state: inout State, _ i: Int, bonus: Double, seconds: Double) -> Bool {
        guard !immune(state, i) else { return false }
        var s = state.fighters[i].status
        if !s.marked || bonus > s.markBonus {
            s.markBonus = bonus
            s.markTime = seconds
        } else if bonus == s.markBonus {
            s.markTime = max(s.markTime, seconds)
        }
        state.fighters[i].status = s
        return true
    }

    @discardableResult
    static func applySlow(_ state: inout State, _ i: Int, seconds: Double) -> Bool {
        guard !immune(state, i) else { return false }
        state.fighters[i].slowTime = max(state.fighters[i].slowTime, seconds)
        return true
    }

    /// The next `count` flicks within `seconds` are soggy.
    @discardableResult
    static func applySoggy(_ state: inout State, _ i: Int, count: Int, seconds: Double) -> Bool {
        guard !immune(state, i) else { return false }
        state.fighters[i].status.soggyCount = max(state.fighters[i].status.soggyCount, count)
        state.fighters[i].status.soggyTime = max(state.fighters[i].status.soggyTime, seconds)
        return true
    }

    // MARK: Movement helpers

    /// Moves fighter `i` directly by `px` along `dir`, then out of clutter (Cast Iron Pan: no-op). Returns true
    /// when clutter or the edge stopped part of the shove.
    @discardableResult
    static func shove(_ state: inout State, _ i: Int, _ dir: Vec2, _ px: Double) -> Bool {
        guard px != 0, dir.lengthSquared > 1e-12 else { return false }
        let stats = state.fighters[i].stats
        guard !stats.shoveImmune else { return false }
        let wanted = state.fighters[i].pos + dir.normalized * px
        var p = wanted
        state.arena.resolve(&p, radius: stats.radius, obstacles: state.blockers)
        state.fighters[i].pos = p
        return p.distance(to: wanted) > 0.5
    }

    /// Heals fighter `i` by `amount` × their `healingMul` (pass `ignoringMul` for Back for Seconds / Reheat).
    static func heal(_ state: inout State, _ i: Int, _ amount: Double, ignoringMul: Bool = false) {
        guard amount > 0, state.fighters[i].alive else { return }
        let stats = state.fighters[i].stats
        let gain = amount * (ignoringMul ? 1 : stats.healingMul)
        state.fighters[i].hp = min(stats.maxHP, state.fighters[i].hp + gain)
    }

    /// A health cost or drain (Ghost Pepper, Double Espresso): never below 1 HP, doesn't reset `sinceHurt`.
    static func payHealth(_ state: inout State, _ i: Int, _ amount: Double) {
        state.fighters[i].hp = max(min(state.fighters[i].hp, 1), state.fighters[i].hp - amount)
    }

    // MARK: Peas

    /// Live peas owned by `seat` (in flight plus made this step).
    static func peaCount(_ state: State, owner seat: Int) -> Int {
        var n = 0
        for s in state.shots where s.owner == seat && !s.dead { n += 1 }
        for s in state.spawned where s.owner == seat { n += 1 }
        return n
    }

    /// Queues a new pea (it moves from the next step on, or this step when made by a flick). Enforces the
    /// per-owner cap of 14 (refused: returns nil) and the table cap of 40 (the biggest owner's oldest pea goes).
    /// Gives it a fresh id; returns the id.
    @discardableResult
    static func spawnShot(_ state: inout State, _ shot: Shot) -> Int? {
        guard peaCount(state, owner: shot.owner) < Tuning.maxShotsPerOwner else { return nil }
        let live = state.shots.reduce(0) { $0 + ($1.dead ? 0 : 1) } + state.spawned.count
        if live >= Tuning.maxShots {
            var counts = Array(repeating: 0, count: max(state.fighters.count, 1))
            for s in state.shots where !s.dead && counts.indices.contains(s.owner) { counts[s.owner] += 1 }
            guard let biggest = counts.indices.max(by: { counts[$0] < counts[$1] || counts[$0] == counts[$1] && $0 > $1 }),
                  let k = state.shots.firstIndex(where: { $0.owner == biggest && !$0.dead }) else { return nil }
            state.shots[k].dead = true
        }
        var s = shot
        s.id = state.nextShotID
        state.nextShotID = state.nextShotID % Tuning.maxShotID + 1
        state.spawned.append(s)
        return s.id
    }

    /// Drops dead peas and moves this step's new ones into `shots`.
    static func flushSpawned(_ state: inout State) {
        state.shots.removeAll { $0.dead }
        state.shots += state.spawned
        state.spawned = []
    }

    /// A plain pea from fighter `i` along `angle` with their stats (no hooks run). For package extras.
    static func makeShot(_ state: State, _ i: Int, stats: Stats, angle: Double, from origin: Vec2? = nil) -> Shot {
        let f = state.fighters[i]
        let dir = Vec2(angle: angle)
        return Shot(id: 0, owner: f.seat, pos: origin ?? f.pos + dir * (stats.radius + stats.shotRadius + 1),
                    vel: dir * stats.shotSpeed, radius: stats.shotRadius, damage: stats.damage,
                    bounces: stats.bounces, pierce: stats.pierce, life: stats.shotLife, splits: stats.splits,
                    homing: stats.homing, splash: stats.splash, slow: stats.slow, knock: stats.knockback,
                    lifesteal: stats.lifesteal, shove: stats.shove)
    }

    // MARK: The hit pipeline (spec §3.2)

    /// A hit from a pea: everything the pea carries.
    static func peaHit(_ shot: Shot, amount: Double, source: HitSource = .pea, dir: Vec2) -> Hit {
        var hit = Hit(source: source, shooter: shot.owner, amount: amount)
        hit.dir = dir
        hit.knock = source == .pea ? shot.knock : shot.knock * 0.5
        hit.shove = source == .pea ? shot.shove : 0
        hit.slow = shot.slow
        hit.lifesteal = shot.lifesteal
        hit.legendary = shot.legendary
        hit.cutsBlocks = shot.cutsBlocks
        hit.shot = shot
        return hit
    }

    /// Damages fighter `i`, in order: (1) bubbles, (2) parry, (3) damage multipliers and cap, (4) death
    /// prevention, (5) health, credit, statuses, shove, lifesteal, (6) the shooter's on-hit hooks, (7) the
    /// target's on-hurt hooks.
    @discardableResult
    static func hurt(_ state: inout State, _ i: Int, _ hitIn: Hit) -> HitResult {
        guard state.fighters.indices.contains(i), state.fighters[i].alive, state.fighters[i].isPresent else {
            return .ignored
        }
        var hit = hitIn
        let selfHit = hit.shooter == i
        if hit.source == .cost {
            payHealth(&state, i, hit.amount)
            return .dealt(hit.amount)
        }
        // 1. Bubbles.
        if hit.source.isPea && !hit.cutsBlocks && state.fighters[i].shield > 0 {
            state.fighters[i].shield -= 1
            addPop(&state, at: state.fighters[i].pos, .shield)
            return .blocked
        }
        // 2. Front parry.
        if hit.source == .pea && !hit.cutsBlocks && !selfHit {
            for p in perkPackages where p.tryParry(&state, i, hit) { return .parried }
        }
        // 3. Damage: shooter bonuses, then the target's damage taken × mark, then the cap.
        if hit.shooter != nil {
            for p in perkPackages { p.adjustHit(state, &hit, target: i) }
        }
        let target = state.fighters[i]
        let stats = target.stats
        let mark = target.status.marked ? 1 + target.status.markBonus : 1
        var amount = max(0, hit.amount) * (stats.damageTakenMul * mark).clamped(0.5, 1.6)
        if hit.source.isPea { amount = min(amount, hit.legendary ? 100 : 80) }
        // 4. Death prevention.
        if target.hp - amount <= 0 {
            for p in perkPackages where p.preventFatalHit(&state, i, hit) { return .prevented }
        }
        // 5. Apply.
        state.fighters[i].hp -= amount
        state.fighters[i].sinceHurt = 0
        if let s = hit.shooter, !selfHit {
            state.fighters[i].lastHitBy = s
            state.fighters[i].lastHitAt = state.roundSteps
        }
        if hit.slow > 0 { applySlow(&state, i, seconds: hit.slow) }
        if hit.knock > 0 && !stats.shoveImmune { state.fighters[i].vel += hit.dir * hit.knock }
        if hit.shove != 0 {
            let bumped = shove(&state, i, hit.dir, hit.shove)
            // Spatula: a shove into clutter stings.
            if bumped, let s = hit.shooter, !selfHit, state.fighters[s].stats.counts.has(.spatula) {
                state.fighters[i].hp -= 5
                amount += 5
            }
        }
        if hit.source.isPea, hit.lifesteal > 0, let s = hit.shooter, !selfHit,
           state.fighters[s].alive, state.fighters[s].isPresent {
            heal(&state, s, amount * hit.lifesteal)
        }
        // 6–7. Hooks.
        if let s = hit.shooter, !selfHit, state.fighters.indices.contains(s) {
            for p in perkPackages { p.onHit(&state, hit, target: i, dealt: amount) }
        }
        for p in perkPackages { p.onHurt(&state, i, hit, dealt: amount) }
        return .dealt(amount)
    }

    // MARK: Flags

    /// Foundation's `fl` bits for fighter `i`.
    static func foundationFlags(_ f: Fighter, _ stats: Stats) -> Int {
        var fl = 0
        if f.dodgeTime > 0 { fl |= FighterFlag.dodging }
        if f.slowTime > 0 { fl |= FighterFlag.slowed }
        if f.status.burning { fl |= FighterFlag.burning }
        if f.status.frozen { fl |= FighterFlag.frozen }
        if f.status.marked { fl |= FighterFlag.marked }
        if f.status.soggy { fl |= FighterFlag.soggy }
        if stats.rollCharges > 1 && f.rollCharges >= 2 { fl |= FighterFlag.secondRoll }
        return fl
    }

    /// Which spoon indicator to draw for a set of flags (at most one; priority pan > shave > melon). Bottom Scoop
    /// and Seasoning are drawn only when this returns nil (they aren't flags).
    public static func spoonIndicator(_ flags: Int) -> Int? {
        for bit in [FighterFlag.panReady, FighterFlag.shavePrimed, FighterFlag.melonReady] where flags & bit != 0 {
            return bit
        }
        return nil
    }
}
