import Foundation
import GameCore

/// Snapshot of a session's lobby. The host owns it and broadcasts every change; clients mirror it.
public struct LobbyState: Codable, Hashable, Sendable {
    /// Name shown in the join list, e.g. "Ava's table".
    public var sessionName: String
    /// The hosting player.
    public var hostID: PlayerID
    /// Everyone in the session, in seat order (host first). Each `colorIndex` is unique, assigned by the host.
    public var players: [PlayerInfo]
    /// The game the host picked, by `GameInfo.id`.
    public var selectedGameID: String?
    /// Hard cap on players in the session (games may allow fewer).
    public var maxPlayers: Int
    /// True while a match is being played. Players who join meanwhile wait in the lobby for the next round.
    public var isGameInProgress: Bool

    /// Creates a lobby snapshot.
    public init(sessionName: String, hostID: PlayerID, players: [PlayerInfo], selectedGameID: String? = nil,
                maxPlayers: Int = PlayerPalette.count, isGameInProgress: Bool = false) {
        self.sessionName = sessionName
        self.hostID = hostID
        self.players = players
        self.selectedGameID = selectedGameID
        self.maxPlayers = maxPlayers
        self.isGameInProgress = isGameInProgress
    }

    /// The player with this ID, if present.
    public func player(_ id: PlayerID) -> PlayerInfo? { players.first { $0.id == id } }

    /// The host's player info.
    public var host: PlayerInfo? { player(hostID) }

    /// True when no more players may join.
    public var isFull: Bool { players.count >= maxPlayers }

    /// A palette index nobody uses yet: `preferred` if free, else the lowest free index
    /// (wrapping around if every colour is taken).
    public func freeColorIndex(preferred: Int?) -> Int {
        let used = Set(players.map(\.colorIndex))
        if let p = preferred, (0..<PlayerPalette.count).contains(p), !used.contains(p) { return p }
        if let free = (0..<PlayerPalette.count).first(where: { !used.contains($0) }) { return free }
        return players.count % PlayerPalette.count
    }
}
