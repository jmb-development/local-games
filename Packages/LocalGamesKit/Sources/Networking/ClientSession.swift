import Foundation
import GameCore
import Observation

/// A joining phone. Says hello to the host, mirrors the lobby, and runs the `ClientGameRuntime` for each match:
/// forwards the player's actions (with an increasing `seq`), applies views (dropping stale ones), runs auto
/// actions, and surfaces effects as toasts and haptics.
///
/// The host is the first connected peer that answers `hello` with `welcome` (or `host`, if given). Messages
/// from any other peer are ignored, which also makes a MultipeerConnectivity mesh harmless.
///
/// If the link to the host drops after joining (screen locked, app switched, walked out of range, or the host's
/// own app went to the background), the session does not end at once: it shows `isReconnecting` ("Waiting for
/// Ava…"), asks the transport to find the host again, and re-sends `hello`. The host keeps the seat for a while
/// and drops the player straight back into the running match. Only after `reconnectGrace` (90 s) without the host
/// does it end with "Lost connection to the host". Time this phone spends in the background doesn't count:
/// `returnToForeground()` looks for the host again and restarts the wait.
///
/// When the host's app goes to the background the lobby says so (`LobbyState.isHostAway`), often while the radio
/// still shows the host connected. This phone then waits `reconnectGrace` for the host to come back, linked or not,
/// and if it doesn't the session ends with `EndReason.hostLeft` ("Ava left the game"), never waiting forever.
///
/// When the lobby names a stand-in (`LobbyState.standInID`), a missing host doesn't have to come back: after
/// `HostTakeover.delay` the stand-in's phone goes on hosting (`onTakeOver`), and this one finds the game there, by its
/// rejoin token, and says hello to its new host. The seat and the match are the same.
@MainActor
@Observable
public final class ClientSession: PlaySession {
    /// Why a client's session ended, so the UI can say what happened and what to do next.
    public enum EndReason: Equatable, Sendable {
        /// The host ended the game for everyone.
        case hostEnded
        /// The host removed this player.
        case removed
        /// The link to the host dropped and did not come back.
        case lostConnection
        /// The host's app went to the background (or was closed) and did not come back within `reconnectGrace`.
        /// Decided on this phone; never sent by a host.
        case hostLeft
        /// This phone and the host run different versions of the app.
        case versionMismatch
        /// No seat was free.
        case full
        /// Anything else, with the text to show.
        case other(String)

        /// The text for `connectionError`, also sent by the host as the `kicked` reason.
        public var message: String {
            switch self {
            case .hostEnded: return "The host ended the session"   // wording kept: older phones show it as is
            case .removed: return "You were removed from the game"
            case .lostConnection: return "Lost connection to the host"
            case .hostLeft: return "The host left the game"
            case .versionMismatch:
                return "You and the host have different versions of KTG. Update KTG on both devices to play together."
            case .full: return "This game is full"
            case let .other(text): return text
            }
        }

        /// Sent when a phone joins with a player ID that is already playing.
        public static let alreadyJoinedMessage = "You're already in this game on another device."

        /// Reads a host's `kicked` reason, including the wording older hosts used.
        public init(kickReason reason: String) {
            switch reason {
            case EndReason.hostEnded.message, "The host ended the game": self = .hostEnded
            case EndReason.removed.message, "The host removed you from the session": self = .removed
            case EndReason.full.message, "This session is full": self = .full
            case EndReason.versionMismatch.message,
                 "This phone and the host run different versions of KTG. Update both to play together.":
                self = .versionMismatch
            default: self = .other(reason)
            }
        }
    }

    /// Toast text when `name`'s phone drops mid-match.
    nonisolated public static func lostConnectionToast(_ name: String) -> String {
        "\(name) lost connection. Waiting for them to come back…"
    }

    /// Toast text when `name` is back after losing connection.
    nonisolated public static func backToast(_ name: String) -> String { "\(name) is back" }

