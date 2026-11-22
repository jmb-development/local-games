import Foundation

/// A player's character, built from a few numbered parts: drawn head-and-shoulders in 2D (`AvatarPortrait`, AppUI)
/// and as the whole toy person in the 3D games (`ToyFigure.Person`, RealtimeKit). Everything here is plain data so
/// it travels with `PlayerInfo` for a few bytes.
///
/// Wire format: a JSON array of small integers in `Part` order, e.g. `[1, 3, 0, 2, 4, 1, 0, 5, 0, 0, 0, 0]`.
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
            }
        }
    }

    public static let headNames = ["Round", "Soft square", "Tall", "Wide"]
    public static let eyesNames = ["Dots", "Happy", "Sleepy", "Wide", "Wink", "Shades"]
    public static let mouthNames = ["Smile", "Grin", "Surprised", "Smirk", "Calm", "Tongue out"]
    public static let hairNames = ["None", "Short", "Curly", "Long", "Bun", "Mohawk", "Spiky", "Cap", "Beanie"]
    public static let extraNames = ["None", "Glasses", "Freckles", "Blush", "Headphones", "Crown"]
    /// 0 is what every look was before the part existed (older builds send none).
    public static let buildNames = ["Average", "Lean", "Stocky"]
    public static let heightNames = ["Middle", "Short", "Tall"]
    public static let browsNames = ["None", "Soft", "Bold", "Raised"]
    public static let facialHairNames = ["None", "Stubble", "Moustache", "Beard"]
    public static let skinCount = 8
    public static let hairColorCount = 8
    public static let shirtColorCount = 10

    private var values: [Int]

    /// A look from explicit parts (each wrapped into its range).
    public init(head: Int = 0, skin: Int = 0, eyes: Int = 0, mouth: Int = 0, hair: Int = 0, hairColor: Int = 0,
                extra: Int = 0, shirt: Int = 0, build: Int = 0, height: Int = 0, brows: Int = 0,
                facialHair: Int = 0) {
        values = [head, skin, eyes, mouth, hair, hairColor, extra, shirt, build, height, brows, facialHair]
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

    /// The parts every build before the body parts had, in wire order.
    static let firstParts: [Part] = [.head, .skin, .eyes, .mouth, .hair, .hairColor, .extra, .shirt]

    /// A random look. Extras, brows and facial hair are rarer than "none" so most random characters stay simple.
    /// The first eight parts are drawn exactly as before the body parts existed, so a seeded look (`seeded`) keeps
    /// its face, hair and shirt; the body parts are drawn after.
    public static func random<R: RandomNumberGenerator>(using rng: inout R) -> AvatarLook {
        var look = AvatarLook()
        for part in firstParts { look[part] = Int.random(in: 0..<part.count, using: &rng) }
        if Int.random(in: 0..<3, using: &rng) > 0 { look[.extra] = 0 }
        look[.build] = Int.random(in: 0..<Part.build.count, using: &rng)
        look[.height] = Int.random(in: 0..<Part.height.count, using: &rng)
        look[.brows] = Int.random(in: 0..<2, using: &rng) == 0 ? 0 : Int.random(in: 1..<Part.brows.count, using: &rng)
        look[.facialHair] = Int.random(in: 0..<4, using: &rng) > 0 ? 0
            : Int.random(in: 1..<Part.facialHair.count, using: &rng)
        return look
    }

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
