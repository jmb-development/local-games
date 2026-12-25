import Foundation
import GameCore

/// Everything host and clients say to each other. Sent inside a versioned `WireEnvelope` as JSON (`GameCoding`).
///
/// Direction legend: C→H client to host, H→C host to client, ↔ either.
public enum WireMessage: Codable, Hashable, Sendable {
    /// C→H: "I want to join, this is me", with the wire version of every game this phone has
    /// (`GameInfo.wireVersion`, by game id), so the lobby can tell who needs to update for which game.
    case hello(PlayerInfo, games: [String: Int] = [:])
    /// H→C: accepted; the full lobby (the client finds itself by `PlayerID`).
    case welcome(LobbyState)
    /// H→C: the lobby changed.
    case lobby(LobbyState)
    /// H→C: you were removed (kicked, session full, version mismatch, host ended the session).
    case kicked(reason: String)
    /// H→C: a match begins. Followed by `initialViews`.
    case startGame(gameID: String, seed: UInt64, players: [PlayerInfo])
    /// H→C: first public and private views of the match. `seq` is the view sequence number they represent;
    /// later views with `seq` ≤ this are stale and dropped.
    case initialViews(publicView: Data, privateView: Data, seq: Int)
    /// C→H: a JSON-encoded `Action`. `seq` increases per client; duplicates are ignored.
    case action(Data, seq: Int)
    /// H→C: new public view. Clients drop anything with `seq` not greater than the last one applied.
    case publicView(Data, seq: Int)
    /// H→C: new private view for the receiving player only.
    case privateView(Data, seq: Int)
    /// H→C: the host's reducer rejected your last action with this message.
    case actionRejected(message: String)
    /// H→C: an announcement or haptic to surface.
    case effect(GameEffect)
    /// H→C: the match ended.
    case gameOver(GameResult)
    /// H→C: the host went back to the lobby.
    case returnToLobby
    /// ↔: latency probe; answer with `pong` carrying the same nonce.
    case ping(UInt64)
    /// ↔: answer to `ping`.
    case pong(UInt64)
    /// C→H: "I'm leaving on purpose": free my seat now instead of holding it for a reconnect. Older hosts
    /// can't decode it and ignore it (they drop the player on disconnect anyway), so no version bump.
    case goodbye
    /// H→C, only to the stand-in (`LobbyState.standInID`): what it needs to go on hosting if the host drops
    /// (`HostTakeover`). This and the next two go only to phones that said they know them (`HostTakeover.versionKey`).
    case standIn(HostSnapshot)
    /// H→C, only to the stand-in: "I'm leaving on purpose, you host now."
    case takeOver
    /// H→C: "Someone else hosts this game now; look for them."
    case hostMoved
}

/// The versioned envelope every message travels in: `{"v": 2, "body": …}`.
public struct WireEnvelope: Codable, Hashable, Sendable {
    /// Protocol version spoken by this build. Bump on any incompatible change to `WireMessage` or to a game's
    /// wire state that an older build would misread instead of rejecting. Versions:
    /// 1: first release. 2: Racing's generated tracks (an older build would quietly draw a classic track).
    /// 3: `hello` carries each game's wire version and the lobby shares them (`LobbyState.gameVersions`). From 3 on,
    /// a change to one game's wire format bumps that game's `GameInfo.wireVersion`, not this number.
    public static let currentVersion = 3

    /// Protocol version of the sender.
    public var v: Int
    /// The message.
    public var body: WireMessage

    /// Wraps `body` with the current protocol version.
    public init(_ body: WireMessage, version: Int = WireEnvelope.currentVersion) {
        self.v = version
        self.body = body
    }
}

/// Errors from decoding wire data.
public enum WireError: Error, Hashable, Sendable {
    /// The sender speaks a different protocol version.
    case versionMismatch(remote: Int)
}

/// Encodes and decodes `WireMessage`s.
public enum WireCodec {
    /// Reads `v` first and only then the body, in a single JSON parse (this runs for every message, including
    /// real-time views at the tick rate).
    private struct CheckedEnvelope: Decodable {
        let body: WireMessage
        private enum CodingKeys: String, CodingKey { case v, body }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let v = try c.decode(Int.self, forKey: .v)
            guard v == WireEnvelope.currentVersion else { throw WireError.versionMismatch(remote: v) }
            body = try c.decode(WireMessage.self, forKey: .body)
        }
    }

    /// Encodes `message` in a current-version envelope.
    public static func encode(_ message: WireMessage) throws -> Data {
        try GameCoding.encode(WireEnvelope(message))
    }

    /// Decodes an envelope. Throws `WireError.versionMismatch` when the version differs (checked before the body,
    /// so a newer peer's unknown cases still produce a clean mismatch), or `DecodingError` for garbage.
    public static func decode(_ data: Data) throws -> WireMessage {
        try GameCoding.decode(CheckedEnvelope.self, from: data).body
    }
}

extension WireMessage {
    /// Short name for logs.
    var kind: String {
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
        case .actionRejected: return "actionRejected"
        case .effect: return "effect"
        case .gameOver: return "gameOver"
        case .returnToLobby: return "returnToLobby"
        case .ping: return "ping"
        case .pong: return "pong"
        case .goodbye: return "goodbye"
        case .standIn: return "standIn"
        case .takeOver: return "takeOver"
        case .hostMoved: return "hostMoved"
        }
    }
}
