import Foundation

/// Input delivered to the host-side reducer.
public enum GameInput<Action: Sendable>: Sendable {
    /// A player sent an action. The host has already verified `from` is a real player in this session.
    case action(Action, from: PlayerID)
    /// Time passed. Delivered at `GameInfo.tickRate` for real-time games, or once per `.scheduleTick` effect.
    case tick(elapsed: TimeInterval)
    /// A player disconnected. Games should keep working (skip their turns, fold them, etc.).
    case playerLeft(PlayerID)
}

public enum HapticKind: String, Codable, Sendable, Hashable {
    case light, medium, heavy, success, warning, error
}

/// Side effects a reducer can request from the session layer.
public enum GameEffect: Hashable, Codable, Sendable {
    /// Ask the host to deliver a `.tick` after this many seconds (event-driven games with timers).
    /// Only the most recently scheduled tick is honoured.
    case scheduleTick(after: TimeInterval)
    /// A short toast shown on every player's screen.
    case announce(String)
    /// Play haptic feedback on the given players' devices (empty = everyone).
    case haptic(HapticKind, players: [PlayerID])
}

/// Thrown by `reduce` when an action is illegal. The session sends `message` back to the acting player
/// as a toast; the state is left unchanged (reducers must not partially mutate before throwing —
/// validate first, mutate second).
public struct GameError: Error, Hashable, Codable, Sendable, CustomStringConvertible {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }

    public static let notYourTurn = GameError("It's not your turn")
    public static let gameOver = GameError("The game is over")
    public static let unknownPlayer = GameError("Unknown player")
}

/// Placeholder for games that keep no client-side secrets.
public struct NoLocalState: Sendable, Hashable, Codable {
    public init() {}
}

/// The contract every game implements. Pure functions, no networking, no UI.
///
/// Model: the **host** phone owns `State` and is the only one that runs `reduce`. After every input the host
/// computes `publicView` (sent to everyone) and `privateView(for:)` (sent to each player individually).
/// Clients never see `State`.
///
/// `LocalState` lives only on a client (never sent anywhere) — e.g. secret keys for mental poker or
/// prediction buffers for real-time games. `autoActions` lets a client react to new views by emitting
/// actions automatically (protocol steps, acknowledgements). Most games use `NoLocalState`.
public protocol GameDefinition {
    associatedtype State: Codable & Sendable
    associatedtype Action: Codable & Sendable
    associatedtype PublicView: Codable & Equatable & Sendable
    associatedtype PrivateView: Codable & Equatable & Sendable
    associatedtype LocalState: Sendable = NoLocalState

    static var info: GameInfo { get }

    /// `players` is in seat order (the lobby order). `seed` is random per match; put a `GameRNG(seed:)` in your state.
    static func initialState(players: [PlayerInfo], seed: UInt64) -> State

    /// The choices the host makes in the lobby before a match (`GameSetting`). Default: none.
    static var settings: [GameSetting] { get }

    /// The first state with the host's lobby picks, already resolved against `settings` (every setting present
    /// with a valid choice). Default: `initialState(players:seed:)`, ignoring them.
    static func initialState(players: [PlayerInfo], seed: UInt64, settings: GameSettingValues) -> State

    /// Validate, then mutate. Throw `GameError` for illegal input without mutating.
    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect]

    static func publicView(_ state: State) -> PublicView
    static func privateView(_ state: State, for player: PlayerID) -> PrivateView

    /// Non-nil once the game is over. The session shows the standings screen when this becomes non-nil.
    static func result(_ state: State) -> GameResult?

    /// Effects to run right after `initialState` — typically `.scheduleTick(after:)` so a game whose first phase
    /// is timed gets its first `.tick` without waiting for a player action. Default: none.
    static func initialEffects(_ state: State) -> [GameEffect]

    static func makeLocalState(me: PlayerID, players: [PlayerInfo]) -> LocalState

    /// Called on a client whenever a new public or private view arrives. Returned actions are sent to the host
    /// immediately. Called repeatedly until it returns `[]` (bounded), so it must converge.
    static func autoActions(local: inout LocalState, me: PlayerID,
                            publicView: PublicView, privateView: PrivateView) -> [Action]

    /// The choices each player makes for their own phone (`PhoneSetting`), given the host's lobby picks
    /// (resolved). Never sent anywhere: the lobby shows them to every player and each phone's view reads its own.
    /// Default: none. (Last, so adding it left every other requirement's place in the witness table as it was.)
    static func phoneSettings(lobby: GameSettingValues) -> [PhoneSetting]
}

public extension GameDefinition {
    static func initialEffects(_ state: State) -> [GameEffect] { [] }

    static var settings: [GameSetting] { [] }

    static func initialState(players: [PlayerInfo], seed: UInt64, settings: GameSettingValues) -> State {
        initialState(players: players, seed: seed)
    }

    static func phoneSettings(lobby: GameSettingValues) -> [PhoneSetting] { [] }
}

public extension GameDefinition where LocalState == NoLocalState {
    static func makeLocalState(me: PlayerID, players: [PlayerInfo]) -> NoLocalState { NoLocalState() }
    static func autoActions(local: inout NoLocalState, me: PlayerID,
                            publicView: PublicView, privateView: PrivateView) -> [Action] { [] }
}

/// The SwiftUI half of a game. When building for iOS a game must provide `makeView`; on Linux and on macOS
/// (`swift test` on a Mac) this is an empty marker protocol so only logic is compiled and tested.
/// Conform with `extension MyGame: GameUI { #if os(iOS) ... #endif }`.
public protocol GameUI: GameDefinition {
    #if os(iOS)
    associatedtype Body: View
    @MainActor static func makeView(_ context: GameViewContext<Self>) -> Body
    #endif
}

#if os(iOS)
import SwiftUI

/// A game without computer players whose Learn mode is a walk-through on this phone alone: a small pretend round
/// (Sketch's canvas, Who Said It?'s cards) that teaches each step and reports it done through `\.gameHints`, the
/// way a match does. Games with computer players learn in a real match against held-back bots instead.
public protocol LessonDemoGame: GameUI {
    associatedtype LessonBody: View
    @MainActor static func makeLessonDemo() -> LessonBody
}
#endif

/// JSON coding shared by every layer so wire formats stay consistent.
public enum GameCoding {
    public static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        // Deterministic bytes: the host only resends a view when its encoding changed.
        e.outputFormatting = [.sortedKeys]
        return e
    }()
    public static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()

    public static func encode<T: Encodable>(_ value: T) throws -> Data { try encoder.encode(value) }
    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T { try decoder.decode(type, from: data) }
}
