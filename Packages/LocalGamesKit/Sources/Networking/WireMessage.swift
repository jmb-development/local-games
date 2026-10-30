import Foundation
import GameCore

/// Every message exchanged between host and clients. Encoded inside a `WireEnvelope` with `GameCoding` (JSON).
///
/// Direction: `hello`, `action`, `ping`/`pong` go client → host; everything else host → client
/// (`ping`/`pong` work both ways).
public enum WireMessage: Codable, Equatable, Sendable {
    /// Client introduces itself after connecting. The host may change `colorIndex` (and sanitises the name).
    case hello(PlayerInfo)
    /// Host accepted the hello; the client is now in the lobby.
    case welcome(LobbyState)
    /// Lobby changed (player joined/left, game selected).
    case lobby(LobbyState)
    /// Host removed (or refused) this client. The client disconnects and shows `reason`.
    case kicked(reason: String)
    /// A match is starting. `players` is the seat order. `seed` is a per-match nonce, **not** the game's RNG seed
    /// (sending the real seed would let a client reconstruct hidden state).
    case startGame(gameID: String, seed: UInt64, players: [PlayerInfo])
    /// The first views for the match just announced by `startGame`.
    case initialViews(publicView: Data, privateView: Data)
    /// A JSON-encoded `Action`. `seq` increases monotonically per client for the whole session;
    /// the host drops duplicates and stale sequence numbers.
    case action(Data, seq: Int)
    /// New public view. Clients drop it unless `seq` is greater than the last public view they applied.
    case publicView(Data, seq: Int)
    /// New private view for the receiving player. Same `seq` rule as `publicView`.
    case privateView(Data, seq: Int)
    /// Public and private view changed in the same update; delivered together so `autoActions` never see a
    /// half-updated pair. Each part follows the same `seq` rule as its single-view message.
    case views(publicView: Data, privateView: Data, seq: Int)
    /// The host rejected one of this client's actions (a `GameError`).
    case actionRejected(message: String)
    /// A game effect for this client (`announce` or `haptic`; `scheduleTick` never leaves the host).
    case effect(GameEffect)
    /// The match ended.
    case gameOver(GameResult)
    /// The host went back to the lobby.
    case returnToLobby
    /// Liveness probe; answer with `pong` carrying the same value.
    case ping(UInt64)
    /// Answer to `ping`.
    case pong(UInt64)

    /// A short name for logging.
    public var kind: String {
        switch self {
        case .hello: return "hello"
        case .welcome: return "welcome"
        case .lobby: return "lobby"
        case .kicked: return "kicked"
        case .startGame: return "startGame"
        case .initialViews: return "initialViews"
        case .action: return "action"
        case .publicView: return "publicView"
        case .privateView: return "privateView"
        case .views: return "views"
        case .actionRejected: return "actionRejected"
        case .effect: return "effect"
        case .gameOver: return "gameOver"
        case .returnToLobby: return "returnToLobby"
        case .ping: return "ping"
        case .pong: return "pong"
        }
    }

    /// Encodes `self` inside a current-version `WireEnvelope`.
    public func encoded() throws -> Data {
        try GameCoding.encode(WireEnvelope(self))
    }

    /// Decodes an envelope and returns its body. Throws `WireError.unsupportedVersion` for envelopes from a newer
    /// protocol version, and `DecodingError` for malformed data.
    public static func decode(_ data: Data) throws -> WireMessage {
        let probe = try GameCoding.decode(VersionProbe.self, from: data)
        guard probe.v <= WireEnvelope.currentVersion, probe.v >= 1 else {
            throw WireError.unsupportedVersion(probe.v)
        }
        return try GameCoding.decode(WireEnvelope.self, from: data).body
    }

    private struct VersionProbe: Decodable { var v: Int }
}

/// Versioned wrapper around a `WireMessage`: `{"v": 1, "body": {...}}`.
public struct WireEnvelope: Codable, Equatable, Sendable {
    /// The protocol version this build speaks.
    public static let currentVersion = 1

    /// Protocol version of `body`.
    public var v: Int
    /// The message.
    public var body: WireMessage

    /// Wraps `body` with the current protocol version.
    public init(_ body: WireMessage, version: Int = WireEnvelope.currentVersion) {
        self.v = version
        self.body = body
    }
}

/// Errors from `WireMessage.decode`.
public enum WireError: Error, Equatable, Sendable {
    /// The peer speaks a newer (or invalid) protocol version.
    case unsupportedVersion(Int)
}
