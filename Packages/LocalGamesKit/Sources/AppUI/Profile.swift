import Foundation
import GameCore

/// The local player's identity, kept on this device: a stable `PlayerID` generated once, a display name,
/// an SF Symbol avatar and a favorite palette color (the host honors it when nobody else has it).
public struct PlayerProfile: Codable, Hashable, Sendable {
    /// Stable identity, generated on first launch and never changed.
    public var id: PlayerID
    /// Display name shown to other players (see `maxNameLength`).
    public var name: String
    /// An SF Symbol name from `PlayerAvatar.symbols`, e.g. "hare.fill".
    public var avatar: String
    /// Preferred index into `PlayerPalette`; the host may assign another if it is taken.
    public var favoriteColorIndex: Int
    /// The player's character. `sanitized()` fills a missing one with the look other players already see for
    /// this id (`AvatarLook.seeded`), so nothing changes on screen until the player edits it.
    public var look: AvatarLook?

    /// Longest name kept. The host trims names to 24 characters, so this leaves headroom.
    public static let maxNameLength = 20

    private enum CodingKeys: String, CodingKey { case id, name, avatar, favoriteColorIndex, look }

    /// Decodes a stored profile. Only `id` is required: a profile saved by an older or newer build with a
    /// missing or mistyped field still loads (and `sanitized()` repairs it), so the player keeps their identity.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(PlayerID.self, forKey: .id)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        avatar = (try? c.decodeIfPresent(String.self, forKey: .avatar)) ?? ""
        favoriteColorIndex = (try? c.decodeIfPresent(Int.self, forKey: .favoriteColorIndex)) ?? 0
        look = (try? c.decodeIfPresent(AvatarLook.self, forKey: .look)) ?? nil
    }

    /// Creates a profile. Use `sanitized()` before saving user input.
    public init(id: PlayerID, name: String, avatar: String, favoriteColorIndex: Int = 0, look: AvatarLook? = nil) {
        self.id = id
        self.name = name
        self.avatar = avatar
        self.favoriteColorIndex = favoriteColorIndex
        self.look = look
    }

    /// The `PlayerInfo` this device announces when hosting or joining.
    public var playerInfo: PlayerInfo {
        PlayerInfo(id: id, name: name, avatar: avatar, colorIndex: favoriteColorIndex, look: look)
    }

    /// Suggested session name when hosting, e.g. "Ava's game".
    public var defaultSessionName: String { "\(name)'s game" }

    /// A copy with a cleaned name (falls back to a fun default), a valid avatar symbol (older builds saved emoji; those migrate here) and an in-range colour.
    public func sanitized() -> PlayerProfile {
        var copy = self
        copy.name = Self.sanitizedName(name) ?? AvatarCatalog.defaultNames[Self.stableIndex(id.rawValue, AvatarCatalog.defaultNames.count)]
        if !Self.isValidAvatar(avatar) {
            copy.avatar = AvatarCatalog.symbols[Self.stableIndex(id.rawValue, AvatarCatalog.symbols.count)]
        }
        if copy.look == nil { copy.look = AvatarLook.seeded(id.rawValue) }
        if !(0..<PlayerPalette.count).contains(favoriteColorIndex) {
            copy.favoriteColorIndex = PlayerTint.wrappedIndex(favoriteColorIndex)
        }
        return copy
    }

    /// `raw` with surrounding whitespace removed, line breaks turned into spaces, runs of spaces collapsed,
    /// control and text-direction override characters dropped, and cut to `maxNameLength` characters;
    /// `nil` if nothing visible is left (e.g. only zero-width spaces).
    public static func sanitizedName(_ raw: String) -> String? {
        sanitizedText(raw, maxLength: maxNameLength)
    }

    /// The cleaning behind `sanitizedName`, with a caller-chosen length (session names allow more).
    static func sanitizedText(_ raw: String, maxLength: Int) -> String? {
        // Control characters (NUL, BEL, ESC…) and bidi embeddings/overrides/isolates can corrupt or reorder the
        // text around the name in other players' UIs. Zero-width joiners stay: emoji sequences need them.
        var scalars = String.UnicodeScalarView()
        for s in raw.unicodeScalars {
            if s.properties.generalCategory == .control, !CharacterSet.whitespacesAndNewlines.contains(s) { continue }
            if (0x202A...0x202E).contains(s.value) || (0x2066...0x2069).contains(s.value) || s.value == 0x200E
                || s.value == 0x200F || s.value == 0x061C { continue }
            scalars.append(s)
        }
        let words = String(scalars).components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        let joined = words.joined(separator: " ")
        // Something must actually be drawn: zero-width spaces, joiners or variation selectors alone are invisible.
        guard joined.unicodeScalars.contains(where: isVisible) else { return nil }
        let cut = String(joined.prefix(max(1, maxLength))).trimmingCharacters(in: .whitespaces)
        return cut.unicodeScalars.contains(where: isVisible) ? cut : nil
    }

    private static func isVisible(_ s: Unicode.Scalar) -> Bool {
        switch s.properties.generalCategory {
        case .control, .format, .spaceSeparator, .lineSeparator, .paragraphSeparator,
             .nonspacingMark, .enclosingMark, .unassigned, .surrogate, .privateUse:
            return false
        default:
            return !s.properties.isVariationSelector
        }
    }

    /// True when `avatar` is one of the curated avatar symbols (what the host accepts).
    public static func isValidAvatar(_ avatar: String) -> Bool {
        PlayerAvatar.isValid(avatar)
    }

    /// A brand-new profile with a fresh ID, a fun default name, a random avatar and colour, and the character
    /// generated for that ID (the same one other players would draw for it).
    public static func makeDefault<R: RandomNumberGenerator>(using rng: inout R) -> PlayerProfile {
        let id = newPlayerID(using: &rng)
        return PlayerProfile(id: id,
                             name: AvatarCatalog.defaultNames.randomElement(using: &rng)!,
                             avatar: AvatarCatalog.symbols.randomElement(using: &rng)!,
                             favoriteColorIndex: Int.random(in: 0..<PlayerPalette.count, using: &rng),
                             look: AvatarLook.seeded(id.rawValue))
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

/// Curated avatar symbols and fun default names for new players.
public enum AvatarCatalog {
    /// The avatar SF Symbols offered in the profile editor (same list the host accepts).
    public static let symbols: [String] = PlayerAvatar.symbols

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

/// Whether the player has confirmed their name on first launch (by saving it or choosing "Skip for now").
/// Until they have, Home opens the welcome sheet once.
public enum ProfileConfirmation {
    /// The `UserDefaults` key.
    public static let key = "LocalGames.profileConfirmed"

    /// True once the player has seen and closed the welcome sheet.
    public static func isConfirmed(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key)
    }

    /// Records that the welcome sheet is done, so it never shows again.
    public static func markConfirmed(in defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: key)
    }

    /// Call once at launch, before the profile is first saved. The first time it runs on a phone it records
    /// whether a profile was already stored: a player upgrading from a build without the welcome sheet already
    /// has a name, so they never see it; a fresh install still does.
    public static func adoptExistingProfile(hasStoredProfile: Bool, in defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: key) == nil else { return }
        defaults.set(hasStoredProfile, forKey: key)
    }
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
    /// The saved profile (sanitized, and re-saved if it needed repair), or a freshly generated one that is saved
    /// immediately so its ID stays stable. A readable stored ID is never changed (an empty one is replaced).
    func loadOrCreate() -> PlayerProfile {
        if let existing = load() {
            var clean = existing.sanitized()
            // An empty ID can't identify anyone (and collides with "no host yet"); that is the one case where a
            // stored profile gets a new identity.
            if existing.id.rawValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                var rng = SystemRandomNumberGenerator()
                clean.id = PlayerProfile.newPlayerID(using: &rng)
            }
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