    /// This player (colour updated from the host's lobby).
    public private(set) var me: PlayerInfo
    /// Always false.
    public var isHost: Bool { false }
    /// Games this phone can run; a match of any other game cannot be joined.
    public let games: [AnyGame]
    /// The host's lobby, mirrored. Empty until `hasJoined`.
    public private(set) var lobby: LobbyState
    /// Current phase. Starts in `.lobby` with `hasJoined == false` until the host's welcome arrives.
    public private(set) var phase: SessionPhase = .lobby
    /// Why the session ended (kicked, host left, version mismatch); `nil` after a normal `leave()`.
    public var connectionError: String? { endReason?.message }
    /// Why the session ended, as a case the UI can word; `nil` after a normal `leave()`.
    public private(set) var endReason: EndReason?
    /// True once the host accepted us.
    public private(set) var hasJoined = false
    /// Last measured round-trip time to the host (seconds), from `pingHost()`.
    public private(set) var hostRoundTrip: TimeInterval?
    /// Toasts to show.
    public var toasts: [Toast] { feedback.toasts }
    /// Latest haptic addressed to this device.
    public var lastHaptic: HapticEvent? { feedback.lastHaptic }
    /// Called for every effect the host sends to this device.
    @ObservationIgnored public var onEffect: ((GameEffect) -> Void)?
    /// The transport this session runs on.
    @ObservationIgnored public let transport: any Transport
    /// The host's peer, once known.
    @ObservationIgnored public private(set) var hostPeer: PeerID?
    /// True while the link to the host is down and the session is trying to get back in.
    public private(set) var isReconnecting = false
    /// How long to keep trying to reach a lost host before giving up (0 = give up at once).
    @ObservationIgnored public var reconnectGrace: TimeInterval
    /// True between `enterBackground()` and `returnToForeground()`.
    public private(set) var isInBackground = false
    /// The match this phone is in or just finished (`matchID(gameID:seed:)`); `nil` in the lobby.
    public private(set) var currentMatchID: String?
    /// True when this phone came back (reconnected, or rejoined after a relaunch) to find that the match it was in
    /// went on without it: it waits in the lobby for the next round. The lobby says so.
    public private(set) var missedRound = false
    /// Called after every change worth remembering for a rejoin (joined, a match started or ended, the session
    /// ended), so the app can keep `{host, session, match}` on disk (`AppModel`'s rejoin record).
    @ObservationIgnored public var onProgress: ((ClientSession) -> Void)?
    /// The match this phone was in before it lost the host, checked once it is back.
    @ObservationIgnored private var matchBeforeLosingHost: String?
    /// The host is gone and this phone is the stand-in: go on hosting from this (`HostSession.init(takingOver:...)`).
    /// Whoever takes it replaces this session, calling `retire()` first.
    @ObservationIgnored public var onTakeOver: ((TakenOverGame) -> Void)?
    /// What the host last sent this phone as its stand-in.
    @ObservationIgnored public private(set) var standInSnapshot: HostSnapshot?
    /// Runs while the host is missing and somebody can take over.
    @ObservationIgnored private var takeoverTimer: BotTimer?
    /// How long the stand-in has put off taking over because it still saw the host's game.
    @ObservationIgnored private var takeoverPutOff: TimeInterval = 0
    /// This phone was the host until another one's claim beat it.
    @ObservationIgnored private var didYield = false
    /// `TakenOverGame.unreachable`, with the host it gave way to, until that one lets it in.
    @ObservationIgnored private var unreachable: [HostClaim: Int] = [:]

    /// The id of a match: its game and seed, the same on every phone.
    nonisolated public static func matchID(gameID: String, seed: UInt64) -> String { "\(gameID)#\(seed)" }
    /// Times the wait for a lost host (`reconnectGrace`). Tests swap in a `ManualBotClock` to skip ahead.
    @ObservationIgnored public var clock: any SessionClock = LiveBotClock()

    /// Default `reconnectGrace`: a minute and a half, long enough for the host to answer a message, unlock their
    /// phone or walk back into the room. A host that comes back gives every held seat a fresh hold, so a client
    /// still waiting gets its seat back.
    nonisolated public static let defaultReconnectGrace: TimeInterval = 90

