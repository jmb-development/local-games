import Foundation

// Onboarding: the first-launch intro, the Host and Join lines on Home, and when the lobby's how-to-play card opens.
// The copy and the rules live here, away from the views, so they can be tweaked in one place and tested on Linux.
// Views: `IntroView.swift` (the cards, Home's "?" button) and `LobbyHowToCard` in `LobbyHowTo.swift`.
//
// Per-game first-time hints inside a match are not built yet. They would hook in the same way: the played-games
// record below already says whether this phone has played a game (`AppModel.hasPlayed(gameID:)`), so a game view
// could read it from the environment (an `@Entry var firstMatchOfGame: Bool` set by `SessionContainerView` from
// `hasPlayed` captured before the match starts) and show its one-line hint, one at a time, only then.

/// One card of the first-launch intro: an SF Symbol, a short title and one or two plain sentences.
public struct IntroCard: Hashable, Sendable, Identifiable {
    public var id: String
    /// SF Symbol drawn on the card's saucer.
    public var symbol: String
    public var title: String
    public var text: String

    public init(id: String, symbol: String, title: String, text: String) {
        self.id = id
        self.symbol = symbol
        self.title = title
        self.text = text
    }
}

/// The intro's copy and its "seen" record, and the Host and Join lines.
public enum Onboarding {
    /// The intro cards, in order. Short and plain: no emoji, no puns, no exclamation marks.
    public static let introCards: [IntroCard] = [
        IntroCard(id: "host", symbol: "antenna.radiowaves.left.and.right",
                  title: "One phone hosts",
                  text: "Someone taps Host and picks a game. Everyone else taps Join and they're in."),
        IntroCard(id: "where", symbol: "video.fill",
                  title: "Same room or on a call",
                  text: "Sitting together, phones find each other on Wi-Fi. Far apart, start a FaceTime call and everyone on it can join."),
        IntroCard(id: "play", symbol: "die.face.five.fill",
                  title: "Pick a game and play",
                  text: "Each game shows how to play while you wait. Everyone needs KTG on their own phone."),
    ]

    /// Under Home's Host button.
    public static let hostLine = "Friends join your game"
    /// Under Home's Join button.
    public static let joinLine = "Play in a friend's game"

    /// `UserDefaults` key: the intro version this phone has seen (0 or missing: none).
    public static let introSeenKey = "LocalGames.introSeenVersion"
    /// The intro's version. Raise it when the cards change enough that everyone should see them once more.
    public static let introVersion = 1

    /// True once this phone has seen (or skipped) the current intro.
    public static func hasSeenIntro(in defaults: UserDefaults = .standard) -> Bool {
        defaults.integer(forKey: introSeenKey) >= introVersion
    }

    /// Records that the current intro was seen or skipped, so it doesn't open again by itself.
    public static func markIntroSeen(in defaults: UserDefaults = .standard) {
        guard !hasSeenIntro(in: defaults) else { return }
        defaults.set(introVersion, forKey: introSeenKey)
    }

    /// What Home opens by itself when it appears.
    public enum LaunchStep: Equatable, Sendable {
        /// The intro cards (the name sheet follows if it's still needed).
        case intro
        /// The name sheet ("welcome").
        case welcome
        /// Nothing.
        case none
    }

    /// The intro comes first, then the name sheet, each until it has been seen once. Nothing opens over a session
    /// (opened from a friend's invite: the game comes first) or in a screenshot launch.
    public static func launchStep(introSeen: Bool, profileConfirmed: Bool, inSession: Bool,
                                  isScreenshotLaunch: Bool = false) -> LaunchStep {
        guard !inSession, !isScreenshotLaunch else { return .none }
        if !introSeen { return .intro }
        if !profileConfirmed { return .welcome }
        return .none
    }
}

// MARK: - Played games and the lobby's how-to-play card

/// The games this phone has played a match of (any way: with friends, vs computer or solo). Kept as a set of game
/// ids in `UserDefaults` when the model has preferences, otherwise in memory.
public struct PlayedGames: Equatable, Sendable {
    public private(set) var ids: Set<String>

    /// `UserDefaults` key: the ids as a sorted array of strings.
    public static let key = "LocalGames.playedGames"
    /// Most ids kept; far more than the catalog, so a bad write can never grow without bound.
    public static let maxCount = 200

    public init(ids: Set<String> = []) { self.ids = ids }

    /// Reads the stored set (empty when missing or unreadable).
    public static func load(from defaults: UserDefaults?) -> PlayedGames {
        guard let stored = defaults?.stringArray(forKey: key) else { return PlayedGames() }
        return PlayedGames(ids: Set(stored.prefix(maxCount)))
    }

    public func contains(_ gameID: String) -> Bool { ids.contains(gameID) }

    /// Adds `gameID`; true when it was new.
    @discardableResult
    public mutating func insert(_ gameID: String) -> Bool {
        guard !gameID.isEmpty, ids.count < Self.maxCount else { return false }
        return ids.insert(gameID).inserted
    }

    public func save(to defaults: UserDefaults?) {
        defaults?.set(ids.sorted(), forKey: Self.key)
    }
}

/// When the lobby's how-to-play card starts open.
public enum LobbyHowTo {
    /// Open (the steps showing) for a game this phone hasn't played, so a newcomer reads them while the host waits
    /// for everyone. Closed to one line for a game already played (it's there if you want it), for a game with no
    /// quick-start steps (its rules are long; they wait behind a tap), and at accessibility text sizes, where the
    /// steps would push the players off the screen.
    public static func startsExpanded(hasQuickStart: Bool, hasPlayed: Bool, accessibilityText: Bool) -> Bool {
        hasQuickStart && !hasPlayed && !accessibilityText
    }
}
