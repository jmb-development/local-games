import Foundation
import GameCore
import RealtimeKit

// MARK: - Package C: auras and ground objects (perks 25, 44–47)
//
// Owned by its package. Implement hooks from `PerkPackage` (PerkDuel+Hooks.swift) inside `GroundPerks`; the enum is
// already registered in `perkPackages`, so nothing else needs editing. Until a perk is implemented here it is
// offered and harmless (a no-op). Keep per-fighter / per-pea / per-table scratch in the three structs below (add
// stored fields freely; they must stay Codable and Equatable). Reset per-round fields in `onRoundStart`.
// The matching drawing lives in DuelCanvas+GroundPerks.swift.
//
// - 25 Lazy Susan: 1/2/3 orbiters (`lz`) at radius + 16; one touching a rival pea destroys both, one touching a
//   rival does 10 damage and a 6 px shove; either way it is down for 3 s. Inactive while rolling.
// - 44 Coaster Cover: a rival pea hit (at most once per 5 s) puts a coaster (fx 12, r 11) 22 px toward the shooter
//   that blocks 3/5 rival peas for 2.5/3.5 s. One per player. Pop 26 when it breaks.
// - 45 Garlic Breath: rivals within 44/52/60 px of your edge take 6/10/14 dps (off while either rolls).
// - 46 Meat Tenderizer: body contact deals 15/25 (x2 rolling) and an 18 px shove, once per 0.8 s per rival. Pop 23.
// - 47 Cherry Bomb: a reload start drops a mine (fx 10, armed fx 11 after 0.7 s); a rival within 22 px or a rival
//   pea sets it off: 30/36 in a 34 px splash plus a 20 px shove. 8 s, 2 live per player. Pop 25.

extension PerkDuel {
    enum GroundPerks: PerkPackage {
        // Tuning
        static let orbitGap: Double = 16
        static let orbiterRadius: Double = 4
        static let orbiterDown = 3.0
        static let orbiterDamage: Double = 10
        static let orbiterShove: Double = 6
        static let coasterRadius: Double = 11
        static let coasterGap: Double = 22
        static let coasterCooldown = 5.0
        static let coasterLife: [Double] = [2.5, 3.5]
        static let coasterSoak: [Double] = [3, 5]
        static let garlicReach: [Double] = [44, 52, 60]
        static let garlicDPS: [Double] = [6, 10, 14]
        static let tenderDamage: [Double] = [15, 25]
        static let tenderShove: Double = 18
        static let tenderEvery = 0.8
        static let mineArm = 0.7
        static let mineLife = 8.0
        static let mineRadius: Double = 6
        static let mineTrigger: Double = 22
        static let mineSplash: Double = 34
        static let mineDamage: [Double] = [30, 36]
        static let mineShove: Double = 20
        static let minesPerPlayer = 2

        static func level(_ n: Int, _ table: [Double]) -> Double { table[min(max(n, 1), table.count) - 1] }

        // MARK: Round

        static func onRoundStart(_ state: inout State) {
            let n = state.fighters.count
            for i in state.fighters.indices {
                var d = GroundFighterData()
                d.contact = Array(repeating: 0, count: n)
                d.wasReloading = state.fighters[i].reload > 0
                state.fighters[i].ground = d
            }
            state.ground = GroundStateData()
        }

        // MARK: Hits

        static func onHurt(_ state: inout State, _ i: Int, _ hit: Hit, dealt: Double) {
            // Coaster Cover: a rival pea hit pops up a coaster toward the shooter.
            guard hit.source == .pea, let s = hit.shooter, s != i, state.fighters.indices.contains(s) else { return }
            let stats = state.fighters[i].stats
            let n = stats.counts[.coasterCover]
            guard n > 0, state.fighters[i].alive, state.fighters[i].ground.coasterWait <= 0 else { return }
            state.fighters[i].ground.coasterWait = coasterCooldown
            let me = state.fighters[i].pos
            var dir = state.fighters[s].pos - me
            if dir.lengthSquared < 1e-9 { dir = hit.dir * -1 }
            if dir.lengthSquared < 1e-9 { dir = Vec2(angle: state.fighters[i].aim) }
            let seat = state.fighters[i].seat
            RollPerks.removeObjects(&state) { $0.kind == .coaster && $0.owner == seat }
            let coaster = TableObject(kind: .coaster, pos: me + dir.normalized * max(coasterGap, stats.radius + 10),
                                      owner: seat, life: level(n, coasterLife), hp: level(n, coasterSoak),
                                      radius: coasterRadius, catchesPeas: true)
            addObject(&state, coaster)
        }

        // MARK: Objects

        static func onObjectStruck(_ state: inout State, _ k: Int, _ shot: inout Shot) -> Bool {
            switch state.objects[k].kind {
            case .coaster:
                guard !shot.cutsBlocks else { return false }   // Paring Knife cuts past coasters
                state.objects[k].hp -= 1
                if state.objects[k].hp <= 0 {
                    state.objects[k].life = 0   // removed by this step's ageing
                    state.objects[k].catchesPeas = false
                    addPop(&state, at: state.objects[k].pos, .crack)
                }
                return true
            case .mineArmed:
                let mine = state.objects[k]
                state.objects[k].life = 0
                state.objects[k].catchesPeas = false
                detonate(&state, mine)
                return true
            default:
                return false
            }
        }