    private var feedback = FeedbackState()
    @ObservationIgnored private let pump = SerialPump()
    @ObservationIgnored private var helloSent: Set<PeerID> = []
    /// Says hello again if the host doesn't answer.
    @ObservationIgnored private var helloTimer: BotTimer?
    /// Hellos in a row without an answer.
    @ObservationIgnored private var helloTries = 0
    @ObservationIgnored private var actionSeq = 0
    @ObservationIgnored private var lastPublicSeq = 0
    @ObservationIgnored private var lastPrivateSeq = 0
    @ObservationIgnored private var pendingStart: (game: AnyGame, players: [PlayerInfo])?
    @ObservationIgnored private var runtime: (any ClientGameRuntime)?
    @ObservationIgnored private var pingsSent: [UInt64: ContinuousClock.Instant] = [:]
    @ObservationIgnored private var nextPingNonce: UInt64 = 1
    @ObservationIgnored private var hasLeft = false
    /// Channel for this match's actions (`GameInfo.actionSendMode`).
    @ObservationIgnored private var actionMode: SendMode = .reliable
    @ObservationIgnored private var reconnectTimer: BotTimer?
    /// Runs while the lobby says the host is away (`LobbyState.isHostAway`); see the type's notes.
    @ObservationIgnored private var hostAwayTimer: BotTimer?

    /// Creates the session, takes over `transport.onEvent`, starts the transport and says hello to the host
    /// as soon as it is connected.
    /// - Parameter host: the host's peer if already known (e.g. the one invited); otherwise every connected
    ///   peer is greeted and the first to answer `welcome` becomes the host.
    ///   - reconnectGrace: how long to try to get back to a lost host; see `isReconnecting`.
    ///   - rejoiningMatchID: when joining again after a relaunch, the match this phone was in (from the saved
    ///     rejoin record); if the host no longer has a seat for it in that match, `missedRound` becomes true.
    public init(transport: any Transport, me: PlayerInfo, games: [AnyGame], host: PeerID? = nil,
                reconnectGrace: TimeInterval = ClientSession.defaultReconnectGrace, rejoiningMatchID: String? = nil) {
        self.me = me
        self.matchBeforeLosingHost = rejoiningMatchID
        self.reconnectGrace = reconnectGrace
        self.games = games
        self.transport = transport
        self.hostPeer = host
        self.lobby = LobbyState(sessionName: "", hostID: PlayerID(""), players: [])
        transport.onEvent = { [weak self] event in self?.handle(event) }
        transport.start()
        pump.perform { [weak self] in
            guard let self else { return }
            for peer in self.transport.connectedPeers { self.sayHello(to: peer) }
        }
    }

    /// Follows a game this phone hosted to the phone that hosts it now (`HostSession.onYield`): starts out
    /// reconnecting, and is an ordinary joined phone from the new host's welcome on. If that phone can't be found
    /// after all, this one hosts again (`onTakeOver`).
    public init(following game: FollowedGame, transport: any Transport, me: PlayerInfo, games: [AnyGame],
                reconnectGrace: TimeInterval = ClientSession.defaultReconnectGrace,
                clock: (any SessionClock)? = nil) {
        self.me = game.lobby.player(me.id) ?? me
        self.reconnectGrace = reconnectGrace
        self.games = games
        self.transport = transport
        if let clock { self.clock = clock }
        lobby = game.lobby
        standInSnapshot = game.snapshot
        didYield = true
        unreachable = game.unreachable
        unreachable[game.rival, default: 0] += 1
        hasJoined = true
        isReconnecting = true
        matchBeforeLosingHost = game.matchID
        currentMatchID = game.matchID
        transport.onEvent = { [weak self] event in self?.handle(event) }
        transport.start()
        transport.reconnect(to: PeerID(""), game: lobby.rejoinToken)
        armReconnectTimer()
        syncTakeoverTimer()
    }

    /// Ends this session without a word and leaves its transport as it is: something else takes its place on screen.
    public func retire() {
        guard !hasLeft else { return }
        teardownMatch()
        hasLeft = true
        cancelTimers()
        onProgress = nil
        onTakeOver = nil
        transport.onEvent = nil
    }

    private func cancelTimers() {
        reconnectTimer?.cancel()
        reconnectTimer = nil
        hostAwayTimer?.cancel()
        hostAwayTimer = nil
        helloTimer?.cancel()
        helloTimer = nil
        takeoverTimer?.cancel()
        takeoverTimer = nil
    }

    /// Leaves the session and stops the transport. Tells the host first, so it frees the seat at once instead
    /// of holding it for a reconnect.
    public func leave() {
        guard !hasLeft else { return }
        if let host = hostPeer, hasJoined, !isReconnecting { send(.goodbye, to: host) }
        end(nil, flush: true)
    }

