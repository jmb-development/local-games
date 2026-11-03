import Foundation
import GameCore
import RealtimeKit

// MARK: - Package C: rolls (perks 32–37, 100, 102, 105, 112)
//
// Owned by its package. Implement hooks from `PerkPackage` (PerkDuel+Hooks.swift) inside `RollPerks`; the enum is
// already registered in `perkPackages`, so nothing else needs editing. Until a perk is implemented here it is
// offered and harmless (a no-op). Keep per-fighter / per-pea / per-table scratch in the three structs below (add
// stored fields freely; they must stay Codable and Equatable). Reset per-round fields in `onRoundStart`.
// The matching drawing lives in DuelCanvas+RollPerks.swift.
//
// - 32 Cookie Cutter: a roll start leaves a decoy (fx 0) that soaks 1/2 peas for 2.5/4 s, one per player.
// - 33 Pop-Up Toaster: the roll is an instant 92/127 px hop (80/110 x reachScale), ray-cast against clutter; 0.12 s untouchable after.
// - 34 Salad Spinner: a roll end flicks a ring of 6/9 `noProc` peas (50% damage, 60% life).
// - 35 Tumble Refill: a roll end adds 2/3 peas (up to the bowl).
// - 36 Double Dip: 2 roll charges (Foundation recharges them one after the other and sets `fl` 11).
// - 37 Close Shave: a perfect roll (once per roll) gives the roll back and primes a x2 pea (`fl` 12, pop 21).
// - 100 Tablecloth Trick: the first roll each round slides non-rolling rivals 80 px (70 x reachScale) over 0.35 s and turns rival
//   peas 30° toward the roll (pop 6 with the direction, announced).
// - 102 Kitchen Timer: a perfect roll opens a 2 s time bubble (9 s cooldown): rival peas within 100 px at 35%
//   speed, you move x1.25 (`fl` 4).
// - 105 Plate Swap: roll cooldown x2; rolling while aiming within 25° of a rival within 207 px (180 x reachScale) spins you in place
//   until 0.5 s after the roll start, then swaps places (`sw`, pop 29). Fizzles if the target is rolling then.
// - 112 Under the Napkin: 1.2 s without moving, flicking, rolling or being hit hides you (`fl` 2).

extension PerkDuel {
    enum RollPerks: PerkPackage {
        // Tuning
        static let decoyLife: [Double] = [2.5, 4]
        static let decoySoak: [Double] = [1, 2]
        static let decoyDrift = 0.2
        static let hopDistance: [Double] = [80 * PerkDuel.Tuning.reachScale, 110 * PerkDuel.Tuning.reachScale]
        static let hopUntouchable = 0.12
        static let spinnerPeas = [6, 9]
        static let refillPeas = [2, 3]
        static let yankDistance: Double = 70 * PerkDuel.Tuning.reachScale
        static let yankTime = 0.35
        static let yankTurn = 30 * Double.pi / 180
        static let bubbleTime = 2.0
        static let bubbleCooldown = 9.0
        static let bubbleRadius: Double = 100
        static let bubblePeaSpeed = 0.35
        static let bubbleMoveBoost = 1.25
        static let swapRange: Double = 180 * PerkDuel.Tuning.reachScale
        static let swapCone = 25 * Double.pi / 180
        static let swapDelay = 0.5
        static let napkinDelay = 1.2
        static let napkinStick = 0.15

        static func stacks(_ state: State, _ i: Int, _ perk: Perk) -> Int { state.fighters[i].stats.counts[perk] }

        /// Removes every table object matching `match` (in order), telling the packages.
        static func removeObjects(_ state: inout State, where match: (TableObject) -> Bool) {
            var k = 0
            while k < state.objects.count {
                if match(state.objects[k]) {
                    let gone = state.objects.remove(at: k)
                    for p in perkPackages { p.onObjectRemoved(&state, gone) }
                } else {
                    k += 1
                }
            }
        }

        // MARK: Stats

        static func applyStats(_ s: inout Stats) {
            if s.counts[.popUpToaster] >= 2 { s.dodgeCooldown -= 0.4 }
            if s.counts[.tumbleRefill] >= 2 { s.dodgeCooldown -= 0.3 }
            if s.counts.has(.doubleDip) { s.rollCharges = max(s.rollCharges, 2) }
            if s.counts.has(.plateSwap) { s.dodgeCooldown *= 2 }
        }

        // MARK: Round

        static func onRoundStart(_ state: inout State) {
            for i in state.fighters.indices { state.fighters[i].roll = RollFighterData() }
            state.roll = RollStateData()
        }

