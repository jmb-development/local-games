import Foundation
import GameCore
import Observation

/// The hosting phone: owns the lobby and the authoritative game state, and is also a player.
///
/// The host's own player drives a normal `ClientGameRuntime` through an in-process loopback, so game UI is
/// identical on every phone. Every input (transport events, local actions, ticks, UI calls) runs through a
/// serial pump, so synchronous transports and re-entrant callbacks are safe.
///
/// A player whose link drops mid-match is not dropped from it at once: their seat is held for
/// `reconnectGrace` (`awayPlayers`) and a `hello` with the same `PlayerID` puts them straight back into the
/// running match. Only when the grace runs out does the game see `.playerLeft`. A client that leaves on
/// purpose says `goodbye` and is removed at once.
///
/// While a seat is held, a real-time game (`GameInfo.tickRate`) is paused: no ticks, and every input is ignored
/// (inputs are steering and taps that would be stale by the time play resumes), with `LobbyState.isMatchPaused`
/// telling every phone to show "Waiting for Ben…". A turn-based game goes on, and simply waits if it is the missing
/// player's turn. `continueWithoutAwayPlayers()` (the host's "Keep playing without them") gives the held seats up
/// early. Either way the game hears `.playerLeft` only when a seat is given up, never about the drop itself.
///
/// A phone whose app was closed and opened again comes back on a new radio identity with the same `PlayerID` and
/// takes its held seat back the same way. If the old link still looks connected (the radio hasn't noticed the old
/// app is gone), the host pings it: an answer within `staleLinkTimeout` means two phones really share a player
/// (the newcomer is refused); silence means the old link is dead and the newcomer gets the seat.
///
/// When the host's own app goes to the background (`enterBackground()`), iOS suspends it and every phone drops off
/// the radio. The match's clocks stop and no seat runs out while the host is away; `returnToForeground()` starts
/// advertising again, gives every held seat a fresh `reconnectGrace`, and restarts the clocks without a catch-up
/// tick, so the time away counts as paused.
///
/// Computer players (`addBot`) are lobby players with no phone (`PlayerInfo.isBot`). They count toward
/// min/max players, play through the same validated action path as everyone else, never go away or time out,
/// and stay in the lobby between matches until the host removes them. A human who joins a full lobby takes a
/// bot's seat. `vsComputer(...)` builds a whole offline session against bots.
///
///     let host = HostSession(transport: transport, me: me, sessionName: "Ava's table", games: GameCatalog.all)
///     host.selectGame("tic-tac-toe")
///     if host.canStart { host.startGame() }
@MainActor
@Observable
public final class HostSession: PlaySession {
    /// The host's player.
    public private(set) var me: PlayerInfo
    /// Always true.
    public var isHost: Bool { true }
    /// Games this host can run.
    public let games: [AnyGame]
    /// The lobby, broadcast to clients on every change.
    public internal(set) var lobby: LobbyState
    /// Current phase.
    public internal(set) var phase: SessionPhase = .lobby
    /// Set if the session failed. `nil` after a normal `leave()`.
    public internal(set) var connectionError: String?
    /// Last measured round-trip time per player (seconds), from `pingAll()`.
    public internal(set) var roundTripTimes: [PlayerID: TimeInterval] = [:]
    /// Players whose link dropped mid-match and whose seat is being held for them to reconnect.
    /// Mirrored into `lobby.awayPlayerIDs` so every phone can show who the table is waiting for.
    public internal(set) var awayPlayers: Set<PlayerID> = [] {
        didSet { lobby.awayPlayerIDs = awayPlayers.map(\.rawValue).sorted() }
    }
    /// How long a dropped player's seat is held in a running match (0 = drop them at once).
    @ObservationIgnored public var reconnectGrace: TimeInterval
    /// True between `enterBackground()` and `returnToForeground()`: the host's app is (about to be) suspended.
    public private(set) var isInBackground = false
    /// Times seat holds (`reconnectGrace`). Tests swap in a `ManualBotClock` to skip ahead.
    @ObservationIgnored public var clock: any SessionClock = LiveBotClock()
    /// Toasts to show on the host's screen.
    public var toasts: [Toast] { feedback.toasts }
    /// Latest haptic for the host's own device.
    public var lastHaptic: HapticEvent? { feedback.lastHaptic }
    /// Called for every effect surfaced on the host's own device.
    @ObservationIgnored public var onEffect: ((GameEffect) -> Void)?
    /// The transport this session runs on.
    @ObservationIgnored public let transport: any Transport

