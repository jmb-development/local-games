import Foundation
import GameCore

/// Snapshot of a session's lobby. The host owns it and sends it to every joined client
/// (`WireMessage.welcome` / `.lobby`) whenever it changes.
public struct LobbyState: Codable, Equatable, Sendable {
    /// Name shown to people browsing for games, e.g. "Ava's table".
    public var sessionName: String
    /// The hosting player.
    public var hostID: PlayerID
    /// Everyone in the session, in seat order (host first). Every `colorIndex` is unique while there are no more
    /// players than `PlayerPalette.count`.
    public var players: [PlayerInfo]
    /// The game the host picked, or nil.
    public var selectedGameID: String?
    /// Maximum number of people (host included) the session accepts.
    public var maxPlayers: Int

    /// Creates a lobby snapshot.
    public init(sessionName: String, hostID: PlayerID, players: [PlayerInfo],
                selectedGameID: String? = nil, maxPlayers: Int = PlayerPalette.count) {
        self.sessionName = sessionName
        self.hostID = hostID
        self.players = players
        self.selectedGameID = selectedGameID
        self.maxPlayers = maxPlayers
    }

    /// An empty lobby used by a client before the host's `welcome` arrives.
    public static let empty = LobbyState(sessionName: "", hostID: PlayerID(""), players: [])

    /// The player with this id, if present.
    public func player(_ id: PlayerID) -> PlayerInfo? { players.first { $0.id == id } }

    /// Whether a player with this id is in the lobby.
    public func contains(_ id: PlayerID) -> Bool { players.contains { $0.id == id } }

    /// The hosting player's info, if present.
    public var host: PlayerInfo? { player(hostID) }

    /// True when no more players can join.
    public var isFull: Bool { players.count >= maxPlayers }

    /// A palette index nobody in the lobby uses: `preferred` if it is valid and free, else the lowest free index.
    /// When every colour is taken it wraps around (`players.count % PlayerPalette.count`).
    public func freeColorIndex(preferring preferred: Int? = nil) -> Int {
        let used = Set(players.map(\.colorIndex))
        if let preferred, (0..<PlayerPalette.count).contains(preferred), !used.contains(preferred) { return preferred }
        if let free = (0..<PlayerPalette.count).first(where: { !used.contains($0) }) { return free }
        return players.count % PlayerPalette.count
    }
}
