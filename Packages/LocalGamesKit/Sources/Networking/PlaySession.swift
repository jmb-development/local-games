import Foundation
import GameCore
import Observation

/// A short message shown over the UI (announcements, rejections, players leaving).
public struct Toast: Identifiable, Hashable, Sendable {
    /// Visual style.
    public enum Style: String, Hashable, Sendable {
        /// Neutral information, e.g. a game announcement.
        case info
        /// Something went wrong, e.g. an illegal move.
        case error
    }

    /// Unique within a session; pass to `dismissToast`.
    public let id: Int
    /// The text to show.
    public let message: String
    /// How to style it.
    public let style: Style
    /// SF Symbol to show with it; `nil` uses the style's default (see `defaultSymbol`).
    public let symbol: String?

    /// Creates a toast.
    public init(id: Int, message: String, style: Style = .info, symbol: String? = nil) {
        self.id = id
        self.message = message
        self.style = style
        self.symbol = symbol
    }

    /// The symbol to draw: `symbol`, else a warning triangle for errors and sparkles for announcements.
    public var resolvedSymbol: String {
        symbol ?? (style == .error ? "exclamationmark.triangle.fill" : "sparkles")
    }
}

/// SF Symbols for the toasts sessions raise about people coming and going.
public enum ToastSymbol {
    /// Someone left or was removed.
    public static let left = "person.fill.xmark"
    /// Someone came back after losing connection.
    public static let back = "person.fill.checkmark"
    /// Someone's phone lost connection.
    public static let lostConnection = "wifi.exclamationmark"
    /// Another phone hosts now.
    public static let host = "crown.fill"
}

/// A haptic request addressed to this device. Each event has a fresh `id`, so it can drive
/// `.sensoryFeedback(_:trigger:)` even when the same kind repeats.
public struct HapticEvent: Hashable, Sendable {
    /// Increments for every event in a session.
    public let id: Int
    /// What to play.
    public let kind: HapticKind

    /// Creates a haptic event.
    public init(id: Int, kind: HapticKind) {
        self.id = id
        self.kind = kind
    }
}

/// Where a session is. The UI switches on this.
public enum SessionPhase: Equatable {
    /// Waiting in the lobby (also while a match you are not part of is running; see `LobbyState.isGameInProgress`).
    case lobby
    /// The host announced a match; waiting for the first views.
    case starting
    /// In a match. Render with `game.makeView(for: runtime)`.
    case playing(game: AnyGame, runtime: any ClientGameRuntime)
    /// The match ended; show standings.
    case gameOver(game: AnyGame, result: GameResult)
    /// Left, kicked, or lost the host. See `PlaySession.connectionError`.
    case disconnected

    /// Case identifier without payloads, convenient for `switch`/`onChange`.
    public enum Kind: String, Hashable, Sendable {
        /// See `SessionPhase.lobby`.
        case lobby
        /// See `SessionPhase.starting`.
        case starting
        /// See `SessionPhase.playing`.
        case playing
        /// See `SessionPhase.gameOver`.
        case gameOver
        /// See `SessionPhase.disconnected`.
        case disconnected
    }

    /// This phase's case identifier.
    public var kind: Kind {
        switch self {
        case .lobby: return .lobby
        case .starting: return .starting
        case .playing: return .playing
        case .gameOver: return .gameOver
        case .disconnected: return .disconnected
        }
    }

    /// The game being played or just finished.
    public var game: AnyGame? {
        switch self {
        case let .playing(game, _), let .gameOver(game, _): return game
        default: return nil
        }
    }

    /// The client runtime while playing.
    public var runtime: (any ClientGameRuntime)? {
        if case let .playing(_, runtime) = self { return runtime }
        return nil
    }

    /// The result once the match is over.
    public var result: GameResult? {
        if case let .gameOver(_, result) = self { return result }
        return nil
    }

    /// Equal when the case, the game id and (while playing) the runtime instance match, so a new match of the
    /// same game (`playAgain`) compares unequal.
    public static func == (lhs: SessionPhase, rhs: SessionPhase) -> Bool {
        guard lhs.kind == rhs.kind, lhs.game?.id == rhs.game?.id else { return false }
        switch (lhs, rhs) {
        case let (.playing(_, a), .playing(_, b)): return a === b
        case let (.gameOver(_, a), .gameOver(_, b)): return a == b
        default: return true
        }
    }
}

/// What the UI needs from a session, identical for host and client so screens are written once.
/// Host-only controls (pick game, start, kick, play again) live on `HostSession`; use `session as? HostSession`.
@MainActor
public protocol PlaySession: AnyObject, Observable {
    /// This device's player (colour as assigned by the host).
    var me: PlayerInfo { get }
    /// True on the hosting device.
    var isHost: Bool { get }
    /// Every game this device can run.
    var games: [AnyGame] { get }
    /// Current lobby snapshot.
    var lobby: LobbyState { get }
    /// Where the session is.
    var phase: SessionPhase { get }
    /// Why the session ended or failed, if it did.
    var connectionError: String? { get }
    /// Toasts to show, oldest first (capped at a few).
    var toasts: [Toast] { get }
    /// Latest haptic addressed to this device; drive `.sensoryFeedback` with it.
    var lastHaptic: HapticEvent? { get }
    /// Called for every effect surfaced on this device (announcements and haptics).
    var onEffect: ((GameEffect) -> Void)? { get set }
    /// Leave the session (the host ends it for everyone).
    func leave()
    /// Remove a toast.
    func dismissToast(_ id: Toast.ID)
}

public extension PlaySession {
    /// The client runtime while playing.
    var gameRuntime: (any ClientGameRuntime)? { phase.runtime }
    /// The game the host picked in the lobby.
    var selectedGame: AnyGame? {
        guard let id = lobby.selectedGameID else { return nil }
        return games.first { $0.id == id }
    }
}

/// Toast/haptic bookkeeping shared by both sessions.
struct FeedbackState {
    static let maxToasts = 4
    var toasts: [Toast] = []
    var lastHaptic: HapticEvent?
    private var nextID = 1

    mutating func toast(_ message: String, style: Toast.Style = .info, symbol: String? = nil) {
        toasts.append(Toast(id: nextID, message: message, style: style, symbol: symbol))
        nextID += 1
        if toasts.count > Self.maxToasts { toasts.removeFirst(toasts.count - Self.maxToasts) }
    }

    mutating func haptic(_ kind: HapticKind) {
        lastHaptic = HapticEvent(id: nextID, kind: kind)
        nextID += 1
    }

    mutating func dismiss(_ id: Int) { toasts.removeAll { $0.id == id } }
}

/// Re-entrancy-safe serial job runner. Transports may deliver synchronously from inside `send`, so sessions
/// funnel every input through this: a job that arrives while another runs is queued and runs right after.
@MainActor
final class SerialPump {
    private var jobs: [() -> Void] = []
    private(set) var isRunning = false

    var hasPendingWork: Bool { isRunning || !jobs.isEmpty }

    func perform(_ job: @escaping () -> Void) {
        jobs.append(job)
        guard !isRunning else { return }
        isRunning = true
        // Drain in FIFO batches: jobs queued while a batch runs go after it (no O(n) `removeFirst` per job).
        while !jobs.isEmpty {
            let batch = jobs
            jobs.removeAll(keepingCapacity: true)
            for next in batch { next() }
        }
        isRunning = false
    }
}
