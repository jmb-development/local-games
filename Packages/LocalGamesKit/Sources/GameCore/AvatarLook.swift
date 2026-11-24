import Foundation

/// A player's character, built from a few numbered parts: drawn head-and-shoulders in 2D (`AvatarPortrait`, AppUI)
/// and as the whole toy person in the 3D games (`ToyFigure.Person`, RealtimeKit). Everything here is plain data so
/// it travels with `PlayerInfo` for a few bytes.
///
/// Wire format: a JSON array of small integers in `Part` order, e.g. `[1, 3, 0, 2, 4, 1, 0, 5, 0, 0, 0, 0]` (and
/// the kit parts after them).
/// Decoding is forgiving so a look from a newer or older build still loads: missing parts become 0, extra parts
/// are ignored and out-of-range values are wrapped into range. So a part's 0 is always the look older builds
/// drew (average build, middle height, no brows, no facial hair), and an older phone simply ignores the new parts.
public struct AvatarLook: Hashable, Sendable, Codable {
    /// The parts, in wire order. Never reorder or remove cases; add new ones at the end.
    public enum Part: Int, CaseIterable, Sendable {
        case head, skin, eyes, mouth, hair, hairColor, extra, shirt
        /// The body (cosmetic only: no game's rules, hitboxes or speeds read these).
        case build, height
        /// Painted on the face, in the hair's colour.
        case brows, facialHair
        /// The cut within the hair style (`cutNames(hair:)`): a short style's side part or crop, long hair's
        /// ponytail or braids, and so on. An older build draws the style itself, so a cut is never lost, only
        /// plainer.
        case cut
        /// The kit under and below the team's: an undershirt's sleeves down the forearms, socks, shoes (colours
        /// that sit with any team, `AvatarPalettes`), and the body's shape (cosmetic, like the build).
        case undershirt, socks, shoes, shape
        /// The hand the player bats and throws with (`handNames`: 0 right, as every look before them; 1 left).
        /// A game that shows a player batting or throwing reads these (Spoon Ball); an older build ignores them and
        /// draws the player right-handed.
        case bats, throwing

        /// How many options this part has (values are 0..<count).
        public var count: Int {
            switch self {
            case .head: return AvatarLook.headNames.count
            case .skin: return AvatarLook.skinCount
            case .eyes: return AvatarLook.eyesNames.count
            case .mouth: return AvatarLook.mouthNames.count
            case .hair: return AvatarLook.hairNames.count
            case .hairColor: return AvatarLook.hairColorCount
            case .extra: return AvatarLook.extraNames.count
            case .shirt: return AvatarLook.shirtColorCount
            case .build: return AvatarLook.buildNames.count
            case .height: return AvatarLook.heightNames.count
            case .brows: return AvatarLook.browsNames.count
            case .facialHair: return AvatarLook.facialHairNames.count
            case .cut: return AvatarLook.cutCount
            case .undershirt: return AvatarLook.undershirtNames.count
            case .socks: return AvatarLook.socksNames.count
            case .shoes: return AvatarLook.shoesNames.count
            case .shape: return AvatarLook.shapeNames.count
            case .bats, .throwing: return AvatarLook.handNames.count
            }
        }

        /// How many options the part had before options were added to the end of its list: what an older build
        /// wraps a newer value into, and what the seeded looks draw from, so a bot or a player without a look keeps
        /// the character every build gives them.
        public var legacyCount: Int {
            switch self {
            case .hairColor: return 8
            case .extra: return 6
            case .facialHair: return 4
            case .eyes: return 6
            default: return count
            }
        }
    }

