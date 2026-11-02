import Foundation
import GameCore
import RealtimeKit

// MARK: - Package A: trade-offs (perks 50–78)
//
// Every trade-off has a real downside (spec §4 Package A). Most are `Stats` lines; the rest are small `fire` /
// `hurt` hooks. The package adds no per-tick snapshot bytes: every visual is derived on the phone from the cached
// perk lists (DuelCanvas+TradeOffs.swift).

extension PerkDuel {
    enum TradeOffPerks: PerkPackage {}

    /// Package scratch on every fighter (`Fighter.tradeOff`).
    public struct TradeOffFighterData: Codable, Sendable, Equatable {
        /// Salad Tongs: the current flick fires a back pea (set in `onFire`, spent in `afterFire`).
        public var tongsPending = false
        /// The current flick is a Burnt Toast dud.
        public var dud = false
        /// Waste Not: the last volley that refunded a pea (a volley refunds once).
        public var lastRefundVolley = 0
        public init() {}
    }

    /// Package scratch on every pea (`Shot.tradeOff`).
    public struct TradeOffShotData: Codable, Sendable, Equatable {
        public init() {}
    }

    /// Package scratch on the table (`State.tradeOff`).
    public struct TradeOffStateData: Codable, Sendable, Equatable {
        public init() {}
    }
}

extension PerkDuel.TradeOffPerks {
    typealias Perk = PerkDuel.Perk

    // MARK: Numbers

    static let ghostPepperCost: Double = 3
    static let espressoDrain: Double = 2
    static let kickbackPx: Double = 6
    static let shakerFan: Double = 0.22
    static let wobble: Double = 0.18
    static let dudChance = 5   // 1 in 5
    static let crockPotTime: Double = 10
    static let appetizerTime: Double = 8
    static let sugarCrashSlow: Double = 1.0
    static let greaseFireSplash: Double = 34

    /// The build of fighter `i` (with a Copycat loan), without rebuilding `Stats`.
    static func counts(_ state: State, _ i: Int) -> PerkDuel.PerkCounts {
        guard state.fighters.indices.contains(i) else { return PerkDuel.PerkCounts() }
        let f = state.fighters[i]
        return PerkDuel.PerkCounts(f.borrowed.map { f.perks + [$0] } ?? f.perks)
    }

    // MARK: Stats

    static func applyStats(_ s: inout Stats) {
        let c = s.counts
        func n(_ p: Perk) -> Double { Double(c[p]) }
        func pow(_ x: Double, _ p: Perk) -> Double { Foundation.pow(x, n(p)) }

        // Damage for survival.
        s.damage *= pow(1.5, .glassBowl) * pow(1.8, .halfPortion) * pow(1.5, .ghostPepper)
        s.maxHPMul *= pow(0.6, .glassBowl)
        s.magazineMul *= pow(0.5, .halfPortion)
        s.speed *= pow(1.2, .doubleEspresso)
        s.fireInterval *= pow(0.8, .doubleEspresso)
        s.maxHP -= 40 * n(.paperPlate)
        s.shields += 2 * c[.paperPlate]

        // Body and movement.
        s.maxHP += 60 * n(.bigAppetite)
        s.radius *= pow(1.3, .bigAppetite)
        s.speed *= pow(0.85, .bigAppetite)
        if c.has(.castIronPan) {
            s.damageTakenMul *= 0.7
            s.canRoll = false
            s.shoveImmune = true
        }
        s.dodgeCooldown *= pow(0.5, .jumpingBean)
        s.dodgeTime += 0.04 * n(.jumpingBean)
        s.maxHP -= 25 * n(.jumpingBean)
        if c.has(.greasedPan) {
            s.speed *= 1.4
            s.accel = min(s.accel, 3.5)
        }
        s.damage *= pow(1.3, .kickbackLadle)
        s.speed *= pow(1.45, .sugarCrash)
        s.speed *= pow(1.25, .fastFood)
        s.fireInterval *= pow(0.85, .fastFood)
        s.maxHP -= 30 * n(.fastFood)

        // Bowl and reload.
        s.magazine -= 2 * c[.leakyBowl]
        s.reloadTime *= pow(0.35, .leakyBowl)
        if c.has(.bulkBin) {
            s.magazine += 8
            s.reloadTime *= 2.2
            s.idleReload = false
        }
        s.magazine -= 3 * c[.wasteNot]
        if c.has(.ironStomach) {
            s.statusImmune = true
            s.healingMul *= 0.5
        }

        // Pea shape and flight.
        if c.has(.pepperShaker) {
            s.pellets += 2 * c[.pepperShaker]
            s.damage *= c[.pepperShaker] >= 2 ? 0.3 : 0.45
            s.shotLife *= 0.45
        }
        if c.has(.pepperGrinder) {
            s.fireInterval *= 0.5
            s.damage *= 0.6
            s.magazine += 6
            s.reloadTime *= 1.6
        }
        s.shotSpeed *= pow(1.45, .longSpoon)
        s.shotLife *= pow(1.4, .longSpoon)
        s.damage *= pow(1.4, .longSpoon)
        s.fireInterval *= pow(1.8, .longSpoon)
        s.magazine -= 2 * c[.longSpoon]
        if c.has(.dumplingDrop) {
            s.shotRadius *= 2.5   // capped at 13 by Foundation
            s.damage *= 2
            s.shotSpeed *= 0.5
            s.fireInterval *= 1.8
            s.pierce += 1
            s.shove += 8
        }
        if c.has(.wobblySpoon) {
            s.damage *= 1.3
            s.fireInterval *= 0.85
        }
        s.damage *= pow(1.5, .burntToast) * pow(0.8, .paringKnife)

        // Self-risk shots.
        s.bounces += 2 * c[.pinballPeas]
        if c.has(.greaseFire) {
            s.damage *= 1.2
            // Popcorn is in `splash` already (core runs first): Grease Fire adds 12 to it, else sets 34.
            s.splash = c.has(.popcorn) ? s.splash + 12 : max(s.splash, greaseFireSplash)
        }
    }

