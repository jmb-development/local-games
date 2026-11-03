import Foundation
import GameCore
import RealtimeKit

// MARK: - Package D: rare and legendary specials (perks 101, 103, 104, 106–111, 113–119)
//
// Owned by its package. Hooks from `PerkPackage` (PerkDuel+Hooks.swift) live in `RarePerks`. Per-fighter / per-pea /
// per-table scratch lives in the three structs below. All timers are whole steps (30 Hz) so they never drift.
// The matching drawing lives in DuelCanvas+RarePerks.swift.
//
// Counterplay, perk by perk (spec §4 Package D):
// - Drain Plughole: the plughole pea is slow and dark; the 60 px/s pull is half a walk, rolling ignores it.
// - Back for Seconds: the toaster sits still for 1.5 s; camp the spot, it comes back at 30% and can't flick at once.
// - Watermelon Lob: the ready ring shows; the melon is slow; a bubble eats it whole.
// - Sous Chef: 40 HP, can't roll, shoot it first.
// - Copycat Cook: the leader's build is public; take stats to give nothing away.
// - Two Spoons: half-damage peas; bubbles soak them.
// - Salt Mill: 30 HP; break line of sight.
// - Gummy Bounce: stay off walls.  Cling Wrap: spread out.  Bendy Straw: roll late.
// - Pepper Sneeze: step out of the cloud before flicking.  Cutting Board: walk round it, 4 s.
// - Oven Mitts: wilting still applies.  Hot Potato: run it into the thrower, or roll away from friends.
// - Soggy Cereal: wait 3 s.  Microwave Reheat: finish with burn, zone, mines; cover the old spot.

extension PerkDuel {
    enum RarePerks: PerkPackage {}

    /// Package scratch on every fighter (`Fighter.rare`). Reset each round.
    public struct RareFighterData: Codable, Sendable, Equatable {
        /// Drain Plughole: non-melon flicks this round (every 7th is a plughole).
        public var flicks = 0
        /// Two Spoons: flicks this round (every 2nd sends a free pea).
        public var spoonFlicks = 0
        /// Watermelon Lob: steps charged (ready at `RarePerks.melonSteps`).
        public var melonSteps = 0
        /// Back for Seconds: steps left as a toaster, whether it was used this round, steps before flicking again.
        public var toastSteps = 0
        public var toastUsed = false
        public var noFireSteps = 0
        /// Microwave Reheat: used this round, and a ring of (pos, hp) for the last 2 s.
        public var reheatUsed = false
        public var historyPos: [Vec2] = []
        public var historyHP: [Double] = []
        public var historyNext = 0
        /// Hot Potato thrower: steps charged (ready at 8 s).
        public var potatoCharge = 0
        /// Hot Potato carrier: fuse steps left (0 = not carrying), who threw it, steps before it can pass on.
        public var potatoFuse = 0
        public var potatoOwner: Int?
        public var potatoLock = 0
        /// Pepper Sneeze cooldown steps.
        public var sneezeSteps = 0
        /// Cutting Board: steps since the last board (starts ready).
        public var boardSteps = RarePerks.boardEvery
        public init() {}
    }

    /// Package scratch on every pea (`Shot.rare`).
    public struct RareShotData: Codable, Sendable, Equatable {
        /// Sous Chef peas and Salt Mill grains: no perk effects at all.
        public var plain = false
        /// Gummy Bounce pea, and how much it has grown (max +3).
        public var gummy = false
        public var grown = 0
        /// Bendy Straw pea and its heading after the last step.
        public var bendy = false
        public var heading: Double = 0
        /// A plughole pea that already opened its whirlpool.
        public var opened = false
        public init() {}
    }

    /// Package scratch on the table (`State.rare`).
    public struct RareStateData: Codable, Sendable, Equatable {
        /// Wins per fighter index at the last round start (to find who won the round since).
        public var winsAtStart: [Int] = []
        /// Seat that won the last round (Copycat Cook tie-break).
        public var lastWinnerSeat: Int?
        public init() {}
    }
}

// MARK: - Tuning and helpers

extension PerkDuel.RarePerks {
    typealias Fighter = PerkDuel.Fighter
    typealias Perk = PerkDuel.Perk
    typealias Hit = PerkDuel.Hit
    typealias TableObject = PerkDuel.TableObject
    typealias Kind = PerkDuel.TableObjectKind

    static let dt = PerkDuel.Tuning.dt
    static func steps(_ seconds: Double) -> Int { Int((seconds * PerkDuel.Tuning.stepRate).rounded()) }

    static let plugholeEvery = 7
    static let plugholeOpenAge = 0.7
    static let whirlpoolRadius: Double = 70
    static let whirlpoolLife = 1.6
    static let whirlpoolPull: Double = 60
    static let whirlpoolCore: Double = 14
    static let whirlpoolDPS: Double = 25

    static let toastTime = steps(1.5)
    static let toastNoFire = steps(0.4)
    static let toastHP = 0.3
    static let toastLateCutoff: Double = 3