        // MARK: Fighters

        static func onFighterTick(_ state: inout State, _ i: Int, _ stats: Stats, _ effects: inout [GameEffect]) {
            var d = state.fighters[i].roll
            d.bubbleTime = max(0, d.bubbleTime - dt)
            d.bubbleCooldown = max(0, d.bubbleCooldown - dt)

            // Being yanked by a rival's tablecloth (a roll shakes it off).
            if d.yankTime > 0 {
                if state.fighters[i].isRolling {
                    d.yankTime = 0
                } else {
                    let step = min(dt, d.yankTime)
                    d.yankTime -= step
                    state.fighters[i].roll = d
                    shove(&state, i, d.yankDir, yankDistance / yankTime * step)
                    d = state.fighters[i].roll
                }
            }

            // Under the Napkin: stillness clock.
            if stats.counts.has(.underTheNapkin) {
                let f = state.fighters[i]
                if f.input.move.length >= napkinStick || f.isRolling {
                    d.still = 0
                } else {
                    d.still += dt
                }
            }

            // Plate Swap: the spin ends with the swap (or a fizzle).
            if d.swapTime > 0 {
                d.swapTime -= dt
                if d.swapTime <= 1e-9 {
                    d.swapTime = 0
                    let t = d.swapTarget
                    d.swapTarget = -1
                    state.fighters[i].roll = d
                    swap(&state, i, t)
                    d = state.fighters[i].roll
                }
            }
            state.fighters[i].roll = d
        }

        static func adjustMove(_ state: State, _ i: Int, _ stats: Stats, _ move: inout MoveTuning) {
            let d = state.fighters[i].roll
            if d.bubbleTime > 0 { move.speed *= bubbleMoveBoost }
            if d.swapTime > 0 { move.canMove = false }
        }

        static func canFire(_ state: State, _ i: Int) -> Bool { state.fighters[i].roll.swapTime <= 0 }

        static func onFire(_ state: inout State, _ i: Int, _ stats: Stats, _ shot: inout Shot,
                           _ ctx: inout FireContext) {
            if state.fighters[i].roll.shavePrimed {
                state.fighters[i].roll.shavePrimed = false
                shot.damage *= 2   // the hit pipeline caps it at 80
            }
        }

        static func afterFire(_ state: inout State, _ i: Int, _ stats: Stats, _ shot: Shot) {
            state.fighters[i].roll.still = 0
        }

        // MARK: Rolls

        static func onRollStart(_ state: inout State, _ i: Int, _ stats: Stats) {
            let c = stats.counts
            state.fighters[i].roll.still = 0
            state.fighters[i].roll.shaveUsed = false
            let f = state.fighters[i]
            let dir = f.dodgeDir.lengthSquared > 1e-9 ? f.dodgeDir.normalized : Vec2(angle: f.aim)

            if c.has(.cookieCutter) { dropDecoy(&state, i, stats) }
            if c.has(.tableclothTrick) && !state.fighters[i].roll.yanked { yank(&state, i, dir) }
            if c.has(.plateSwap) && state.fighters[i].roll.swapTime <= 0, let t = swapTarget(state, i) {
                state.fighters[i].roll.swapTarget = t
                state.fighters[i].roll.swapTime = swapDelay
            }
            if c.has(.popUpToaster) { hop(&state, i, stats, dir) }
        }

        static func onRollEnd(_ state: inout State, _ i: Int, _ stats: Stats) {
            let c = stats.counts
            if c.has(.tumbleRefill) {
                let n = refillPeas[min(c[.tumbleRefill], 2) - 1]
                var f = state.fighters[i]
                f.ammo = min(stats.magazine, f.ammo + n)
                if f.ammo >= stats.magazine { f.reload = 0 }
                state.fighters[i] = f
            }
            if c.has(.saladSpinner) { spin(&state, i, stats, count: spinnerPeas[min(c[.saladSpinner], 2) - 1]) }
        }

        static func onPerfectRoll(_ state: inout State, _ i: Int, _ shot: inout Shot) {
            let stats = state.fighters[i].stats
            let c = stats.counts
            let pos = state.fighters[i].pos
            if c.has(.closeShave) && !state.fighters[i].roll.shaveUsed {
                state.fighters[i].roll.shaveUsed = true
                state.fighters[i].roll.shavePrimed = true
                if state.fighters[i].rollCharges < stats.rollCharges {
                    state.fighters[i].rollCharges += 1
                    if state.fighters[i].rollCharges >= stats.rollCharges { state.fighters[i].dodgeCooldown = 0 }
                }
                addPop(&state, at: pos, .shave)
            }
            if c.has(.kitchenTimer) && state.fighters[i].roll.bubbleCooldown <= 0 {
                state.fighters[i].roll.bubbleTime = bubbleTime
                state.fighters[i].roll.bubbleCooldown = bubbleCooldown
            }
        }

