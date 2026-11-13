import Foundation
import GameCore
import RealtimeKit

// MARK: - Perks

extension PerkDuel {
    /// A permanent upgrade. Perks stack: picking one again adds its effect again (up to `maxStacks`). Encoded as
    /// its raw number to keep snapshots small.
    ///
    /// Every case has an explicit raw value: these are wire ids. Pea family 0 to 10, body 20 to 29, kitchen 40 to
    /// 51, rares and legendaries 60 to 67. Titles, card text, rarity and the rest live in each family's package
    /// file (`rows`), gathered by the catalogue.
    public enum Perk: Int, Codable, Sendable, Hashable, CaseIterable, Identifiable, Comparable {
        // Pea family (PerkDuel+PeaPerks.swift)
        case rubberBand = 0, splitPea = 1, pepperShaker = 2, meatball = 3, zippySpoon = 4, eggTimer = 5
        case popcornPop = 6, snifferSprout = 7, gummyBounce = 8, kickbackLadle = 9, bottomlessBowl = 10
        // Body family (PerkDuel+BodyPerks.swift)
        case secondHelping = 20, sugarRush = 21, jumpingBean = 22, suctionCups = 23, castIronPan = 24
        case popUpToaster = 25, saladSpinner = 26, soapBubble = 27, napkinGlide = 28, panicPickle = 29
        // Kitchen family (PerkDuel+KitchenPerks.swift)
        case stickySyrup = 40, hotSauce = 41, jellySplats = 42, butterSlide = 43, spatulaSmack = 44
        case noodleLasso = 45, heavyLanding = 46, crumbCatcher = 47, spongeSoles = 48, panParry = 49
        case fruitBowl = 50, cuttingBoard = 51
        // Rares and legendaries (PerkDuel+RarePerks.swift)
        case kettleSteam = 60, pepperSneeze = 61, iceCube = 62, rollingPin = 63, tableclothTrick = 64
        case drainPlughole = 65, watermelonLob = 66, plateSwap = 67

        public var id: Int { rawValue }
        public static func < (a: Perk, b: Perk) -> Bool { a.rawValue < b.rawValue }

        /// Wire ids are below this.
        public static let idLimit = 80

        public var def: PerkDef { PerkDuel.def(self) }
        public var title: String { def.title }
        public var blurb: String { def.blurb }
        public var downside: String? { def.downside }
        public var symbol: String { def.symbol }
        public var kind: PerkKind { def.kind }
        public var rarity: Rarity { def.rarity }
        public var maxStacks: Int { def.maxStacks }
        public var baseValue: Double { def.botValue }
        public var tags: PerkTags { def.tags }
        /// False while this perk's family has not listed it yet (it is then never offered).
        public var isListed: Bool { PerkDuel.isListed(self) }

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

    /// Stat perks change numbers; tricks change what peas, bodies or the room do; trade-offs come with a downside.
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

    /// Build tags, for synergy and the computer players' taste. Bit order is fixed: append only.
    public struct PerkTags: OptionSet, Sendable, Hashable {
        public let rawValue: UInt64
        public init(rawValue: UInt64) { self.rawValue = rawValue }

        public static let volume = PerkTags(rawValue: 1 << 0)      // more peas in the air
        public static let bigShot = PerkTags(rawValue: 1 << 1)
        public static let fastShot = PerkTags(rawValue: 1 << 2)
        public static let bounce = PerkTags(rawValue: 1 << 3)
        public static let homing = PerkTags(rawValue: 1 << 4)
        public static let split = PerkTags(rawValue: 1 << 5)
        public static let burst = PerkTags(rawValue: 1 << 6)       // area damage
        public static let sustain = PerkTags(rawValue: 1 << 7)
        public static let shield = PerkTags(rawValue: 1 << 8)
        public static let roll = PerkTags(rawValue: 1 << 9)
        public static let mobility = PerkTags(rawValue: 1 << 10)
        public static let air = PerkTags(rawValue: 1 << 11)        // jumps, glides, time off the ground
        public static let control = PerkTags(rawValue: 1 << 12)    // slows, freezes, pulls
        public static let knockback = PerkTags(rawValue: 1 << 13)
        public static let magazine = PerkTags(rawValue: 1 << 14)
        public static let tank = PerkTags(rawValue: 1 << 15)
        public static let onHurt = PerkTags(rawValue: 1 << 16)
        public static let onHit = PerkTags(rawValue: 1 << 17)
        public static let patch = PerkTags(rawValue: 1 << 18)      // changes what splats do
        public static let terrain = PerkTags(rawValue: 1 << 19)    // leans on a terrain class
        public static let summon = PerkTags(rawValue: 1 << 20)     // adds a thing to the map
        public static let lowHP = PerkTags(rawValue: 1 << 21)
        public static let status = PerkTags(rawValue: 1 << 22)     // burn, slow, freeze
        public static let stomp = PerkTags(rawValue: 1 << 23)
        public static let recoil = PerkTags(rawValue: 1 << 24)
        public static let weight = PerkTags(rawValue: 1 << 25)
    }