        /// Sets off a mine: splash damage and a shove to every rival of its owner in range.
        static func detonate(_ state: inout State, _ mine: TableObject) {
            addPop(&state, at: mine.pos, .boom)
            let owner = mine.owner
            let n = state.fighters.indices.contains(owner) ? state.fighters[owner].stats.counts[.cherryBomb] : 1
            let amount = level(n, mineDamage)
            for j in state.fighters.indices {
                let f = state.fighters[j]
                guard f.alive, f.isPresent, f.seat != owner, f.untouchable <= 0 else { continue }
                let r = f.stats.radius
                guard f.pos.distance(to: mine.pos) <= mineSplash + r else { continue }
                var hit = Hit(source: .blast, shooter: owner, amount: amount)
                hit.dir = (f.pos - mine.pos).normalized
                if hit.dir.lengthSquared < 1e-9 { hit.dir = Vec2(0, 1) }
                hit.shove = mineShove
                hurt(&state, j, hit)
            }
        }

        // MARK: World

        static func onTick(_ state: inout State, _ stats: [Stats], _ effects: inout [GameEffect]) {
            let living = state.fighters.indices.filter { state.fighters[$0].alive && state.fighters[$0].isPresent }

            // Timers.
            for i in state.fighters.indices {
                var d = state.fighters[i].ground
                d.coasterWait = max(0, d.coasterWait - dt)
                for k in d.orbiters.indices { d.orbiters[k] = max(0, d.orbiters[k] - dt) }
                if d.contact.count < state.fighters.count {
                    d.contact += Array(repeating: 0, count: state.fighters.count - d.contact.count)
                }
                for k in d.contact.indices { d.contact[k] = max(0, d.contact[k] - dt) }
                state.fighters[i].ground = d
            }

            // Cherry Bomb: a reload start drops a mine.
            for i in living {
                let reloading = state.fighters[i].reload > 0
                if reloading && !state.fighters[i].ground.wasReloading && stats[i].counts.has(.cherryBomb) {
                    dropMine(&state, i)
                }
                state.fighters[i].ground.wasReloading = reloading
            }
            tickMines(&state, stats)

            // Garlic Breath.
            for i in living where stats[i].counts.has(.garlicBreath) && state.fighters[i].alive {
                let n = stats[i].counts[.garlicBreath]
                let me = state.fighters[i]
                guard !me.isRolling else { continue }
                for j in living where j != i {
                    let r = state.fighters[j]
                    guard r.alive, !r.isRolling, r.untouchable <= 0 else { continue }
                    let gap = me.pos.distance(to: r.pos) - stats[i].radius - stats[j].radius
                    guard gap <= level(n, garlicReach) else { continue }
                    var hit = Hit(source: .aura, shooter: i, amount: level(n, garlicDPS) * dt)
                    hit.dir = (r.pos - me.pos).normalized
                    hurt(&state, j, hit)
                }
            }

            // Meat Tenderizer.
            for i in living where stats[i].counts.has(.tenderizer) && state.fighters[i].alive {
                let n = stats[i].counts[.tenderizer]
                for j in living where j != i {
                    let me = state.fighters[i], r = state.fighters[j]
                    guard r.alive, r.untouchable <= 0, me.ground.contact.indices.contains(j),
                          me.ground.contact[j] <= 0 else { continue }
                    let d = me.pos.distance(to: r.pos)
                    guard d <= stats[i].radius + stats[j].radius + 1.5 else { continue }
                    state.fighters[i].ground.contact[j] = tenderEvery
                    var dir = r.pos - me.pos
                    if dir.lengthSquared < 1e-9 { dir = Vec2(angle: me.aim) }
                    var hit = Hit(source: .contact, shooter: i, amount: level(n, tenderDamage) * (me.isRolling ? 2 : 1))
                    hit.dir = dir.normalized
                    hit.shove = tenderShove
                    addPop(&state, at: me.pos + hit.dir * stats[i].radius, .slam)
                    hurt(&state, j, hit)
                }
            }

            // Lazy Susan.
            for i in living where stats[i].counts.has(.lazySusan) && state.fighters[i].alive {
                orbit(&state, i, stats)
            }
        }

        static func dropMine(_ state: inout State, _ i: Int) {
            let seat = state.fighters[i].seat
            var mines = state.objects.filter { ($0.kind == .mineArming || $0.kind == .mineArmed) && $0.owner == seat }
            while mines.count >= minesPerPlayer {
                let oldest = mines.removeFirst().serial
                RollPerks.removeObjects(&state) { $0.serial == oldest }
            }
            var mine = TableObject(kind: .mineArming, pos: state.fighters[i].pos, owner: seat, life: mineLife,
                                   radius: mineRadius)
            mine.data = mineArm
            addObject(&state, mine)
        }

