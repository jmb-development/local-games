import Foundation

/// Stable identity of a player for the duration of a session.
/// On device this is derived from the peer's display name + a random suffix chosen at install time.
public struct PlayerID: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) { self.rawValue = rawValue }

    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }

    public var description: String { rawValue }
    public static func < (a: PlayerID, b: PlayerID) -> Bool { a.rawValue < b.rawValue }
}

/// Everything the UI needs to show a player: name, drawn avatar (`look`), a palette index, and the older
/// SF Symbol avatar that builds before avatars still send and show.
public struct PlayerInfo: Hashable, Codable, Sendable, Identifiable {
    public var id: PlayerID
    public var name: String
    /// The SF Symbol name of the player's avatar, one of `PlayerAvatar.symbols`, e.g. "hare.fill".
    public var avatar: String
    /// Index into `PlayerPalette` (0..<PlayerPalette.count). Assigned by the lobby so every player has a distinct colour.
    public var colorIndex: Int
    /// True for a computer player (`GameBot`) seated by the host. Bots have no phone: they never go "away",
    /// never reconnect, and are removed by the host only. Only the host sets this; joiners can't claim it.
    public var isBot: Bool
    /// The player's chosen character, or nil when they haven't made one (older builds, bots).
    /// Use `displayLook` to draw: it falls back to a stable generated character.
    public var look: AvatarLook?

    public init(id: PlayerID, name: String, avatar: String = PlayerAvatar.fallback, colorIndex: Int = 0,
                isBot: Bool = false, look: AvatarLook? = nil) {
        self.id = id
        self.name = name
        self.avatar = avatar
        self.colorIndex = colorIndex
        self.isBot = isBot
        self.look = look
    }

    /// The character to draw: the chosen look, or one generated from the bot's name (so "Gizmo" always looks
    /// the same) or the player's id.
    public var displayLook: AvatarLook {
        look ?? AvatarLook.seeded(isBot ? "bot:" + name : id.rawValue)
    }

    private enum CodingKeys: String, CodingKey { case id, name, avatar, colorIndex, isBot, look }

    /// `isBot` is optional in JSON (older builds never send it) and is only written when true, so a human
    /// player's encoding is unchanged.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(PlayerID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        avatar = try c.decode(String.self, forKey: .avatar)
        colorIndex = try c.decode(Int.self, forKey: .colorIndex)
        isBot = try c.decodeIfPresent(Bool.self, forKey: .isBot) ?? false
        // Optional and forgiving: older builds never send it, and a malformed look must not drop the player.
        look = (try? c.decodeIfPresent(AvatarLook.self, forKey: .look)) ?? nil
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(avatar, forKey: .avatar)
        try c.encode(colorIndex, forKey: .colorIndex)
        if isBot { try c.encode(true, forKey: .isBot) }
        if let look { try c.encode(look, forKey: .look) }
    }
}

/// The avatars a player can pick: SF Symbol names drawn in a circle of the player's colour.
/// The wire format is the plain symbol name; the host replaces anything not in `symbols` with `fallback`.
public enum PlayerAvatar {
    /// Curated, kid-friendly symbols (animals, nature, sport, objects). All exist in SF Symbols on iOS 26.
    public static let symbols: [String] = [
        "hare.fill", "tortoise.fill", "cat.fill", "dog.fill", "bird.fill", "fish.fill", "lizard.fill", "ladybug.fill",
        "ant.fill", "pawprint.fill", "teddybear.fill", "leaf.fill", "tree.fill", "carrot.fill", "star.fill", "bolt.fill",
        "flame.fill", "moon.fill", "sun.max.fill", "crown.fill", "heart.fill", "sparkles", "cloud.fill", "snowflake",
        "drop.fill", "music.note", "gamecontroller.fill", "airplane", "car.fill", "bicycle", "sailboat.fill",
        "soccerball", "basketball.fill", "football.fill", "tennisball.fill", "trophy.fill", "guitars.fill",
        "paintpalette.fill", "balloon.fill", "puzzlepiece.fill", "dice.fill", "atom",
    ]

    /// Used for unknown or invalid avatars (and players who have left).
    public static let fallback = "person.fill"

    /// True when `avatar` is one of `symbols`.
    public static func isValid(_ avatar: String) -> Bool { symbols.contains(avatar) }

    /// `avatar` if it is valid, otherwise `fallback`.
    public static func sanitized(_ avatar: String) -> String { isValid(avatar) ? avatar : fallback }

    /// A readable name for an SF Symbol, for VoiceOver: "hare.fill" → "hare", "sun.max.fill" → "sun".
    public static func spokenName(_ symbol: String) -> String {
        let skip: Set<String> = ["fill", "max", "circle", "square", "side", "front"]
        let words = symbol.split(separator: ".").map(String.init).filter { !skip.contains($0) }
        return words.isEmpty ? symbol : words.joined(separator: " ")
    }
}

/// Shared colour palette so every game shows the same colour for the same player.
/// Values are (red, green, blue) in 0...1: the "bright" player colours of docs/ART_DIRECTION.md 2c (light mode,
/// also used by every 3D scene). Chosen for colour-blind separation: closest simulated ΔE76 is 18 (deuteranopia),
/// 19 (protanopia) and 15 (tritanopia). Indices, order and names never change (they are on the wire).
/// AppUI turns these into SwiftUI `Color`s and adds the deep / dark-mode variants (`PlayerTint`).
public enum PlayerPalette {
    public static let colors: [(r: Double, g: Double, b: Double)] = [
        (0xDB / 255.0, 0x3B / 255.0, 0x36 / 255.0), // red     #DB3B36
        (0x3F / 255.0, 0x78 / 255.0, 0xDB / 255.0), // blue    #3F78DB
        (0x3A / 255.0, 0x9A / 255.0, 0x55 / 255.0), // green   #3A9A55
        (0xF9 / 255.0, 0xBD / 255.0, 0x1F / 255.0), // yellow  #F9BD1F
        (0x65 / 255.0, 0x33 / 255.0, 0x99 / 255.0), // purple  #653399
        (0xEE / 255.0, 0x74 / 255.0, 0x24 / 255.0), // orange  #EE7424
        (0x4F / 255.0, 0xCD / 255.0, 0xDC / 255.0), // teal    #4FCDDC
        (0xEB / 255.0, 0x64 / 255.0, 0xAA / 255.0), // pink    #EB64AA
    ]
    public static var count: Int { colors.count }
}

public extension Array where Element == PlayerInfo {
    /// Convenience used by test code and game setup.
    static func sample(_ count: Int) -> [PlayerInfo] {
        let names = ["Ava", "Ben", "Cleo", "Dev", "Eli", "Fay", "Gus", "Hal", "Ivy", "Jo"]
        let avatars: [String] = PlayerAvatar.symbols
        return (0..<count).map { i in
            PlayerInfo(id: PlayerID("p\(i + 1)"), name: names[i % names.count],
                       avatar: avatars[i % avatars.count], colorIndex: i % PlayerPalette.count)
        }
    }
}
