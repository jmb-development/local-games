import Foundation
import GameCore

// MARK: - Perks

extension PerkDuel {
    /// A permanent upgrade picked by a player who lost a round. Perks stack: picking one again adds its effect
    /// again (up to `maxStacks`). Encoded as its raw number to keep snapshots small.
    public enum Perk: Int, Codable, Sendable, Hashable, CaseIterable, Identifiable {
        case secondHelping = 0
        case frozenPeas
        case meatball
        case sugarRush
        case quickRefill
        case bottomlessBowl
        case rapidFlick
        case zippySpoon
        case rubberBand
        case splitPea
        case sniffer
        case snackBack
        case soapBubble
        case popcorn
        case skewer
        case syrup
        case butterSlide
        case spatula
        case tinyTot
        case leftovers

        public var id: Int { rawValue }

        /// Stat perks change numbers; behaviour perks change what shots or dodges do.
        public enum Kind: String, Sendable { case stat, behaviour }

        public var title: String {
            switch self {
            case .secondHelping: return "Second Helping"
            case .frozenPeas: return "Frozen Peas"
            case .meatball: return "Meatball Ammo"
            case .sugarRush: return "Sugar Rush"
            case .quickRefill: return "Quick Refill"
            case .bottomlessBowl: return "Bottomless Bowl"
            case .rapidFlick: return "Rapid Flick"
            case .zippySpoon: return "Zippy Spoon"
            case .rubberBand: return "Rubber Band"
            case .splitPea: return "Split Pea"
            case .sniffer: return "Sniffer Sprout"
            case .snackBack: return "Snack Back"
            case .soapBubble: return "Soap Bubble"
            case .popcorn: return "Popcorn Pop"
            case .skewer: return "Kebab Skewer"
            case .syrup: return "Sticky Syrup"
            case .butterSlide: return "Butter Slide"
            case .spatula: return "Spatula Smack"
            case .tinyTot: return "Tiny Tot"
            case .leftovers: return "Leftovers"
            }
        }

        /// One line for the perk card.
        public var blurb: String {
            switch self {
            case .secondHelping: return "+30 max health."
            case .frozenPeas: return "Shots hit 40% harder but you flick 20% slower."
            case .meatball: return "Much bigger shots that fly a little slower."
            case .sugarRush: return "Run 20% faster."
            case .quickRefill: return "Reload 40% faster."
            case .bottomlessBowl: return "+3 shots before you reload."
            case .rapidFlick: return "Flick 30% faster, each shot hits a bit softer."
            case .zippySpoon: return "Shots fly 35% faster and further."
            case .rubberBand: return "Shots bounce off walls and table clutter once more."
            case .splitPea: return "Each shot splits into more peas mid-flight."
            case .sniffer: return "Shots curve toward the nearest rival."
            case .snackBack: return "Heal for a quarter of the damage you deal."
            case .soapBubble: return "A bubble pops the first hit you take each round."
            case .popcorn: return "Shots burst on impact and splash everyone nearby."
            case .skewer: return "Shots fly through one more rival."
            case .syrup: return "Hits slow rivals down for a moment."
            case .butterSlide: return "Longer dodges that leave a slippery butter trail."
            case .spatula: return "Hits shove rivals twice as hard."
            case .tinyTot: return "Shrink to a smaller target, but lose 10 health."
            case .leftovers: return "Heal slowly when you haven't been hit for a bit."
            }
        }

        /// SF Symbol for the card.
        public var symbol: String {
            switch self {
            case .secondHelping: return "heart.fill"
            case .frozenPeas: return "snowflake"
            case .meatball: return "circle.fill"
            case .sugarRush: return "hare.fill"
            case .quickRefill: return "arrow.clockwise"
            case .bottomlessBowl: return "takeoutbag.and.cup.and.straw.fill"
            case .rapidFlick: return "bolt.fill"
            case .zippySpoon: return "wind"
            case .rubberBand: return "arrow.uturn.backward"
            case .splitPea: return "arrow.triangle.branch"
            case .sniffer: return "scope"
            case .snackBack: return "fork.knife"
            case .soapBubble: return "bubbles.and.sparkles.fill"
            case .popcorn: return "burst.fill"
            case .skewer: return "arrow.right.to.line"
            case .syrup: return "drop.fill"
            case .butterSlide: return "figure.roll"
            case .spatula: return "hand.raised.fill"
            case .tinyTot: return "arrow.down.right.and.arrow.up.left"
            case .leftovers: return "leaf.fill"
            }
        }

        public var kind: Kind {
            switch self {
            case .secondHelping, .frozenPeas, .meatball, .sugarRush, .quickRefill, .bottomlessBowl, .rapidFlick,
                 .zippySpoon, .tinyTot, .spatula:
                return .stat
            case .rubberBand, .splitPea, .sniffer, .snackBack, .soapBubble, .popcorn, .skewer, .syrup,
                 .butterSlide, .leftovers:
                return .behaviour
            }
        }

        /// How many times one player can hold this perk.
        public var maxStacks: Int {
            switch self {
            case .tinyTot: return 2
            case .soapBubble, .butterSlide, .splitPea, .skewer: return 3
            default: return 5
            }
        }