        /// Arms mines and sets off armed ones a rival walks onto (in creation order).
        static func tickMines(_ state: inout State, _ stats: [Stats]) {
            var k = 0
            while k < state.objects.count {
                var o = state.objects[k]
                if o.kind == .mineArming {
                    o.data -= dt
                    if o.data <= 1e-9 {
                        o.kind = .mineArmed
                        o.catchesPeas = true
                    }
                    state.objects[k] = o
                } else if o.kind == .mineArmed && o.life > 0 && state.fighters.indices.contains(where: { j in
                    let f = state.fighters[j]
                    let r = stats.indices.contains(j) ? stats[j].radius : Tuning.fighterRadius
                    // 22 px centre to centre for a standard figure (measured from the edge for other sizes).
                    return f.alive && f.isPresent && f.seat != o.owner
                        && f.pos.distance(to: o.pos) - r <= mineTrigger - Tuning.fighterRadius
                }) {
                    state.objects.remove(at: k)
                    detonate(&state, o)
                    continue
                }
                k += 1
            }
        }

        /// Lazy Susan: the orbiters still up, tested against rival peas and rivals.
        static func orbit(_ state: inout State, _ i: Int, _ stats: [Stats]) {
            let me = state.fighters[i]
            guard !me.isRolling else { return }
            let n = min(stats[i].counts[.lazySusan], 3)
            let slots = Array(0..<n).filter { me.ground.orbiters[$0] <= 0 }
            guard !slots.isEmpty else { return }
            let centres = orbiterPositions(center: me.pos, distance: stats[i].radius + orbitGap,
                                           tick: state.clock.tick, n: slots.count, seat: me.seat)
            var downed: [Int] = []
            for (k, c) in centres.enumerated() {
                // Rival peas (swept over their last step); Paring Knife cuts past.
                var used = false
                for s in state.shots.indices {
                    let shot = state.shots[s]
                    guard !shot.dead, shot.owner != me.seat, !shot.cutsBlocks else { continue }
                    let from = shot.pos - shot.vel * dt
                    if sweptTouch(from, shot.pos, radius: shot.radius, c, orbiterRadius) {
                        state.shots[s].dead = true
                        addPop(&state, at: c, .wall)
                        used = true
                        break
                    }
                }
                if !used {
                    for j in state.fighters.indices where j != i {
                        let r = state.fighters[j]
                        guard r.alive, r.isPresent, !r.isRolling, r.untouchable <= 0,
                              r.pos.distance(to: c) <= stats[j].radius + orbiterRadius else { continue }
                        var hit = Hit(source: .contact, shooter: i, amount: orbiterDamage)
                        hit.dir = (r.pos - me.pos).normalized
                        hit.shove = orbiterShove
                        hit.tag = 25
                        addPop(&state, at: c, .hit)
                        hurt(&state, j, hit)
                        used = true
                        break
                    }
                }
                if used { downed.append(slots[k]) }
            }
            for slot in downed { state.fighters[i].ground.orbiters[slot] = orbiterDown }
        }

        // MARK: Snapshot

        /// Orbiters up for fighter `i` (nil without Lazy Susan).
        static func orbitersUp(_ state: State, _ i: Int) -> Int? {
            let f = state.fighters[i]
            let n = min(f.stats.counts[.lazySusan], 3)
            guard n > 0, f.alive else { return nil }
            return (0..<n).filter { f.ground.orbiters[$0] <= 0 }.count
        }

        static func decorate(_ view: inout FighterView, _ state: State, _ i: Int) {
            if let up = orbitersUp(state, i) { view.orbiters = up }
        }

        // MARK: Bots

        static func botMoveTerm(_ scene: BotScene, probe: Vec2) -> Double {
            // Garlic Breath x2+ or Meat Tenderizer: close in.
            let p = scene.myPerks
            guard p[.garlicBreath] >= 2 || p.has(.tenderizer), let t = scene.target else { return 0 }
            let now = scene.me.position.distance(to: t.position)
            let then = probe.distance(to: t.position)
            return 1.2 * (now - then) / 26
        }

        static func botWantsRoll(_ scene: BotScene) -> Bool {
            guard scene.myPerks.has(.tenderizer), let t = scene.target else { return false }
            return t.position.distance(to: scene.me.position) < 60
        }
    }

    /// Package scratch on every fighter (`Fighter.ground`). Reset every round.
    public struct GroundFighterData: Codable, Sendable, Equatable {
        /// Seconds until each Lazy Susan orbiter is back (0 = up).
        public var orbiters: [Double] = [0, 0, 0]
        /// Coaster Cover cooldown.
        public var coasterWait: Double = 0
        /// Meat Tenderizer cooldown per rival seat.
        public var contact: [Double] = []
        /// Cherry Bomb: was reloading last step (a new reload drops a mine).
        public var wasReloading = false
        public init() {}
    }

    /// Package scratch on every pea (`Shot.ground`).
    public struct GroundShotData: Codable, Sendable, Equatable {
        public init() {}
    }

    /// Package scratch on the table (`State.ground`).
    public struct GroundStateData: Codable, Sendable, Equatable {
        public init() {}
    }
}
