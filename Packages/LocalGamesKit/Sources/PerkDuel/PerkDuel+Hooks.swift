import Foundation
import GameCore
import RealtimeKit

// MARK: - Perk package hooks
//
// The sim, `Stats` and the snapshot call every registered package once at each hook point, in the order of
// `perkPackages`. A package only implements the hooks it needs; the rest fall back to the empty defaults below.
// Hooks get the whole `State` (fighter index == seat) and must stay deterministic: `state.rng` only, fighters in
// index order, no Set/Dictionary iteration.
//
// Package files (each owns its namespace enum, its scratch structs and its canvas file):
//   A  PerkDuel+TradeOffs.swift    TradeOffPerks   TradeOffFighterData / TradeOffShotData / TradeOffStateData
//   B  PerkDuel+PeaPerks.swift     PeaPerks        PeaFighterData / PeaShotData / PeaStateData
//   C  PerkDuel+RollPerks.swift    RollPerks       RollFighterData / RollShotData / RollStateData
//   C  PerkDuel+GroundPerks.swift  GroundPerks     GroundFighterData / GroundShotData / GroundStateData
//   D  PerkDuel+RarePerks.swift    RarePerks       RareFighterData / RareShotData / RareStateData

extension PerkDuel {
    /// Every perk package, in call order. Already complete: packages never edit this list.
    static let perkPackages: [any PerkPackage.Type] = [TradeOffPerks.self, PeaPerks.self, RollPerks.self,
                                                        GroundPerks.self, RarePerks.self]

    // MARK: Hook payloads

    /// Where damage comes from. Pea-like sources can be blocked by bubbles, are capped at 80 (100 legendary) and
    /// give lifesteal.
    public enum HitSource: Int, Codable, Sendable {
        /// A pea striking a fighter directly.
        case pea
        /// Popcorn / Grease Fire / any area burst caused by a pea.
        case splash
        /// Burn ticks (Hot Sauce).
        case burn
        /// Auras (Garlic Breath), whirlpool centre.
        case aura
        /// Body contact (Meat Tenderizer), orbiter bumps (Lazy Susan).
        case contact
        /// Mines, hot potatoes, Panic Pickle, Cling Wrap jumps and other blasts.
        case blast
        /// Health costs and drains (Ghost Pepper, Double Espresso): never below 1 HP, no credit.
        case cost

        public var isPea: Bool { self == .pea || self == .splash }
    }

    /// One packet of damage on its way through `hurt` (spec §3.2 hit pipeline).
    public struct Hit: Sendable {
        public var source: HitSource
        /// Seat of whoever caused it (nil = nobody: zone, costs).
        public var shooter: Int?
        public var amount: Double
        /// Push direction (unit vector, or zero).
        public var dir: Vec2 = .zero
        /// Velocity knockback (baseline feel only).
        public var knock: Double = 0
        /// Direct shove in px (`shove(_:_:_:_:)`), after damage.
        public var shove: Double = 0
        /// Seconds of slow (Sticky Syrup).
        public var slow: Double = 0
        public var lifesteal: Double = 0
        /// Produced by a legendary effect: damage cap 100 instead of 80.
        public var legendary = false
        /// Paring Knife: skips bubbles, parries, coasters and orbiters.
        public var cutsBlocks = false
        /// The pea behind it, when there is one (a copy: changing it changes nothing in flight).
        public var shot: Shot?
        /// For the hooks: free use (e.g. "this is a Cling Wrap jump, don't chain").
        public var tag: Int = 0

        public init(source: HitSource, shooter: Int?, amount: Double) {
            self.source = source
            self.shooter = shooter
            self.amount = amount
        }

        public var volley: Int { shot?.volley ?? 0 }
    }

    public enum HitResult: Equatable, Sendable {
        /// A bubble (or other block) took it.
        case blocked
        /// Pan Parry batted it back.
        case parried
        /// A death-prevention hook (Microwave Reheat) took over.
        case prevented
        /// The target is gone, rolling-immune or untouchable.
        case ignored
        /// This much health came off.
        case dealt(Double)

        public var landed: Bool { if case .dealt = self { return true } else { return false } }
    }

    /// Per-flick knobs a package can turn in `onFire`.
    public struct FireContext: Sendable {
        /// The pea is not launched (Burnt Toast); ammo and cooldown are still spent.
        public var dud = false
        /// Peas taken from the bowl (Salad Tongs: 2).
        public var ammoCost = 1
        /// Multiplier on this flick's cooldown (Hangry 0.7).
        public var cooldownMul: Double = 1
    }

    /// Per-step movement knobs a package can turn in `adjustMove`.
    public struct MoveTuning: Sendable {
        /// Target walking speed (slow and Stats already applied).
        public var speed: Double
        /// Acceleration toward the stick's speed.
        public var accel: Double
        /// False: the fighter stands still (frozen, toasting, Plate Swap spin).
        public var canMove: Bool
    }

    /// Why a pea is about to leave the table.
    public enum ShotEnd: Sendable {
        /// Its life ran out (Ladle Return can keep it).
        case expired
        /// It hit clutter or the table edge with no bounces left.
        case wall
        /// It landed on a fighter (or a bubble/parry/object) and is used up.
        case spent
    }