        /// A rough worth used for auto-picks and as the bots' starting point (higher is better).
        public var baseValue: Double {
            switch self {
            case .snackBack, .soapBubble, .popcorn: return 7
            case .secondHelping, .frozenPeas, .rapidFlick, .splitPea, .rubberBand, .meatball: return 6
            case .sniffer, .syrup, .tinyTot, .leftovers, .sugarRush, .quickRefill, .bottomlessBowl, .zippySpoon: return 5
            case .skewer, .butterSlide, .spatula: return 4
            }
        }
    }

    /// A fighter's numbers after applying every perk they hold. Rebuilt from the perk list whenever needed, so
    /// perks are the only thing stored.
    public struct Stats: Hashable, Sendable {
        public var maxHP: Double = Tuning.baseHP
        public var speed: Double = Tuning.moveSpeed
        public var radius: Double = Tuning.fighterRadius
        public var damage: Double = Tuning.damage
        public var fireInterval: Double = Tuning.fireInterval
        public var shotSpeed: Double = Tuning.shotSpeed
        public var shotRadius: Double = Tuning.shotRadius
        public var shotLife: Double = Tuning.shotLife
        public var magazine: Int = Tuning.magazine
        public var reloadTime: Double = Tuning.reloadTime
        public var knockback: Double = Tuning.knockback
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
        /// Seconds a hit slows the target.
        public var slow: Double = 0
        /// Butter Slide level (longer dodge + slick trail when > 0).
        public var butter: Int = 0
        /// Health per second regenerated when unhurt for `Tuning.regenDelay`.
        public var regen: Double = 0

        public init() {}

        public init(perks: [Perk]) {
            self.init()
            for perk in perks { apply(perk) }
            fireInterval = max(fireInterval, Tuning.minFireInterval)
            magazine = min(magazine, Tuning.maxMagazine)
            shotRadius = min(shotRadius, Tuning.maxShotRadius)
            speed = min(speed, Tuning.maxMoveSpeed)
            shotSpeed = min(shotSpeed, Tuning.maxShotSpeed)
            radius = max(radius, Tuning.minFighterRadius)
            maxHP = max(maxHP, 40)
            reloadTime = max(reloadTime, 0.3)
        }

        mutating func apply(_ perk: Perk) {
            switch perk {
            case .secondHelping: maxHP += 30
            case .frozenPeas: damage *= 1.4; fireInterval *= 1.25
            case .meatball: shotRadius *= 1.6; shotSpeed *= 0.9
            case .sugarRush: speed *= 1.2
            case .quickRefill: reloadTime *= 0.6
            case .bottomlessBowl: magazine += 3
            case .rapidFlick: fireInterval *= 0.7; damage *= 0.85
            case .zippySpoon: shotSpeed *= 1.35; shotLife *= 1.1
            case .rubberBand: bounces += 1
            case .splitPea: splits += 1
            case .sniffer: homing += 2.0
            case .snackBack: lifesteal += 0.25
            case .soapBubble: shields += 1
            case .popcorn: splash = splash == 0 ? 30 : splash + 10
            case .skewer: pierce += 1
            case .syrup: slow += 1.2
            case .butterSlide: butter += 1
            case .spatula: knockback *= 2
            case .tinyTot: radius *= 0.8; maxHP -= 10
            case .leftovers: regen += 5
            }
        }
    }

    // MARK: Offers and picks

    /// Perks `perks`' owner may still be offered (not yet at `maxStacks`).
    static func eligiblePerks(for perks: [Perk]) -> [Perk] {
        Perk.allCases.filter { perk in perks.filter { $0 == perk }.count < perk.maxStacks }
    }

    /// Three different perks for a player, drawn with the match RNG.
    static func makeOffer(for perks: [Perk], rng: inout GameRNG) -> [Perk] {
        let pool = rng.shuffled(eligiblePerks(for: perks))
        return Array(pool.prefix(Tuning.offerSize))
    }

    /// How much a player holding `owned` would like `perk` (no randomness): the base value, less a little for
    /// every copy already held, plus a few simple synergies.
    public static func perkValue(_ perk: Perk, owned: [Perk]) -> Double {
        let copies = Double(owned.filter { $0 == perk }.count)
        var value = perk.baseValue - copies * 1.2
        let has: (Perk) -> Bool = { owned.contains($0) }
        switch perk {
        case .snackBack where has(.rapidFlick) || has(.splitPea): value += 1
        case .splitPea where has(.popcorn): value += 1
        case .popcorn where has(.splitPea) || has(.meatball): value += 1
        case .rubberBand where has(.sniffer): value += 1
        case .quickRefill where has(.bottomlessBowl) == false && has(.rapidFlick): value += 1
        case .tinyTot where has(.secondHelping): value += 0.5
        default: break
        }
        return value
    }

    /// The perk an auto-pick (or a perfectly calm computer player) takes from `offer`.
    public static func bestPerk(in offer: [Perk], owned: [Perk]) -> Perk? {
        var best: (Perk, Double)?
        for perk in offer {
            let v = perkValue(perk, owned: owned)
            if best == nil || v > best!.1 { best = (perk, v) }
        }
        return best?.0
    }
}
