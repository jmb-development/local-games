import Foundation
import GameCore

/// Passing the host on (`HostTakeover`): keeping a stand-in up to date, starting from another host's game, and giving
/// way to another phone that hosts the same game.
extension HostSession {
    // MARK: - The stand-in

    /// The player whose phone hosts next, when it is here to do so.
    public var standIn: PlayerInfo? {
        guard let player = lobby.standIn, standInPeer != nil, !isQuiet(player.id) else { return nil }
        return player
    }

    /// Where the stand-in's snapshots go.
    private var standInPeer: PeerID? {
        guard let id = lobby.standIn?.id, !awayPlayers.contains(id) else { return nil }
        return peerOfPlayer[id]
    }

    /// The phone looks connected but hasn't answered for a while: its app sleeps.
    private func isQuiet(_ id: PlayerID) -> Bool {
        guard let pingingSince, let peer = peerOfPlayer[id], let heard = lastHeard[peer] else { return false }
        return clock.now - max(heard, pingingSince) > Self.quietPeerTimeout
    }

    /// After a round of pings: another stand-in if the current one fell asleep.
    func checkStandIn() {
        guard let id = lobby.standIn?.id, isQuiet(id) else { return }
        let before = lobby.standInID
        chooseStandIn()
        if lobby.standInID != before { publishLobby() }
    }

    /// Names a stand-in, or a better one: a person with a phone here that can host, best one that is awake and in the
    /// running match (only such a phone can go on with it). Stays with the current one while it is as good as any,
    /// else goes by seat order. Call before sending the lobby.
    func chooseStandIn() {
        func can(_ id: PlayerID) -> Bool {
            guard id != me.id, !awayPlayers.contains(id), let peer = peerOfPlayer[id], !kickedPeers.contains(peer),
                  let versions = lobby.gameVersions[id.rawValue], versions[HostTakeover.versionKey] != nil else { return false }
            guard let m = match, !m.isFinished else { return true }
            return versions[m.game.id] == m.game.info.wireVersion
        }
        /// Playing counts most: a sleeping player may wake in time, someone who isn't in the match never can go on.
        func worth(_ id: PlayerID) -> Int {
            let isPlaying = match.map { $0.isFinished || $0.active.contains(id) } ?? true
            return (isPlaying ? 2 : 0) + (isQuiet(id) ? 0 : 1)
        }
        let current = lobby.standInID.map { PlayerID($0) }
        let able = lobby.players.filter { !$0.isBot && can($0.id) }.map(\.id)
        let best = able.map(worth).max()
        if let current, able.contains(current), worth(current) == best { return }
        let next = able.first { worth($0) == best }
        guard next != current else { return }
        lobby.standInID = next?.rawValue
        guard next != nil else { return }
        lastStandInTerm += 1
        snapshotDue = true
    }

    /// The match changed: the stand-in hears about it within `HostTakeover.snapshotInterval`, or at once when a match
    /// `beganOrEnded`.
    func noteMatchChanged(beganOrEnded: Bool = false) {
        guard lobby.standInID != nil else { return }
        snapshotDue = true
        if beganOrEnded { sendSnapshot() } else { sendSnapshotWhenDue() }
    }

    /// Sends a due snapshot now, or once `snapshotInterval` has passed since the last one.
    func sendSnapshotWhenDue() {
        guard snapshotDue, snapshotTimer == nil, !hasLeft else { return }
        let wait = lastSnapshotAt.map { $0 + HostTakeover.snapshotInterval - clock.now } ?? 0
        guard wait > 0 else { return sendSnapshot() }
        snapshotTimer = clock.schedule(after: wait) { [weak self] in
            self?.pump.perform { [weak self] in
                guard let self, !self.hasLeft else { return }
                self.snapshotTimer = nil
                if self.snapshotDue { self.sendSnapshot() }
            }
        }
    }

    /// Sends the stand-in everything it needs, now.
    func sendSnapshot() {
        snapshotTimer?.cancel()
        snapshotTimer = nil
        guard let peer = standInPeer, let snapshot = makeSnapshot() else { return }
        snapshotDue = false
        lastSnapshotAt = clock.now
        send(.standIn(snapshot), to: [peer])
    }

    /// The running match (`ClientSession.matchID(gameID:seed:)`); `nil` between matches.
    public var currentMatchID: String? {
        match.flatMap { $0.isFinished ? nil : ClientSession.matchID(gameID: $0.game.id, seed: $0.seed) }
    }