    static func onRoundStart(_ state: inout State) {
        for i in state.fighters.indices { state.fighters[i].tradeOff = PerkDuel.TradeOffFighterData() }
    }

    // MARK: Fighters

    static func onFighterTick(_ state: inout State, _ i: Int, _ stats: Stats, _ effects: inout [GameEffect]) {
        // Double Espresso: lose 2 health a second in combat (never below 1, no `sinceHurt` reset).
        if stats.counts.has(.doubleEspresso) {
            PerkDuel.payHealth(&state, i, espressoDrain * Double(stats.counts[.doubleEspresso]) * PerkDuel.dt)
        }
    }

    static func onRollEnd(_ state: inout State, _ i: Int, _ stats: Stats) {
        // Sugar Crash: slowed for 1 s after every roll. Self-inflicted, so Iron Stomach doesn't stop it.
        if stats.counts.has(.sugarCrash) {
            state.fighters[i].slowTime = max(state.fighters[i].slowTime, sugarCrashSlow)
        }
    }

    // MARK: Flicks

    /// Turns a pea by `angle` around `center` (its launch spot turns with it).
    static func turn(_ shot: inout Shot, by angle: Double, around center: Vec2) {
        guard angle != 0 else { return }
        shot.vel = shot.vel.rotated(by: angle)
        shot.pos = center + (shot.pos - center).rotated(by: angle)
    }

    /// Angle offsets of a Pepper Shaker fan of `n` peas over ±0.22 rad.
    static func fanOffsets(_ n: Int) -> [Double] {
        guard n > 1 else { return [0] }
        return (0..<n).map { -shakerFan + 2 * shakerFan * Double($0) / Double(n - 1) }
    }

    static func onFire(_ state: inout State, _ i: Int, _ stats: Stats, _ shot: inout Shot,
                       _ ctx: inout PerkDuel.FireContext) {
        let c = stats.counts
        let center = state.fighters[i].pos
        var data = state.fighters[i].tradeOff
        data.dud = false
        data.tongsPending = false
        // A ready Watermelon Lob (Package D, legendary) never fizzles or veers off; timing stamps still apply.
        let melon = PerkDuel.RarePerks.isMelonFlick(state, i)

        // Burnt Toast: 1 in 5 flicks is a dud (the pea and the cooldown are spent, a puff at the spoon).
        if c.has(.burntToast) && !melon && state.rng.int(in: 0...(dudChance - 1)) == 0 {
            ctx.dud = true
            data.dud = true
            PerkDuel.addPop(&state, at: shot.pos, .wall)
        }
        // Wobbly Spoon: each pea a little off line.
        if c.has(.wobblySpoon) && !melon {
            turn(&shot, by: Double.random(in: -wobble...wobble, using: &state.rng), around: center)
        }
        // Pepper Shaker: the main pea is the middle of the fan (the off-centre one for an even fan).
        if stats.pellets > 0 && c.has(.pepperShaker) {
            let offsets = fanOffsets(stats.pellets + 1)
            turn(&shot, by: offsets[offsets.count / 2], around: center)
        }
        // Timing perks, stamped at the flick.
        let t = state.roundTime
        if c.has(.crockPot) { shot.damage *= t < crockPotTime ? 0.7 : 1.45 }
        if c.has(.appetizer) { shot.damage *= t < appetizerTime ? 1.5 : 0.8 }
        // Paring Knife.
        if c.has(.paringKnife) { shot.cutsBlocks = true }
        // Salad Tongs: 2 peas a flick (with 1 left only the front pea goes).
        if c.has(.saladTongs) && state.fighters[i].ammo >= 2 && !melon {
            ctx.ammoCost = max(ctx.ammoCost, 2)
            data.tongsPending = !data.dud
        }
        state.fighters[i].tradeOff = data
    }

