import Foundation

/// Which way a game screen wants the phone held.
///
/// The app is portrait everywhere (home, lobby, join, results). A running game may ask for landscape, for the
/// whole match or per phase, by applying `.gameOrientation(.landscape)` to any view at any depth of its game view
/// (iOS, see `GameOrientationView.swift`). The game container reads the declaration, rotates the window and
/// switches to compact overlay chrome. Leaving the game (results, lobby, home) always restores portrait.
///
/// The rules here are platform-independent so they can be tested on Linux/macOS.
public enum GameOrientation: String, Sendable, Hashable, Codable, CaseIterable {
    case portrait
    case landscape

    public var isLandscape: Bool { self == .landscape }

    /// Combines two declarations from sibling views: the later non-nil one wins.
    /// (Nesting is handled by the modifier: an inner, more specific declaration beats an outer one.)
    public static func combine(_ current: GameOrientation?, _ next: GameOrientation?) -> GameOrientation? {
        next ?? current
    }

    /// The orientation the app applies: the game's declaration while a match is on screen, portrait otherwise
    /// (and when the game declares nothing).
    public static func resolved(declared: GameOrientation?, isPlaying: Bool) -> GameOrientation {
        guard isPlaying else { return .portrait }
        return declared ?? .portrait
    }

    /// True when a screen of this size is already held this way (a square counts as either).
    public func matches(width: Double, height: Double) -> Bool {
        switch self {
        case .portrait: return height >= width
        case .landscape: return width >= height
        }
    }
}