    var feedback = FeedbackState()
    @ObservationIgnored let pump = SerialPump()
    @ObservationIgnored var playerOfPeer: [PeerID: PlayerID] = [:]
    @ObservationIgnored var peerOfPlayer: [PlayerID: PeerID] = [:]
    @ObservationIgnored var kickedPeers: Set<PeerID> = []
    @ObservationIgnored var lastActionSeq: [PeerID: Int] = [:]
    @ObservationIgnored var pingsSent: [UInt64: ContinuousClock.Instant] = [:]
    @ObservationIgnored var nextPingNonce: UInt64 = 1
    @ObservationIgnored var match: HostMatch?
    @ObservationIgnored var viewSeq = 0
    @ObservationIgnored var hasLeft = false
    @ObservationIgnored var awayTimers: [PlayerID: BotTimer] = [:]
    /// A hello from a player whose old link still looks connected, waiting to learn whether that link is dead.
    struct LinkProbe {
        let nonce: UInt64
        let old: PeerID
        let newcomer: PeerID
        let info: PlayerInfo
        let games: [String: Int]
        let timer: BotTimer
    }
    @ObservationIgnored var linkProbes: [PlayerID: LinkProbe] = [:]
    /// When each peer was last heard from (`clock.now`), for `wantsDiscoverable`'s quiet-link check.
    @ObservationIgnored var lastHeard: [PeerID: TimeInterval] = [:]
    /// Pings every player while a match runs with nobody missing (`livenessPingInterval`), so a link that died
    /// without the radio noticing still turns advertising back on.
    @ObservationIgnored var livenessTimer: BotTimer?
    /// Since when players have been pinged without a pause.
    @ObservationIgnored var pingingSince: TimeInterval?
    /// True while the transport is asked to advertise this game (`setDiscoverable`); see `wantsDiscoverable`.
    public internal(set) var isDiscoverable = true
    /// After the host's app comes back to the foreground it advertises until this time (`clock.now`) at least.
    @ObservationIgnored var advertiseAfterReturnUntil: TimeInterval?

    /// How long an old link that still looks connected gets to answer a ping before a newcomer with the same
    /// `PlayerID` (the same phone, relaunched) takes its place.
    nonisolated public static let staleLinkTimeout: TimeInterval = 3
    /// Strength of each computer player in the lobby. Mirrored into `lobby.botSkills` so every phone can show it.
    public internal(set) var botSkills: [PlayerID: BotSkill] = [:] {
        didSet {
            lobby.botSkills = Dictionary(uniqueKeysWithValues: botSkills.map { ($0.key.rawValue, $0.value) })
        }
    }
    /// True for a session made by `vsComputer`: offline, the human against bots.
    public internal(set) var isVsComputer = false
    /// A Learn session (`lesson(...)`): the next match starts with the Learn flag in its settings
    /// (`GameSetting.isLesson`). Turned off once the lesson is over, so a rematch is an ordinary game.
    public var isLesson = false
    /// While true, real-time computer players don't act (a Learn session holds them back until the step that
    /// needs them). Turn-based computer players always take their turns.
    public var botsHeld = false
    /// People whose habits computer players learn (games whose bots learn, `HabitLearningGame`), in every match
    /// with at least one computer player. Usually just this phone's player. See `learnedHabits(for:)`.
    @ObservationIgnored public var learnsHabitsOf: Set<PlayerID> = []
    /// What was learned before about a person in a game (`gameID`), handed to the bots when a match starts.
    @ObservationIgnored public var knownHabits: ((_ gameID: String, _ player: PlayerID) -> LearnedHabits?)?
    /// Makes the clock bots think on, once per match. Tests swap in a `ManualBotClock` to skip think delays.
    @ObservationIgnored public var makeBotClock: @MainActor () -> any BotClock = { LiveBotClock() }
    /// Called on the main actor whenever a match finishes with a result (before the game-over phase is
    /// observed by the UI), e.g. to record a vs-computer result.
    @ObservationIgnored public var onMatchFinished: ((AnyGame, GameResult) -> Void)?
    /// This phone hosted, another phone hosts the same game now, and this one should join it (`HostTakeover`). The
    /// session has ended and left its transport running. Without this set, the session never gives way.
    @ObservationIgnored public var onYield: ((FollowedGame) -> Void)?
    /// `HostClaim.term` and `isFirm` of this host.
    @ObservationIgnored let term: Int
    @ObservationIgnored var isFirm = false
    /// The highest `HostClaim.term` given to a stand-in so far.
    @ObservationIgnored var lastStandInTerm: Int
    /// The stand-in hasn't heard about the latest change yet; see `noteMatchChanged()`.
    @ObservationIgnored var snapshotDue = false
    @ObservationIgnored var snapshotTimer: BotTimer?
    @ObservationIgnored var lastSnapshotAt: TimeInterval?
    /// Runs while this host watches for another one of the same game (`claimLoosely`).
    @ObservationIgnored var rivalTimer: BotTimer?
    /// A friend's phone dropped: until this time (`clock`) the watch goes on even with other friends here.
    @ObservationIgnored var watchesForRivalsUntil: TimeInterval = 0
    /// The same for a host with nobody there.
    @ObservationIgnored var lonelyWatchUntil: TimeInterval = 0
    /// Claims this phone gave way to but couldn't reach, and how often: ignored for a while (`ghostTime(tries:)`)
    /// from when it took over again.
    @ObservationIgnored var ghosts: [HostClaim: Int] = [:]
    @ObservationIgnored private(set) var startedAt: TimeInterval = 0
    @ObservationIgnored var botNameRNG = GameRNG(seed: UInt64.random(in: .min ... .max))

    /// Default `reconnectGrace`: a minute and a half, long enough to unlock a phone, answer a message, walk back
    /// into range or reopen the app after it was closed (the same as `ClientSession.defaultReconnectGrace`).
    nonisolated public static let defaultReconnectGrace: TimeInterval = 90

