import Foundation
import GameCore

// MARK: - Perks

extension PerkDuel {
    /// A permanent upgrade picked by a player who lost a round. Perks stack: picking one again adds its effect
    /// again (up to `maxStacks`). Encoded as its raw number to keep snapshots small.
    ///
    /// Every case has an explicit raw value: these are wire ids. Never renumber or reuse one; a cut perk keeps
    /// its case with `weight 0` in the catalogue. Free ids: 80–99, 120–127. Titles, blurbs, rarity and the rest
    /// live in the catalogue (`PerkDuel+Catalogue.swift`).
    public enum Perk: Int, Codable, Sendable, Hashable, CaseIterable, Identifiable, Comparable {
        // Core (0–19)
        case secondHelping = 0, frozenPeas = 1, meatball = 2, sugarRush = 3, quickRefill = 4, bottomlessBowl = 5
        case rapidFlick = 6, zippySpoon = 7, rubberBand = 8, splitPea = 9, sniffer = 10, snackBack = 11
        case soapBubble = 12, popcorn = 13, skewer = 14, syrup = 15, butterSlide = 16, spatula = 17, tinyTot = 18
        case leftovers = 19
        // Behaviours (20–49)
        case ladleReturn = 20, longSimmer = 21, croutonCrumble = 22, steamPeas = 23, dryingRack = 24
        case lazySusan = 25, hotSauce = 26, iceCube = 27, tasteTest = 28, butterfingers = 29, noodleLasso = 30
        case seasoning = 31, cookieCutter = 32, popUpToaster = 33, saladSpinner = 34, tumbleRefill = 35
        case doubleDip = 36, closeShave = 37, pricklyPear = 38, hangry = 39, sitDown = 40, panParry = 41
        case panicPickle = 42, cleanPlate = 43, coasterCover = 44, garlicBreath = 45, tenderizer = 46
        case cherryBomb = 47, bottomOfTheBowl = 48, sweetRevenge = 49
        // Trade-offs (50–79)
        case glassBowl = 50, halfPortion = 51, ghostPepper = 52, doubleEspresso = 53, paperPlate = 54
        case bigAppetite = 55, castIronPan = 56, jumpingBean = 57, greasedPan = 58, kickbackLadle = 59
        case saladTongs = 60, sugarCrash = 61, fastFood = 62, leakyBowl = 63, bulkBin = 64, wasteNot = 65
        case ironStomach = 66, pepperShaker = 67, pepperGrinder = 68, longSpoon = 69, dumplingDrop = 70
        case wobblySpoon = 71, burntToast = 72, paringKnife = 73, pinballPeas = 74, greaseFire = 75
        case crockPot = 76, appetizer = 77, sourGrapes = 78, rainCheck = 79
        // Rares and legendaries (100–119)
        case tableclothTrick = 100, drainPlughole = 101, kitchenTimer = 102, backForSeconds = 103
        case watermelonLob = 104, plateSwap = 105, sousChef = 106, copycatCook = 107, twoSpoons = 108
        case saltMill = 109, gummyBounce = 110, clingWrap = 111, underTheNapkin = 112, bendyStraw = 113
        case pepperSneeze = 114, cuttingBoard = 115, ovenMitts = 116, hotPotato = 117, soggyCereal = 118
        case microwaveReheat = 119

        public var id: Int { rawValue }
        public static func < (a: Perk, b: Perk) -> Bool { a.rawValue < b.rawValue }

        /// Wire ids are below this.
        public static let idLimit = 128

        /// Older name for `PerkKind`.
        public typealias Kind = PerkKind

        public var def: PerkDef { PerkDuel.def(self) }
        public var title: String { def.title }
        public var blurb: String { def.blurb }
        public var downside: String? { def.downside }
        public var symbol: String { def.symbol }
        var meta: PerkMeta { PerkDuel.metas[rawValue] }
        public var kind: PerkKind { meta.kind }
        public var rarity: Rarity { meta.rarity }
        public var maxStacks: Int { meta.maxStacks }
        public var baseValue: Double { meta.botValue }
        public var tags: PerkTags { meta.tags }
        /// True when `self` and `other` may not both be held.
        public func conflicts(with other: Perk) -> Bool { meta.conflicts(self, with: other, other.meta) }

