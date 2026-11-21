import Foundation
import Networking

/// The game curtain: an opaque, orientation-neutral card ("Starting Spoon Ball…", the game's saucer on its board)
/// that covers the screen while the window turns between portrait and landscape, so no frame of a game or a shell
/// screen is ever drawn in the wrong shape and the only thing that visibly rotates is the card.
///
/// - Entering a match: the card is up from the "Starting" phase (or, from Home, from the moment Start is tapped)
///   until the game container has its declared orientation, iOS has rotated and the rotation has finished; then
///   it fades away over the game.
/// - Leaving a landscape match (Leave, the match ending, the host ending the round): the card fades in over the
///   game first, then the window turns to portrait under it, then it fades away over the results or lobby, or the
///   whole session slides down with it (Leave).
///
/// The rules are platform-independent so they can be tested on Linux/macOS (`GameCurtainTests`).
public enum GameCurtain {
    /// Why the curtain is up.
    public enum Reason: Equatable, Sendable {
        /// A match is about to show ("Starting Spoon Ball…").
        case starting
        /// A landscape match is being left; the window is turning back to portrait ("Spoon Ball").
        case leaving
    }

    /// Whether the session's curtain is up, and why.
    /// - Parameters:
    ///   - phase: the session's phase.
    ///   - gameRevealed: the game container has rotated and settled (`GameContainerView`).
    ///   - returningToPortrait: a leave or end of match is waiting for the window to turn back to portrait.
    ///   - landscapeApplied: the app's applied orientation (`OrientationController.current`) is landscape on a phone.
    public static func reason(phase: SessionPhase.Kind, gameRevealed: Bool, returningToPortrait: Bool,
                              landscapeApplied: Bool) -> Reason? {
        if returningToPortrait { return .leaving }
        switch phase {
        case .starting: return .starting
        case .playing: return gameRevealed ? nil : .starting
        // The match just ended in landscape: cover the results / lobby before the window turns.
        case .gameOver, .lobby: return landscapeApplied ? .leaving : nil
        // "Disconnected" is portrait-safe and must never be hidden behind a card.
        case .disconnected: return nil
        }
    }

    /// How long the game container waits, once the window matches the game's orientation, before it lifts the
    /// curtain: a moment for the game's declaration to arrive when nothing had to turn, longer after a rotation so
    /// iOS's own turn (about a third of a second) has finished.
    public static func revealDelay(afterRotation: Bool) -> Duration {
        afterRotation ? .milliseconds(400) : .milliseconds(100)
    }

    /// After this long without iOS turning, the game shows anyway with the "Turn your phone sideways" pill.
    public static let rotationTimeout: Duration = .milliseconds(1500)

    /// Still not turned after this long: ask iOS once more (`OrientationController.retry`).
    public static let rotationRetry: Duration = .milliseconds(600)

    /// Leaving: the card's fade-in (the longer screen fade when a match ends), before the window turns under it.
    public static let coverDelay: Duration = .milliseconds(450)

    /// Leaving: the most to wait for the window to report portrait before moving on.
    public static let portraitTimeout: Duration = .milliseconds(1200)

    /// Leaving: iOS's rotation animation, after the window reports portrait.
    public static let rotationSettle: Duration = .milliseconds(350)
}