    static let melonSteps = steps(8)
    static let melonDamage = 2.5
    static let melonRadius: Double = 12
    static let melonSpeed = 0.6
    static let melonShove: Double = 12
    static let seedSpread: [Double] = [-0.6, -0.2, 0.2, 0.6]

    static let chefHP: Double = 40
    static let chefRadius: Double = 7
    static let chefTrail: Double = 30

    static let millLife: Double = 5
    static let millHP: Double = 30
    static let millRadius: Double = 8
    static let millEvery = 0.5
    static let saltDamage: Double = 8
    static let saltSpeed: Double = 260 * PerkDuel.Tuning.reachScale
    static let saltRange: Double = 280 * PerkDuel.Tuning.reachScale

    static let clingTag = 1101
    static let potatoTag = 1117
    static let potatoCharge = steps(8)
    static let potatoFuse = steps(3)
    static let potatoPassLock = steps(0.5)
    static let potatoDamage: Double = 30
    static let potatoRadius: Double = 45

    static let sneezeCooldown = steps(4)
    static let cloudRadius: Double = 45
    static let cloudLife = 2.5
    static let cloudScatter = 0.5

    static let boardEvery = steps(10)
    static let boardLife: Double = 4

    static let bendRate: Double = 3
    static let decoyLure: Double = 120 * PerkDuel.Tuning.reachScale
    static let decoyCone = 0.35
    static let melonBotRange: Double = 170 * PerkDuel.Tuning.reachScale
    static let reheatSteps = 60

    /// How many of `p` fighter `f` holds this round (perks plus the Copycat loan).
    static func stacks(_ f: Fighter, _ p: Perk) -> Int {
        var n = 0
        for q in f.perks where q == p { n += 1 }
        if f.borrowed == p { n += 1 }
        return n
    }

    static func holds(_ f: Fighter, _ p: Perk) -> Bool { stacks(f, p) > 0 }

    /// True when fighter `i`'s next flick is a Watermelon Lob melon (for other packages' `onFire`: skip pellets).
    static func isMelonFlick(_ state: State, _ i: Int) -> Bool {
        let f = state.fighters[i]
        return f.rare.melonSteps >= melonSteps && holds(f, .watermelonLob)
    }

    /// True while fighter `i` is a Back for Seconds toaster.
    static func isToasting(_ state: State, _ i: Int) -> Bool { state.fighters[i].rare.toastSteps > 0 }

    /// A fighter that can be hit by package effects right now.
    static func targetable(_ f: Fighter) -> Bool { f.alive && f.isPresent && f.untouchable <= 0 }

    /// True when fighter `i` stands in a rival's pepper cloud.
    static func inRivalCloud(_ state: State, _ i: Int) -> Bool {
        let f = state.fighters[i]
        return state.objects.contains {
            $0.kind == .pepperCloud && $0.owner != f.seat && $0.pos.distance(to: f.pos) <= $0.radius
        }
    }

    /// A plain extra pea from fighter `i` (no perk effects), for the Sous Chef and the Salt Mill.
    static func plainShot(_ state: inout State, _ i: Int, stats: Stats, from: Vec2, angle: Double, speed: Double,
                          radius: Double, damage: Double, life: Double, kind: PerkDuel.ShotKind) -> Shot {
        var s = PerkDuel.makeShot(state, i, stats: stats, angle: angle, from: from)
        s.vel = Vec2(angle: angle, length: speed)
        s.radius = radius
        s.damage = damage
        s.life = life
        s.bounces = 0
        s.pierce = 0
        s.splits = 0
        s.homing = 0
        s.splash = 0
        s.slow = 0
        s.lifesteal = 0
        s.shove = 0
        s.knock = PerkDuel.Tuning.knockback * 0.4
        s.kind = kind.rawValue
        s.noProc = true
        s.rare.plain = true
        s.volley = state.nextVolley
        state.nextVolley = state.nextVolley % 1_000_000 + 1
        return s
    }

    /// Removes fighter seat `owner`'s objects of `kind` (one-per-player objects).
    static func removeOwned(_ state: inout State, owner: Int, where match: (Kind) -> Bool) {
        state.objects.removeAll { $0.owner == owner && match($0.kind) }
    }

    /// Opens (or moves) seat `owner`'s whirlpool at `pos`.
    static func openWhirlpool(_ state: inout State, owner: Int, at pos: Vec2) {
        removeOwned(&state, owner: owner) { $0 == .whirlpool }
        let p = Vec2(min(max(pos.x, 0), state.arena.width), min(max(pos.y, 0), state.arena.height))
        PerkDuel.addObject(&state, TableObject(kind: .whirlpool, pos: p, owner: owner, life: whirlpoolLife,
                                               radius: whirlpoolRadius))
    }

