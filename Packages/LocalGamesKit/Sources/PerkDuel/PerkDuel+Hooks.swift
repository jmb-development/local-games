import Foundation
import GameCore
import RealtimeKit

// MARK: - Perk package hooks (spec 12.3)
//
// The simulation, `Stats`, the snapshot and the bot call every registered package once at each hook point, in the
// order of `perkPackages`. A package implements only the hooks it needs; the rest fall back to the empty defaults
// below. Hooks get the whole `State` (a fighter's index is its seat) and must stay deterministic: `state.rng`
// only, fighters in index order, no Set or Dictionary iteration.
//
// Package files (each owns its namespace enum, its catalogue rows and its scratch structs):
//   PerkDuel+PeaPerks.swift      PeaPerks      PeaFighterData / PeaShotData / PeaStateData
//   PerkDuel+BodyPerks.swift     BodyPerks     BodyFighterData / BodyShotData / BodyStateData
//   PerkDuel+KitchenPerks.swift  KitchenPerks  KitchenFighterData / KitchenShotData / KitchenStateData
//   PerkDuel+RarePerks.swift     RarePerks     RareFighterData / RareShotData / RareStateData
// The scratch lives at `fighter.pea / .bodyData / .kitchen / .rare`, the same four names on `Shot` and on `State`.
//
// Perk code changes the world only through the engine verbs in PerkDuel+Hit.swift (`spawnShot`, `makeShot`,
// `burst`, `addPatch`, `jolt`, `knock`, `hurt`, `heal`, `giveAmmo`, `applyBurn`, `applySlow`, `applyFreeze`,
// `addObject`, `spawnLoose`, `dropCrumb`, `addPop`, `teleport`), which enforce the caps of spec 5.5.

extension PerkDuel {
    /// Every perk package, in call order. Already complete: packages never edit this list.
    static let perkPackages: [any PerkPackage.Type] = [PeaPerks.self, BodyPerks.self, KitchenPerks.self, RarePerks.self]

    // MARK: Hook payloads

    /// Where damage comes from.
    public enum HitSource: Int, Codable, Sendable {
        /// A pea striking a fighter directly.
        case pea
        /// An area burst (Popcorn Pop, Egg Timer, a watermelon).
        case burst
        /// Burn ticks and hot splats.
        case burn
        /// Contact with a loose body or a roller, and other perk contact damage (a whirlpool's centre).
        case contact
        /// A Heavy Landing thump.
        case stomp
        /// The map's own hob rings and steam.
        case hazard
        /// Falling off.
        case fall

        /// Bubbles block these, and the per-hit damage cap applies to them.
        public var isBlockable: Bool { self == .pea || self == .burst || self == .contact || self == .stomp }
        /// A roll or an untouchable spell lets these pass through.
        public var isDodgeable: Bool { self != .fall && self != .burn }
    }

    /// One packet of damage on its way through `hurt` (pipeline order: tryParry, shield, adjustHit, damage,
    /// knockback, onHit, onHurt).
    public struct Hit: Sendable {
        public var source: HitSource
        /// Seat of whoever caused it (nil = nobody: a hazard, a fall).
        public var shooter: Int?
        public var amount: Double
        /// Which way it pushes (any length; zero = straight up).
        public var dir: Vec2
        /// Knockback impulse before the health, kettle and weight terms of spec 4.3 (0 = none).
        public var knock: Double
        /// Multiplies the sideways part of the knockback: 1 pushes away, negative pulls (Noodle Lasso).
        public var knockSign: Double
        /// Produced by a legendary effect: the damage cap is 80 instead of 60.
        public var legendary = false
        /// The pea behind it, when there is one (a copy: changing it changes nothing in flight).
        public var shot: Shot?
        /// For the hooks: free use.
        public var tag = 0

        public init(source: HitSource, shooter: Int?, amount: Double, dir: Vec2 = .zero, knock: Double = 0,
                    knockSign: Double = 1, legendary: Bool = false, shot: Shot? = nil, tag: Int = 0) {
            self.source = source
            self.shooter = shooter
            self.amount = amount
            self.dir = dir
            self.knock = knock
            self.knockSign = knockSign
            self.legendary = legendary
            self.shot = shot
            self.tag = tag
        }
    }

    public enum HitResult: Equatable, Sendable {
        /// A bubble took it.
        case blocked
        /// Pan Parry batted it back.
        case parried
        /// The target is gone, rolling or untouchable.
        case ignored
        /// This much health came off.
        case dealt(Double)

        public var landed: Bool { if case .dealt = self { return true } else { return false } }
    }

