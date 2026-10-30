import Foundation
import GameCore

/// The local player's identity, kept on this device: a stable `PlayerID` generated once, a display name,
/// an emoji avatar and a favourite palette colour (the host honours it when nobody else has it).
public struct PlayerProfile: Codable, Hashable, Sendable {
    /// Stable identity, generated on first launch and never changed.
    public var id: PlayerID
    /// Display name shown to other players (see `maxNameLength`).
    public var name: String
    /// A single emoji, e.g. "🦊".
    public var avatar: String
    /// Preferred index into `PlayerPalette`; the host may assign another if it is taken.
    public var favoriteColorIndex: Int

    /// Longest name kept. The host trims names to 24 characters, so this leaves headroom.
    public static let maxNameLength = 20

    /// Creates a profile. Use `sanitized()` before saving user input.
    public init(id: PlayerID, name: String, avatar: String, favoriteColorIndex: Int = 0) {
        self.id = id
        self.name = name
        self.avatar = avatar
        self.favoriteColorIndex = favoriteColorIndex
    }

    /// The `PlayerInfo` this device announces when hosting or joining.
    public var playerInfo: PlayerInfo {
        PlayerInfo(id: id, name: name, avatar: avatar, colorIndex: favoriteColorIndex)
    }

    /// Suggested session name when hosting, e.g. "Ava's game".
    public var defaultSessionName: String { "\(name)'s game" }

    /// A copy with a cleaned name (falls back to a fun default), a valid single-emoji avatar and an in-range colour.
    public func sanitized() -> PlayerProfile {
        var copy = self
        copy.name = Self.sanitizedName(name) ?? AvatarCatalog.defaultNames[Self.stableIndex(id.rawValue, AvatarCatalog.defaultNames.count)]
        if !Self.isValidAvatar(avatar) {
            copy.avatar = AvatarCatalog.emoji[Self.stableIndex(id.rawValue, AvatarCatalog.emoji.count)]
        }
        if !(0..<PlayerPalette.count).contains(favoriteColorIndex) {
            copy.favoriteColorIndex = PlayerTint.wrappedIndex(favoriteColorIndex)
        }
        return copy
    }

    /// `raw` with surrounding whitespace removed, line breaks turned into spaces, runs of spaces collapsed and
    /// cut to `maxNameLength` characters; `nil` if nothing printable is left.
    public static func sanitizedName(_ raw: String) -> String? {
        let words = raw.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        let joined = words.joined(separator: " ")
        guard !joined.isEmpty else { return nil }
        let cut = String(joined.prefix(maxNameLength)).trimmingCharacters(in: .whitespaces)
        return cut.isEmpty ? nil : cut
    }

    /// True when `avatar` is exactly one emoji character (what the host accepts and the UI can draw in a circle).
    public static func isValidAvatar(_ avatar: String) -> Bool {
        guard avatar.count == 1, let first = avatar.unicodeScalars.first else { return false }
        if first.properties.isEmojiPresentation { return true }
        // Text-default emoji such as "❤️" count when followed by the emoji variation selector.
        return first.properties.isEmoji && avatar.unicodeScalars.contains { $0.value == 0xFE0F }
    }

    /// A brand-new profile with a fresh ID, a fun default name, a random avatar and colour.
    public static func makeDefault<R: RandomNumberGenerator>(using rng: inout R) -> PlayerProfile {
        PlayerProfile(id: newPlayerID(using: &rng),
                      name: AvatarCatalog.defaultNames.randomElement(using: &rng)!,
                      avatar: AvatarCatalog.emoji.randomElement(using: &rng)!,
                      favoriteColorIndex: Int.random(in: 0..<PlayerPalette.count, using: &rng))
    }

    /// A brand-new profile using the system random generator.
    public static func makeDefault() -> PlayerProfile {
        var rng = SystemRandomNumberGenerator()
        return makeDefault(using: &rng)
    }

    /// A new random player ID like "player-k3f9x2m7q8wd" (12 random characters, about 60 bits).
    public static func newPlayerID<R: RandomNumberGenerator>(using rng: inout R) -> PlayerID {
        let alphabet = Array("abcdefghijkmnpqrstuvwxyz23456789")
        let suffix = String((0..<12).map { _ in alphabet.randomElement(using: &rng)! })
        return PlayerID("player-\(suffix)")
    }