    /// The fighter index of the rival Copycat Cook borrows from, and the perk, or nil.
    static func copycatLoan(_ state: State, _ i: Int) -> Perk? {
        let me = state.fighters[i]
        let rivals = state.fighters.indices.filter { $0 != i && state.fighters[$0].isPresent }
        guard let best = rivals.map({ state.fighters[$0].wins }).max(), me.wins <= best else { return nil }
        let top = rivals.filter { state.fighters[$0].wins == best }
        let leader = top.first { state.fighters[$0].seat == state.rare.lastWinnerSeat } ?? top[0]
        guard let p = state.fighters[leader].perks.last(where: { $0.kind == .behaviour && $0.rarity != .legendary })
        else { return nil }
        let held = me.perks.filter { $0 == p }.count
        guard held + 1 <= p.maxStacks, !me.perks.contains(where: { p.conflicts(with: $0) }) else { return nil }
        return p
    }
}

// MARK: - Hooks

extension PerkDuel.RarePerks {
    // MARK: Stats

    static func applyStats(_ s: inout Stats) {
        s.bounces += s.counts[.gummyBounce]
    }

    // MARK: Round flow

    static func onRoundStart(_ state: inout State) {
        // Who won the round just played (wins went up since the last round start).
        let wins = state.fighters.map(\.wins)
        if state.rare.winsAtStart.count == wins.count {
            let up = wins.indices.first { wins[$0] > state.rare.winsAtStart[$0] }
            state.rare.lastWinnerSeat = up.map { state.fighters[$0].seat }
        }
        state.rare.winsAtStart = wins

        for i in state.fighters.indices {
            state.fighters[i].rare = PerkDuel.RareFighterData()
            guard state.fighters[i].isPresent else { continue }
            // Copycat Cook: borrow, then refill anything the loan changed (max HP, bowl, bubbles, rolls).
            if holds(state.fighters[i], .copycatCook), let loan = copycatLoan(state, i) {
                state.fighters[i].borrowed = loan
                let st = state.fighters[i].stats
                state.fighters[i].hp = st.maxHP
                state.fighters[i].ammo = st.magazine
                state.fighters[i].shield = st.shields
                state.fighters[i].rollCharges = st.rollCharges
            }
            // Sous Chef: a helper beside you for the round.
            if holds(state.fighters[i], .sousChef) {
                let f = state.fighters[i]
                var p = f.pos + Vec2(angle: f.aim + .pi, length: chefTrail)
                state.arena.resolve(&p, radius: chefRadius, obstacles: state.blockers)
                PerkDuel.addObject(&state, TableObject(kind: .sousChef, pos: p, owner: f.seat, life: 10_000,
                                                       hp: chefHP, radius: chefRadius, catchesPeas: true))
            }
        }
    }

    // MARK: Fighters

    static func onFighterTick(_ state: inout State, _ i: Int, _ stats: Stats, _ effects: inout [GameEffect]) {
        var f = state.fighters[i]
        let c = stats.counts
        if c.has(.watermelonLob) { f.rare.melonSteps = min(melonSteps, f.rare.melonSteps + 1) }
        if c.has(.hotPotato) { f.rare.potatoCharge = min(potatoCharge, f.rare.potatoCharge + 1) }
        if f.rare.sneezeSteps > 0 { f.rare.sneezeSteps -= 1 }
        if f.rare.noFireSteps > 0 { f.rare.noFireSteps -= 1 }
        if f.rare.boardSteps < boardEvery { f.rare.boardSteps += 1 }
        if f.rare.toastSteps > 0 {
            f.rare.toastSteps -= 1
            f.vel = .zero
            if f.rare.toastSteps == 0 {
                // Pop back up: 30% health, a full bowl, a moment before the first flick.
                f.hp = max(1, stats.maxHP * toastHP)
                f.ammo = stats.magazine
                f.reload = 0
                f.untouchable = 0
                f.rare.noFireSteps = toastNoFire
            } else {
                f.untouchable = max(f.untouchable, Double(f.rare.toastSteps) * dt)
            }
        } else if c.has(.microwaveReheat) {
            if f.rare.historyPos.count < reheatSteps {
                f.rare.historyPos.append(f.pos)
                f.rare.historyHP.append(f.hp)
            } else {
                f.rare.historyPos[f.rare.historyNext] = f.pos
                f.rare.historyHP[f.rare.historyNext] = f.hp
                f.rare.historyNext = (f.rare.historyNext + 1) % reheatSteps
            }
        }
        state.fighters[i] = f
    }

    static func adjustMove(_ state: State, _ i: Int, _ stats: Stats, _ move: inout PerkDuel.MoveTuning) {
        if isToasting(state, i) { move.canMove = false }
    }

    static func canFire(_ state: State, _ i: Int) -> Bool {
        let r = state.fighters[i].rare
        return r.toastSteps == 0 && r.noFireSteps == 0
    }

