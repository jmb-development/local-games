#if DEBUG
import Foundation
import GameCore
import Networking

/// DEBUG only: what `-LGDebugScreen <screen>` opens at launch, for looking at screens without tapping through to them.
/// `scripts/ci-screenshots.sh` takes CI's pictures this way; docs/SCREENSHOTS.md lists the screens. `HomeView` opens the
/// ones that are its own sheets; the ones here start a session, and work without the app too, so tests run them.
///
/// Every match here starts from the same seed and this phone's player is always the same, so two pictures of a screen
/// show the same track, cards and words. The computer players' names and faces still vary.
@MainActor
public enum DebugScreens {
    /// (With this one, this phone draws first in Sketch.)
    public static let seed: UInt64 = 2
    /// Friends who join a game that has no computer players.
    static let friendCount = 3

    /// The screen asked for on the command line.
    public nonisolated static let requested: String? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-LGDebugScreen"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }()

    /// The third part of `play:<game>:<variant>`: a moment in the middle of a match that game sets up
    /// by itself (`PartyBoard.Staging`).
    public nonisolated static let variant: String? = requested.flatMap { screen in
        let parts = screen.split(separator: ":")
        return parts.count > 2 ? String(parts[2]) : nil
    }

    /// This phone's player on every debug screen, instead of the one saved on the phone.
    static let profile: PlayerProfile = {
        var rng = GameRNG(seed: seed)
        return .makeDefault(using: &rng)
    }()

    /// Says the screen is open, in the file `KTG_DEBUG_READY` names: how many seconds a match that plays itself has been
    /// played for, 0 for any other screen. `scripts/ci-screenshots.sh` goes by it, because a slow simulator's match falls
    /// far behind the clock on the wall.
    static func markReady(seconds: Int = 0) {
        guard let path = ProcessInfo.processInfo.environment["KTG_DEBUG_READY"] else { return }
        try? Data("\(seconds)".utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    /// Made-up friends join over this instead of the radio, on the screens that need them.
    private static var room = InMemoryNetwork()
    private static var friends: [ClientSession] = []
    private static var pilots: [DebugPilot] = []

    /// How the app hosts when a screen with friends is asked for; `nil` (the real radio) otherwise.
    static func hostTransport(for screen: String?) -> AppModel.HostTransportFactory? {
        guard let kind = screen?.split(separator: ":").first, ["friends", "watch", "over"].contains(kind) else { return nil }
        return { name, _ in room.addPeer(named: name) }
    }

    /// Opens `screen` when it is one that starts a session. False: it isn't one, or the game can't be opened that way.
    /// Calls `ready` once it is open, which for results is when the match ends.
    ///
    /// - `lobby`, `lobby:<game>`: hosting, alone
    /// - `friends:<game>`: the lobby with three friends in it
    /// - `play:<game>`: a match against the computer, waiting for you (`play:<game>:<variant>`: see `variant`)
    /// - `watch:<game>`: a match that plays itself, this phone's seat included
    /// - `over:<game>`: the results of a finished match
    public static func open(_ screen: String, in model: AppModel, ready: @escaping @MainActor () -> Void = {}) -> Bool {
        let parts = screen.split(separator: ":").map(String.init)
        let game = parts.count > 1 ? model.games.first { $0.id == parts[1] } : nil
        if parts.count > 1 && game == nil { return false }
        switch (parts.first, game) {
        case ("lobby", _):
            model.host(sessionName: "", gameID: game?.id)
        case let ("friends", game?):
            guard hostWithFriends(game, in: model) != nil else { return false }
        case let ("play", game?):
            guard model.playVsComputer(game, difficulty: .medium, seed: seed) != nil else { return false }
        case let ("watch", game?):
            guard let host = startMatch(game, in: model) else { return false }
            pilots = ([host] + friends as [any PlaySession]).compactMap { $0.phase.runtime.flatMap(DebugPilot.init) }
            guard let mine = pilots.first else { return false }
            mine.onSecond = { markReady(seconds: $0) }
        case let ("over", game?):
            guard let host = startMatch(game, in: model),
                  let runtime = host.phase.runtime as? any DebugPilotable else { return false }
            Task {
                // The match is seen starting first, as it is in a real one.
                try? await Task.sleep(for: .seconds(2))
                host.debugFinish(with: runtime.debugPlayedOutResult(seed: seed))
                ready()
            }
            return true
        default:
            return false
        }
        ready()
        return true
    }

    private static func startMatch(_ game: AnyGame, in model: AppModel) -> HostSession? {
        if game.supportsBots { return model.playVsComputer(game, difficulty: .medium, seed: seed) }
        guard let host = hostWithFriends(game, in: model), host.startGame(seed: seed) else { return nil }
        return host
    }

    private static func hostWithFriends(_ game: AnyGame, in model: AppModel) -> HostSession? {
        let host = model.host(sessionName: "", gameID: game.id)
        friends = [PlayerInfo].sample(friendCount).map { friend in
            ClientSession(transport: room.addPeer(named: "friend-\(friend.name)"), me: friend, games: model.games)
        }
        return host.lobby.players.count == friendCount + 1 ? host : nil
    }

    /// Lets go of the matches and friends (tests; the app only ever opens one screen).
    static func reset() {
        pilots.forEach { $0.stop() }
        friends.forEach { $0.leave() }
        pilots = []
        friends = []
        room = InMemoryNetwork()
    }
}
#endif