    /// One catalogue row, as a perk package lists it in `rows`.
    public struct PerkRow: Sendable {
        public var perk: Perk
        /// At most 18 characters, unique.
        public var title: String
        /// At most 60 characters.
        public var blurb: String
        /// Trade-offs only.
        public var downside: String?
        public var rarity: Rarity
        public var kind: PerkKind
        /// Most copies one player can hold.
        public var stacks: Int
        public var tags: PerkTags
        /// Tags this perk goes well with, and badly with (for `perkValue`).
        public var likes: PerkTags
        public var dislikes: PerkTags
        /// Terrain classes the perk leans on (empty for most).
        public var terrain: TerrainClass
        /// True when the perk still does its job on a bare floor (so no map can leave it dead).
        public var hasBaseline: Bool
        /// SF Symbol, unique.
        public var symbol: String
        /// The computer players' starting value.
        public var botValue: Double
        /// Weight inside its rarity tier; 0 = never offered.
        public var weight: Int

        public init(_ perk: Perk, _ title: String, _ blurb: String, downside: String? = nil, _ rarity: Rarity,
                    _ kind: PerkKind = .behaviour, stacks: Int, tags: PerkTags = [], likes: PerkTags = [],
                    dislikes: PerkTags = [], terrain: TerrainClass = [], hasBaseline: Bool = true, symbol: String,
                    botValue: Double = 5, weight: Int = OfferTuning.defaultWeightInTier) {
            self.perk = perk
            self.title = title
            self.blurb = blurb
            self.downside = downside
            self.rarity = rarity
            self.kind = kind
            self.stacks = stacks
            self.tags = tags
            self.likes = likes
            self.dislikes = dislikes
            self.terrain = terrain
            self.hasBaseline = hasBaseline
            self.symbol = symbol
            self.botValue = botValue
            self.weight = weight
        }
    }

    /// Everything the game knows about one perk (a row, by another name: the catalogue hands these out).
    public struct PerkDef: Sendable {
        public let perk: Perk
        public let title: String
        public let blurb: String
        public let downside: String?
        public let symbol: String
        public let rarity: Rarity
        public let kind: PerkKind
        public let maxStacks: Int
        public let tags: PerkTags
        public let likes: PerkTags
        public let dislikes: PerkTags
        public let terrain: TerrainClass
        public let hasBaseline: Bool
        /// Weight inside its rarity tier; 0 = never offered.
        public let weight: Int
        public let botValue: Double

        init(_ r: PerkRow) {
            perk = r.perk
            title = r.title
            blurb = r.blurb
            downside = r.downside
            symbol = r.symbol
            rarity = r.rarity
            kind = r.kind
            maxStacks = r.stacks
            tags = r.tags
            likes = r.likes
            dislikes = r.dislikes
            terrain = r.terrain
            hasBaseline = r.hasBaseline
            weight = r.weight
            botValue = r.botValue
        }