    public static let headNames = ["Round", "Soft square", "Tall", "Wide"]
    /// Added to the end (an older build wraps these round to the first options): dots with lashes, tall bean
    /// eyes and a level, focused look under a straight lid.
    public static let eyesNames = ["Dots", "Happy", "Sleepy", "Wide", "Wink", "Shades", "Lashes", "Bean", "Focused"]
    public static let mouthNames = ["Smile", "Grin", "Surprised", "Smirk", "Calm", "Tongue out"]
    public static let hairNames = ["None", "Short", "Curly", "Long", "Bun", "Mohawk", "Spiky", "Cap", "Beanie"]
    /// Added to the end (an older build wraps these round to the first options): a headband, earrings and a
    /// sticking plaster across the nose.
    public static let extraNames = ["None", "Glasses", "Freckles", "Blush", "Headphones", "Crown", "Headband",
                                    "Earrings", "Plaster"]
    /// 0 is what every look was before the part existed (older builds send none).
    public static let buildNames = ["Average", "Lean", "Stocky"]
    public static let heightNames = ["Middle", "Short", "Tall"]
    public static let browsNames = ["None", "Soft", "Bold", "Raised"]
    public static let facialHairNames = ["None", "Stubble", "Moustache", "Beard", "Goatee"]
    /// The cuts of each hair style (`cutNames(hair:)`); a value past a style's own cuts wraps round them.
    public static let cutCount = 4
    /// 0 bare forearms, as before; then sleeves in colours that sit with any team (`AvatarPalettes.kitRGB`).
    public static let undershirtNames = ["None", "Cream", "Grey", "Charcoal", "Navy", "Team"]
    /// 0 no socks showing (the legs' colour down to the shoe), as before.
    public static let socksNames = ["None", "White", "Cream", "Grey", "Charcoal", "Team"]
    /// 0 black rubber, as before.
    public static let shoesNames = ["Black", "White", "Grey", "Tan", "Brown", "Navy"]
    public static let shapeNames = ["Straight", "Round", "Broad"]
    /// Which hand: 0 right (every look before the part existed), 1 left.
    public static let handNames = ["Right", "Left"]
    public static let skinCount = 8
    /// The first eight are the originals; four more natural shades were added at the end.
    public static let hairColorCount = 12

    /// The names of the cuts of hair style `hair` (the first is the style as it always was). Styles with fewer
    /// cuts than `cutCount` wrap a cut round theirs (`cutIndex`).
    public static func cutNames(hair: Int) -> [String] {
        switch hair {
        case 0: return ["Bald", "Shaved"]
        case 1, 7, 8: return ["Short", "Side part", "Crop", "Fringe"]
        case 2: return ["Curly", "Big curls", "Coils", "Curly top"]
        case 3: return ["Long", "Ponytail", "Braids", "Bob"]
        case 4: return ["Bun", "Two buns", "Top knot", "Low bun"]
        case 5: return ["Mohawk", "Short hawk"]
        case 6: return ["Spiky", "Messy"]
        default: return ["Short"]
        }
    }

    /// The cut this look's hair is drawn with: `cut` wrapped round its style's own cuts.
    public var cutIndex: Int { cut % Self.cutNames(hair: hair).count }
    public static let shirtColorCount = 10

    private var values: [Int]

    /// A look from explicit parts (each wrapped into its range).
    public init(head: Int = 0, skin: Int = 0, eyes: Int = 0, mouth: Int = 0, hair: Int = 0, hairColor: Int = 0,
                extra: Int = 0, shirt: Int = 0, build: Int = 0, height: Int = 0, brows: Int = 0,
                facialHair: Int = 0, cut: Int = 0, undershirt: Int = 0, socks: Int = 0, shoes: Int = 0,
                shape: Int = 0, bats: Int = 0, throwing: Int = 0) {
        values = [head, skin, eyes, mouth, hair, hairColor, extra, shirt, build, height, brows, facialHair,
                  cut, undershirt, socks, shoes, shape, bats, throwing]
        values = Part.allCases.map { Self.wrap(values[$0.rawValue], $0) }
    }

    /// The value of one part.
    public subscript(part: Part) -> Int {
        get { values[part.rawValue] }
        set { values[part.rawValue] = Self.wrap(newValue, part) }
    }

    public var head: Int { self[.head] }
    public var skin: Int { self[.skin] }
    public var eyes: Int { self[.eyes] }
    public var mouth: Int { self[.mouth] }
    public var hair: Int { self[.hair] }
    public var hairColor: Int { self[.hairColor] }
    public var extra: Int { self[.extra] }
    public var shirt: Int { self[.shirt] }
    public var build: Int { self[.build] }
    public var height: Int { self[.height] }
    public var brows: Int { self[.brows] }
    public var facialHair: Int { self[.facialHair] }
    public var cut: Int { self[.cut] }
    public var undershirt: Int { self[.undershirt] }
    public var socks: Int { self[.socks] }
    public var shoes: Int { self[.shoes] }
    public var shape: Int { self[.shape] }
    public var bats: Int { self[.bats] }
    public var throwing: Int { self[.throwing] }
    /// Bats left-handed (from the left batter's box) / throws left-handed (the glove on the right hand).
    public var batsLeft: Bool { bats == 1 }
    public var throwsLeft: Bool { throwing == 1 }