    static func onFire(_ state: inout State, _ i: Int, _ stats: Stats, _ shot: inout Shot,
                       _ ctx: inout PerkDuel.FireContext) {
        // Pepper Sneeze: a rival's cloud spoils this flick's aim.
        if inRivalCloud(state, i) {
            let a = Double(state.rng.int(in: -500...500)) / 1000 * cloudScatter * 2
            shot.vel = shot.vel.rotated(by: a)
        }
        let c = stats.counts
        var melon = false
        if c.has(.watermelonLob) && state.fighters[i].rare.melonSteps >= melonSteps && !ctx.dud {
            melon = true
            state.fighters[i].rare.melonSteps = 0
            shot.kind = PerkDuel.ShotKind.watermelon.rawValue
            shot.radius = melonRadius
            shot.vel *= melonSpeed
            shot.damage *= melonDamage
            shot.legendary = true
            shot.pierce = 99
            shot.shove += melonShove
            shot.bounces = 0
            shot.splits = 0
            shot.homing = 0
        } else if c.has(.drainPlughole) && !ctx.dud {
            state.fighters[i].rare.flicks += 1
            if state.fighters[i].rare.flicks % plugholeEvery == 0 {
                shot.kind = PerkDuel.ShotKind.plughole.rawValue
                shot.radius = 7
                shot.vel *= 0.7
                shot.splits = 0
            }
        }
        if c.has(.gummyBounce) && !melon { shot.rare.gummy = true }
        if c.has(.bendyStraw) && !melon {
            shot.rare.bendy = true
            shot.rare.heading = shot.vel.angle
        }
    }

    static func afterFire(_ state: inout State, _ i: Int, _ stats: Stats, _ shot: Shot) {
        let c = stats.counts
        let f = state.fighters[i]
        let rivals = state.fighters.indices.filter { $0 != i && targetable(state.fighters[$0]) }

        // Two Spoons: every 2nd flick, a free half pea at the nearest rival you're not aiming at.
        if c.has(.twoSpoons) {
            state.fighters[i].rare.spoonFlicks += 1
            if state.fighters[i].rare.spoonFlicks % 2 == 0, !rivals.isEmpty {
                let aimed = rivals.min { a, b in
                    abs(AngleMath.shortestDifference(from: f.aim, to: (state.fighters[a].pos - f.pos).angle))
                        < abs(AngleMath.shortestDifference(from: f.aim, to: (state.fighters[b].pos - f.pos).angle))
                }!
                let others = rivals.filter { $0 != aimed }
                let pick = others.min {
                    state.fighters[$0].pos.distanceSquared(to: f.pos) < state.fighters[$1].pos.distanceSquared(to: f.pos)
                } ?? aimed
                var extra = PerkDuel.makeShot(state, i, stats: stats, angle: (state.fighters[pick].pos - f.pos).angle)
                extra.damage *= 0.5
                extra.splits = 0
                extra.bounces = 0
                extra.noProc = true
                extra.volley = state.nextVolley
                state.nextVolley = state.nextVolley % 1_000_000 + 1
                PerkDuel.spawnShot(&state, extra)
            }
        }

        // Sous Chef: the helper flicks a plain pea at the same aim point.
        if c.has(.sousChef), let k = state.objects.firstIndex(where: { $0.kind == .sousChef && $0.owner == f.seat && $0.hp > 0 }) {
            let chef = state.objects[k].pos
            let reach = rivals.map { state.fighters[$0].pos.distance(to: f.pos) }.min().map { max(60, $0) } ?? 160
            let point = f.pos + Vec2(angle: f.aim, length: reach)
            let toPoint = point - chef
            let angle = toPoint.lengthSquared > 1 ? toPoint.angle : f.aim
            let from = chef + Vec2(angle: angle, length: chefRadius + 4)
            let pea = plainShot(&state, i, stats: stats, from: from, angle: angle, speed: stats.shotSpeed, radius: 3,
                                damage: stats.damage * 0.5, life: stats.shotLife, kind: .plain)
            PerkDuel.spawnShot(&state, pea)
        }

        // Salt Mill: an empty bowl drops a turret just behind you.
        if c.has(.saltMill) && state.fighters[i].ammo <= 0 {
            removeOwned(&state, owner: f.seat) { $0 == .saltMill }
            var p = f.pos - Vec2(angle: f.aim, length: stats.radius + millRadius + 2)
            state.arena.resolve(&p, radius: millRadius, obstacles: state.blockers)
            var mill = TableObject(kind: .saltMill, pos: p, owner: f.seat, life: millLife, hp: millHP,
                                   radius: millRadius, catchesPeas: true)
            mill.data = millEvery
            PerkDuel.addObject(&state, mill)
        }
    }

    static func onRollStart(_ state: inout State, _ i: Int, _ stats: Stats) {
        if isToasting(state, i) {
            // A toaster can't roll: give the charge back.
            state.fighters[i].dodgeTime = 0
            state.fighters[i].rollCharges = min(stats.rollCharges, state.fighters[i].rollCharges + 1)
            return
        }
        // Cutting Board: drop a board behind the roll, across it.
        let f = state.fighters[i]
        guard stats.counts.has(.cuttingBoard), f.rare.boardSteps >= boardEvery else { return }
        let dir = f.dodgeDir.lengthSquared > 1e-6 ? f.dodgeDir.normalized : Vec2(angle: f.aim)
        let pos = f.pos - dir * (stats.radius + 6)
        removeOwned(&state, owner: f.seat) { $0.isBoard }
        PerkDuel.addObject(&state, TableObject(kind: Kind.board(angle: dir.angle + .pi / 2), pos: pos, owner: f.seat,
                                               life: boardLife, radius: 22))
        state.fighters[i].rare.boardSteps = 0
    }

