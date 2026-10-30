import Foundation
import GameCore

public extension HostSession {
    /// A one-player session for solo games, on a private in-memory transport (no radio, no permissions).
    ///
    /// Only games whose `minPlayers` is 1 are offered; if exactly one qualifies it is preselected.
    /// Then `startGame()` as usual — the UI is the same as for a hosted multiplayer match.
    static func solo(me: PlayerInfo, games: [AnyGame], sessionName: String? = nil) -> HostSession {
        let network = InMemoryNetwork()
        let transport = network.addPeer(named: "solo-\(me.id.rawValue)")
        return HostSession(transport: transport, me: me, sessionName: sessionName ?? "\(me.name)'s game",
                           games: games.filter { $0.info.minPlayers == 1 }, maxPlayers: 1)
    }
}