    /// Deterministic index from a string (FNV-1a), so fallbacks for one profile never flicker.
    static func stableIndex(_ string: String, _ count: Int) -> Int {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in string.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return Int(hash % UInt64(max(1, count)))
    }
}

/// Curated avatar emoji and fun default names for new players.
public enum AvatarCatalog {
    /// About forty bright, kid-friendly avatar emoji, all single-character and emoji-presentation.
    public static let emoji: [String] = [
        "🦊", "🐼", "🐸", "🦁", "🐙", "🦄", "🐯", "🐧", "🐨", "🦖",
        "🐶", "🐱", "🐰", "🐻", "🐮", "🐷", "🐵", "🦉", "🦋", "🐢",
        "🐳", "🦈", "🦜", "🦩", "🐝", "🐞", "🦔", "🦦", "🦥", "🐲",
        "👽", "🤖", "👻", "🎃", "🌵", "🍄", "🍕", "🍩", "🚀", "⭐",
    ]

    /// Friendly default names (all at most `PlayerProfile.maxNameLength` characters).
    public static let defaultNames: [String] = [
        "Sunny Otter", "Captain Taco", "Rocket Llama", "Disco Panda", "Turbo Turtle",
        "Pixel Fox", "Bouncy Bean", "Cosmic Cat", "Jelly Bear", "Wobbly Duck",
        "Ninja Noodle", "Happy Hippo", "Zippy Zebra", "Mighty Mouse", "Fuzzy Frog",
        "Lucky Lemur", "Sparkle Pony", "Comet Kid", "Giggle Goose", "Snazzy Sloth",
        "Bubble Whale", "Dizzy Dino", "Chill Penguin", "Brave Badger", "Tiny Titan",
        "Waffle Wizard", "Mango Moose", "Cheeky Chick", "Jazzy Jay", "Sleepy Koala",
    ]
}

/// Persists the local player's profile.
@MainActor
public protocol ProfileStore: AnyObject {
    /// The saved profile, or `nil` on first launch.
    func load() -> PlayerProfile?
    /// Saves (replaces) the profile.
    func save(_ profile: PlayerProfile)
}

public extension ProfileStore {
    /// The saved profile (sanitized), or a freshly generated one that is saved immediately so its ID stays stable.
    func loadOrCreate() -> PlayerProfile {
        if let existing = load() {
            let clean = existing.sanitized()
            if clean != existing { save(clean) }
            return clean
        }
        let fresh = PlayerProfile.makeDefault()
        save(fresh)
        return fresh
    }
}

/// Keeps the profile in memory only. For tests and SwiftUI previews.
@MainActor
public final class InMemoryProfileStore: ProfileStore {
    /// The stored profile.
    public private(set) var profile: PlayerProfile?
    /// How many times `save` was called.
    public private(set) var saveCount = 0

    /// Creates a store, optionally pre-filled.
    public init(profile: PlayerProfile? = nil) { self.profile = profile }

    /// Returns the stored profile.
    public func load() -> PlayerProfile? { profile }

    /// Replaces the stored profile.
    public func save(_ profile: PlayerProfile) {
        self.profile = profile
        saveCount += 1
    }
}

/// Stores the profile as JSON in `UserDefaults`.
@MainActor
public final class UserDefaultsProfileStore: ProfileStore {
    /// The defaults database used.
    public let defaults: UserDefaults
    /// The key the JSON is stored under.
    public let key: String

    /// Creates a store over `defaults` (standard by default) under `key`.
    public init(defaults: UserDefaults = .standard, key: String = "LocalGames.playerProfile") {
        self.defaults = defaults
        self.key = key
    }

    /// Decodes the stored profile; `nil` if missing or unreadable.
    public func load() -> PlayerProfile? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(PlayerProfile.self, from: data)
    }

    /// Encodes and stores the profile.
    public func save(_ profile: PlayerProfile) {
        guard let data = try? JSONEncoder().encode(profile) else { return }
        defaults.set(data, forKey: key)
    }
}