    /// Removes a toast.
    public func dismissToast(_ id: Toast.ID) { feedback.dismiss(id) }

    // MARK: - App lifecycle

    /// This phone's app is going to the background (call on `scenePhase == .background`). The wait for a lost host
    /// stops counting: a suspended phone can't look for anyone.
    public func enterBackground() {
        guard !hasLeft else { return }
        pump.perform { [weak self] in
            guard let self, !self.hasLeft, !self.isInBackground else { return }
            self.isInBackground = true
            self.cancelTimers()
        }
    }

    /// This phone's app is back (call on `scenePhase == .active`). If the host is missing, looks for it again
    /// (iOS may have stopped browsing) and gives it a fresh `reconnectGrace`.
    public func returnToForeground() {
        guard !hasLeft else { return }
        pump.perform { [weak self] in
            guard let self, !self.hasLeft, self.isInBackground else { return }
            self.isInBackground = false
            self.syncHostAwayTimer()
            self.syncTakeoverTimer()
            // Still linked, but what either side sent meanwhile may be lost: the welcome says where the lobby is now.
            self.helloTries = 0
            for peer in self.helloSent {
                self.helloSent.remove(peer)
                self.sayHello(to: peer)
            }
            guard self.isReconnecting else { return }
            self.transport.restartDiscovery()
            self.transport.reconnect(to: self.hostPeer ?? PeerID(""), game: self.lobby.rejoinToken)
            self.armReconnectTimer()
        }
    }

    /// Measures the round trip to the host; the answer lands in `hostRoundTrip`.
    public func pingHost() {
        guard let host = hostPeer, !hasLeft else { return }
        let nonce = nextPingNonce
        nextPingNonce += 1
        pingsSent[nonce] = ContinuousClock.now
        // An unanswered ping (old host, dropped link) must not grow this forever.
        if pingsSent.count > 16, let oldest = pingsSent.keys.min() { pingsSent[oldest] = nil }
        send(.ping(nonce), to: host)
    }

    /// Pings still waiting for a pong (tests).
    var debugPendingPingCount: Int { pingsSent.count }

    /// Lets queued main-actor work run (see `HostSession.settle()`).
    public func settle() async {
        for _ in 0..<20 { await Task.yield() }
    }

    // MARK: - Transport input

    private func handle(_ event: TransportEvent) {
        guard !hasLeft else { return }
        pump.perform { [weak self] in
            guard let self, !self.hasLeft else { return }
            switch event {
            case let .peerConnected(peer):
                if self.isReconnecting, self.transport.followsGame, peer != self.hostPeer {
                    NetworkLog.log("client: the game is hosted by \(peer) now")
                    self.hostPeer = peer
                    self.helloSent = []
                }
                self.sayHello(to: peer)
            case let .peerDisconnected(peer):
                self.helloSent.remove(peer)
                guard peer == self.hostPeer else { return }
                if self.hasJoined, self.reconnectGrace > 0 {
                    self.beginReconnecting(to: peer)
                } else {
                    self.end(self.hasJoined ? .lostConnection : .other("Couldn't join the game"))
                }
            case let .message(data, from: peer):
                self.receive(data, from: peer)
            }
        }
    }

    private func sayHello(to peer: PeerID) {
        guard hostPeer == nil || hostPeer == peer, !helloSent.contains(peer) else { return }
        helloSent.insert(peer)
        var versions = GameVersions.of(games)
        if transport.followsGame { versions[HostTakeover.versionKey] = 1 }
        send(.hello(me, games: versions), to: peer)
        helloTries += 1
        helloTimer?.cancel()
        helloTimer = clock.schedule(after: Self.helloRetry) { [weak self] in
            self?.pump.perform { [weak self] in self?.helloUnanswered(by: peer) }
        }
    }

    /// A host whose app was asleep may never have seen the hello: say it again until there is an answer. One that
    /// had let this phone in and says nothing now may not host the game any more: look for it again.
    private func helloUnanswered(by peer: PeerID) {
        guard !hasLeft, helloTimer != nil, helloSent.contains(peer) else { return }
        if hasJoined, !isReconnecting, helloTries > 1 {
            helloTimer = nil
            helloTries = 0
            return transport.giveUp(on: peer)
        }
        helloSent.remove(peer)
        sayHello(to: peer)
    }