    // MARK: Peas

    static func onShotTick(_ state: inout State, _ shot: inout Shot) {
        // Drain Plughole: open the whirlpool after 0.7 s.
        if shot.kind == PerkDuel.ShotKind.plughole.rawValue && !shot.rare.opened && shot.age >= plugholeOpenAge {
            shot.rare.opened = true
            openWhirlpool(&state, owner: shot.owner, at: shot.pos)
            shot.dead = true
            shot.vel = .zero
            shot.hit = state.fighters.map(\.seat)
            return
        }
        // Bendy Straw: turn toward the shooter's current aim (Sniffer homing: the larger turn wins).
        guard shot.rare.bendy, !shot.returning, state.fighters.indices.contains(shot.owner) else { return }
        let owner = state.fighters[shot.owner]
        guard owner.alive else { return }
        let speed = shot.vel.length
        guard speed > 0 else { return }
        let current = shot.vel.angle
        let previous = shot.rare.heading
        let maxBend = bendRate * dt
        // A rival Cookie Cutter decoy near the pea and close to the aim line lures it.
        var aim = owner.aim
        let lure = state.objects.filter {
            $0.kind == .decoy && $0.catchesPeas && $0.owner != shot.owner && $0.pos.distance(to: shot.pos) <= decoyLure
                && abs(AngleMath.shortestDifference(from: owner.aim, to: ($0.pos - shot.pos).angle)) <= decoyCone
        }.min { $0.pos.distanceSquared(to: shot.pos) < $1.pos.distanceSquared(to: shot.pos) }
        if let d = lure { aim = (d.pos - shot.pos).angle }
        var heading = AngleMath.rotate(current, toward: aim, maxDelta: maxBend)
        if shot.homing > 0 {
            let homingTurn = abs(AngleMath.shortestDifference(from: previous, to: current))
            if homingTurn <= shot.homing * dt + 1e-9 {
                let bent = AngleMath.rotate(previous, toward: aim, maxDelta: maxBend)
                heading = abs(AngleMath.shortestDifference(from: previous, to: bent)) > homingTurn ? bent : current
            }
        }
        shot.vel = Vec2(angle: heading, length: speed)
        shot.rare.heading = heading
    }

    static func onShotBounce(_ state: inout State, _ shot: inout Shot) {
        if shot.rare.bendy { shot.rare.heading = shot.vel.angle }
        guard shot.rare.gummy else { return }
        shot.damage *= 1.25
        let speed = min(shot.vel.length * 1.1, PerkDuel.Tuning.maxShotSpeed)
        shot.vel = shot.vel.normalized * speed
        if shot.rare.grown < 3 {
            shot.rare.grown += 1
            shot.radius += 1
        }
    }

    static func onShotEnd(_ state: inout State, _ shot: inout Shot, _ reason: PerkDuel.ShotEnd) -> Bool {
        if shot.kind == PerkDuel.ShotKind.plughole.rawValue && !shot.rare.opened {
            shot.rare.opened = true
            openWhirlpool(&state, owner: shot.owner, at: shot.pos)
        }
        if shot.kind == PerkDuel.ShotKind.watermelon.rawValue && reason != .spent
            && state.fighters.indices.contains(shot.owner) {
            // The melon bursts into a fan of seeds (back off clutter, onward on expiry).
            let stats = state.fighters[shot.owner].stats
            let base = reason == .wall ? shot.vel.angle + .pi : shot.vel.angle
            let from = shot.pos + Vec2(angle: base, length: reason == .wall ? 4 : 0)
            for offset in seedSpread {
                var seed = plainShot(&state, shot.owner, stats: stats, from: from, angle: base + offset, speed: 220,
                                     radius: 3, damage: shot.damage / melonDamage * 0.5, life: 0.4, kind: .seed)
                seed.rare.plain = false
                seed.volley = shot.volley
                PerkDuel.spawnShot(&state, seed)
            }
        }
        return false
    }

    static func onObjectStruck(_ state: inout State, _ k: Int, _ shot: inout Shot) -> Bool {
        let o = state.objects[k]
        guard o.kind == .sousChef || o.kind == .saltMill, o.hp > 0 else { return false }
        state.objects[k].hp -= shot.damage
        if state.objects[k].hp <= 0 {
            state.objects[k].hp = 0
            state.objects[k].life = 0
            state.objects[k].catchesPeas = false
            PerkDuel.addPop(&state, at: o.pos, .crumble)
        }
        return true
    }

    // MARK: Hit pipeline