    // MARK: Bot scene

    /// What a bot sees in one tick, for package play tweaks (public data only).
    public struct BotScene {
        public var view: PublicView
        public var me: FighterView
        public var mySeat: Int
        public var myPerks: PerkCounts
        public var stats: Stats
        public var skill: Double
        /// Cached perk lists per seat (from non-combat snapshots).
        public var perksBySeat: [[Perk]]
        public var target: FighterView?
    }
}

/// The hook surface of one perk package. All hooks have empty defaults.
protocol PerkPackage {
    typealias State = PerkDuel.State
    typealias Stats = PerkDuel.Stats
    typealias Shot = PerkDuel.Shot

    // Stats
    /// Add/multiply into `s` from `s.counts` (order-independent; caps are applied after).
    static func applyStats(_ s: inout Stats)

    // Round flow
    /// After `startRound` has placed and healed everyone: reset per-round scratch.
    static func onRoundStart(_ state: inout State)
    /// A perk was just taken (pick or auto-pick).
    static func onPick(_ state: inout State, _ i: Int, _ perk: PerkDuel.Perk)

    // Fighters
    /// Once per combat step per living fighter, after Foundation timers and statuses, before rolling/moving.
    static func onFighterTick(_ state: inout State, _ i: Int, _ stats: Stats, _ effects: inout [GameEffect])
    /// Situational movement (Hangry, Kitchen Timer, Greased Pan…). Called every step for every living fighter.
    static func adjustMove(_ state: State, _ i: Int, _ stats: Stats, _ move: inout PerkDuel.MoveTuning)
    /// False blocks flicking this step (toasting, a Back for Seconds recovery).
    static func canFire(_ state: State, _ i: Int) -> Bool
    /// The main pea of a flick, before launch: stamp situational damage, kinds, flags; spawn extras with
    /// `spawnShot`. `shot` already has the volley id.
    static func onFire(_ state: inout State, _ i: Int, _ stats: Stats, _ shot: inout Shot,
                       _ ctx: inout PerkDuel.FireContext)
    /// After the flick was launched and ammo/cooldown applied.
    static func afterFire(_ state: inout State, _ i: Int, _ stats: Stats, _ shot: Shot)
    /// A roll just started (charge spent, burn cleared, freeze broken). Change `dodgeTime`/`dodgeDir`/`pos` here.
    static func onRollStart(_ state: inout State, _ i: Int, _ stats: Stats)
    /// A roll just ended.
    static func onRollEnd(_ state: inout State, _ i: Int, _ stats: Stats)
    /// A rival pea passed within (radius + 10) of fighter `i` while rolling (once per pea per roll).
    static func onPerfectRoll(_ state: inout State, _ i: Int, _ shot: inout Shot)

    // Peas
    /// Every step for every live pea, after Foundation homing and before it moves.
    static func onShotTick(_ state: inout State, _ shot: inout Shot)
    /// The pea touched clutter, a board or the edge. Return true to ignore the contact (Steam Peas).
    static func onShotContact(_ state: inout State, _ shot: inout Shot, _ contact: Contact, isEdge: Bool) -> Bool
    /// The pea just bounced (bounce count already spent, `bounced` already +1).
    static func onShotBounce(_ state: inout State, _ shot: inout Shot)
    /// The pea is about to go. Return true to keep it alive (only honoured for `.expired`).
    static func onShotEnd(_ state: inout State, _ shot: inout Shot, _ reason: PerkDuel.ShotEnd) -> Bool
    /// A rival pea touched table object `k` (`catchesPeas`). Return true if the object used the pea up.
    static func onObjectStruck(_ state: inout State, _ k: Int, _ shot: inout Shot) -> Bool

    // Hit pipeline
    /// Step 2: return true when fighter `i` batted the pea back (spawn the return pea yourself).
    static func tryParry(_ state: inout State, _ i: Int, _ hit: PerkDuel.Hit) -> Bool
    /// Step 3: shooter situational bonuses (multiply `hit.amount`), shove changes (Lasso, Bottom Scoop).
    static func adjustHit(_ state: State, _ hit: inout PerkDuel.Hit, target: Int)
    /// Step 4: the hit would splat `i`. Return true to take over (restore hp/pos yourself).
    static func preventFatalHit(_ state: inout State, _ i: Int, _ hit: PerkDuel.Hit) -> Bool
    /// Step 6: the shooter's on-hit effects (`hit.shooter` is non-nil and != target).
    static func onHit(_ state: inout State, _ hit: PerkDuel.Hit, target: Int, dealt: Double)
    /// Step 7: the target's on-hurt effects.
    static func onHurt(_ state: inout State, _ i: Int, _ hit: PerkDuel.Hit, dealt: Double)
    /// Multiplier on safe-zone damage for fighter `i` (Oven Mitts: 0). Wilting is not affected.
    static func zoneFactor(_ state: State, _ i: Int) -> Double