        /// Lenient wire decoding: unknown ids (a newer build's perks) are dropped, never an error.
        public static func known(_ ids: [Int]) -> [Perk] { ids.compactMap(Perk.init(rawValue:)) }
    }

    public enum Rarity: Int, Sendable, Comparable, CaseIterable, Codable {
        case common = 0, uncommon, rare, legendary
        public static func < (a: Rarity, b: Rarity) -> Bool { a.rawValue < b.rawValue }
        public var label: String {
            switch self {
            case .common: return "COMMON"
            case .uncommon: return "UNCOMMON"
            case .rare: return "RARE"
            case .legendary: return "LEGENDARY"
            }
        }
    }

    /// Stat perks change numbers; behaviours ("tricks") change what peas, rolls or hits do; trade-offs come
    /// with a downside.
    public enum PerkKind: Int, Sendable, Codable {
        case stat = 0, behaviour, tradeoff
        public var label: String {
            switch self {
            case .stat: return "STAT"
            case .behaviour: return "TRICK"
            case .tradeoff: return "TRADE-OFF"
            }
        }
    }

    /// Build tags, for synergy, bots and conflicts. Bit order is fixed: append only.
    public struct PerkTags: OptionSet, Sendable, Hashable {
        public let rawValue: UInt64
        public init(rawValue: UInt64) { self.rawValue = rawValue }

        public static let names = ["volume", "bigShot", "fastShot", "bounce", "pierce", "homing", "split", "splash",
                                   "lifesteal", "sustain", "shield", "roll", "mobility", "control", "knockback",
                                   "burst", "reload", "magazine", "tank", "small", "zone", "onHurt", "onHit",
                                   "field", "summon", "stealth", "lowHP", "rangeLong", "rangeShort", "comeback",
                                   "status"]
        static func bit(_ name: String) -> PerkTags {
            guard let k = names.firstIndex(of: name) else { preconditionFailure("unknown perk tag \(name)") }
            return PerkTags(rawValue: 1 << UInt64(k))
        }
        /// Tags from a space-separated list of names ("" or "-" = none).
        init(_ list: String) {
            self = list.split(separator: " ").filter { $0 != "-" }
                .reduce(into: PerkTags()) { $0.formUnion(PerkTags.bit(String($1))) }
        }

        public static let volume = bit("volume"), bigShot = bit("bigShot"), fastShot = bit("fastShot")
        public static let bounce = bit("bounce"), pierce = bit("pierce"), homing = bit("homing")
        public static let split = bit("split"), splash = bit("splash"), lifesteal = bit("lifesteal")
        public static let sustain = bit("sustain"), shield = bit("shield"), roll = bit("roll")
        public static let mobility = bit("mobility"), control = bit("control"), knockback = bit("knockback")
        public static let burst = bit("burst"), reload = bit("reload"), magazine = bit("magazine")
        public static let tank = bit("tank"), small = bit("small"), zone = bit("zone"), onHurt = bit("onHurt")
        public static let onHit = bit("onHit"), field = bit("field"), summon = bit("summon")
        public static let stealth = bit("stealth"), lowHP = bit("lowHP"), rangeLong = bit("rangeLong")
        public static let rangeShort = bit("rangeShort"), comeback = bit("comeback"), status = bit("status")
    }