    static func afterFire(_ state: inout State, _ i: Int, _ stats: Stats, _ shot: Shot) {
        let c = stats.counts
        let data = state.fighters[i].tradeOff
        let center = state.fighters[i].pos
        // A Watermelon Lob flick (Package D) gets no pellets or back pea.
        if !data.dud && shot.kind != PerkDuel.ShotKind.watermelon.rawValue {
            var extra = shot
            extra.noProc = true
            extra.hit = []
            // Pepper Shaker pellets: copies of the launched pea across the fan.
            if stats.pellets > 0 && c.has(.pepperShaker) {
                let offsets = fanOffsets(stats.pellets + 1)
                let main = offsets[offsets.count / 2]
                for (k, a) in offsets.enumerated() where k != offsets.count / 2 {
                    var pellet = extra
                    turn(&pellet, by: a - main, around: center)
                    PerkDuel.spawnShot(&state, pellet)
                }
            }
            // Salad Tongs: a full pea straight behind.
            if data.tongsPending {
                var back = extra
                turn(&back, by: .pi, around: center)
                PerkDuel.spawnShot(&state, back)
            }
        }
        state.fighters[i].tradeOff.tongsPending = false
        state.fighters[i].tradeOff.dud = false

        // Ghost Pepper: each flick costs 3 health (never below 1).
        if c.has(.ghostPepper) { PerkDuel.payHealth(&state, i, ghostPepperCost * Double(c[.ghostPepper])) }
        // Kickback Ladle: 6 px straight back per stack. Self-inflicted, so Cast Iron Pan doesn't stop it.
        if c.has(.kickbackLadle) {
            let back = Vec2(angle: state.fighters[i].aim + .pi)
            var p = state.fighters[i].pos + back * (kickbackPx * Double(c[.kickbackLadle]))
            PerkDuel.Arena.resolve(&p, radius: stats.radius, obstacles: state.blockers)
            state.fighters[i].pos = p
        }
    }

    // MARK: Peas

    static func onShotTick(_ state: inout State, _ shot: inout Shot) {
        // Paring Knife covers every pea its holder owns (extras made by other packages too).
        // Sous Chef peas and Salt Mill grains (`rare.plain`) carry no perk effects.
        if !shot.cutsBlocks && !shot.rare.plain && counts(state, shot.owner).has(.paringKnife) { shot.cutsBlocks = true }
    }

    static func onShotBounce(_ state: inout State, _ shot: inout Shot) {
        // Pinball Peas: once bounced, the holder's own pea can hit them.
        if !shot.hitsOwner && counts(state, shot.owner).has(.pinballPeas) { shot.hitsOwner = true }
    }

    static func onShotEnd(_ state: inout State, _ shot: inout Shot, _ reason: PerkDuel.ShotEnd) -> Bool {
        // Grease Fire: a splash on clutter or the edge reaches the shooter too.
        if reason == .wall && shot.splash > 0 && !shot.rare.plain { selfSplash(&state, shot, at: shot.pos) }
        return false
    }

    /// Grease Fire: the holder is caught in their own splash at the normal 50%.
    static func selfSplash(_ state: inout State, _ shot: Shot, at point: Vec2) {
        let i = shot.owner
        guard state.fighters.indices.contains(i), counts(state, i).has(.greaseFire) else { return }
        let f = state.fighters[i]
        guard f.alive, f.isPresent, f.dodgeTime <= 0, f.untouchable <= 0 else { return }
        guard f.pos.distance(to: point) <= shot.splash + f.stats.radius else { return }
        var hit = PerkDuel.Hit(source: .splash, shooter: i, amount: shot.damage * PerkDuel.Tuning.splashFactor)
        hit.dir = (f.pos - point).normalized
        hit.tag = 50   // a Grease Fire self-splash
        PerkDuel.hurt(&state, i, hit)
    }