    /// Creates the session, takes over `transport.onEvent` and starts the transport.
    /// - Parameters:
    ///   - maxPlayers: session cap including the host (defaults to the palette size, 8). Clamped to
    ///     `1...PlayerPalette.count` so every player keeps a distinct colour (MultipeerConnectivity also caps a
    ///     session at 8 devices).
    ///   - reconnectGrace: how long a dropped player's seat is held mid-match; see `awayPlayers`.
    ///   - rejoinToken: this game's rejoin token (`LobbyState.rejoinToken`), the same one the radio advertises;
    ///     `nil` when nothing advertises it (FaceTime, tests).
    public init(transport: any Transport, me: PlayerInfo, sessionName: String, games: [AnyGame],
                maxPlayers: Int = PlayerPalette.count, reconnectGrace: TimeInterval = HostSession.defaultReconnectGrace,
                rejoinToken: String? = nil) {
        self.reconnectGrace = reconnectGrace
        var host = me
        if !(0..<PlayerPalette.count).contains(host.colorIndex) { host.colorIndex = 0 }
        self.me = host
        self.games = games
        self.transport = transport
        self.lobby = LobbyState(sessionName: sessionName, hostID: host.id, players: [host],
                                selectedGameID: games.count == 1 ? games[0].id : nil,
                                maxPlayers: min(max(1, maxPlayers), PlayerPalette.count),
                                gameVersions: [host.id.rawValue: GameVersions.of(games)],
                                rejoinToken: rejoinToken)
        term = 0
        lastStandInTerm = 0
        connect()
    }

    /// Goes on hosting `game`, which another phone hosted until it dropped or left (`HostTakeover`). Everyone else's
    /// seat, the old host's included, is held for `reconnectGrace` while their phones find this one; until they do, a
    /// real-time match is paused. Set the transport's rejoin token to the lobby's before this.
    public init(takingOver game: TakenOverGame, transport: any Transport, me: PlayerInfo, games: [AnyGame],
                reconnectGrace: TimeInterval = HostSession.defaultReconnectGrace,
                clock: (any SessionClock)? = nil) {
        self.reconnectGrace = reconnectGrace
        if let clock {   // tests: for the computer players too, who sit down right here
            self.clock = clock
            makeBotClock = { clock }
        }
        self.me = game.lobby.player(me.id) ?? me
        self.games = games
        self.transport = transport
        let oldHost = game.lobby.hostID
        var lobby = game.lobby
        lobby.hostID = me.id
        lobby.standInID = nil
        lobby.isHostAway = false
        lobby.isMatchPaused = false
        lobby.gameVersions[me.id.rawValue] = GameVersions.of(games)
        self.lobby = lobby
        term = game.snapshot.term
        lastStandInTerm = game.snapshot.term
        ghosts = game.unreachable
        startedAt = self.clock.now
        pickUp(game, oldHost: oldHost)
        connect()
        claimLoosely()
    }

    private func connect() {
        transport.claim = claim
        transport.onRival = { [weak self] rival in self?.rivalFound(rival) }
        transport.onEvent = { [weak self] event in self?.handle(event) }
        transport.start()
    }

