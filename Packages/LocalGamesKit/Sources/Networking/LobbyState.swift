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
    /// Players (`PlayerID.rawValue`) whose phone dropped mid-match and whose seat the host is holding, sorted.
    public var awayPlayerIDs: [String]
    /// True while a real-time match is paused until the away players are back (or the host keeps playing without
    /// them): every phone shows "Waiting for …". Turn-based matches never pause.
    public var isMatchPaused: Bool
    /// Strength of each computer player, by `PlayerID.rawValue`, so every phone can show it.
    public var botSkills: [String: BotSkill]
    /// The wire version of each game every human phone has (`GameInfo.wireVersion` by game id), by
    /// `PlayerID.rawValue`, from each `hello` (the host's own included). See `versionGap(for:)`.
    public var gameVersions: [String: [String: Int]]
    /// The host's lobby picks (`GameSetting`) by game id, then setting id, so every phone shows them. Only what
    /// the host picked; a game's defaults fill in the rest (`settings(for:)`).
    public var gameSettings: [String: [String: String]]
    /// The hosted game's rejoin token (`HostSession.rejoinToken`), which the host also advertises: a joined phone
    /// saves it so that after a relaunch it can find this game again. Random and fresh for each hosted game; nil
    /// from older hosts and over FaceTime.
    public var rejoinToken: String?
    /// True while the host's app is in the background (`HostSession.enterBackground()`): the host is away, maybe for
    /// good, and every phone waits at most `ClientSession.reconnectGrace` for it before saying the host left.
    /// Sent only while true; older hosts never send it.
    public var isHostAway = false
    /// The player (`PlayerID.rawValue`) whose phone hosts next if the host drops (`HostTakeover`); nil when no other
    /// phone here can, and from older hosts.
    public var standInID: String?

    /// Creates a lobby snapshot.
    public init(sessionName: String, hostID: PlayerID, players: [PlayerInfo], selectedGameID: String? = nil,
                maxPlayers: Int = PlayerPalette.count, isGameInProgress: Bool = false,
                awayPlayerIDs: [String] = [], botSkills: [String: BotSkill] = [:],
                gameVersions: [String: [String: Int]] = [:], gameSettings: [String: [String: String]] = [:],
                isMatchPaused: Bool = false, rejoinToken: String? = nil) {
        self.sessionName = sessionName
        self.hostID = hostID
        self.players = players
        self.selectedGameID = selectedGameID
        self.maxPlayers = maxPlayers
        self.isGameInProgress = isGameInProgress
        self.awayPlayerIDs = awayPlayerIDs
        self.botSkills = botSkills
        self.gameVersions = gameVersions
        self.gameSettings = gameSettings
        self.isMatchPaused = isMatchPaused
        self.rejoinToken = rejoinToken
    }

    private enum CodingKeys: String, CodingKey {
        case sessionName, hostID, players, selectedGameID, maxPlayers, isGameInProgress, awayPlayerIDs, botSkills
        case gameVersions, gameSettings, isMatchPaused, rejoinToken, isHostAway, standInID
    }

    /// Decodes a snapshot; fields added later (`awayPlayerIDs`, `botSkills`, `gameVersions`, `gameSettings`,
    /// `isMatchPaused`, `rejoinToken`) default to empty, false or nil, so an older host's lobby still decodes.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionName = try c.decode(String.self, forKey: .sessionName)
        hostID = try c.decode(PlayerID.self, forKey: .hostID)
        players = try c.decode([PlayerInfo].self, forKey: .players)
        selectedGameID = try c.decodeIfPresent(String.self, forKey: .selectedGameID)
        maxPlayers = try c.decode(Int.self, forKey: .maxPlayers)
        isGameInProgress = try c.decode(Bool.self, forKey: .isGameInProgress)
        awayPlayerIDs = try c.decodeIfPresent([String].self, forKey: .awayPlayerIDs) ?? []
        botSkills = try c.decodeIfPresent([String: BotSkill].self, forKey: .botSkills) ?? [:]
        gameVersions = try c.decodeIfPresent([String: [String: Int]].self, forKey: .gameVersions) ?? [:]
        gameSettings = try c.decodeIfPresent([String: [String: String]].self, forKey: .gameSettings) ?? [:]
        isMatchPaused = try c.decodeIfPresent(Bool.self, forKey: .isMatchPaused) ?? false
        rejoinToken = try c.decodeIfPresent(String.self, forKey: .rejoinToken)
        isHostAway = try c.decodeIfPresent(Bool.self, forKey: .isHostAway) ?? false
        standInID = try c.decodeIfPresent(String.self, forKey: .standInID)
    }

    /// Encodes a snapshot as it always was; `gameSettings` only once the host has picked something, and
    /// `isMatchPaused` only while a match is paused, so an ordinary lobby sends what it did before either existed.
    /// `rejoinToken` whenever the host has one.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(sessionName, forKey: .sessionName)
        try c.encode(hostID, forKey: .hostID)
        try c.encode(players, forKey: .players)
        try c.encodeIfPresent(selectedGameID, forKey: .selectedGameID)
        try c.encode(maxPlayers, forKey: .maxPlayers)
        try c.encode(isGameInProgress, forKey: .isGameInProgress)
        try c.encode(awayPlayerIDs, forKey: .awayPlayerIDs)
        try c.encode(botSkills, forKey: .botSkills)
        try c.encode(gameVersions, forKey: .gameVersions)
        if !gameSettings.isEmpty { try c.encode(gameSettings, forKey: .gameSettings) }
        if isMatchPaused { try c.encode(isMatchPaused, forKey: .isMatchPaused) }
        try c.encodeIfPresent(rejoinToken, forKey: .rejoinToken)
        if isHostAway { try c.encode(isHostAway, forKey: .isHostAway) }
        try c.encodeIfPresent(standInID, forKey: .standInID)
    }

    /// The picks for `game`'s settings: the host's where valid, the defaults otherwise (every setting present).
    public func settings(for game: AnyGame) -> GameSettingValues {
        GameSetting.resolve(gameSettings[game.id] ?? [:], for: game.settings)
    }

    /// Players whose seat is being held while they reconnect, in seat order.
    public var awayPlayers: [PlayerInfo] {
        let away = Set(awayPlayerIDs)
        return players.filter { away.contains($0.id.rawValue) }
    }

    /// A computer player's strength, if known.
    public func botSkill(_ id: PlayerID) -> BotSkill? { botSkills[id.rawValue] }

    /// The player with this ID, if present.
    public func player(_ id: PlayerID) -> PlayerInfo? { players.first { $0.id == id } }

    /// The host's player info.
    public var host: PlayerInfo? { player(hostID) }

    /// Who hosts next if the host drops, if anyone can.
    public var standIn: PlayerInfo? { standInID.flatMap { player(PlayerID($0)) } }

    /// True when no more players may join.
    public var isFull: Bool { players.count >= maxPlayers }

    /// A palette index nobody uses yet: `preferred` if free, else the free colour easiest to tell apart from
    /// those taken (`PaletteVision.mostDistinctFreeIndex`), wrapping around if every colour is taken.
    public func freeColorIndex(preferred: Int?) -> Int {
        let used = Set(players.map(\.colorIndex))
        if let p = preferred, (0..<PlayerPalette.count).contains(p), !used.contains(p) { return p }
        if let free = PaletteVision.mostDistinctFreeIndex(taken: used) { return free }
        return players.count % PlayerPalette.count
    }
}
