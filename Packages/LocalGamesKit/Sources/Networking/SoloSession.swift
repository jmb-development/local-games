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

public extension HostSession {
    /// An offline session against computer players: `me` plus `opponents` bots at `skill`, on a private
    /// in-memory transport. No radio is used and the Local Network permission is never requested, so it works in
    /// airplane mode. Returns `nil` if `game` has no bots or `opponents` is outside its `BotSupport.opponents`.
    ///
    /// The game is preselected; call `startGame()`. `playAgain()` is a rematch against the same opponents.
    static func vsComputer(me: PlayerInfo, game: AnyGame, opponents: Int, skill: BotSkill,
                           sessionName: String? = nil) -> HostSession? {
        guard game.supportsBots, let support = game.info.botSupport, support.opponents.contains(opponents),
              opponents + 1 <= PlayerPalette.count else { return nil }
        let network = InMemoryNetwork()
        let transport = network.addPeer(named: "computer-\(me.id.rawValue)")
        let session = HostSession(transport: transport, me: me, sessionName: sessionName ?? "\(game.info.title) vs computer",
                                  games: [game], maxPlayers: opponents + 1, reconnectGrace: 0)
        session.isVsComputer = true
        for _ in 0..<opponents { session.addBot(skill: skill) }
        session.selectGame(game.id)
        return session
    }
}

public extension HostSession {
    /// A Learn session: `game` offline against `opponents` easy computer players, who hold still (`botsHeld`) until
    /// the lesson lets them play, with the match flagged as a lesson (`isLesson`). Like `vsComputer`, no radio.
    static func lesson(me: PlayerInfo, game: AnyGame, opponents: Int) -> HostSession? {
        guard let session = vsComputer(me: me, game: game, opponents: opponents, skill: .easy,
                                       sessionName: "Learn \(game.info.title)") else { return nil }
        session.isLesson = true
        session.botsHeld = game.info.tickRate != nil
        return session
    }
}