        /// Cookie Cutter: a decoy where the roll started (one per player).
        static func dropDecoy(_ state: inout State, _ i: Int, _ stats: Stats) {
            let f = state.fighters[i]
            let n = min(stats.counts[.cookieCutter], 2) - 1
            removeObjects(&state) { $0.kind == .decoy && $0.owner == f.seat }
            var decoy = TableObject(kind: .decoy, pos: f.pos, owner: f.seat, life: decoyLife[n], hp: decoySoak[n],
                                    radius: stats.radius, catchesPeas: true)
            decoy.vel = f.vel * decoyDrift
            decoy.data = f.aim
            addObject(&state, decoy)
        }

        /// Tablecloth Trick: every non-rolling rival slides along `dir`; rival peas turn toward it.
        static func yank(_ state: inout State, _ i: Int, _ dir: Vec2) {
            state.fighters[i].roll.yanked = true
            let me = state.fighters[i].seat
            for j in state.fighters.indices where j != i {
                let r = state.fighters[j]
                guard r.alive, r.isPresent, !r.isRolling else { continue }
                state.fighters[j].roll.yankDir = dir
                state.fighters[j].roll.yankTime = yankTime
            }
            let heading = dir.angle
            for k in state.shots.indices where !state.shots[k].dead && state.shots[k].owner != me {
                let v = state.shots[k].vel
                guard v.lengthSquared > 1e-9 else { continue }
                let a = AngleMath.rotate(v.angle, toward: heading, maxDelta: yankTurn)
                state.shots[k].vel = Vec2(angle: a, length: v.length)
            }
            var deg = Int(AngleMath.degrees(fromRadians: heading).rounded()) % 360
            if deg < 0 { deg += 360 }
            addPop(&state, at: state.fighters[i].pos, .yank, data: deg)
            state.roll.announce.append(me)
        }

        /// Plate Swap: the rival nearest the aim line inside the cone and range (ties: nearer, then lower seat).
        static func swapTarget(_ state: State, _ i: Int) -> Int? {
            let f = state.fighters[i]
            var best: (j: Int, off: Double, d: Double)?
            for j in state.fighters.indices where j != i {
                let r = state.fighters[j]
                guard r.alive, r.isPresent else { continue }
                let to = r.pos - f.pos
                let d = to.length
                guard d <= swapRange, d > 1e-6 else { continue }
                let off = abs(AngleMath.shortestDifference(from: f.aim, to: to.angle))
                guard off <= swapCone else { continue }
                if best == nil || off < best!.off - 1e-9 || abs(off - best!.off) <= 1e-9 && d < best!.d {
                    best = (j, off, d)
                }
            }
            return best?.j
        }

        static func swap(_ state: inout State, _ i: Int, _ j: Int) {
            guard state.fighters.indices.contains(j), state.fighters[i].alive,
                  state.fighters[j].alive, state.fighters[j].isPresent else { return }
            guard !state.fighters[j].isRolling else {
                addPop(&state, at: state.fighters[i].pos, .swap, data: 0)
                return
            }
            let blockers = state.blockers
            var a = state.fighters[j].pos, b = state.fighters[i].pos
            state.arena.resolve(&a, radius: state.fighters[i].stats.radius, obstacles: blockers)
            state.arena.resolve(&b, radius: state.fighters[j].stats.radius, obstacles: blockers)
            state.fighters[i].pos = a
            state.fighters[j].pos = b
            state.fighters[i].vel = .zero
            state.fighters[j].vel = .zero
            state.fighters[j].roll.yankTime = 0
            addPop(&state, at: a, .swap, data: 1)
            addPop(&state, at: b, .swap, data: 1)
        }

        /// Pop-Up Toaster: an instant hop, stopped 1 px short of clutter and the edge. The roll ends this step
        /// (so roll-end perks fire from the landing spot).
        static func hop(_ state: inout State, _ i: Int, _ stats: Stats, _ dir: Vec2) {
            var f = state.fighters[i]
            let start = f.pos
            let total = hopDistance[min(stats.counts[.popUpToaster], 2) - 1]
            let blockers = state.blockers
            var landed = start
            var t = 1.0
            while t <= total {
                let p = start + dir * t
                if state.arena.isBlocked(p, radius: stats.radius, obstacles: blockers) { break }
                landed = p
                t += 1
            }
            // `landed` is the last free whole-px spot: at most 1 px short of whatever stopped the hop.
            f.pos = landed
            f.dodgeDir = .zero
            f.dodgeTime = 1e-6
            f.untouchable = max(f.untouchable, hopUntouchable)
            state.fighters[i] = f
            if stats.butter > 0 {
                state.slicks.append(Slick(pos: start, owner: f.seat,
                                          life: Tuning.slickLife + Double(stats.butter - 1)))
            }
            addPop(&state, at: start, .blink)
            addPop(&state, at: landed, .blink)
        }