    // World
    /// Once per combat step after peas moved: auras, objects, contact, timers.
    static func onTick(_ state: inout State, _ stats: [Stats], _ effects: inout [GameEffect])
    /// A table object is about to expire or be evicted (life ran out, cap, round end not included).
    static func onObjectRemoved(_ state: inout State, _ object: PerkDuel.TableObject)
    /// Fighter `i` hit 0 HP. Return true to keep them standing (Back for Seconds).
    static func preventKnockout(_ state: inout State, _ i: Int, _ effects: inout [GameEffect]) -> Bool
    /// Fighter `victim` was splatted; `credited` = the seat that gets the splat.
    static func onKnockout(_ state: inout State, _ victim: Int, credited: Int?, _ effects: inout [GameEffect])

    // Snapshot
    /// Fill package flags (`fl` bits) and keys (`lz`, `cc`, `sw`) for fighter `i`.
    static func decorate(_ view: inout PerkDuel.FighterView, _ state: State, _ i: Int)

    // Bots
    /// Added to the score of a candidate move spot.
    static func botMoveTerm(_ scene: PerkDuel.BotScene, probe: Vec2) -> Double
    /// Added to a rival's target score (lower = preferred).
    static func botTargetTerm(_ scene: PerkDuel.BotScene, rival: PerkDuel.FighterView, seat: Int) -> Double
    /// True to roll now (if the roll is ready).
    static func botWantsRoll(_ scene: PerkDuel.BotScene) -> Bool
    /// Tweak the flick decision: `fire`, aim `lead` (0…1, starts at the skill's lead) and `suppressRoll` (skips
    /// evasive rolls; the frozen/burning escape roll still happens).
    static func botAdjustFire(_ scene: PerkDuel.BotScene, _ fire: inout Bool, _ lead: inout Double,
                              _ suppressRoll: inout Bool)
}

extension PerkPackage {
    static func applyStats(_ s: inout Stats) {}
    static func onRoundStart(_ state: inout State) {}
    static func onPick(_ state: inout State, _ i: Int, _ perk: PerkDuel.Perk) {}
    static func onFighterTick(_ state: inout State, _ i: Int, _ stats: Stats, _ effects: inout [GameEffect]) {}
    static func adjustMove(_ state: State, _ i: Int, _ stats: Stats, _ move: inout PerkDuel.MoveTuning) {}
    static func canFire(_ state: State, _ i: Int) -> Bool { true }
    static func onFire(_ state: inout State, _ i: Int, _ stats: Stats, _ shot: inout Shot,
                       _ ctx: inout PerkDuel.FireContext) {}
    static func afterFire(_ state: inout State, _ i: Int, _ stats: Stats, _ shot: Shot) {}
    static func onRollStart(_ state: inout State, _ i: Int, _ stats: Stats) {}
    static func onRollEnd(_ state: inout State, _ i: Int, _ stats: Stats) {}
    static func onPerfectRoll(_ state: inout State, _ i: Int, _ shot: inout Shot) {}
    static func onShotTick(_ state: inout State, _ shot: inout Shot) {}
    static func onShotContact(_ state: inout State, _ shot: inout Shot, _ contact: Contact, isEdge: Bool) -> Bool { false }
    static func onShotBounce(_ state: inout State, _ shot: inout Shot) {}
    static func onShotEnd(_ state: inout State, _ shot: inout Shot, _ reason: PerkDuel.ShotEnd) -> Bool { false }
    static func onObjectStruck(_ state: inout State, _ k: Int, _ shot: inout Shot) -> Bool { false }
    static func tryParry(_ state: inout State, _ i: Int, _ hit: PerkDuel.Hit) -> Bool { false }
    static func adjustHit(_ state: State, _ hit: inout PerkDuel.Hit, target: Int) {}
    static func preventFatalHit(_ state: inout State, _ i: Int, _ hit: PerkDuel.Hit) -> Bool { false }
    static func onHit(_ state: inout State, _ hit: PerkDuel.Hit, target: Int, dealt: Double) {}
    static func onHurt(_ state: inout State, _ i: Int, _ hit: PerkDuel.Hit, dealt: Double) {}
    static func zoneFactor(_ state: State, _ i: Int) -> Double { 1 }
    static func onTick(_ state: inout State, _ stats: [Stats], _ effects: inout [GameEffect]) {}
    static func onObjectRemoved(_ state: inout State, _ object: PerkDuel.TableObject) {}
    static func preventKnockout(_ state: inout State, _ i: Int, _ effects: inout [GameEffect]) -> Bool { false }
    static func onKnockout(_ state: inout State, _ victim: Int, credited: Int?, _ effects: inout [GameEffect]) {}
    static func decorate(_ view: inout PerkDuel.FighterView, _ state: State, _ i: Int) {}
    static func botMoveTerm(_ scene: PerkDuel.BotScene, probe: Vec2) -> Double { 0 }
    static func botTargetTerm(_ scene: PerkDuel.BotScene, rival: PerkDuel.FighterView, seat: Int) -> Double { 0 }
    static func botWantsRoll(_ scene: PerkDuel.BotScene) -> Bool { false }
    static func botAdjustFire(_ scene: PerkDuel.BotScene, _ fire: inout Bool, _ lead: inout Double,
                              _ suppressRoll: inout Bool) {}
}