    /// Where this session is, for the phone that hosts it next. `nil` if the match can't be encoded.
    func makeSnapshot() -> HostSnapshot? {
        guard let m = match, !m.isFinished else { return HostSnapshot(term: lastStandInTerm, viewSeq: viewSeq, match: nil) }
        guard let state = try? m.runtime.stateData() else {
            NetworkLog.log("host: could not encode \(m.game.id) for the stand-in")
            return nil
        }
        return HostSnapshot(term: lastStandInTerm, viewSeq: viewSeq,
                            match: .init(gameID: m.game.id, seed: m.seed, players: m.players,
                                         active: m.players.map(\.id).filter(m.active.contains), state: state,
                                         tickDelay: m.scheduledTickDelay, tickWaited: scheduledTickWaited(m)))
    }

    /// The host leaves, and the stand-in goes on with the game. Returns false (and changes nothing) when nobody can;
    /// `leave()` then ends the game for everyone. This player's seat is given up, as when anyone else leaves.
    @discardableResult
    public func leaveToStandIn() -> Bool {
        guard !hasLeft, let standIn, let peer = peerOfPlayer[standIn.id] else { return false }
        let others = lobby.players.map(\.id).filter { $0 != standIn.id && peerOfPlayer[$0] != nil }
        let followers = others.filter { lobby.gameVersions[$0.rawValue]?[HostTakeover.versionKey] != nil }
        let rest = others.filter { !followers.contains($0) }
        sendSnapshot()
        send(.takeOver, to: [peer])
        send(.hostMoved, to: followers.compactMap { peerOfPlayer[$0] })
        send(.kicked(reason: ClientSession.EndReason.hostEnded.message), to: rest.compactMap { peerOfPlayer[$0] })
        transport.keepGameGoing()
        retire()
        transport.stopAfterFlushing()
        return true
    }

    /// Stops hosting without a word to anyone. The transport is left as it is, for whoever goes on using it.
    func retire() {
        for probe in linkProbes.values { probe.timer.cancel() }
        linkProbes = [:]
        for timer in awayTimers.values { timer.cancel() }
        awayTimers = [:]
        livenessTimer?.cancel()
        livenessTimer = nil
        snapshotTimer?.cancel()
        snapshotTimer = nil
        rivalTimer?.cancel()
        rivalTimer = nil
        if let m = match {
            m.isFinished = true
            m.cancelTimers()
            m.localRuntime?.sendAction = { _ in }
        }
        hasLeft = true
        transport.onEvent = nil
        transport.onRival = nil
        phase = .disconnected
    }

    // MARK: - Two phones hosting the same game

    /// This phone's claim to the game (`HostClaim`).
    public var claim: HostClaim { HostClaim(isFirm: isFirm, term: term, peer: transport.localPeer) }

    /// A friend's phone was heard from: this is where the game is.
    func noteFriendHeard() {
        guard !isFirm else { return }
        isFirm = true
        transport.claim = claim
    }

    /// This host was away, has just taken over, or has lost every friend's phone at once: until a friend's phone is
    /// heard from, the game may be somewhere else, so it looks.
    func claimLoosely() {
        isFirm = false
        transport.claim = claim
        guard humanCount > 1 else { return }
        lonelyWatchUntil = clock.now + HostTakeover.lonelyWatch
        transport.watchForRivals(true)
        rivalTimer?.cancel()
        rivalTimer = clock.schedule(after: HostTakeover.rivalWatch) { [weak self] in self?.rivalWatchOver() }
    }

    /// A friend's phone dropped while others are still here. Several may have wandered off together, and one of them
    /// may host now: look for that until their seats are given up.
    func watchAfterDrop() {
        watchesForRivalsUntil = clock.now + reconnectGrace
        guard rivalTimer == nil else { return }
        rivalWatchOver()
    }

    private func rivalWatchOver() {
        rivalTimer = nil
        guard !hasLeft else { return }
        let isOver = isFirm ? clock.now >= watchesForRivalsUntil : humanCount <= 1 && clock.now >= lonelyWatchUntil
        if isOver { return transport.watchForRivals(false) }
        transport.watchForRivals(true)   // looks (nearby) or asks (on a call) afresh
        rivalTimer = clock.schedule(after: HostTakeover.rivalWatch) { [weak self] in self?.rivalWatchOver() }
    }

    private func isGhost(_ rival: HostClaim) -> Bool {
        guard let tries = ghosts[rival] else { return false }
        return clock.now < startedAt + HostTakeover.ghostTime(tries: tries)
    }

