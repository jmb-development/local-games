import Foundation
import GameCore

/// Which build can play which game with whom. Every phone sends the wire version of each game it has
/// (`GameInfo.wireVersion`) in its `hello`; the host keeps them in `LobbyState.gameVersions`, so every phone in the
/// lobby can see who needs to update before a match is started instead of after it fails to.
public enum GameVersions {
    /// The wire version of each of `games`, by game id: what this phone puts in its `hello`.
    public static func of(_ games: [AnyGame]) -> [String: Int] {
        Dictionary(games.map { ($0.id, $0.info.wireVersion) }, uniquingKeysWith: { a, _ in a })
    }

    /// Joins names for a sentence: "Ava", "Ava and Ben", "Ava, Ben and Cleo".
    static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
    }
}

/// Who is out of date for one game: the people at the table whose phone speaks an older version of it (or doesn't
/// have it at all) than the newest phone there.
public struct GameVersionGap: Hashable, Sendable {
    /// Humans whose phone needs an update to play, in seat order.
    public var behind: [PlayerInfo]
    /// Humans on the newest version, in seat order (never empty when there is a gap).
    public var newest: [PlayerInfo]

    /// One line for `viewer`'s screen, e.g. "Ben needs to update KTG to play Racing." or, when `viewer` is the
    /// one behind, "Ava has a newer version of KTG. Update yours to play Racing."
    public func message(gameTitle: String, viewer: PlayerID) -> String {
        if behind.contains(where: { $0.id == viewer }) {
            let ahead = newest.first(where: { $0.id != viewer })?.name ?? "Someone here"
            return "\(ahead) has a newer version of KTG. Update yours to play \(gameTitle)."
        }
        let names = behind.map(\.name)
        let verb = names.count == 1 ? "needs" : "need"
        return "\(GameVersions.list(names)) \(verb) to update KTG to play \(gameTitle)."
    }
}

public extension LobbyState {
    /// Who needs to update to play `gameID` with this table; `nil` when every human phone speaks the same version
    /// of it. Computer players run on the host and never count. A phone that sent no versions (or lacks the game)
    /// counts as behind.
    func versionGap(for gameID: String) -> GameVersionGap? {
        let humans = players.filter { !$0.isBot }
        let versions = humans.map { gameVersions[$0.id.rawValue]?[gameID] }
        guard let top = versions.compactMap({ $0 }).max() else { return nil }
        var gap = GameVersionGap(behind: [], newest: [])
        for (player, version) in zip(humans, versions) {
            if version == top { gap.newest.append(player) } else { gap.behind.append(player) }
        }
        return gap.behind.isEmpty ? nil : gap
    }
}