    /// A fresh rejoin token for a hosted game: 16 random bytes as 32 hex digits. Says nothing about who hosts.
    nonisolated public static func makeRejoinToken() -> String {
        var rng = SystemRandomNumberGenerator()
        return (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &rng)) }.joined()
    }

    // MARK: - Lobby controls

    /// Why `startGame()` would fail right now, phrased for the UI; `nil` when the game can start.
    public var startBlockedReason: String? { blockedReason(for: selectedGame) }

    /// Why `game` could not start right now with the current lobby; `nil` when it can.
    func blockedReason(for game: AnyGame?) -> String? {
        if hasLeft { return "This game has ended. Go back home to start a new one." }
        switch phase {
        case .lobby, .gameOver: break
        default: return "A game is already going. Wait for it to finish."
        }
        guard let game else { return "Choose a game to start" }
        // Players still away from the last match are dropped when the next one starts, so they don't count.
        let n = lobby.players.count - awayPlayers.count, info = game.info
        if n < info.minPlayers {
            let missing = info.minPlayers - n
            let waiting = "Waiting for \(missing) more player\(missing == 1 ? "" : "s")."
            return game.supportsBots ? waiting + " Friends can join, or add a computer player." : waiting + " Friends can join."
        }
        if n > info.maxPlayers {
            let limit = info.maxPlayers == 1 ? "1 player" : "up to \(info.maxPlayers) players"
            return "\(info.title) is for \(limit). Remove someone or pick another game."
        }
        if !game.supportsBots, lobby.players.contains(where: \.isBot) {
            return "\(info.title) needs real people. Remove the computer players to start."
        }
        if let gap = lobby.versionGap(for: game.id) {
            return gap.message(gameTitle: info.title, viewer: me.id)
        }
        return nil
    }

    /// True when `startGame()` would succeed.
    public var canStart: Bool { startBlockedReason == nil }

    /// Picks the game to play (by `GameInfo.id`; `nil` clears). Ignored for unknown ids or while playing.
    public func selectGame(_ id: String?) {
        guard !hasLeft, phase.kind != .playing, id == nil || games.contains(where: { $0.id == id }) else { return }
        pump.perform { [weak self] in
            guard let self, self.lobby.selectedGameID != id else { return }
            self.lobby.selectedGameID = id
            self.publishLobby()
        }
    }

    /// Picks `value` for the selected game's setting `settingID` (`GameSetting`, e.g. Spoon Ball's difficulty),
    /// shared with everyone through the lobby and used from the next match. Ignored while playing, with no game
    /// selected, or for a setting or choice the game doesn't have.
    public func setGameSetting(_ settingID: String, to value: String) {
        guard !hasLeft, phase.kind != .playing, let game = selectedGame,
              let setting = game.settings.first(where: { $0.id == settingID }), setting.choice(value) != nil else { return }
        let gameID = game.id
        pump.perform { [weak self] in
            guard let self, self.lobby.selectedGameID == gameID,
                  self.lobby.gameSettings[gameID]?[settingID] != value else { return }
            self.lobby.gameSettings[gameID, default: [:]][settingID] = value
            self.publishLobby()
        }
    }

    /// Starts the selected game with everyone in the lobby. Returns false (and does nothing) if
    /// `startBlockedReason` is non-nil. `seed` is random unless given (tests).
    @discardableResult
    public func startGame(seed: UInt64? = nil) -> Bool {
        guard startBlockedReason == nil, let game = selectedGame else { return false }
        let s = seed ?? UInt64.random(in: .min ... .max)
        pump.perform { [weak self] in self?.beginMatch(game: game, seed: s) }
        return true
    }

    /// From the game-over screen: the same game again with a new seed and the current lobby (which may have
    /// gained or lost players). Returns false, changing nothing, if that game can't start with them.
    @discardableResult
    public func playAgain(seed: UInt64? = nil) -> Bool {
        guard case let .gameOver(game, _) = phase, blockedReason(for: game) == nil else { return false }
        let s = seed ?? UInt64.random(in: .min ... .max)
        pump.perform { [weak self] in self?.beginMatch(game: game, seed: s) }
        return true
    }

    /// Ends any match and sends everyone back to the lobby.
    public func returnToLobby() {
        guard !hasLeft else { return }
        pump.perform { [weak self] in
            guard let self else { return }
            self.endMatch()
            self.send(.returnToLobby, to: self.playerPeers)
            self.lobby.isGameInProgress = false
            self.publishLobby()
            self.phase = .lobby
            self.noteMatchChanged(beganOrEnded: true)
        }
    }

    // MARK: - Computer players

    /// Computer players in the lobby, in seat order.
    public var bots: [PlayerInfo] { lobby.players.filter(\.isBot) }

    /// Humans in the lobby (the host included).
    public var humanCount: Int { lobby.players.count - bots.count }

    /// True when another computer player fits: the session is live and the lobby has a free seat.
    public var canAddBot: Bool { !hasLeft && !lobby.isFull }

    /// Seats a computer player (friendly name, avatar, free colour) and returns it; `nil` when the lobby is full
    /// or the session ended. Allowed any time; during a match the bot waits for the next one, like a late joiner.
    @discardableResult
    public func addBot(skill: BotSkill = .medium) -> PlayerInfo? {
        guard canAddBot else { return nil }
        var bot = BotRoster.makePlayer(avoiding: lobby.players, using: &botNameRNG)
        bot.colorIndex = lobby.freeColorIndex(preferred: nil)
        var added = false
        pump.perform { [weak self] in
            guard let self, !self.hasLeft, !self.lobby.isFull else { return }
            self.lobby.players.append(bot)
            self.botSkills[bot.id] = skill
            self.publishLobby()
            added = true
        }
        return added ? bot : nil
    }

    /// Removes a computer player (mid-match the game sees `.playerLeft`). Ignores non-bots.
    public func removeBot(_ id: PlayerID) {
        guard !hasLeft else { return }
        pump.perform { [weak self] in
            guard let self, self.lobby.player(id)?.isBot == true else { return }
            self.removePlayer(id, toast: nil)
        }
    }

    /// Changes a computer player's strength. A bot already playing keeps its strength until the next match.
    public func setBotSkill(_ id: PlayerID, _ skill: BotSkill) {
        guard lobby.player(id)?.isBot == true, botSkills[id] != skill else { return }
        botSkills[id] = skill
        if !hasLeft { pump.perform { [weak self] in self?.publishLobby() } }
    }

    /// Changes every computer player's strength (next match).
    public func setAllBotSkills(_ skill: BotSkill) {
        for bot in bots { botSkills[bot.id] = skill }
        if !hasLeft { pump.perform { [weak self] in self?.publishLobby() } }
    }

    /// Gives a bot's seat to a human: removes the last computer player who is not in a running match. Returns
    /// false if there is none.
    func makeRoomForHuman() -> Bool {
        let busy = match.map { $0.isFinished ? [] : $0.active } ?? []
        guard let bot = lobby.players.last(where: { $0.isBot && !busy.contains($0.id) }) else { return false }
        removePlayer(bot.id, toast: "\(bot.name) gave their seat to a friend", symbol: ToastSymbol.left)
        return true
    }

    /// Removes a player from the session. They are told why and cannot rejoin this session from the same peer.
    /// Computer players are simply removed.
    public func kick(_ playerID: PlayerID) {
        guard !hasLeft, playerID != me.id else { return }
        pump.perform { [weak self] in
            guard let self else { return }
            if self.lobby.player(playerID)?.isBot == true {
                self.removePlayer(playerID, toast: nil)
                return
            }
            if self.endAway(playerID) {   // nobody to tell: just give the seat up
                let name = self.lobby.player(playerID)?.name ?? playerID.rawValue
                self.removePlayer(playerID, toast: "\(name) was removed", symbol: ToastSymbol.left)
                return
            }
            guard let peer = self.peerOfPlayer[playerID] else { return }
            self.send(.kicked(reason: ClientSession.EndReason.removed.message), to: [peer])
            self.kickedPeers.insert(peer)
            self.forget(peer: peer)
            let name = self.lobby.player(playerID)?.name ?? playerID.rawValue
            self.removePlayer(playerID, toast: "\(name) was removed", symbol: ToastSymbol.left)
        }
    }

    /// Ends the session for everyone and stops the transport. The UI can go home at once; the radio stays up a
    /// moment longer (`stopAfterFlushing`) so friends see that the host ended the game, not "Lost connection".
    public func leave() {
        guard !hasLeft else { return }
        for probe in linkProbes.values { probe.timer.cancel() }
        linkProbes = [:]
        livenessTimer?.cancel()
        livenessTimer = nil
        snapshotTimer?.cancel()
        snapshotTimer = nil
        rivalTimer?.cancel()
        rivalTimer = nil
        send(.kicked(reason: ClientSession.EndReason.hostEnded.message), to: playerPeers)
        for pid in awayPlayers { endAway(pid) }
        endMatch()
        hasLeft = true
        transport.onEvent = nil
        transport.onRival = nil
        transport.stopAfterFlushing()
        phase = .disconnected
    }

    /// Removes a toast.
    public func dismissToast(_ id: Toast.ID) { feedback.dismiss(id) }

    /// "Keep playing without them": gives up every held seat now instead of waiting for `reconnectGrace`. The game
    /// hears `.playerLeft` for each, as it would when the hold runs out, and a paused real-time game resumes. When
    /// that leaves fewer players than the game needs (`continueWithoutAwayOutcome.endsGame`, which the app shows as
    /// "End the game" with a confirmation), the match ends with the players still in it winning.
    public func continueWithoutAwayPlayers() {
        guard !hasLeft else { return }
        pump.perform { [weak self] in
            guard let self, !self.hasLeft else { return }
            self.finishBeforeContinuingIfTooFew()   // first, so the game's own ending can't contradict it
            for pid in self.awayPlayers.sorted(by: { $0.rawValue < $1.rawValue }) { self.awayExpired(pid) }
        }
    }

    // MARK: - App lifecycle

    /// The host's app is going to the background (call on `scenePhase == .background`). iOS suspends it soon and
    /// the radio drops every phone. Stops the match's clocks (ticks and timers) and every seat-hold countdown, so
    /// nothing runs out and no game hears a huge `elapsed` while the host is away, and tells every phone a
    /// real-time match is paused (`LobbyState.isMatchPaused`) before the radio goes, so none keeps playing and
    /// sending inputs to a host that has stopped. Stops advertising while the app can still say so
    /// (`wantsDiscoverable`), so no game is left showing on other phones after iOS ends this app.
    public func enterBackground() {
        guard !hasLeft else { return }
        pump.perform { [weak self] in
            guard let self, !self.hasLeft, !self.isInBackground else { return }
            self.isInBackground = true
            for timer in self.awayTimers.values { timer.cancel() }
            self.awayTimers = [:]
            self.publishLobby()   // syncs the pause and the clocks, then tells every phone
            self.sendSnapshot()   // the clocks have stopped, so this is exactly where the game is
        }
    }

    /// The host's app is back (call on `scenePhase == .active`). Advertises again, so phones that lost the host can
    /// find it, gives every held seat a fresh `reconnectGrace` (they could not come back while the host was away),
    /// and restarts the match's clocks with the time away counted as paused.
    public func returnToForeground() {
        guard !hasLeft else { return }
        pump.perform { [weak self] in
            guard let self, !self.hasLeft, self.isInBackground else { return }
            self.isInBackground = false
            self.claimLoosely()   // someone may have taken over meanwhile
            self.markAllHeard()   // the time away doesn't count as a quiet link
            // Advertise for a while whatever the radio says: links that died while this app was suspended may still
            // look connected, and those phones are looking for this one now (`wantsDiscoverable`).
            // Until the first ping round after `quietPeerTimeout`, which is when a silent link is first counted missing.
            self.advertiseAfterReturnUntil = self.clock.now + Self.quietPeerTimeout + Self.livenessPingInterval
            self.transport.restartDiscovery()
            for pid in self.awayPlayers.sorted(by: { $0.rawValue < $1.rawValue }) { self.armAwayTimer(pid) }
            self.publishLobby()   // phones still linked play on; the rest hear it in their welcome
        }
    }

    /// Sends a ping to every player; answers land in `roundTripTimes`.
    public func pingAll() {
        guard !hasLeft else { return }
        let nonce = nextPingNonce
        nextPingNonce += 1
        pingsSent[nonce] = ContinuousClock.now
        if pingsSent.count > 16, let oldest = pingsSent.keys.min() { pingsSent[oldest] = nil }
        send(.ping(nonce), to: playerPeers)
    }

    /// Lets queued main-actor work (delayed deliveries, timers that already fired) run. With the default
    /// synchronous `InMemoryNetwork` everything is already done when a call returns; this is for the rest.
    public func settle() async {
        for _ in 0..<20 { await Task.yield() }
    }

    // MARK: - Transport input

    func handle(_ event: TransportEvent) {
        guard !hasLeft else { return }
        pump.perform { [weak self] in
            guard let self, !self.hasLeft else { return }
            let isLinkChange: Bool = if case .message = event { false } else { true }
            defer { if isLinkChange { self.updateDiscoverability() } }
            switch event {
            case let .peerConnected(peer):
                NetworkLog.log("host: \(peer) connected; waiting for hello")
                self.lastHeard[peer] = self.clock.now
            case let .peerDisconnected(peer):
                self.lastActionSeq[peer] = nil
                self.lastHeard[peer] = nil
                for (pid, probe) in self.linkProbes where probe.newcomer == peer {
                    probe.timer.cancel()
                    self.linkProbes[pid] = nil
                }
                guard let pid = self.playerOfPeer[peer] else { return }
                self.forget(peer: peer)
                if self.isFirm, self.playerOfPeer.isEmpty {
                    self.claimLoosely()   // maybe it's this phone that dropped
                } else {
                    self.watchAfterDrop()
                }
                let probe = self.linkProbes.removeValue(forKey: pid)
                probe?.timer.cancel()
                if self.holdSeat(pid) {
                    // The old link of a relaunched phone just dropped: the newcomer can have the seat now.
                    if let probe { self.admit(probe.info, games: probe.games, from: probe.newcomer) }
                    return
                }
                let name = self.lobby.player(pid)?.name ?? pid.rawValue
                self.removePlayer(pid, toast: probe == nil ? "\(name) left" : nil, symbol: ToastSymbol.left)
                if let probe { self.admit(probe.info, games: probe.games, from: probe.newcomer) }
            case let .message(data, from: peer):
                self.receive(data, from: peer)
                // Only a quiet link coming back can change the wish here; skip the check on every input otherwise.
                if self.isDiscoverable { self.updateDiscoverability() }
            }
        }
    }

    private func receive(_ data: Data, from peer: PeerID) {
        guard !kickedPeers.contains(peer) else { return }
        lastHeard[peer] = clock.now
        if playerOfPeer[peer] != nil { noteFriendHeard() }
        let message: WireMessage
        do {
            message = try WireCodec.decode(data)
        } catch WireError.versionMismatch(let remote) {
            NetworkLog.log("host: \(peer) speaks protocol v\(remote)")
            send(.kicked(reason: ClientSession.EndReason.versionMismatch.message), to: [peer])
            return
        } catch {
            NetworkLog.log("host: undecodable message from \(peer): \(error)")
            return
        }
        switch message {
        case let .hello(info, games): admit(info, games: games, from: peer)
        case let .action(data, seq): receiveAction(data, seq: seq, from: peer)
        case let .ping(nonce): send(.pong(nonce), to: [peer])
        case let .pong(nonce):
            if let (pid, probe) = linkProbes.first(where: { $0.value.nonce == nonce && $0.value.old == peer }) {
                // The old link answered: two phones really share this player. Refuse the newcomer.
                probe.timer.cancel()
                linkProbes[pid] = nil
                send(.kicked(reason: ClientSession.EndReason.alreadyJoinedMessage), to: [probe.newcomer])
                updateDiscoverability()
                return
            }
            guard let sent = pingsSent[nonce], let pid = playerOfPeer[peer] else { return }
            roundTripTimes[pid] = (ContinuousClock.now - sent).timeInterval
        case .goodbye:
            guard let pid = playerOfPeer[peer] else { return }
            forget(peer: peer)
            let name = lobby.player(pid)?.name ?? pid.rawValue
            removePlayer(pid, toast: "\(name) left", symbol: ToastSymbol.left)
        default:
            NetworkLog.log("host: ignoring \(message.kind) from \(peer)")
        }
    }

    /// `games` is the joiner's game wire versions (`GameVersions.of`), recorded in the lobby once they are let in.
    private func admit(_ requested: PlayerInfo, games: [String: Int], from peer: PeerID) {
        var info = requested
        info.name = String(info.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24))
        if info.name.isEmpty { info.name = "Player" }
        info.avatar = PlayerAvatar.sanitized(info.avatar)
        info.isBot = false   // only the host seats computer players

        if let existing = playerOfPeer[peer] {
            // Re-hello from a known peer: refresh name/avatar/look, keep identity and colour.
            if let i = lobby.players.firstIndex(where: { $0.id == existing }) {
                lobby.players[i].name = info.name
                lobby.players[i].avatar = info.avatar
                lobby.players[i].look = info.look
            }
            // A re-hello that lists no games (only a hand-made one could) keeps what the phone said before.
            if !games.isEmpty { lobby.gameVersions[existing.rawValue] = games }
            if existing.rawValue == lobby.standInID { snapshotDue = true }   // it may have missed the last ones
            send(.welcome(lobby), to: [peer])
            publishLobby(except: peer)
            return
        }
        if info.id == me.id || lobby.player(info.id)?.isBot == true {
            send(.kicked(reason: ClientSession.EndReason.alreadyJoinedMessage), to: [peer])
            return
        }
        if awayPlayers.contains(info.id) {
            lobby.gameVersions[info.id.rawValue] = games
            rejoin(info, from: peer)
            return
        }
        if let old = peerOfPlayer[info.id] {
            if transport.connectedPeers.contains(old) {
                probeOldLink(old, of: info, games: games, newcomer: peer)
                return
            }
            // The old connection is dead but its disconnect hasn't arrived yet: treat it as gone. Mid-match that
            // is a reconnect, so they keep their seat.
            forget(peer: old)
            if reconnectGrace > 0, let m = match, !m.isFinished, m.active.contains(info.id) {
                lobby.gameVersions[info.id.rawValue] = games
                rejoin(info, from: peer)
                return
            }
            removePlayer(info.id, toast: nil)
        }
        guard !lobby.isFull || makeRoomForHuman() else {
            send(.kicked(reason: ClientSession.EndReason.full.message), to: [peer])
            return
        }
        info.colorIndex = lobby.freeColorIndex(preferred: info.colorIndex)
        lobby.players.append(info)
        lobby.gameVersions[info.id.rawValue] = games
        playerOfPeer[peer] = info.id
        peerOfPlayer[info.id] = peer
        lastActionSeq[peer] = nil
        noteFriendHeard()
        // A phone whose seat was already given up may still show the old match: put it in the lobby with everyone
        // else (a brand-new joiner ignores this, as it comes before the welcome).
        resync(info.id, peer: peer)
        chooseStandIn()
        send(.welcome(lobby), to: [peer])
        publishLobby(except: peer)
    }

    // MARK: - A relaunched phone whose old link looks alive

    /// Pings `old` (the link `info.id` is bound to) and holds the newcomer's hello until it answers (refuse the
    /// newcomer) or `staleLinkTimeout` passes (the old link is dead: the newcomer takes over).
    private func probeOldLink(_ old: PeerID, of info: PlayerInfo, games: [String: Int], newcomer: PeerID) {
        if linkProbes[info.id]?.newcomer == newcomer { return }   // it said hello again while waiting
        guard linkProbes[info.id] == nil else {   // already checking for another newcomer: one at a time
            send(.kicked(reason: ClientSession.EndReason.alreadyJoinedMessage), to: [newcomer])
            return
        }
        let nonce = nextPingNonce
        nextPingNonce += 1
        let pid = info.id
        let timer = clock.schedule(after: Self.staleLinkTimeout) { [weak self] in
            self?.pump.perform { [weak self] in self?.oldLinkTimedOut(pid) }
        }
        linkProbes[pid] = LinkProbe(nonce: nonce, old: old, newcomer: newcomer, info: info, games: games, timer: timer)
        send(.ping(nonce), to: [old])
        updateDiscoverability()
    }

    /// The old link never answered: it is dead. Tell it (in case it was only slow) and give the newcomer the seat.
    private func oldLinkTimedOut(_ pid: PlayerID) {
        guard !hasLeft, let probe = linkProbes.removeValue(forKey: pid) else { return }
        defer { updateDiscoverability() }
        guard transport.connectedPeers.contains(probe.newcomer) else { return }
        if peerOfPlayer[pid] == probe.old {
            send(.kicked(reason: ClientSession.EndReason.alreadyJoinedMessage), to: [probe.old])
            kickedPeers.insert(probe.old)
            forget(peer: probe.old)
            // Mid-match that is a reconnect, as in `admit`: the newcomer keeps the seat.
            if reconnectGrace > 0, let m = match, !m.isFinished, m.active.contains(pid) {
                lobby.gameVersions[pid.rawValue] = probe.games
                rejoin(probe.info, from: probe.newcomer)
                return
            }
            removePlayer(pid, toast: nil)
        }
        admit(probe.info, games: probe.games, from: probe.newcomer)
    }

    // MARK: - Reconnect grace

    /// Holds `pid`'s seat if they were playing in the running match. Returns false when they should just leave.
    private func holdSeat(_ pid: PlayerID) -> Bool {
        guard reconnectGrace > 0, let m = match, !m.isFinished, m.active.contains(pid) else { return false }
        awayPlayers.insert(pid)
        armAwayTimer(pid)
        // Clients raise their own toast from `lobby.awayPlayerIDs` (see `ClientSession.applyLobby`).
        publishLobby()
        let name = lobby.player(pid)?.name ?? pid.rawValue
        feedback.toast(ClientSession.lostConnectionToast(name), symbol: ToastSymbol.lostConnection)
        return true
    }

    /// (Re)starts the countdown on `pid`'s held seat. While the host is in the background nothing counts down:
    /// `returnToForeground()` arms every held seat afresh.
    func armAwayTimer(_ pid: PlayerID) {
        awayTimers.removeValue(forKey: pid)?.cancel()
        guard !isInBackground else { return }
        let grace = min(reconnectGrace, 3600)
        awayTimers[pid] = clock.schedule(after: grace) { [weak self] in
            self?.pump.perform { [weak self] in self?.awayExpired(pid) }
        }
    }

    /// Stops holding `pid`'s seat. Returns true if it was held.
    @discardableResult
    func endAway(_ pid: PlayerID) -> Bool {
        awayTimers.removeValue(forKey: pid)?.cancel()
        return awayPlayers.remove(pid) != nil
    }

    /// The match their seat was held in is over (a new one starts, or back to the lobby): give up every held
    /// seat now, so nobody is dealt into the next match without a phone. They can still rejoin as a newcomer.
    func dropAwayPlayers() {
        for pid in awayPlayers.sorted(by: { $0.rawValue < $1.rawValue }) where endAway(pid) {
            let name = lobby.player(pid)?.name ?? pid.rawValue
            removePlayer(pid, toast: "\(name) left", symbol: ToastSymbol.left)
        }
    }

    private func awayExpired(_ pid: PlayerID) {
        guard !hasLeft, endAway(pid) else { return }
        let name = lobby.player(pid)?.name ?? pid.rawValue
        removePlayer(pid, toast: "\(name) left", symbol: ToastSymbol.left)
    }

    /// An away player said hello again: bind the new peer to the held seat (colour and match seat kept), then
    /// send the current match state and the lobby.
    private func rejoin(_ info: PlayerInfo, from peer: PeerID) {
        let pid = info.id
        endAway(pid)
        if let old = peerOfPlayer[pid] { forget(peer: old) }
        playerOfPeer[peer] = pid
        peerOfPlayer[pid] = peer
        lastActionSeq[peer] = nil     // a new link restarts nothing on the client, but a stale seq must not block it
        if let i = lobby.players.firstIndex(where: { $0.id == pid }) {
            lobby.players[i].name = info.name
            lobby.players[i].avatar = info.avatar
            lobby.players[i].look = info.look
        }
        noteFriendHeard()
        chooseStandIn()
        syncPause()   // before the welcome, so the returning phone doesn't see a pause that just ended
        resync(pid, peer: peer)
        send(.welcome(lobby), to: [peer])
        publishLobby(except: peer)
        let name = lobby.player(pid)?.name ?? pid.rawValue
        feedback.toast(ClientSession.backToast(name), symbol: ToastSymbol.back)
    }

    /// Brings a returning player's phone to where the session is: the running match (fresh `startGame` plus full
    /// views) if they are in it, its result, or the lobby. Sent before `welcome`, which ends the client's
    /// reconnecting state.
    private func resync(_ pid: PlayerID, peer: PeerID) {
        switch phase {
        case .playing:
            guard let m = match, !m.isFinished, m.active.contains(pid) else {
                send(.returnToLobby, to: [peer])
                return
            }
            do {
                let pub = try m.runtime.publicViewData()
                let priv = try m.runtime.privateViewData(for: pid)
                m.lastPrivate[pid] = priv
                viewSeq += 1
                send(.startGame(gameID: m.game.id, seed: m.seed, players: m.players), to: [peer])
                send(.initialViews(publicView: pub, privateView: priv, seq: viewSeq), to: [peer])
            } catch {
                NetworkLog.log("host: could not resync \(pid): \(error)")
                send(.returnToLobby, to: [peer])
            }
        case let .gameOver(_, result):
            send(.gameOver(result), to: [peer])
        case .lobby, .starting, .disconnected:
            send(.returnToLobby, to: [peer])
        }
    }

    // MARK: - Helpers

    /// Peers of every player in the lobby (excluding the host).
    var playerPeers: [PeerID] { lobby.players.compactMap { peerOfPlayer[$0.id] } }

    func forget(peer: PeerID) {
        if let pid = playerOfPeer.removeValue(forKey: peer) { peerOfPlayer[pid] = nil }
        lastActionSeq[peer] = nil
        lastHeard[peer] = nil
    }

    /// Removes a player from the lobby and, if they were in the running match, feeds `.playerLeft`.
    func removePlayer(_ pid: PlayerID, toast: String?, symbol: String? = nil) {
        lobby.players.removeAll { $0.id == pid }
        roundTripTimes[pid] = nil
        botSkills[pid] = nil
        publishLobby()
        if let toast { feedback.toast(toast, symbol: symbol) }
        playerLeftMatch(pid)
    }

    /// Broadcasts the lobby. Every change of who is away goes through here, so it first brings the match's pause
    /// (`syncPause`) up to date.
    func publishLobby(except excluded: PeerID? = nil) {
        if lobby.isHostAway != isInBackground { lobby.isHostAway = isInBackground }   // phones stop waiting in time
        chooseStandIn()
        syncPause()
        send(.lobby(lobby), to: playerPeers.filter { $0 != excluded })
        sendSnapshotWhenDue()   // a stand-in named just now
        updateDiscoverability()
    }

    /// Encodes and sends to the connected subset of `peers`; failures are logged. Pass `connected` (a snapshot of
    /// `transport.connectedPeers`) when sending many messages in a row, e.g. one private view per player.
    func send(_ message: WireMessage, to peers: [PeerID], mode: SendMode = .reliable, connected: Set<PeerID>? = nil) {
        let connected = connected ?? Set(transport.connectedPeers)
        var seen = Set<PeerID>()
        let targets = peers.filter { connected.contains($0) && seen.insert($0).inserted }   // a peer listed twice gets one copy
        guard !targets.isEmpty else { return }
        do {
            let data = try WireCodec.encode(message)
            do {
                try transport.send(data, to: targets, mode: mode)
            } catch where targets.count > 1 {
                for t in targets { try? transport.send(data, to: [t], mode: mode) }
            }
        } catch {
            NetworkLog.log("host: failed to send \(message.kind): \(error)")
        }
    }

    func surface(_ effect: GameEffect) {
        switch effect {
        case let .announce(text): feedback.toast(text)
        case let .haptic(kind, _): feedback.haptic(kind)
        case .scheduleTick: return
        }
        onEffect?(effect)
    }
}

extension Duration {
    /// This duration in seconds.
    var timeInterval: TimeInterval {
        let c = components
        return Double(c.seconds) + Double(c.attoseconds) / 1e18
    }
}