    /// Another phone hosts this game too. If its claim is the higher one, this phone stops hosting and joins it.
    func rivalFound(_ rival: HostClaim) {
        pump.perform { [weak self] in
            guard let self, !self.hasLeft, rival.peer != self.transport.localPeer, rival.outranks(self.claim),
                  let onYield = self.onYield, !self.isGhost(rival) else { return }
            NetworkLog.log("host: \(rival.peer) hosts this game now (\(rival.term) over \(self.term)); joining it")
            // A match that couldn't be encoded still lets the phone follow; it just couldn't host again.
            let snapshot = self.makeSnapshot() ?? HostSnapshot(term: self.term, viewSeq: self.viewSeq, match: nil)
            let matchID = self.currentMatchID
            var lobby = self.lobby
            lobby.standInID = self.me.id.rawValue
            lobby.isHostAway = false
            lobby.isMatchPaused = false
            let followers = self.lobby.players.map(\.id).filter {
                self.lobby.gameVersions[$0.rawValue]?[HostTakeover.versionKey] != nil
            }
            self.send(.hostMoved, to: followers.compactMap { self.peerOfPlayer[$0] })
            self.transport.keepGameGoing()
            self.retire()
            onYield(FollowedGame(snapshot: snapshot, lobby: lobby, matchID: matchID, rival: rival,
                                 unreachable: self.ghosts))
        }
    }

    // MARK: - Starting from another host's game

    /// Picks up `game` where the old host left it. Every other person's seat is held until their phone finds this one.
    /// Called from `init`, before the transport starts.
    func pickUp(_ game: TakenOverGame, oldHost: PlayerID) {
        viewSeq = game.snapshot.viewSeq + 1_000   // past anything the old host sent after the snapshot
        botSkills = Dictionary(uniqueKeysWithValues: game.lobby.botSkills.map { (PlayerID($0.key), $0.value) })
        awayPlayers = Set(lobby.players.filter { !$0.isBot && $0.id != me.id }.map(\.id))
        if let saved = game.snapshot.match {
            resume(saved)
        } else if let finished = game.finished {
            phase = .gameOver(game: finished.game, result: finished.result)
        }
        lobby.isGameInProgress = match != nil
        for pid in awayPlayers { armAwayTimer(pid) }
        syncPause()
        if game.hostLeft {
            endAway(oldHost)
            let name = lobby.player(oldHost)?.name ?? oldHost.rawValue
            removePlayer(oldHost, toast: "\(name) left. You're hosting now.", symbol: ToastSymbol.host)
        } else {
            feedback.toast("You're hosting now", symbol: ToastSymbol.host)
        }
    }

    private func resume(_ saved: HostSnapshot.Match) {
        guard let game = games.first(where: { $0.id == saved.gameID }) else { return }
        let m: HostMatch
        do {
            let runtime = try game.makeHostRuntime(players: saved.players, state: saved.state)
            m = HostMatch(game: game, runtime: runtime, players: saved.players, seed: saved.seed)
            m.active = Set(saved.active)
            let pub = try runtime.publicViewData()
            m.lastPublic = pub
            for p in saved.players { m.lastPrivate[p.id] = try runtime.privateViewData(for: p.id) }
            m.localRuntime = try game.makeClientRuntime(me: me.id, players: saved.players, isHost: true,
                                                        publicView: pub, privateView: m.lastPrivate[me.id] ?? Data())
        } catch {
            NetworkLog.log("host: could not go on with \(saved.gameID): \(error)")
            feedback.toast("Couldn't go on with \(game.info.title)", style: .error)
            return
        }
        AvatarLook.currentMatch = saved.seed
        guard m.active.contains(me.id) else {
            // This phone was waiting for the next round and can't show a match it isn't in: back to the lobby.
            return
        }
        connectLocalRuntime(m)
        match = m
        if let local = m.localRuntime { phase = .playing(game: game, runtime: local) }
        m.scheduledTickDelay = saved.tickDelay
        m.scheduledTickWaited = saved.tickWaited
        m.scheduledTickGeneration = 1
        seatBots(m, seed: saved.seed)
        deliverLocal(m, publicView: nil, privateView: nil)
        for p in m.players where m.active.contains(p.id) { m.bots[p.id]?.start() }
        if let result = m.runtime.result { return finish(m, result: result) }
        if matchClocksShouldRun { startClocks(m) } else { syncClocks() }
    }
}