    /// Per-flick knobs a package can turn in `onFire`.
    public struct FireContext: Sendable {
        /// The pea is not launched; ammo and cooldown are still spent.
        public var dud = false
        /// Peas taken from the bowl.
        public var ammoCost = 1
        /// Multiplier on this flick's cooldown.
        public var cooldownMul = 1.0
        /// Multiplier on this flick's recoil (`Stats.recoil`).
        public var recoilMul = 1.0

        public init() {}
    }

    // MARK: Bot scene

    /// What a bot sees in one tick, for package play tweaks (public data only).
    public struct BotScene: Sendable {
        public var view: PublicView
        public var me: FighterView
        public var mySeat: Int
        /// My own body from the private view, when it carries one.
        public var myBody: DuelBody?
        public var stats: Stats
        public var skill: Double
        /// Cached perk lists per seat (from non-combat snapshots).
        public var perksBySeat: [[Perk]]
        public var target: FighterView?
        /// The room as the bot sees it.
        public var world: World
        public var nav: NavGraph

        public init(view: PublicView, me: FighterView, mySeat: Int, myBody: DuelBody?, stats: Stats, skill: Double,
                    perksBySeat: [[Perk]], target: FighterView?, world: World, nav: NavGraph) {
            self.view = view
            self.me = me
            self.mySeat = mySeat
            self.myBody = myBody
            self.stats = stats
            self.skill = skill
            self.perksBySeat = perksBySeat
            self.target = target
            self.world = world
            self.nav = nav
        }

        public var myPerks: PerkCounts { stats.counts }
    }
}

/// The hook surface of one perk package. Every requirement has an empty default.
protocol PerkPackage {
    typealias State = PerkDuel.State
    typealias Stats = PerkDuel.Stats
    typealias Perk = PerkDuel.Perk
    typealias PerkRow = PerkDuel.PerkRow
    typealias Hit = PerkDuel.Hit
    typealias FireContext = PerkDuel.FireContext
    typealias FighterView = PerkDuel.FighterView
    typealias BotScene = PerkDuel.BotScene
    typealias DuelInput = PerkDuel.DuelInput
    typealias Tuning = PerkDuel.Tuning

    /// This family's catalogue rows.
    static var rows: [PerkRow] { get }
    /// Add or multiply into `s` from `s.counts` (order-independent; caps are applied after).
    static func applyStats(_ s: inout Stats)

    // Round flow
    /// After `startRound` has placed and healed everyone: reset per-round scratch, add round-start things.
    static func onRoundStart(_ state: inout State)
    /// A perk was just taken (pick or auto-pick).
    static func onPick(_ state: inout State, _ i: Int, _ perk: Perk)

    // Body
    /// Once per combat step per living fighter, after the core's timers and statuses, before it moves.
    static func onFighterTick(_ state: inout State, _ i: Int, _ stats: Stats, _ effects: inout [GameEffect])
    /// Situational changes to this step's movement numbers (`params` starts as `stats.moveParams`).
    static func adjustMove(_ state: State, _ i: Int, _ stats: Stats, _ params: inout MoveParams)
    /// Right after `Movement.step`, with what happened: jumped, landed, rolled, launched and the rest.
    static func onMove(_ state: inout State, _ i: Int, _ stats: Stats, _ result: MoveResult)

    // Flicks
    /// False blocks flicking this step.
    static func canFire(_ state: State, _ i: Int) -> Bool
    /// The main pea of a flick, before launch (it already has its id and volley). The other pellets of the flick
    /// are copies made after every package has run, so change the pea here, not after.
    static func onFire(_ state: inout State, _ i: Int, _ stats: Stats, _ shot: inout Shot, _ ctx: inout FireContext)
    /// After the flick was launched and ammo, cooldown and recoil were applied.
    static func afterFire(_ state: inout State, _ i: Int, _ stats: Stats, _ shot: Shot)

    // Peas
    /// Every step for every flying pea (not stuck ones), before it moves.
    static func onShotTick(_ state: inout State, _ shot: inout Shot)
    /// The pea just reflected off terrain (velocity already turned, counters already updated). `free` is true
    /// off steel, springy terrain and bouncy splats, which spend no bounce.
    static func onShotReflect(_ state: inout State, _ shot: inout Shot, _ touch: Touch, free: Bool)
    /// The pea is about to splat on terrain or a loose body. Return true to keep it.
    static func onShotSplat(_ state: inout State, _ shot: inout Shot, _ touch: Touch) -> Bool
    /// The pea is gone (any removal), after the core's own burst.
    static func onShotEnd(_ state: inout State, _ shot: Shot, at point: Vec2)
    /// A splat of `seat`'s was just laid or refreshed at `state.patches[patchIndex]`.
    static func onPatchMade(_ state: inout State, _ patchIndex: Int, by seat: Int)