    /// How long an unanswered hello waits before it is sent again.
    nonisolated static let helloRetry: TimeInterval = 4

    private func receive(_ data: Data, from peer: PeerID) {
        let message: WireMessage
        do {
            message = try WireCodec.decode(data)
        } catch WireError.versionMismatch {
            if hostPeer == nil || hostPeer == peer {
                end(.versionMismatch)
            }
            return
        } catch {
            NetworkLog.log("client: undecodable message from \(peer): \(error)")
            return
        }
        if let host = hostPeer {
            guard peer == host else { return }
        } else {
            switch message {
            case .welcome, .kicked: break
            default: return            // not (yet) our host
            }
        }
        switch message {
        case let .welcome(state):
            hostPeer = peer
            hasJoined = true
            applyLobby(state)
            helloTimer?.cancel()
            helloTimer = nil
            helloTries = 0
            if isReconnecting { finishReconnecting() }
            noteReturn()
            onProgress?(self)
        case let .lobby(state):
            applyLobby(state)
        case let .kicked(reason):
            end(EndReason(kickReason: reason))
        case let .startGame(gameID, seed, players):
            // Every phone in the match gets the same seed: the computer's teammates are new each match and the
            // same on every phone (`AvatarLook.lineup`).
            AvatarLook.currentMatch = seed
            startMatch(gameID: gameID, players: players)
            if players.contains(where: { $0.id == me.id }) {
                currentMatchID = Self.matchID(gameID: gameID, seed: seed)
                missedRound = false
                if hasJoined { onProgress?(self) }
            }
        case let .initialViews(pub, priv, seq):
            beginPlaying(publicView: pub, privateView: priv, seq: seq)
        case let .publicView(data, seq):
            guard let rt = runtime else { return }
            guard seq > lastPublicSeq else { return NetworkLog.log("client: stale public view \(seq) dropped") }
            lastPublicSeq = seq
            deliver(rt, publicView: data, privateView: nil)
        case let .privateView(data, seq):
            guard let rt = runtime else { return }
            guard seq > lastPrivateSeq else { return NetworkLog.log("client: stale private view \(seq) dropped") }
            lastPrivateSeq = seq
            deliver(rt, publicView: nil, privateView: data)
        case let .actionRejected(text):
            guard let rt = runtime else { return }
            rt.actionRejected(text)
            feedback.toast(text, style: .error)
        case let .effect(effect):
            surface(effect)
        case let .gameOver(result):
            guard let game = phase.game else { return }
            teardownMatch()
            phase = .gameOver(game: game, result: result)
        case .returnToLobby:
            teardownMatch()
            phase = .lobby
            currentMatchID = nil
            if hasJoined { onProgress?(self) }
        case let .ping(nonce):
            send(.pong(nonce), to: peer)
        case let .pong(nonce):
            if let sent = pingsSent.removeValue(forKey: nonce) { hostRoundTrip = (ContinuousClock.now - sent).timeInterval }
        case let .standIn(snapshot):
            standInSnapshot = snapshot
        case .takeOver:
            takeOver(hostLeft: true)
        case .hostMoved:
            transport.giveUp(on: peer)
        case .hello, .action, .goodbye:
            break
        }
    }

    // MARK: - Lobby and match

    private func applyLobby(_ state: LobbyState) {
        if hasJoined, !lobby.players.isEmpty {
            let remaining = Set(state.players.map(\.id))
            let wasAway = Set(lobby.awayPlayerIDs), isAway = Set(state.awayPlayerIDs)
            for p in lobby.players where p.id != me.id && !remaining.contains(p.id) {
                feedback.toast("\(p.name) left", symbol: ToastSymbol.left)
            }
            for p in state.players where p.id != me.id {
                let id = p.id.rawValue
                if isAway.contains(id), !wasAway.contains(id) {
                    feedback.toast(Self.lostConnectionToast(p.name), symbol: ToastSymbol.lostConnection)
                } else if wasAway.contains(id), !isAway.contains(id) {
                    feedback.toast(Self.backToast(p.name), symbol: ToastSymbol.back)
                }
            }
        }
        if hasJoined, !lobby.players.isEmpty, state.hostID != lobby.hostID, let host = state.host {
            feedback.toast("\(host.name) is hosting now", symbol: ToastSymbol.host)
        }
        if state.standInID != me.id.rawValue { standInSnapshot = nil }
        let wasPaused = lobby.isMatchPaused
        lobby = state
        if let mine = state.player(me.id), mine != me { me = mine }
        // The runtime measures the pause itself, on its own game clock (a runtime built mid-pause counts only
        // from when it was built).
        if state.isMatchPaused, !wasPaused {
            runtime?.matchPaused()
        } else if !state.isMatchPaused, wasPaused {
            runtime?.matchResumed()
        }
        syncHostAwayTimer()
        syncTakeoverTimer()
    }