    static func preventFatalHit(_ state: inout State, _ i: Int, _ hit: Hit) -> Bool {
        // Microwave Reheat: the first fatal pea each round rewinds you 2 s.
        let f = state.fighters[i]
        guard hit.source == .pea, !f.rare.reheatUsed, holds(f, .microwaveReheat), !f.rare.historyPos.isEmpty else {
            return false
        }
        let k = f.rare.historyPos.count < reheatSteps ? 0 : f.rare.historyNext
        let stats = f.stats
        var back = f.rare.historyPos[k]
        state.arena.resolve(&back, radius: stats.radius, obstacles: state.blockers)
        let hp = max(1, min(f.rare.historyHP[k], stats.maxHP * 0.5))
        state.fighters[i].rare.reheatUsed = true
        state.fighters[i].pos = back
        state.fighters[i].vel = .zero
        state.fighters[i].hp = hp
        // Both spots pop; the arrival one carries the departure spot so phones draw the dotted line.
        PerkDuel.addPop(&state, at: f.pos, .rewind)
        PerkDuel.addPop(&state, at: back, .rewind, data: packed(f.pos))
        return true
    }

    /// A table point as one small int (x·1000 + y), for a pop's `data`.
    static func packed(_ p: Vec2) -> Int {
        let x = Int(min(max(p.x, 0), 999).rounded())
        let y = Int(min(max(p.y, 0), 999).rounded())
        return x * 1000 + y
    }

    static func unpacked(_ data: Int) -> Vec2 { Vec2(Double(data / 1000), Double(data % 1000)) }

    static func onHit(_ state: inout State, _ hit: Hit, target: Int, dealt: Double) {
        guard let s = hit.shooter, state.fighters.indices.contains(s), hit.source == .pea else { return }
        if hit.shot?.rare.plain == true { return }
        let shooter = state.fighters[s]

        // Soggy Cereal: the target's next 2 (3) flicks within 3 s are soggy.
        let soggy = stacks(shooter, .soggyCereal)
        if soggy > 0 { PerkDuel.applySoggy(&state, target, count: soggy >= 2 ? 3 : 2, seconds: 3) }

        // Hot Potato: a charged hit hands over a potato.
        if holds(shooter, .hotPotato), shooter.rare.potatoCharge >= potatoCharge, state.fighters[target].alive,
           state.fighters[target].rare.potatoFuse == 0 {
            state.fighters[s].rare.potatoCharge = 0
            state.fighters[target].rare.potatoFuse = potatoFuse
            state.fighters[target].rare.potatoOwner = s
            state.fighters[target].rare.potatoLock = potatoPassLock
        }

        // Cling Wrap: half the damage jumps to the nearest other rival.
        let cling = stacks(shooter, .clingWrap)
        if cling > 0, hit.tag != clingTag, dealt > 0 {
            let range: Double = cling >= 2 ? 120 : 90
            let from = state.fighters[target].pos
            let near = state.fighters.indices.filter {
                $0 != s && $0 != target && targetable(state.fighters[$0]) && state.fighters[$0].dodgeTime <= 0
                    && state.fighters[$0].pos.distance(to: from) <= range
            }.min { state.fighters[$0].pos.distanceSquared(to: from) < state.fighters[$1].pos.distanceSquared(to: from) }
            if let j = near {
                var jump = Hit(source: .blast, shooter: s, amount: dealt * 0.5)
                jump.dir = (state.fighters[j].pos - from).normalized
                jump.tag = clingTag
                PerkDuel.hurt(&state, j, jump)
                if let pop = PerkDuel.PopKind(rawValue: PerkDuel.PopKind.chain0.rawValue + state.fighters[j].seat) {
                    PerkDuel.addPop(&state, at: from, pop)
                }
            }
        }
    }

    static func onHurt(_ state: inout State, _ i: Int, _ hit: Hit, dealt: Double) {
        // Pepper Sneeze: a rival's hit puffs a cloud here (once per 4 s).
        let f = state.fighters[i]
        guard dealt > 0, f.rare.sneezeSteps == 0, let s = hit.shooter, s != i,
              ([.pea, .splash, .blast, .contact] as [PerkDuel.HitSource]).contains(hit.source), holds(f, .pepperSneeze) else { return }
        state.fighters[i].rare.sneezeSteps = sneezeCooldown
        removeOwned(&state, owner: f.seat) { $0 == .pepperCloud }
        PerkDuel.addObject(&state, TableObject(kind: .pepperCloud, pos: f.pos, owner: f.seat, life: cloudLife,
                                               radius: cloudRadius))
    }

    static func zoneFactor(_ state: State, _ i: Int) -> Double {
        let f = state.fighters[i]
        return f.rare.toastSteps > 0 || holds(f, .ovenMitts) ? 0 : 1
    }

    // MARK: World

    static func onTick(_ state: inout State, _ stats: [Stats], _ effects: inout [GameEffect]) {
        // Objects by serial: hooks fired from here may add or evict objects.
        let serials = state.objects.filter { ([.whirlpool, .sousChef, .saltMill] as [Kind]).contains($0.kind) }.map(\.serial)
        for serial in serials {
            guard let k = state.objects.firstIndex(where: { $0.serial == serial }) else { continue }
            let o = state.objects[k]
            switch o.kind {
            case .whirlpool: whirlpoolTick(&state, o)
            case .sousChef: chefTick(&state, k, stats)
            case .saltMill: millTick(&state, k, stats)
            default: break
            }
        }
        potatoTick(&state, stats)
    }