    // MARK: Hits

    static func adjustHit(_ state: State, _ hit: inout PerkDuel.Hit, target: Int) {
        // Sour Grapes: ×1.5 on the strict leader, ×0.7 on everyone else.
        guard hit.source.isPea, hit.shot?.rare.plain != true, let s = hit.shooter, s != target,
              counts(state, s).has(.sourGrapes) else { return }
        var top = 0
        for f in state.fighters where f.isPresent { top = max(top, f.wins) }
        let wins = state.fighters[target].wins
        hit.amount *= wins == top && wins > state.fighters[s].wins ? 1.5 : 0.7
    }

    static func onHit(_ state: inout State, _ hit: PerkDuel.Hit, target: Int, dealt: Double) {
        guard hit.source == .pea, let s = hit.shooter, let shot = hit.shot, !shot.rare.plain else { return }
        let c = counts(state, s)
        // Waste Not: a pea that lands comes back to the bowl (once per volley, not while reloading, never over).
        if c.has(.wasteNot), shot.volley != 0, state.fighters[s].tradeOff.lastRefundVolley != shot.volley,
           state.fighters[s].reload <= 0, state.fighters[s].alive {
            state.fighters[s].tradeOff.lastRefundVolley = shot.volley
            let bowl = state.fighters[s].stats.magazine
            state.fighters[s].ammo = min(bowl, state.fighters[s].ammo + 1)
        }
        // Grease Fire: the splash at the hit reaches the shooter too.
        if c.has(.greaseFire) && shot.splash > 0 { selfSplash(&state, shot, at: shot.pos) }
    }

    // MARK: Bots

    static func botMoveTerm(_ scene: PerkDuel.BotScene, probe: Vec2) -> Double {
        let c = scene.myPerks
        var term = 0.0
        let me = scene.me.position
        if let target = scene.target {
            let d = probe.distance(to: target.position)
            let t = scene.view.roundTime
            // Brawlers close in: Pepper Shaker, Double Espresso, Appetizer while it lasts.
            if c.has(.pepperShaker) || c.has(.doubleEspresso) || c.has(.appetizer) && t < appetizerTime {
                term -= 0.5 * d / 100
            }
            // Long Spoon keeps its distance; Crock Pot waits out the opening.
            if c.has(.longSpoon) && d < 160 { term -= 0.5 * (160 - d) / 60 }
            if c.has(.crockPot) && t < crockPotTime && d < 150 { term -= 0.3 * (150 - d) / 60 }
            // Grease Fire: don't stand in your own splash.
            if c.has(.greaseFire) && d < scene.stats.splash + scene.stats.radius + 16 { term -= 1 }
        }
        // Kickback Ladle: lean toward the middle so the recoil doesn't push out of the safe circle.
        if c.has(.kickbackLadle) {
            let center = PerkDuel.Arena.center
            term += 0.3 * (me.distance(to: center) - probe.distance(to: center)) / 26
        }
        // Pinball Peas: keep clear of my own peas that are out away from me (they may come back).
        if c.has(.pinballPeas) {
            var near = 0
            for s in scene.view.shots where s.owner == scene.mySeat && s.position.distance(to: me) > 40
                && s.position.distance(to: probe) < scene.stats.radius + s.radius + 14 { near += 1 }
            term -= 0.8 * Double(min(near, 3))
        }
        return term
    }

    static func botAdjustFire(_ scene: PerkDuel.BotScene, _ fire: inout Bool, _ lead: inout Double,
                              _ suppressRoll: inout Bool) {
        // Every flick costs health (Ghost Pepper) or a big share of a small bowl (Half Portion, Waste Not):
        // only flick with a clear line.
        let c = scene.myPerks
        guard fire, c.has(.ghostPepper) || c.has(.halfPortion) || c.has(.wasteNot), let target = scene.target else {
            return
        }
        if !PerkDuel.Arena.clearLine(scene.me.position, target.position, inflate: scene.stats.shotRadius,
                                     obstacles: scene.view.blockers) {
            fire = false
        }
    }

    static func botTargetTerm(_ scene: PerkDuel.BotScene, rival: PerkDuel.FighterView, seat: Int) -> Double {
        // Sour Grapes: go after the strict leader.
        guard scene.myPerks.has(.sourGrapes) else { return 0 }
        let top = scene.view.fighters.map(\.wins).max() ?? 0
        return rival.wins == top && rival.wins > scene.me.wins ? -60 : 30
    }
}