    private func startMatch(gameID: String, players: [PlayerInfo]) {
        guard players.contains(where: { $0.id == me.id }) else { return }
        teardownMatch()
        guard let game = games.first(where: { $0.id == gameID }) else {
            feedback.toast("This device doesn't have that game yet. Update KTG to play it.", style: .error)
            phase = .lobby
            return
        }
        pendingStart = (game, players)
        phase = .starting
    }

    private func beginPlaying(publicView: Data, privateView: Data, seq: Int) {
        guard let start = pendingStart else { return }
        pendingStart = nil
        let rt: any ClientGameRuntime
        do {
            rt = try start.game.makeClientRuntime(me: me.id, players: start.players, isHost: false,
                                                  publicView: publicView, privateView: privateView)
        } catch {
            NetworkLog.log("client: could not build runtime: \(error)")
            feedback.toast("Couldn't start \(start.game.info.title)", style: .error)
            phase = .lobby
            return
        }
        lastPublicSeq = seq
        lastPrivateSeq = seq
        actionMode = start.game.info.actionSendMode
        rt.sendAction = { [weak self, weak rt] data in
            guard let self, let rt, self.runtime === rt else { return }
            self.sendAction(data)
        }
        runtime = rt
        if lobby.isMatchPaused { rt.matchPaused() }   // joined (or came back) while the table waits for someone
        phase = .playing(game: start.game, runtime: rt)
        deliver(rt, publicView: nil, privateView: nil)   // first auto actions (protocol games)
    }

    private func deliver(_ rt: any ClientGameRuntime, publicView: Data?, privateView: Data?) {
        do {
            for action in try rt.receive(publicView: publicView, privateView: privateView) { sendAction(action) }
        } catch {
            NetworkLog.log("client: bad view from host: \(error)")
        }
    }

    private func sendAction(_ data: Data) {
        guard let host = hostPeer, runtime != nil else { return }
        actionSeq += 1
        send(.action(data, seq: actionSeq), to: host, mode: actionMode)
    }

    // MARK: - Reconnecting

    private func beginReconnecting(to host: PeerID) {
        guard !isReconnecting else { return }
        isReconnecting = true
        matchBeforeLosingHost = phase.kind == .playing || phase.kind == .starting ? currentMatchID : nil
        transport.reconnect(to: host, game: lobby.rejoinToken)
        armReconnectTimer()
        syncTakeoverTimer()
    }

    // MARK: - Taking over

    /// Starts the count to a takeover while the host is missing and somebody can take over, and stops it once the host
    /// is back. The stand-in then hosts; any other phone still linked to the silent host lets go of it, to look for
    /// the new one. It doesn't count while this phone is in the background.
    private func syncTakeoverTimer() {
        guard isReconnecting || lobby.isHostAway, lobby.standInID != nil, transport.followsGame,
              hasJoined, !isInBackground, !hasLeft else {
            takeoverTimer?.cancel()
            takeoverTimer = nil
            takeoverPutOff = 0
            return
        }
        guard takeoverTimer == nil else { return }
        armTakeoverTimer(after: HostTakeover.delay + (didYield ? HostTakeover.extraDelayAfterYielding : 0))
    }

    private func armTakeoverTimer(after delay: TimeInterval) {
        takeoverTimer = clock.schedule(after: delay) { [weak self] in
            self?.pump.perform { [weak self] in self?.hostStillMissing() }
        }
    }