        /// Salad Spinner: a ring of `count` peas starting at the aim angle.
        static func spin(_ state: inout State, _ i: Int, _ stats: Stats, count: Int) {
            let volley = state.nextVolley
            state.nextVolley = state.nextVolley % 1_000_000 + 1
            let aim = state.fighters[i].aim
            for k in 0..<count {
                var shot = makeShot(state, i, stats: stats, angle: aim + Double(k) * 2 * .pi / Double(count))
                shot.damage *= 0.5
                shot.life *= 0.6
                shot.noProc = true
                shot.splits = 0
                shot.volley = volley
                spawnShot(&state, shot)
            }
        }

        // MARK: Peas

        static func onShotTick(_ state: inout State, _ shot: inout Shot) {
            // Kitchen Timer: rival peas inside a live bubble crawl (their life keeps ticking).
            var inBubble = false
            for f in state.fighters where f.roll.bubbleTime > 0 && f.alive && f.isPresent && f.seat != shot.owner {
                if f.pos.distanceSquared(to: shot.pos) <= bubbleRadius * bubbleRadius {
                    inBubble = true
                    break
                }
            }
            let speed = shot.vel.length
            if inBubble && shot.roll.bubbleSpeed <= 0 && speed > 1e-6 {
                shot.roll.bubbleSpeed = speed
                shot.vel = shot.vel * bubblePeaSpeed
            } else if !inBubble && shot.roll.bubbleSpeed > 0 {
                if speed > 1e-6 { shot.vel = shot.vel / speed * shot.roll.bubbleSpeed }
                shot.roll.bubbleSpeed = 0
            }

            // Cookie Cutter: homing peas chase a nearer rival decoy instead of a fighter.
            if shot.homing > 0 && !shot.returning, let target = decoyTarget(state, shot) {
                let v = shot.vel
                let heading = AngleMath.rotate(v.angle, toward: (target - shot.pos).angle, maxDelta: 2 * shot.homing * dt)
                shot.vel = Vec2(angle: heading, length: v.length)
            }
        }

        /// The nearest rival decoy within homing range, when it is nearer than every rival fighter.
        static func decoyTarget(_ state: State, _ shot: Shot) -> Vec2? {
            var best: (Vec2, Double)?
            for o in state.objects where o.kind == .decoy && o.owner != shot.owner && o.catchesPeas {
                let d = o.pos.distanceSquared(to: shot.pos)
                if d <= Tuning.homingRange * Tuning.homingRange && (best == nil || d < best!.1) { best = (o.pos, d) }
            }
            guard let (pos, d) = best else { return nil }
            for f in state.fighters where f.alive && f.isPresent && f.seat != shot.owner && f.untouchable <= 0 {
                if f.pos.distanceSquared(to: shot.pos) <= d { return nil }
            }
            return pos
        }

        static func onObjectStruck(_ state: inout State, _ k: Int, _ shot: inout Shot) -> Bool {
            guard state.objects[k].kind == .decoy else { return false }
            state.objects[k].hp -= 1
            if state.objects[k].hp <= 0 {
                state.objects[k].life = 0   // gone at the end of this step's ageing
                state.objects[k].catchesPeas = false
                addPop(&state, at: state.objects[k].pos, .blink)
            }
            return true
        }

        // MARK: Hits

        static func onHurt(_ state: inout State, _ i: Int, _ hit: Hit, dealt: Double) {
            if hit.source != .cost { state.fighters[i].roll.still = 0 }
        }

        // MARK: World

        static func onTick(_ state: inout State, _ stats: [Stats], _ effects: inout [GameEffect]) {
            for seat in state.roll.announce {
                if let k = state.fighters.firstIndex(where: { $0.seat == seat }) {
                    effects.append(.announce("\(name(state.fighters[k].id, in: state)) yanked the tablecloth!"))
                }
            }
            state.roll.announce = []
            // Decoys stay on the table.
            for k in state.objects.indices where state.objects[k].kind == .decoy {
                var p = state.objects[k].pos
                state.arena.resolve(&p, radius: state.objects[k].radius, obstacles: state.obstacles)
                if p != state.objects[k].pos {
                    state.objects[k].pos = p
                    state.objects[k].vel = .zero
                }
            }
        }

