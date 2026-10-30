import Foundation
import GameCore
import Observation

/// The hosting phone: owns the lobby and the authoritative game state, and is also a player.
///
/// The host's own player drives a normal `ClientGameRuntime` through an in-process loopback, so game UI is
/// identical on every phone. Every input (transport events, local actions, ticks, UI calls) runs through a
/// serial pump, so synchronous transports and re-entrant callbacks are safe.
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

    /// Creates the session, takes over `transport.onEvent` and starts the transport.
    /// - Parameters:
    ///   - maxPlayers: session cap including the host (defaults to the palette size, 8). Clamped to
    ///     `1...PlayerPalette.count` so every player keeps a distinct colour (MultipeerConnectivity also caps a
    ///     session at 8 devices).
    public init(transport: any Transport, me: PlayerInfo, sessionName: String, games: [AnyGame],
                maxPlayers: Int = PlayerPalette.count) {
        var host = me
        if !(0..<PlayerPalette.count).contains(host.colorIndex) { host.colorIndex = 0 }
        self.me = host
        self.games = games
        self.transport = transport
        self.lobby = LobbyState(sessionName: sessionName, hostID: host.id, players: [host],
                                selectedGameID: games.count == 1 ? games[0].id : nil,
                                maxPlayers: min(max(1, maxPlayers), PlayerPalette.count))
        transport.onEvent = { [weak self] event in self?.handle(event) }
        transport.start()
    }

    // MARK: - Lobby controls

    /// Why `startGame()` would fail right now, phrased for the UI; `nil` when the game can start.
    public var startBlockedReason: String? { blockedReason(for: selectedGame) }

    /// Why `game` could not start right now with the current lobby; `nil` when it can.
    func blockedReason(for game: AnyGame?) -> String? {
        if hasLeft { return "The session has ended" }
        switch phase {
        case .lobby, .gameOver: break
        default: return "A game is already running"
        }
        guard let game else { return "Pick a game" }
        let n = lobby.players.count, info = game.info
        if n < info.minPlayers {
            return "\(info.title) needs at least \(info.minPlayers) player\(info.minPlayers == 1 ? "" : "s")"
        }
        if n > info.maxPlayers {
            return "\(info.title) allows at most \(info.maxPlayers) player\(info.maxPlayers == 1 ? "" : "s")"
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
        }
    }

    /// Removes a player from the session. They are told why and cannot rejoin this session from the same peer.
    public func kick(_ playerID: PlayerID) {
        guard !hasLeft, playerID != me.id else { return }
        pump.perform { [weak self] in
            guard let self, let peer = self.peerOfPlayer[playerID] else { return }
            self.send(.kicked(reason: "The host removed you from the session"), to: [peer])
            self.kickedPeers.insert(peer)
            self.forget(peer: peer)
            let name = self.lobby.player(playerID)?.name ?? playerID.rawValue
            self.removePlayer(playerID, toast: "\(name) was removed")
        }
    }

    /// Ends the session for everyone and stops the transport.
    public func leave() {
        guard !hasLeft else { return }
        send(.kicked(reason: "The host ended the session"), to: playerPeers)
        endMatch()
        hasLeft = true
        transport.onEvent = nil
        transport.stop()
        phase = .disconnected
    }

    /// Removes a toast.
    public func dismissToast(_ id: Toast.ID) { feedback.dismiss(id) }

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
            switch event {
            case let .peerConnected(peer):
                NetworkLog.log("host: \(peer) connected; waiting for hello")
            case let .peerDisconnected(peer):
                self.lastActionSeq[peer] = nil
                guard let pid = self.playerOfPeer[peer] else { return }
                self.forget(peer: peer)
                let name = self.lobby.player(pid)?.name ?? pid.rawValue
                self.removePlayer(pid, toast: "\(name) left")
            case let .message(data, from: peer):
                self.receive(data, from: peer)
            }
        }
    }

    private func receive(_ data: Data, from peer: PeerID) {
        guard !kickedPeers.contains(peer) else { return }
        let message: WireMessage
        do {
            message = try WireCodec.decode(data)
        } catch WireError.versionMismatch(let remote) {
            NetworkLog.log("host: \(peer) speaks protocol v\(remote)")
            send(.kicked(reason: "This phone and the host run different versions of Local Games. Update both to play together."),
                 to: [peer])
            return
        } catch {
            NetworkLog.log("host: undecodable message from \(peer): \(error)")
            return
        }
        switch message {
        case let .hello(info): admit(info, from: peer)
        case let .action(data, seq): receiveAction(data, seq: seq, from: peer)
        case let .ping(nonce): send(.pong(nonce), to: [peer])
        case let .pong(nonce):
            guard let sent = pingsSent[nonce], let pid = playerOfPeer[peer] else { return }
            roundTripTimes[pid] = (ContinuousClock.now - sent).timeInterval
        default:
            NetworkLog.log("host: ignoring \(message.kind) from \(peer)")
        }
    }

    private func admit(_ requested: PlayerInfo, from peer: PeerID) {
        var info = requested
        info.name = String(info.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24))
        if info.name.isEmpty { info.name = "Player" }
        if info.avatar.isEmpty || info.avatar.count > 2 { info.avatar = "🙂" }

        if let existing = playerOfPeer[peer] {
            // Re-hello from a known peer: refresh name/avatar, keep identity and colour.
            if let i = lobby.players.firstIndex(where: { $0.id == existing }) {
                lobby.players[i].name = info.name
                lobby.players[i].avatar = info.avatar
            }
            send(.welcome(lobby), to: [peer])
            publishLobby(except: peer)
            return
        }
        if info.id == me.id {
            send(.kicked(reason: "Someone with the same player ID is already in this session"), to: [peer])
            return
        }
        if let old = peerOfPlayer[info.id] {
            if transport.connectedPeers.contains(old) {
                send(.kicked(reason: "Someone with the same player ID is already in this session"), to: [peer])
                return
            }
            // The old connection is dead but its disconnect hasn't arrived yet: treat it as gone.
            forget(peer: old)
            removePlayer(info.id, toast: nil)
        }
        guard !lobby.isFull else {
            send(.kicked(reason: "This session is full"), to: [peer])
            return
        }
        info.colorIndex = lobby.freeColorIndex(preferred: info.colorIndex)
        lobby.players.append(info)
        playerOfPeer[peer] = info.id
        peerOfPlayer[info.id] = peer
        lastActionSeq[peer] = nil
        send(.welcome(lobby), to: [peer])
        publishLobby(except: peer)
    }

    // MARK: - Helpers

    /// Peers of every player in the lobby (excluding the host).
    var playerPeers: [PeerID] { lobby.players.compactMap { peerOfPlayer[$0.id] } }

    func forget(peer: PeerID) {
        if let pid = playerOfPeer.removeValue(forKey: peer) { peerOfPlayer[pid] = nil }
        lastActionSeq[peer] = nil
    }

    /// Removes a player from the lobby and, if they were in the running match, feeds `.playerLeft`.
    func removePlayer(_ pid: PlayerID, toast: String?) {
        lobby.players.removeAll { $0.id == pid }
        roundTripTimes[pid] = nil
        publishLobby()
        if let toast { feedback.toast(toast) }
        playerLeftMatch(pid)
    }

    func publishLobby(except excluded: PeerID? = nil) {
        send(.lobby(lobby), to: playerPeers.filter { $0 != excluded })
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