        /// What a perk shows before its family has listed it: never offered, drawn as a plain common card.
        init(unlisted perk: Perk) {
            self.perk = perk
            title = "Perk \(perk.rawValue)"
            blurb = ""
            downside = nil
            symbol = "questionmark.circle"
            rarity = .common
            kind = .behaviour
            maxStacks = 0
            tags = []
            likes = []
            dislikes = []
            terrain = []
            hasBaseline = true
            weight = 0
            botValue = 0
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

    /// A fighter's numbers after applying every perk they hold: the pea, body and world slots of spec 5.1.
    /// Rebuilt from the perk list whenever needed, so perks are the only thing stored.
    ///
    /// Pure and order-independent: each package's `applyStats` only ADDS to additive fields or MULTIPLIES
    /// multiplicative ones, reading `counts`; `finish()` then applies the caps of spec 5.5 once.
    public struct Stats: Hashable, Sendable {
        // Body
        public var maxHP = Tuning.baseHP, weight = 1.0, runMul = 1.0, airAccelMul = 1.0, jumpMul = 1.0, gravityMul = 1.0, fallMul = 1.0
        public var airJumps = Tuning.airJumps, rollCharges = 1, rollCooldown = Tuning.rollCooldown, rollDistanceMul = 1.0, shields = 0
        public var wallGrip = false, ceilingGrip = false, glide = false, pogo = false, slipImmune = false, popUpRoll = false
        /// Stomp strength on a landing after a fall of 50 u or more (Heavy Landing copies plus Cast Iron Pan).
        public var stompLevel = 0
        /// Multiplier on launches from springy terrain (Sponge Soles).
        public var springMul = 1.0
        // Pea
        public var damage = Tuning.damage, fireInterval = Tuning.fireInterval, magazine = Tuning.magazine, reloadTime = Tuning.reloadTime
        public var shotSpeedMul = 1.0, shotGravityMul = 1.0, shotRadius = Tuning.shotRadius, knock = Tuning.knockback
        /// `pellets` peas leave per flick (1 = a single pea), each doing `pelletDamageMul` of the damage.
        public var bounces = Tuning.baseBounces, restitution = Tuning.restitution, pellets = 1, pelletDamageMul = 1.0
        public var splitPieces = 0, growPerBounce = false, homing = 0.0, burstRadius = 0.0, fuse = 0.0, recoil = 0.0, steelBoost = false
        // World
        public var patchTraits: PatchTraits = [.slick], patchLife = Tuning.patchLife, joltMul = 1.0, knockSign = 1.0, loosePushMul = 1.0
        /// Peas break crumbly terrain in one hit, and it drops this many extra crumbs (Crumb Catcher).
        public var crumblyShatter = false, crumblyExtraCrumbs = 0
        /// The build these numbers came from (for package hooks: `stats.counts[.x]`).
        public var counts = PerkCounts()

        public init() {}

        public init(perks: [Perk]) {
            self.init()
            guard !perks.isEmpty else { return }
            counts = PerkCounts(perks)
            for package in PerkDuel.perkPackages { package.applyStats(&self) }
            finish()
        }

        /// The caps and floors of spec 5.5, applied once after every package.
        mutating func finish() {
            maxHP = maxHP.clamped(40, Tuning.maxHP)
            weight = weight.clamped(0.5, Tuning.maxWeight)
            runMul = runMul.clamped(0.4, 1.8)
            airAccelMul = airAccelMul.clamped(0.4, 2.5)
            jumpMul = jumpMul.clamped(0.5, 1.5)
            gravityMul = gravityMul.clamped(0.5, 2)
            fallMul = fallMul.clamped(0.3, 1.5)
            airJumps = airJumps.clamped(0, Tuning.maxAirJumps)
            rollCharges = rollCharges.clamped(1, 3)
            rollCooldown = rollCooldown.clamped(0.5, 6)
            rollDistanceMul = rollDistanceMul.clamped(0.5, 2)
            shields = shields.clamped(0, Tuning.maxShields)
            stompLevel = stompLevel.clamped(0, 3)
            springMul = springMul.clamped(0.5, 2)
            damage = damage.clamped(2, Tuning.maxShotDamage)
            fireInterval = fireInterval.clamped(Tuning.minFireInterval, 1.2)
            magazine = magazine.clamped(1, Tuning.maxMagazine)
            reloadTime = reloadTime.clamped(0.3, 4)
            shotSpeedMul = shotSpeedMul.clamped(0.4, Tuning.maxShotSpeed / Tuning.shotSpeed)
            shotGravityMul = shotGravityMul.clamped(0.3, 2.5)
            shotRadius = shotRadius.clamped(2, Tuning.maxShotRadius)
            knock = knock.clamped(0, Tuning.maxKnock)
            bounces = bounces.clamped(0, Tuning.maxBounces)
            restitution = restitution.clamped(0.1, 1)
            pellets = pellets.clamped(1, 5)
            pelletDamageMul = pelletDamageMul.clamped(0.1, 1)
            splitPieces = splitPieces.clamped(0, 3)
            homing = homing.clamped(0, 6)
            burstRadius = burstRadius.clamped(0, 80)
            fuse = fuse.clamped(0, Tuning.maxStuckTime)
            recoil = recoil.clamped(0, Tuning.maxRecoil)
            patchLife = patchLife.clamped(1, 12)
            joltMul = joltMul.clamped(0.25, 4)
            knockSign = knockSign.clamped(-1, 1)
            loosePushMul = loosePushMul.clamped(0.25, 4)
            crumblyExtraCrumbs = crumblyExtraCrumbs.clamped(0, 4)
        }

        /// The body slot as `Movement.step` wants it, for the fighter in `seat` with these statuses. Packages may
        /// change the result further in `adjustMove`.
        public func moveParams(seat: Int, status: StatusBlock) -> MoveParams {
            var p = MoveParams()
            p.seat = seat
            p.runSpeed = Tuning.runSpeed * runMul * (status.slowed ? Tuning.slowRunFactor : 1)
            p.airAccel = Tuning.airAccel * airAccelMul
            p.gravity = Tuning.gravity * gravityMul
            p.maxFall = Tuning.maxFall * fallMul
            p.jumpSpeed = Tuning.jumpSpeed * jumpMul
            p.airJumpSpeed = Tuning.airJumpSpeed * jumpMul
            p.airJumps = airJumps
            p.rollTime = Tuning.rollTime * rollDistanceMul
            p.rollCooldown = rollCooldown
            p.rollCharges = rollCharges
            p.wallGrip = wallGrip
            p.ceilingGrip = ceilingGrip
            p.glide = glide
            p.pogo = pogo
            p.slipImmune = slipImmune
            p.popUpRoll = popUpRoll
            p.frozen = status.frozen
            return p
        }
    }
}

extension Comparable {
    /// Clamped to `lo...hi`.
    func clamped(_ lo: Self, _ hi: Self) -> Self { min(max(self, lo), hi) }
}