    /// Exclusion groups: two perks sharing a group never sit in one build. Append only.
    public struct PerkGroups: OptionSet, Sendable, Hashable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let cheatDeath = PerkGroups(rawValue: 1 << 0)
        public static let bodySize = PerkGroups(rawValue: 1 << 1)
        public static let rollReplace = PerkGroups(rawValue: 1 << 2)
        public static let orbit = PerkGroups(rawValue: 1 << 3)
        public static let timing = PerkGroups(rawValue: 1 << 4)
        public static let bowlSize = PerkGroups(rawValue: 1 << 5)
        public static let shotForm = PerkGroups(rawValue: 1 << 6)
        public static let pace = PerkGroups(rawValue: 1 << 7)
    }

    /// Everything the game knows about one perk.
    public struct PerkDef: Sendable {
        public let perk: Perk
        /// At most 18 characters, unique.
        public let title: String
        /// At most 60 characters.
        public let blurb: String
        /// Trade-offs only, at most 40 characters.
        public let downside: String?
        /// SF Symbol, unique.
        public let symbol: String
        public let rarity: Rarity
        public let kind: PerkKind
        public let maxStacks: Int
        public let tags: PerkTags
        public let likes: PerkTags
        public let dislikes: PerkTags
        public let groups: PerkGroups
        /// Cast Iron Pan: `[.roll]`.
        public let conflictsWithTags: PerkTags
        /// First pick break (1-based round just finished) this may be offered in.
        public let minRound: Int
        /// Hard filter: fewer players present than this and it is never offered.
        public let minPlayers: Int
        /// Weight inside its rarity tier (default 4); 0 = retired, never offered.
        public let weight: Int
        /// The bots' starting value (context adjustments live in `contextValue`).
        public let botValue: Double

        /// True when `a` and `b` may not both be held.
        public func conflicts(with other: PerkDef) -> Bool {
            perk != other.perk && (!groups.isDisjoint(with: other.groups)
                || !conflictsWithTags.isDisjoint(with: other.tags) || !other.conflictsWithTags.isDisjoint(with: tags))
        }
    }

    /// How many of each perk a build holds, indexed by raw value (order-free view of a perk list).
    public struct PerkCounts: Hashable, Sendable {
        private var n: [UInt8]
        public init() { n = Array(repeating: 0, count: Perk.idLimit) }
        public init<S: Sequence>(_ perks: S) where S.Element == Perk {
            self.init()
            for p in perks { n[p.rawValue] &+= 1 }
        }
        public subscript(_ p: Perk) -> Int { Int(n[p.rawValue]) }
        public func has(_ p: Perk) -> Bool { n[p.rawValue] > 0 }
        public mutating func add(_ p: Perk) { n[p.rawValue] &+= 1 }
    }

    // MARK: Stats

    /// A fighter's numbers after applying every perk they hold. Rebuilt from the perk list whenever needed, so
    /// perks are the only thing stored.
    ///
    /// Pure and order-independent: each perk only ADDS to additive fields (`maxHP`, `magazine`, `bounces`, …)
    /// or MULTIPLIES multiplicative ones (`damage`, `speed`, `fireInterval`, `maxHPMul`, `magazineMul`, …).
    /// `maxHPMul`, `magazineMul` are applied at the end, then the caps and floors below. Package
    /// `applyStats` hooks see `counts` and must follow the same rule.
    public struct Stats: Hashable, Sendable {
        public var maxHP: Double = Tuning.baseHP
        public var maxHPMul: Double = 1
        public var speed: Double = Tuning.moveSpeed
        public var radius: Double = Tuning.fighterRadius
        public var damage: Double = Tuning.damage
        public var fireInterval: Double = Tuning.fireInterval
        public var shotSpeed: Double = Tuning.shotSpeed
        public var shotRadius: Double = Tuning.shotRadius
        public var shotLife: Double = Tuning.shotLife
        /// How far a plain pea flies after it leaves the spoon, before it drops (the aim guide shows this).
        public var reach: Double { shotSpeed * shotLife }
        public var magazine: Int = Tuning.magazine
        public var magazineMul: Double = 1
        public var reloadTime: Double = Tuning.reloadTime
        /// Velocity knockback of a hit (baseline feel; damped to ~5 px, so no perk uses it).
        public var knockback: Double = Tuning.knockback
        /// Direct shove of a hit in px (Spatula 8 per stack).
        public var shove: Double = 0
        public var bounces: Int = 0
        /// Extra pieces each shot splits into (0 = no split).
        public var splits: Int = 0
        /// Homing turn rate in radians per second.
        public var homing: Double = 0
        /// Fraction of damage dealt that heals the shooter.
        public var lifesteal: Double = 0
        /// Hits blocked per round.
        public var shields: Int = 0
        /// Splash radius (0 = none).
        public var splash: Double = 0
        /// Extra rivals a shot can pass through.
        public var pierce: Int = 0
        /// Extra pellets per flick (Pepper Shaker); the package spawns them.
        public var pellets: Int = 0
        /// Seconds a hit slows the target.
        public var slow: Double = 0
        /// Butter Slide level (longer dodge + slick trail when > 0).
        public var butter: Int = 0
        /// Health per second regenerated when unhurt for `Tuning.regenDelay`.
        public var regen: Double = 0
        /// Incoming damage multiplier (with marks, clamped 0.5…1.6 at the hit).
        public var damageTakenMul: Double = 1
        /// Multiplier on all healing (lifesteal, regen, Clean Plate).
        public var healingMul: Double = 1
        /// Roll length in seconds (Butter Slide's bonus is added on top at the roll).
        public var dodgeTime: Double = Tuning.dodgeTime
        public var dodgeCooldown: Double = Tuning.dodgeCooldown
        /// Rolls held at once (Double Dip: 2).
        public var rollCharges: Int = 1
        /// False: the roll button does nothing (Cast Iron Pan).
        public var canRoll = true
        /// Direct shoves do nothing (Cast Iron Pan).
        public var shoveImmune = false
        /// Immune to burn, freeze, mark, slow and enemy butter (Iron Stomach).
        public var statusImmune = false
        /// How quickly movement reaches the stick's speed (Greased Pan: always butter-slow).
        public var accel: Double = Tuning.accel
        /// False: no top-up reloads of a part-full bowl (Bulk Bin).
        public var idleReload = true
        /// The build these numbers came from (for package hooks: `stats.counts[.x]`).
        public var counts = PerkCounts()

        public init() {}

        public init(perks: [Perk]) {
            self.init()
            counts = PerkCounts(perks)
            applyCore()
            for package in PerkDuel.perkPackages { package.applyStats(&self) }
            finish()
        }

        /// The core perks 0–19 (retuned) and Rain Check (a marker: no stats).
        private mutating func applyCore() {
            func n(_ p: Perk) -> Double { Double(counts[p]) }
            func pow(_ x: Double, _ p: Perk) -> Double { Foundation.pow(x, n(p)) }
            maxHP += 30 * n(.secondHelping) - 15 * n(.tinyTot)
            damage *= pow(1.4, .frozenPeas) * pow(0.88, .rapidFlick)
            fireInterval *= pow(1.25, .frozenPeas) * pow(0.75, .rapidFlick)
            shotRadius *= pow(1.5, .meatball)
            shotSpeed *= pow(0.9, .meatball) * pow(1.3, .zippySpoon)
            shotLife *= pow(1.1, .zippySpoon)
            speed *= pow(1.15, .sugarRush)
            reloadTime *= pow(0.7, .quickRefill)
            magazine += 3 * counts[.bottomlessBowl]
            bounces += counts[.rubberBand]
            splits += counts[.splitPea]
            homing += 1.8 * n(.sniffer)
            lifesteal += 0.2 * n(.snackBack)
            shields += counts[.soapBubble]
            if counts.has(.popcorn) { splash += 30 + 10 * (n(.popcorn) - 1) }
            pierce += counts[.skewer]
            slow += 1.0 * n(.syrup)
            butter += counts[.butterSlide]
            shove += 8 * n(.spatula)
            radius *= pow(0.8, .tinyTot)
            regen += 5 * n(.leftovers)
        }

        /// End multipliers, then the caps and floors (spec §2.3).
        private mutating func finish() {
            maxHP = (maxHP * maxHPMul).clamped(40, 260)
            magazine = Int((Double(magazine) * magazineMul).rounded()).clamped(1, Tuning.maxMagazine)
            damage = damage.clamped(5, 80)
            fireInterval = fireInterval.clamped(Tuning.minFireInterval, 1.2)
            reloadTime = reloadTime.clamped(0.3, 4.0)
            speed = speed.clamped(60, Tuning.maxMoveSpeed)
            radius = radius.clamped(Tuning.minFighterRadius, 20)
            damageTakenMul = damageTakenMul.clamped(0.5, 1.6)
            dodgeCooldown = dodgeCooldown.clamped(0.8, 6.0)
            lifesteal = lifesteal.clamped(0, 0.6)
            regen = regen.clamped(0, 15)
            shields = shields.clamped(0, 4)
            splash = splash.clamped(0, 60)
            bounces = bounces.clamped(0, 5)
            pierce = pierce.clamped(0, 4)
            pellets = pellets.clamped(0, 5)
            shotRadius = min(shotRadius, Tuning.maxShotRadius)
            shotSpeed = min(shotSpeed, Tuning.maxShotSpeed)
            rollCharges = max(rollCharges, 1)
        }
    }
}

extension Comparable {
    /// Clamped to `lo...hi`.
    func clamped(_ lo: Self, _ hi: Self) -> Self { min(max(self, lo), hi) }
}
