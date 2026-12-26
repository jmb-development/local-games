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

    /// The file `markReady` writes and the moments a match that plays itself stops at, from the environment
    /// `scripts/ci-screenshots.sh` launches the app with.
    static var readyFile = ProcessInfo.processInfo.environment["KTG_DEBUG_READY"]
    static var holds = Set((ProcessInfo.processInfo.environment["KTG_DEBUG_HOLD"] ?? "")
        .split(separator: " ").compactMap { Int($0) })

    /// Says the screen is open, in `readyFile`: how many seconds a match that plays itself has been
    /// played for, 0 for any other screen. `scripts/ci-screenshots.sh` goes by it, because a slow simulator's match falls
    /// far behind the clock on the wall.
    static func markReady(seconds: Int = 0) {
        guard let readyFile else { return }
        try? Data("\(seconds)".utf8).write(to: URL(fileURLWithPath: readyFile), options: .atomic)
    }

    /// A game says its 3D scene is on screen. In the middle of a match (`variant`) that is when the screen counts as open:
    /// a slow simulator takes many seconds to build one.
    public static func stageIsUp() {
        if variant != nil { markReady() }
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
            mine.onSecond = { second in
                if holds.contains(second) { hold(host, at: second) }
                markReady(seconds: second)
            }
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

    /// Stops the match where it is, as the host's phone going to sleep would, until its picture is taken: until there is a
    /// file named like `readyFile` with the second after it. Taking one can take a slow simulator half a minute.
    private static func hold(_ host: HostSession, at second: Int) {
        guard let readyFile else { return }
        host.enterBackground()
        pilots.forEach { $0.isHeld = true }
        Task {
            while !FileManager.default.fileExists(atPath: "\(readyFile).\(second)") {
                try? await Task.sleep(for: .milliseconds(200))
            }
            pilots.forEach { $0.isHeld = false }
            host.returnToForeground()
        }
    }

    private static func startMatch(_ game: AnyGame, in model: AppModel) -> HostSession? {
        if game.supportsBots { return model.playVsComputer(game, difficulty: .medium, seed: seed) }
        guard let host = hostWithFriends(game, in: model), host.startGame(seed: seed) else { return nil }
        return host
    }

    private static func hostWithFriends(_ game: AnyGame, in model: AppModel) -> HostSession? {
        let host = model.host(sessionName: "", gameID: game.id)
        friends = [PlayerInfo].sample(friendCount).map { friend in
            // They wait out a `hold`, however slow the picture.
            ClientSession(transport: room.addPeer(named: "friend-\(friend.name)"), me: friend, games: model.games,
                          reconnectGrace: 3600)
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