    static func whirlpoolTick(_ state: inout State, _ o: TableObject) {
        for j in state.fighters.indices {
            let f = state.fighters[j]
            guard f.seat != o.owner, targetable(f), f.dodgeTime <= 0 else { continue }
            let d = f.pos.distance(to: o.pos)
            guard d <= o.radius else { continue }
            let step = min(whirlpoolPull * dt, d)
            if step > 0.01 { PerkDuel.shove(&state, j, o.pos - f.pos, step) }
            if state.fighters[j].pos.distance(to: o.pos) <= whirlpoolCore {
                PerkDuel.hurt(&state, j, Hit(source: .aura, shooter: o.owner, amount: whirlpoolDPS * dt))
            }
        }
        for k in state.shots.indices where !state.shots[k].dead && state.shots[k].owner != o.owner
            && state.shots[k].pos.distance(to: o.pos) <= o.radius {
            state.shots[k].dead = true
        }
    }

    static func chefTick(_ state: inout State, _ k: Int, _ stats: [Stats]) {
        let o = state.objects[k]
        guard state.fighters.indices.contains(o.owner) else { return }
        let f = state.fighters[o.owner]
        guard f.alive else { return }
        let back = f.vel.lengthSquared > 25 ? f.vel.normalized : Vec2(angle: f.aim)
        let goal = f.pos - back * chefTrail
        let gap = goal - o.pos
        let move = min(stats[o.owner].speed * dt, gap.length)
        var p = o.pos + gap.normalized * move
        state.arena.resolve(&p, radius: chefRadius, obstacles: state.blockers)
        state.objects[k].pos = p
    }

    static func millTick(_ state: inout State, _ k: Int, _ stats: [Stats]) {
        state.objects[k].data -= dt
        guard state.objects[k].data <= 1e-9 else { return }
        state.objects[k].data += millEvery
        let o = state.objects[k]
        guard state.fighters.indices.contains(o.owner) else { return }
        let blockers = state.blockers
        let target = state.fighters.indices.filter {
            $0 != o.owner && targetable(state.fighters[$0]) && !PerkDuel.RollPerks.isHidden(state, $0)
                && state.fighters[$0].pos.distance(to: o.pos) <= saltRange
                && PerkDuel.Arena.clearLine(o.pos, state.fighters[$0].pos, inflate: 3, obstacles: blockers)
        }.min { state.fighters[$0].pos.distanceSquared(to: o.pos) < state.fighters[$1].pos.distanceSquared(to: o.pos) }
        guard let t = target else { return }
        let angle = (state.fighters[t].pos - o.pos).angle
        let grain = plainShot(&state, o.owner, stats: stats[o.owner], from: o.pos + Vec2(angle: angle, length: o.radius + 4),
                              angle: angle, speed: saltSpeed, radius: 3, damage: saltDamage, life: 1.1, kind: .salt)
        PerkDuel.spawnShot(&state, grain)
    }

    static func potatoTick(_ state: inout State, _ stats: [Stats]) {
        let carriers = state.fighters.indices.filter { state.fighters[$0].rare.potatoFuse > 0 }
        for i in carriers {
            guard state.fighters[i].rare.potatoFuse > 0 else { continue }
            var f = state.fighters[i]
            guard f.alive, f.isPresent else {
                clearPotato(&state, i)
                continue
            }
            f.rare.potatoFuse -= 1
            if f.rare.potatoLock > 0 { f.rare.potatoLock -= 1 }
            state.fighters[i] = f
            if f.rare.potatoFuse == 0 {
                // Boom: everyone near the carrier, carrier included, credited to the thrower.
                let owner = f.rare.potatoOwner
                clearPotato(&state, i)
                PerkDuel.addPop(&state, at: f.pos, .boom)
                for j in state.fighters.indices where targetable(state.fighters[j])
                    && state.fighters[j].pos.distance(to: f.pos) <= potatoRadius {
                    var h = Hit(source: .blast, shooter: owner, amount: potatoDamage)
                    h.dir = (state.fighters[j].pos - f.pos).normalized
                    h.tag = potatoTag
                    PerkDuel.hurt(&state, j, h)
                }
                continue
            }
            guard f.rare.potatoLock == 0 else { continue }
            // Touching another fighter passes it on.
            let to = state.fighters.indices.first { j in
                j != i && targetable(state.fighters[j]) && state.fighters[j].rare.potatoFuse == 0
                    && state.fighters[j].pos.distance(to: f.pos) <= stats[i].radius + stats[j].radius + 2
            }
            if let j = to {
                state.fighters[j].rare.potatoFuse = f.rare.potatoFuse
                state.fighters[j].rare.potatoOwner = f.rare.potatoOwner
                state.fighters[j].rare.potatoLock = potatoPassLock
                clearPotato(&state, i)
            }
        }
    }