    private func hostStillMissing() {
        guard takeoverTimer != nil, !hasLeft else { return }
        takeoverTimer = nil
        guard lobby.standInID == me.id.rawValue else {
            // The host's phone may keep the link open while its app sleeps. The game is moving on without it.
            if !isReconnecting, let host = hostPeer { transport.giveUp(on: host) }
            return
        }
        if isReconnecting, !didYield, takeoverPutOff < HostTakeover.extraDelayWhileVisible, transport.sees(game: lobby.rejoinToken) {
            takeoverPutOff += HostTakeover.recheck
            return armTakeoverTimer(after: HostTakeover.recheck)
        }
        takeOver(hostLeft: false)
    }

    private func takeOver(hostLeft: Bool) {
        guard let onTakeOver, let snapshot = standInSnapshot else { return }
        var finished: (game: AnyGame, result: GameResult)?
        if case let .gameOver(game, result) = phase { finished = (game, result) }
        NetworkLog.log("client: taking over as host")
        onTakeOver(TakenOverGame(snapshot: snapshot, lobby: lobby, finished: finished, hostLeft: hostLeft,
                                 unreachable: unreachable))
    }

    /// (Re)starts the wait for the host. Nothing counts down while this phone is in the background.
    private func armReconnectTimer() {
        reconnectTimer?.cancel()
        reconnectTimer = nil
        guard !isInBackground else { return }
        let grace = min(reconnectGrace, 3600)
        reconnectTimer = clock.schedule(after: grace) { [weak self] in
            self?.pump.perform { [weak self] in
                guard let self, self.isReconnecting, !self.hasLeft else { return }
                // The host had said it was going away before the link went: it left, as far as anyone can tell.
                self.end(self.lobby.isHostAway ? .hostLeft : .lostConnection)
            }
        }
    }

    /// Starts the wait for an away host (`LobbyState.isHostAway`) or stops it once the host is back. It doesn't count
    /// while this phone is in the background, and starts afresh when this phone is back.
    private func syncHostAwayTimer() {
        guard lobby.isHostAway, hasJoined, !isInBackground, !hasLeft else {
            hostAwayTimer?.cancel()
            hostAwayTimer = nil
            return
        }
        guard hostAwayTimer == nil else { return }
        hostAwayTimer = clock.schedule(after: min(reconnectGrace, 3600)) { [weak self] in
            self?.pump.perform { [weak self] in
                guard let self, !self.hasLeft, self.lobby.isHostAway else { return }
                self.end(.hostLeft)
            }
        }
    }

    /// The host welcomed us back. Before the welcome it re-sent where the session is: the running match
    /// (`startGame` + `initialViews`) if it still held our seat, otherwise the result or the lobby.
    private func finishReconnecting() {
        isReconnecting = false
        didYield = false
        unreachable = [:]
        reconnectTimer?.cancel()
        reconnectTimer = nil
        syncTakeoverTimer()
    }

    /// Back with the host (a welcome after reconnecting or rejoining): the host re-sent where the session is just
    /// before. If this phone was in a match and isn't now, that match went on without it.
    private func noteReturn() {
        guard let before = matchBeforeLosingHost else { return }
        matchBeforeLosingHost = nil
        if phase == .lobby, currentMatchID != before {
            missedRound = true
            feedback.toast(Self.missedRoundNote, symbol: ToastSymbol.left)
        }
    }

    /// What a phone that came back too late is told.
    nonisolated public static let missedRoundNote = "That round went on without you. You're in the next one."

    private func teardownMatch() {
        runtime?.sendAction = { _ in }
        runtime = nil
        pendingStart = nil
    }

    private func surface(_ effect: GameEffect) {
        switch effect {
        case let .announce(text): feedback.toast(text)
        case let .haptic(kind, _): feedback.haptic(kind)
        case .scheduleTick: return
        }
        onEffect?(effect)
    }

    private func end(_ reason: EndReason?, flush: Bool = false) {
        teardownMatch()
        hasLeft = true
        isReconnecting = false
        cancelTimers()
        endReason = reason
        phase = .disconnected
        transport.onEvent = nil
        if flush { transport.stopAfterFlushing() } else { transport.stop() }
        onProgress?(self)
    }

    private func send(_ message: WireMessage, to peer: PeerID, mode: SendMode = .reliable) {
        do {
            try transport.send(WireCodec.encode(message), to: [peer], mode: mode)
        } catch {
            NetworkLog.log("client: failed to send \(message.kind): \(error)")
        }
    }
}