    // Hit pipeline (order: tryParry, shield, adjustHit, damage, knockback, onHit, onHurt)
    /// Return true when fighter `i` batted the pea back (spawn the return pea yourself).
    static func tryParry(_ state: inout State, _ i: Int, _ hit: Hit) -> Bool
    /// Change the hit before it lands (amount, knock, direction, sign).
    static func adjustHit(_ state: State, _ hit: inout Hit, target: Int)
    /// The shooter's on-hit effects (`hit.shooter` is non-nil and not the target).
    static func onHit(_ state: inout State, _ hit: Hit, target: Int, dealt: Double)
    /// The target's on-hurt effects.
    static func onHurt(_ state: inout State, _ i: Int, _ hit: Hit, dealt: Double)
    /// Fighter `i` fell off (before the fall's damage or knockout).
    static func onFall(_ state: inout State, _ i: Int, credited: Int?)
    /// Fighter `victim` is out for the round.
    static func onKnockout(_ state: inout State, _ victim: Int, credited: Int?, _ effects: inout [GameEffect])

    // World
    /// Fighter `i` ate a crumb (the plain +1 pea and +4 health are already applied).
    static func onPickup(_ state: inout State, _ i: Int, crumbAt: Vec2)
    /// Once per combat step after peas, patches and crumbs: objects, auras, timers.
    static func onTick(_ state: inout State, _ stats: [Stats], _ effects: inout [GameEffect])

    // Snapshot and bots
    /// Add this family's flag bits for fighter `i` (`view.flags`).
    static func decorate(_ view: inout FighterView, _ state: State, _ i: Int)
    /// Added to the score of a candidate goal node.
    static func botGoalTerm(_ scene: BotScene, node: Vec2) -> Double
    /// True to roll now (if a roll is ready).
    static func botWantsRoll(_ scene: BotScene) -> Bool
    /// Last word on the input the bot is about to send.
    static func botOverrideInput(_ scene: BotScene, _ input: inout DuelInput)
}

extension PerkPackage {
    static var rows: [PerkRow] { [] }
    static func applyStats(_ s: inout Stats) {}
    static func onRoundStart(_ state: inout State) {}
    static func onPick(_ state: inout State, _ i: Int, _ perk: Perk) {}
    static func onFighterTick(_ state: inout State, _ i: Int, _ stats: Stats, _ effects: inout [GameEffect]) {}
    static func adjustMove(_ state: State, _ i: Int, _ stats: Stats, _ params: inout MoveParams) {}
    static func onMove(_ state: inout State, _ i: Int, _ stats: Stats, _ result: MoveResult) {}
    static func canFire(_ state: State, _ i: Int) -> Bool { true }
    static func onFire(_ state: inout State, _ i: Int, _ stats: Stats, _ shot: inout Shot, _ ctx: inout FireContext) {}
    static func afterFire(_ state: inout State, _ i: Int, _ stats: Stats, _ shot: Shot) {}
    static func onShotTick(_ state: inout State, _ shot: inout Shot) {}
    static func onShotReflect(_ state: inout State, _ shot: inout Shot, _ touch: Touch, free: Bool) {}
    static func onShotSplat(_ state: inout State, _ shot: inout Shot, _ touch: Touch) -> Bool { false }
    static func onShotEnd(_ state: inout State, _ shot: Shot, at point: Vec2) {}
    static func onPatchMade(_ state: inout State, _ patchIndex: Int, by seat: Int) {}
    static func tryParry(_ state: inout State, _ i: Int, _ hit: Hit) -> Bool { false }
    static func adjustHit(_ state: State, _ hit: inout Hit, target: Int) {}
    static func onHit(_ state: inout State, _ hit: Hit, target: Int, dealt: Double) {}
    static func onHurt(_ state: inout State, _ i: Int, _ hit: Hit, dealt: Double) {}
    static func onFall(_ state: inout State, _ i: Int, credited: Int?) {}
    static func onKnockout(_ state: inout State, _ victim: Int, credited: Int?, _ effects: inout [GameEffect]) {}
    static func onPickup(_ state: inout State, _ i: Int, crumbAt: Vec2) {}
    static func onTick(_ state: inout State, _ stats: [Stats], _ effects: inout [GameEffect]) {}
    static func decorate(_ view: inout FighterView, _ state: State, _ i: Int) {}
    static func botGoalTerm(_ scene: BotScene, node: Vec2) -> Double { 0 }
    static func botWantsRoll(_ scene: BotScene) -> Bool { false }
    static func botOverrideInput(_ scene: BotScene, _ input: inout DuelInput) {}
}