    /// The parts every build before the body parts had, in wire order.
    static let firstParts: [Part] = [.head, .skin, .eyes, .mouth, .hair, .hairColor, .extra, .shirt]

    /// A random look. Extras, brows and facial hair are rarer than "none" so most random characters stay simple.
    /// The first eight parts are drawn exactly as before the body parts existed (from the options they had then,
    /// `legacyCount`), so a seeded look (`seeded`) keeps its face, hair and shirt; the body parts are drawn after,
    /// as they were, and the kit parts after those.
    public static func random<R: RandomNumberGenerator>(using rng: inout R) -> AvatarLook {
        var look = AvatarLook()
        for part in firstParts { look[part] = Int.random(in: 0..<part.legacyCount, using: &rng) }
        if Int.random(in: 0..<3, using: &rng) > 0 { look[.extra] = 0 }
        look[.build] = Int.random(in: 0..<Part.build.count, using: &rng)
        look[.height] = Int.random(in: 0..<Part.height.count, using: &rng)
        look[.brows] = Int.random(in: 0..<2, using: &rng) == 0 ? 0 : Int.random(in: 1..<Part.brows.count, using: &rng)
        look[.facialHair] = Int.random(in: 0..<4, using: &rng) > 0 ? 0
            : Int.random(in: 1..<Part.facialHair.legacyCount, using: &rng)
        // The kit: most keep the cut and the plain kit; some get a cut, an undershirt, socks or bright shoes.
        look[.cut] = Int.random(in: 0..<2, using: &rng) == 0 ? 0 : Int.random(in: 1..<cutCount, using: &rng)
        look[.undershirt] = Int.random(in: 0..<3, using: &rng) > 0 ? 0
            : Int.random(in: 1..<Part.undershirt.count, using: &rng)
        look[.socks] = Int.random(in: 0..<Part.socks.count, using: &rng)
        look[.shoes] = Int.random(in: 0..<Part.shoes.count, using: &rng)
        look[.shape] = Int.random(in: 0..<3, using: &rng) > 0 ? 0 : Int.random(in: 1..<Part.shape.count, using: &rng)
        // The hands, last (so everything above keeps its draw): about three in ten bat left and a quarter throw
        // left, as on a real team.
        look[.bats] = Int.random(in: 0..<10, using: &rng) < leftBatters ? 1 : 0
        look[.throwing] = Int.random(in: 0..<4, using: &rng) < leftThrowers ? 1 : 0
        return look
    }

    /// How many in ten random and generated players bat left (a quarter to a third, as on a real team), and how
    /// many in four throw left.
    public static let leftBatters = 3
    public static let leftThrowers = 1

    /// A random look from the system generator.
    public static func random() -> AvatarLook {
        var rng = SystemRandomNumberGenerator()
        return random(using: &rng)
    }

    /// The same look every time for the same string (a player id or a bot's name), on every device: players
    /// without a chosen look (older builds, bots) still get a stable character.
    public static func seeded(_ seed: String) -> AvatarLook {
        var rng = SeededAvatarRNG(seed: seed)
        return random(using: &rng)
    }

    private static func wrap(_ value: Int, _ part: Part) -> Int {
        let n = part.count
        return ((value % n) + n) % n
    }

    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var raw: [Int] = []
        while !c.isAtEnd, raw.count < Part.allCases.count {
            raw.append((try? c.decode(Int.self)) ?? 0)
        }
        while raw.count < Part.allCases.count { raw.append(0) }
        values = Part.allCases.map { Self.wrap(raw[$0.rawValue], $0) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(contentsOf: values)
    }
}

/// FNV-1a seeded SplitMix64: stable across launches and platforms (unlike `Hasher`).
struct SeededAvatarRNG: RandomNumberGenerator {
    private var state: UInt64

    init(seed: String) {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in seed.utf8 {
            h ^= UInt64(byte)
            h = h &* 0x0000_0100_0000_01b3
        }
        state = h
    }

    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return z ^ (z >> 31)
    }
}