        static func onKnockout(_ state: inout State, _ victim: Int, credited: Int?, _ effects: inout [GameEffect]) {
            state.fighters[victim].roll.swapTime = 0
            state.fighters[victim].roll.bubbleTime = 0
        }

        // MARK: Snapshot

        static func isHidden(_ state: State, _ i: Int) -> Bool {
            let f = state.fighters[i]
            return f.alive && f.roll.still >= napkinDelay && f.stats.counts.has(.underTheNapkin)
        }

        static func decorate(_ view: inout FighterView, _ state: State, _ i: Int) {
            let d = state.fighters[i].roll
            var fl = view.flags ?? 0
            if d.bubbleTime > 0 { fl |= FighterFlag.timeBubble }
            if d.shavePrimed { fl |= FighterFlag.shavePrimed }
            if isHidden(state, i) { fl |= FighterFlag.hidden }
            view.flags = fl == 0 ? nil : fl
            if d.swapTime > 0 && d.swapTarget >= 0 { view.swapTarget = state.fighters[d.swapTarget].seat }
        }

        // MARK: Bots

        static func botWantsRoll(_ scene: BotScene) -> Bool {
            let p = scene.myPerks
            let me = scene.me.position
            // Close Shave / Kitchen Timer at hard skill: roll into a pea that's about to arrive.
            if (p.has(.closeShave) || p.has(.kitchenTimer)) && scene.skill >= 0.65 {
                let reach = scene.me.radius + 26
                if scene.view.shots.contains(where: { $0.owner != scene.mySeat && $0.position.distance(to: me) <= reach }) {
                    return true
                }
            }
            guard let t = scene.target else { return false }
            let d = t.position.distance(to: me)
            // Plate Swap: only when the rival is nearer the zone edge than the bot.
            if p.has(.plateSwap), d <= swapRange,
               abs(AngleMath.shortestDifference(from: scene.me.aim, to: (t.position - me).angle)) <= swapCone,
               t.position.distance(to: scene.view.arena.center) > me.distance(to: scene.view.arena.center) + 10 {
                return true
            }
            if p.has(.saladSpinner) && d < 80 { return true }
            return false
        }

        static func botMoveTerm(_ scene: BotScene, probe: Vec2) -> Double {
            // Pop-Up Toaster: hop perpendicular to the nearest incoming pea.
            guard scene.myPerks.has(.popUpToaster) else { return 0 }
            let me = scene.me.position
            var nearest: (Vec2, Double)?
            for s in scene.view.shots where s.owner != scene.mySeat {
                let d = s.position.distanceSquared(to: me)
                if d <= 90 * 90 && (nearest == nil || d < nearest!.1) { nearest = (s.position, d) }
            }
            guard let (pea, _) = nearest else { return 0 }
            let dir = probe - me
            guard dir.lengthSquared > 1e-6 else { return 0 }
            return 0.8 * abs(dir.normalized.cross((pea - me).normalized))
        }
    }

    /// Package scratch on every fighter (`Fighter.roll`). Reset every round.
    public struct RollFighterData: Codable, Sendable, Equatable {
        /// Close Shave already fired this roll / the next pea is x2.
        public var shaveUsed = false
        public var shavePrimed = false
        /// Kitchen Timer bubble left and cooldown.
        public var bubbleTime: Double = 0
        public var bubbleCooldown: Double = 0
        /// Tablecloth Trick used this round.
        public var yanked = false
        /// Being slid by a rival's yank.
        public var yankDir: Vec2 = .zero
        public var yankTime: Double = 0
        /// Plate Swap spin left and the target's index (-1 = none).
        public var swapTime: Double = 0
        public var swapTarget = -1
        /// Under the Napkin: seconds without moving, flicking, rolling or being hit.
        public var still: Double = 0
        public init() {}
    }

    /// Package scratch on every pea (`Shot.roll`).
    public struct RollShotData: Codable, Sendable, Equatable {
        /// The pea's speed before a Kitchen Timer bubble slowed it (0 = not slowed).
        public var bubbleSpeed: Double = 0
        public init() {}
    }

    /// Package scratch on the table (`State.roll`).
    public struct RollStateData: Codable, Sendable, Equatable {
        /// Seats whose tablecloth yank is still to be announced.
        public var announce: [Int] = []
        public init() {}
    }
}
