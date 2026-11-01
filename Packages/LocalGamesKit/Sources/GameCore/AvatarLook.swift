import Foundation

/// A player's drawn avatar: a head-and-shoulders character built from a few numbered parts. AppUI draws it
/// (`AvatarPortrait`); everything here is plain data so it travels with `PlayerInfo` for a few bytes.
///
/// Wire format: a JSON array of small integers in `Part` order, e.g. `[1, 3, 0, 2, 4, 1, 0, 5]`. Decoding is
/// forgiving so a look from a newer or older build still loads: missing parts become 0, extra parts are
/// ignored and out-of-range values are wrapped into range.
public struct AvatarLook: Hashable, Sendable, Codable {
    /// The parts, in wire order. Never reorder or remove cases; add new ones at the end.
    public enum Part: Int, CaseIterable, Sendable {
        case head, skin, eyes, mouth, hair, hairColor, extra, shirt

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
            }
        }
    }

    public static let headNames = ["Round", "Soft square", "Tall", "Wide"]
    public static let eyesNames = ["Dots", "Happy", "Sleepy", "Wide", "Wink", "Shades"]
    public static let mouthNames = ["Smile", "Grin", "Surprised", "Smirk", "Calm", "Tongue out"]
    public static let hairNames = ["None", "Short", "Curly", "Long", "Bun", "Mohawk", "Spiky", "Cap", "Beanie"]
    public static let extraNames = ["None", "Glasses", "Freckles", "Blush", "Headphones", "Crown"]
    public static let skinCount = 8
    public static let hairColorCount = 8
    public static let shirtColorCount = 10

    private var values: [Int]

    /// A look from explicit parts (each wrapped into its range).
    public init(head: Int = 0, skin: Int = 0, eyes: Int = 0, mouth: Int = 0, hair: Int = 0, hairColor: Int = 0,
                extra: Int = 0, shirt: Int = 0) {
        values = [head, skin, eyes, mouth, hair, hairColor, extra, shirt]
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

    /// A random look. Extras are rarer than "none" so most random characters stay simple.
    public static func random<R: RandomNumberGenerator>(using rng: inout R) -> AvatarLook {
        var look = AvatarLook()
        for part in Part.allCases { look[part] = Int.random(in: 0..<part.count, using: &rng) }
        if Int.random(in: 0..<3, using: &rng) > 0 { look[.extra] = 0 }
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
private struct SeededAvatarRNG: RandomNumberGenerator {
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