    static func clearPotato(_ state: inout State, _ i: Int) {
        state.fighters[i].rare.potatoFuse = 0
        state.fighters[i].rare.potatoOwner = nil
        state.fighters[i].rare.potatoLock = 0
    }

    static func preventKnockout(_ state: inout State, _ i: Int, _ effects: inout [GameEffect]) -> Bool {
        let f = state.fighters[i]
        if f.rare.toastSteps > 0 {
            state.fighters[i].hp = 1   // a toaster can't be splatted
            return true
        }
        guard holds(f, .backForSeconds), !f.rare.toastUsed,
              state.roundTime < PerkDuel.Tuning.roundCap - toastLateCutoff else { return false }
        // Back for Seconds: become a toaster for 1.5 s. The splat still counts for the shooter.
        if let seat = f.lastHitBy, seat != f.seat, state.roundSteps - f.lastHitAt <= PerkDuel.Tuning.knockCreditSteps,
           let k = state.fighters.firstIndex(where: { $0.seat == seat }) {
            state.fighters[k].knockouts += 1
            effects.append(.announce("\(PerkDuel.name(state.fighters[k].id, in: state)) splatted \(PerkDuel.name(f.id, in: state))!"))
        }
        effects.append(.haptic(.heavy, players: [f.id]))
        PerkDuel.addPop(&state, at: f.pos, .knockout)
        var t = f
        t.hp = 1
        t.vel = .zero
        t.dodgeTime = 0
        t.status = PerkDuel.StatusBlock()
        t.slowTime = 0
        t.lastHitBy = nil
        t.rare.toastUsed = true
        t.rare.toastSteps = toastTime
        t.untouchable = Double(toastTime) * dt
        t.rare.potatoFuse = 0
        t.rare.potatoOwner = nil
        state.fighters[i] = t
        return true
    }

    static func onKnockout(_ state: inout State, _ victim: Int, credited: Int?, _ effects: inout [GameEffect]) {
        let seat = state.fighters[victim].seat
        for k in state.objects.indices where state.objects[k].kind == .sousChef && state.objects[k].owner == seat {
            state.objects[k].life = 0
            state.objects[k].catchesPeas = false
        }
        clearPotato(&state, victim)
    }

    // MARK: Snapshot

    static func decorate(_ view: inout PerkDuel.FighterView, _ state: State, _ i: Int) {
        let f = state.fighters[i]
        var fl = view.flags ?? 0
        if f.rare.melonSteps >= melonSteps && holds(f, .watermelonLob) { fl |= PerkDuel.FighterFlag.melonReady }
        if f.rare.toastSteps > 0 { fl |= PerkDuel.FighterFlag.toasting }
        if f.rare.potatoFuse > 0 { fl |= PerkDuel.FighterFlag.hotPotato }
        view.flags = fl
        if let b = f.borrowed { view.borrowedID = b.rawValue }
    }

    // MARK: Bots

    static func botMoveTerm(_ scene: PerkDuel.BotScene, probe: Vec2) -> Double {
        var score = 0.0
        let me = scene.me
        // Oven Mitts: cancel the zone-margin term (wilting is the same everywhere).
        if scene.myPerks.has(.ovenMitts) {
            let zone = scene.view.arena.zoneRadius(atRoundTime: scene.view.roundTime + 1.5)
            let margin = zone - probe.distance(to: scene.view.arena.center)
            if margin < 30 { score -= (margin - 30) / 15 }
        }
        let rivals = zip(scene.view.fighters, scene.view.seatList).filter { $0.1 != scene.mySeat && $0.0.alive }
        // Rival pepper clouds spoil aim: stay out.
        for o in scene.view.objects where o.objectKind == .pepperCloud && o.seat != scene.mySeat
            && probe.distance(to: o.position) < cloudRadius {
            score -= 0.6
        }
        if me.has(PerkDuel.FighterFlag.hotPotato) {
            // Carrying a potato: run into the nearest rival to pass it on.
            if let near = rivals.min(by: { $0.0.position.distance(to: me.position) < $1.0.position.distance(to: me.position) }) {
                score += (me.position.distance(to: near.0.position) - probe.distance(to: near.0.position)) / 13
            }
        } else {
            // Keep clear of a rival carrying one.
            for (r, _) in rivals where r.has(PerkDuel.FighterFlag.hotPotato) && probe.distance(to: r.position) < 60 {
                score -= 1.5
            }
        }
        return score
    }

    static func botAdjustFire(_ scene: PerkDuel.BotScene, _ fire: inout Bool, _ lead: inout Double,
                              _ suppressRoll: inout Bool) {
        // A loaded melon is slow: hold it until the target is close enough not to sidestep it.
        if scene.me.has(PerkDuel.FighterFlag.melonReady), let t = scene.target,
           t.position.distance(to: scene.me.position) > melonBotRange {
            fire = false
        }
    }

    static func botTargetTerm(_ scene: PerkDuel.BotScene, rival: PerkDuel.FighterView, seat: Int) -> Double {
        // A toaster can't be hit; aim elsewhere until it pops up.
        rival.has(PerkDuel.FighterFlag.toasting) ? 200 : 0
    }
}
