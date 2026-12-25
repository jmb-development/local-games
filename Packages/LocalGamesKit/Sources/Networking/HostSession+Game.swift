import Foundation
import GameCore

/// Book-keeping for one running match on the host.
@MainActor
final class HostMatch {
    let game: AnyGame
    let runtime: any HostGameRuntime
    /// The match's seed, re-sent in `startGame` to a player who reconnects.
    let seed: UInt64
    /// Seat order at the start; never changes during the match.
    let players: [PlayerInfo]
    /// Players still connected.
    var active: Set<PlayerID>
    var lastPublic: Data?
    var lastPrivate: [PlayerID: Data] = [:]
    var localRuntime: (any ClientGameRuntime)?
    /// Computer players' runtimes, by seat.
    var bots: [PlayerID: any BotRuntime] = [:]
    /// What the bots were told about people at the start (`HostSession.knownHabits`), and the watchers learning
    /// about them this match (`HostSession.learnsHabitsOf`).
    var knownHabits: [PlayerID: LearnedHabits] = [:]
    var habitWatchers: [PlayerID: AnyHabitWatcher] = [:]
    var tickLoop: Task<Void, Never>?
    var scheduledTick: Task<Void, Never>?
    /// The delay the game asked for with its pending `.scheduleTick`; `nil` when none is pending.
    var scheduledTickDelay: TimeInterval?
    var scheduledTickGeneration = 0
    /// When the pending scheduled tick's current wait began (it restarts after a pause).
    var scheduledTickStart = ContinuousClock.now
    /// How long the pending scheduled tick waited before the last pause; paused time does not count.
    var scheduledTickWaited: TimeInterval = 0
    /// True while the match's clocks are stopped (`HostSession.syncClocks`): no ticks, no scheduled tick fires.
    var clockPaused = false
    /// The clock the match's computer players think on, paused and resumed with the match's clocks.
    var botClock: PausableBotClock?
    var isFinished = false
    /// Unreliable views only: when unchanged views were last re-sent, so an update lost on the radio heals.
    var lastUnreliableRefresh = ContinuousClock.now

    init(game: AnyGame, runtime: any HostGameRuntime, players: [PlayerInfo], seed: UInt64) {
        self.game = game
        self.runtime = runtime
        self.seed = seed
        self.players = players
        self.active = Set(players.map(\.id))
    }

    func cancelTimers() {
        for bot in bots.values { bot.stop() }
        bots = [:]
        tickLoop?.cancel()
        tickLoop = nil
        scheduledTick?.cancel()
        scheduledTick = nil
        scheduledTickDelay = nil
    }
}

/// Where an input came from, so rejections go back to the right place.
enum InputSource {
    case host
    case peer(PeerID)
    case bot(PlayerID)
    case system
}

extension HostSession {
    /// Unreliable views: every this often, views that did not change are re-sent anyway, so a public or private
    /// view dropped by the radio is repaired even if the game never changes it again.
    static let unreliableRefreshInterval: Duration = .milliseconds(250)
    /// Bounds for `GameInfo.tickRate` (as an interval), so a typo can neither spin the main actor nor overflow
    /// `Duration` (which traps).
    static let tickIntervalRange: ClosedRange<TimeInterval> = (1.0 / 120)...3600
    /// Upper bound for `.scheduleTick(after:)`; longer (or infinite) delays mean "effectively never".
    static let maxScheduledTickDelay: TimeInterval = 86_400
    /// The longest gap a game is told about as it is. A longer gap than this (and than two tick intervals) means
    /// the host was suspended or stalled: the game hears an ordinary step instead, so the gap counts as paused time.
    nonisolated static let maxTickGap: TimeInterval = 0.5

    /// What a real-time tick reports as `elapsed` after `measured` seconds, at a tick `interval`: the measured
    /// time, unless the gap is so long (app suspended) that it must count as paused; then one ordinary interval.
    nonisolated static func clampedTickElapsed(_ measured: TimeInterval, interval: TimeInterval) -> TimeInterval {
        guard measured.isFinite, measured >= 0 else { return interval }
        return measured > max(maxTickGap, interval * 2) ? interval : measured
    }

    /// The real seconds between real-time ticks for a game ticking `rate` times a game second at `clockRate` game
    /// seconds a real second (`GameInfo.clockRate`): one tick a game step, so a game played slower ticks less often.
    static func tickInterval(rate: Double, clockRate: Double) -> TimeInterval {
        min(max(1.0 / (rate * clockRate), tickIntervalRange.lowerBound), tickIntervalRange.upperBound)
    }

    /// What a scheduled tick reports as `elapsed` after `measured` seconds when `delay` was asked for: the measured
    /// time, unless it overshot by more than `maxTickGap` (app suspended); then exactly the delay.
    nonisolated static func clampedScheduledElapsed(_ measured: TimeInterval, delay: TimeInterval) -> TimeInterval {
        guard measured.isFinite, measured >= 0 else { return delay }
        return measured > delay + maxTickGap ? delay : measured
    }

    // MARK: - Test / debug hooks

    /// Applies a `.tick(elapsed:)` to the running match immediately (tests). Ignored while the clocks are paused.
    public func debugTick(elapsed: TimeInterval) {
        pump.perform { [weak self] in
            guard let self, let m = self.match, !m.clockPaused else { return }
            self.apply(.tick(elapsed: elapsed), source: .system)
            self.tickBots(m, elapsed: elapsed)
        }
    }

    /// The delay of the pending `.scheduleTick`, if one is waiting.
    public var debugPendingTick: TimeInterval? { match?.scheduledTickDelay }

    /// True while the running match's clocks are stopped: no ticks, and a pending scheduled tick waits.
    public var debugClocksPaused: Bool { match?.clockPaused ?? false }

    /// The clock the running match's computer players think on (paused with the match's clocks).
    public var debugBotClock: PausableBotClock? { match?.botClock }

    /// Fires the pending scheduled tick now (with its scheduled delay as `elapsed`) instead of waiting. Does
    /// nothing while the clocks are paused.
    public func debugFireScheduledTick() {
        guard let m = match, let delay = m.scheduledTickDelay else { return }
        let generation = m.scheduledTickGeneration
        m.scheduledTick?.cancel()
        pump.perform { [weak self] in self?.fireScheduledTick(m, generation: generation, elapsed: delay) }
    }

    /// Full host-side state of the current (or just finished) match as JSON, for debugging; `nil` in the lobby.
    public func debugStateData() -> Data? { try? match?.runtime.stateData() }

    // MARK: - Match lifecycle

    func beginMatch(game: AnyGame, seed: UInt64) {
        // Re-check inside the pump: the lobby may have changed since `startGame`/`playAgain` checked
        // (queued departures, a second queued start).
        if let reason = blockedReason(for: game) {
            NetworkLog.log("host: not starting \(game.id): \(reason)")
            return
        }
        endMatch()
        if lobby.selectedGameID != game.id { lobby.selectedGameID = game.id }   // play again after picking another
        let players = lobby.players
        // The same seed every client is sent (`ClientSession`): this match's generated teammates
        // (`AvatarLook.lineup`).
        AvatarLook.currentMatch = seed
        let picked = lobby.settings(for: game)
        let runtime = game.makeHostRuntime(players: players, seed: seed,
                                           settings: isLesson ? GameSetting.withLesson(picked) : picked)
        let m = HostMatch(game: game, runtime: runtime, players: players, seed: seed)
        let local: any ClientGameRuntime
        viewSeq += 1
        let seq = viewSeq
        var initial: [(PeerID, Data)] = []
        do {
            let pub = try runtime.publicViewData()
            m.lastPublic = pub
            var mine: Data?
            for p in players {
                let priv = try runtime.privateViewData(for: p.id)
                m.lastPrivate[p.id] = priv
                if p.id == me.id { mine = priv } else if let peer = peerOfPlayer[p.id] { initial.append((peer, priv)) }
            }
            local = try game.makeClientRuntime(me: me.id, players: players, isHost: true,
                                               publicView: pub, privateView: mine ?? Data())
            lobby.isGameInProgress = true
            publishLobby()
            send(.startGame(gameID: game.id, seed: seed, players: players), to: initial.map(\.0))
            for (peer, priv) in initial {
                send(.initialViews(publicView: pub, privateView: priv, seq: seq), to: [peer])
            }
        } catch {
            NetworkLog.log("host: could not start \(game.id): \(error)")
            feedback.toast("Couldn't start \(game.info.title)", style: .error)
            publishLobby()   // the selection may have changed above
            return
        }
        m.localRuntime = local
        connectLocalRuntime(m)
        match = m
        phase = .playing(game: game, runtime: local)
        markAllHeard()            // time idle in the lobby isn't a quiet link
        updateDiscoverability()   // everyone is here: stop advertising (`wantsDiscoverable`)
        seatBots(m, seed: seed)
        startHabitWatchers(m)
        deliverLocal(m, publicView: nil, privateView: nil)   // lets protocol games emit their first auto actions
        for p in players { m.bots[p.id]?.start() }
        if let result = runtime.result {
            finish(m, result: result)
            return
        }
        startTickLoop(m)
        for effect in runtime.initialEffects() { deliver(effect, match: m) }   // e.g. a first-phase timer
        syncClocks()
        noteMatchChanged(beganOrEnded: true)
    }

    /// This phone's own player acts through the same path as everyone else.
    func connectLocalRuntime(_ m: HostMatch) {
        m.localRuntime?.sendAction = { [weak self, weak m] data in
            guard let self, let m else { return }
            self.pump.perform { [weak self] in
                guard let self, self.match === m else { return }
                self.apply(.action(data, from: self.me.id), source: .host)
            }
        }
    }

    // MARK: - Pausing the clocks

    /// True when the running match's clocks should run: the host's app is in the foreground and no real-time
    /// match is waiting for someone (`isHoldingForAway`).
    var matchClocksShouldRun: Bool { !isInBackground && !isHoldingForAway }

    /// True while a running real-time match waits for a player whose seat is held: paused, inputs ignored.
    /// Turn-based matches go on.
    var isHoldingForAway: Bool {
        guard let m = match, !m.isFinished, m.game.info.tickRate != nil else { return false }
        return !awayPlayers.isDisjoint(with: m.active)
    }

    /// True while a running real-time match is stopped for any reason: someone's seat is held, or the host's app
    /// is in the background. Every phone pauses and inputs are ignored. Turn-based matches never pause.
    var isRealtimeMatchPaused: Bool {
        guard let m = match, !m.isFinished, m.game.info.tickRate != nil else { return false }
        return !matchClocksShouldRun
    }

    /// Mirrors `isRealtimeMatchPaused` into the lobby and stops or restarts the clocks to match.
    func syncPause() {
        let paused = isRealtimeMatchPaused
        if lobby.isMatchPaused != paused { lobby.isMatchPaused = paused }
        syncClocks()
    }

    /// Stops or restarts the running match's clocks to match `matchClocksShouldRun`. Idempotent.
    func syncClocks() {
        guard let m = match, !m.isFinished else { return }
        if matchClocksShouldRun { resumeClocks(m) } else { pauseClocks(m) }
    }

    /// Stops the tick loop and holds a pending scheduled tick, remembering how long it already waited.
    private func pauseClocks(_ m: HostMatch) {
        guard !m.clockPaused else { return }
        m.clockPaused = true
        m.localRuntime?.matchPaused()   // it measures the pause on its own game clock
        m.botClock?.pause()             // and the bots theirs, so a play they saw begin keeps its timing
        m.tickLoop?.cancel()
        m.tickLoop = nil
        if m.scheduledTickDelay != nil, let task = m.scheduledTick {
            task.cancel()
            m.scheduledTick = nil
            m.scheduledTickWaited += (ContinuousClock.now - m.scheduledTickStart).timeInterval
        }
    }

    /// How long the pending scheduled tick has waited so far, paused time excluded.
    func scheduledTickWaited(_ m: HostMatch) -> TimeInterval {
        guard m.scheduledTick != nil else { return m.scheduledTickWaited }
        return m.scheduledTickWaited + (ContinuousClock.now - m.scheduledTickStart).timeInterval
    }

    /// Starts the clocks of a match picked up from another host: the tick loop, and what is left of a scheduled tick.
    func startClocks(_ m: HostMatch) {
        startTickLoop(m)
        if let delay = m.scheduledTickDelay, m.scheduledTick == nil {
            armScheduledTick(m, wait: max(0, delay - m.scheduledTickWaited), generation: m.scheduledTickGeneration)
        }
    }

    /// Restarts the tick loop (its first tick reports one ordinary interval, never the pause) and the held
    /// scheduled tick, which waits only for what was left of its delay.
    private func resumeClocks(_ m: HostMatch) {
        guard m.clockPaused else { return }
        m.clockPaused = false
        m.localRuntime?.matchResumed()
        m.botClock?.resume()
        startClocks(m)
    }

    /// Stops and forgets the running match without announcing anything.
    func endMatch() {
        defer { dropAwayPlayers() }   // after `match = nil`, so the game doesn't see their late `.playerLeft`
        guard let m = match else { return }
        m.isFinished = true
        m.cancelTimers()
        m.localRuntime?.sendAction = { _ in }
        match = nil
    }

    func finish(_ m: HostMatch, result: GameResult) {
        guard !m.isFinished else { return }
        if m.game.info.sendsViewsUnreliably { broadcastViews(m, force: true) }  // final views reliably
        m.isFinished = true
        m.cancelTimers()
        m.localRuntime?.sendAction = { _ in }
        send(.gameOver(result), to: activePeers(m))
        onMatchFinished?(m.game, result)
        phase = .gameOver(game: m.game, result: result)
        lobby.isGameInProgress = false
        publishLobby()
        noteMatchChanged(beganOrEnded: true)
    }

    // MARK: - Computer players

    /// Creates a runtime for every computer player in the match, fed from the views just computed.
    func seatBots(_ m: HostMatch, seed: UInt64) {
        guard let pub = m.lastPublic else { return }
        // Paused with the match (`pauseClocks`): a bot times its plays on `now`, which must skip a pause.
        let clock = PausableBotClock(base: makeBotClock(), rate: m.game.info.clockRate)
        m.botClock = clock
        if m.clockPaused { clock.pause() }
        if m.game.habitLearner != nil, let knownHabits, m.players.contains(where: \.isBot) {
            for p in m.players where !p.isBot && learnsHabitsOf.contains(p.id) {
                if let known = knownHabits(m.game.id, p.id) { m.knownHabits[p.id] = known }
            }
        }
        for (index, p) in m.players.enumerated() where p.isBot {
            let skill = botSkills[p.id] ?? .medium
            let botSeed = seed &+ UInt64(index + 1) &* 0x9E37_79B9_7F4A_7C15
            do {
                var seat = AnyGame.BotSeat(me: p.id, players: m.players, skill: skill, seed: botSeed)
                seat.habits = m.knownHabits
                guard let bot = try m.game.makeBotRuntime(seat, clock: clock, publicView: pub,
                                                          privateView: m.lastPrivate[p.id] ?? Data()) else { continue }
                let id = p.id
                bot.sendAction = { [weak self, weak m] data in
                    guard let self, let m else { return }
                    self.pump.perform { [weak self] in
                        guard let self, self.match === m, m.active.contains(id) else { return }
                        self.apply(.action(data, from: id), source: .bot(id))
                    }
                }
                m.bots[id] = bot
            } catch {
                NetworkLog.log("host: could not seat bot \(p.id): \(error)")
            }
        }
    }

    /// Real-time games: lets every computer player act on this tick (after its views were delivered).
    func tickBots(_ m: HostMatch, elapsed: TimeInterval) {
        guard match === m, !m.isFinished, !m.clockPaused, !botsHeld, m.game.info.tickRate != nil else { return }
        for p in m.players where m.active.contains(p.id) { m.bots[p.id]?.tick(elapsed: elapsed) }
    }

    func activePeers(_ m: HostMatch) -> [PeerID] {
        m.players.compactMap { m.active.contains($0.id) ? peerOfPlayer[$0.id] : nil }
    }

    // MARK: - Inputs

    func receiveAction(_ data: Data, seq: Int, from peer: PeerID) {
        guard let pid = playerOfPeer[peer] else {
            NetworkLog.log("host: action from \(peer), who never said hello; ignored")
            return
        }
        guard let m = match, !m.isFinished, m.active.contains(pid) else { return }
        if let last = lastActionSeq[peer], seq <= last {
            NetworkLog.log("host: duplicate action seq \(seq) from \(peer); ignored")
            return
        }
        lastActionSeq[peer] = seq
        apply(.action(data, from: pid), source: .peer(peer))
    }

    /// What "Keep playing without them" would do to the running match; `nil` when nobody in it is away.
    public var continueWithoutAwayOutcome: ContinueWithoutAwayOutcome? {
        guard let m = match, !m.isFinished else { return nil }
        let away = awayPlayers.intersection(m.active)
        guard !away.isEmpty else { return nil }
        let remaining = m.players.map(\.id).filter { m.active.contains($0) && !away.contains($0) }
        // What the game itself does on hearing them leave, in the order `continueWithoutAwayPlayers` tells it.
        let leaving = away.sorted { $0.rawValue < $1.rawValue }
        return ContinueWithoutAwayOutcome(seats: m.players.map(\.id), remaining: remaining,
                                          minPlayers: m.game.info.minPlayers,
                                          gameResult: m.runtime.resultIfPlayersLeave(leaving))
    }

    /// "End the game" (the host kept playing without the away players, and the match ends): ends it now with
    /// exactly the result `continueWithoutAwayOutcome` showed, which is the game's own ending when it has one.
    /// Returns true if it ended it.
    @discardableResult
    func finishBeforeContinuingIfTooFew() -> Bool {
        guard let m = match, let result = continueWithoutAwayOutcome?.result else { return false }
        finish(m, result: result)
        return true
    }

    func playerLeftMatch(_ pid: PlayerID) {
        guard let m = match, !m.isFinished, m.active.contains(pid) else { return }
        defer { updateDiscoverability() }   // a seat given up is no longer someone to wait for
        m.active.remove(pid)
        m.bots.removeValue(forKey: pid)?.stop()
        apply(.playerLeft(pid), source: .system)
        guard match === m, !m.isFinished else { return }
        // Nobody left to play with: end it rather than leave the host stuck.
        if m.active.count < ContinueWithoutAwayOutcome.fewestToPlayOn(minPlayers: m.game.info.minPlayers) {
            let remaining = m.players.map(\.id).filter { m.active.contains($0) }
            finish(m, result: ContinueWithoutAwayOutcome.everyoneElseLeft(seats: m.players.map(\.id),
                                                                         remaining: remaining))
        }
    }

    /// Runs one input through the reducer, then views, effects and the game-over check.
    func apply(_ input: GameInput<Data>, source: InputSource) {
        guard let m = match, !m.isFinished else { return }
        if case .tick = input, m.clockPaused { return }   // a tick already queued when the clocks stopped
        if case .action = input, isRealtimeMatchPaused { return }   // paused: inputs would be stale
        let effects: [GameEffect]
        do {
            effects = try m.runtime.apply(input)
        } catch let error as GameError {
            reject(error.message, source: source, match: m)
            return
        } catch is DecodingError {
            NetworkLog.log("host: malformed action ignored")
            return
        } catch {
            NetworkLog.log("host: reducer error \(error)")
            reject("That didn't work", source: source, match: m)
            return
        }
        let result = m.runtime.result
        if !coalescesIntoTick(input, source: source, match: m, effects: effects, result: result) { broadcastViews(m) }
        for effect in effects { deliver(effect, match: m) }
        if let result { finish(m, result: result) } else { noteMatchChanged() }
    }

    /// Real-time games: a peer's plain input (e.g. Racing steering, ~30 per second per player) does not trigger
    /// its own encode-and-send of every view; the next tick, at most one tick interval later, carries the result
    /// and the ack. Keeps the host's main thread free for touches and rendering. Inputs with effects or a result,
    /// the host's own inputs (its screen should react at once) and anything while no tick loop runs are still
    /// broadcast immediately.
    private func coalescesIntoTick(_ input: GameInput<Data>, source: InputSource, match m: HostMatch,
                                   effects: [GameEffect], result: GameResult?) -> Bool {
        guard case .action = input, m.tickLoop != nil else { return false }
        switch source {
        case .peer, .bot: return effects.isEmpty && result == nil
        case .host, .system: return false
        }
    }

    private func reject(_ message: String, source: InputSource, match m: HostMatch) {
        switch source {
        case .host:
            m.localRuntime?.actionRejected(message)
            feedback.toast(message, style: .error)
        case let .peer(peer):
            send(.actionRejected(message: message), to: [peer])
        case let .bot(id):
            m.bots[id]?.actionRejected(message)
        case .system:
            NetworkLog.log("host: system input rejected: \(message)")
        }
    }

    // MARK: - Views

    /// Sends each changed private view, then the public view if it changed (private first, so a client never
    /// sees a new public view paired with a stale private one). `force` resends everything reliably.
    ///
    /// Unreliable views (real-time games: `sendsViewsUnreliably` with a `tickRate`) may be lost, so every
    /// `unreliableRefreshInterval` unchanged views are re-sent too. An event-driven game that asks for unreliable
    /// views gets reliable ones: with no steady tick stream a lost update would never be repaired.
    func broadcastViews(_ m: HostMatch, force: Bool = false) {
        viewSeq += 1
        let seq = viewSeq
        let info = m.game.info
        let unreliable = info.sendsViewsUnreliably && info.tickRate != nil && !force
        let mode: SendMode = unreliable ? .unreliable : .reliable
        var resend = force
        if unreliable {
            let now = ContinuousClock.now
            if now - m.lastUnreliableRefresh >= Self.unreliableRefreshInterval {
                m.lastUnreliableRefresh = now
                resend = true
            }
        }
        let connected = Set(transport.connectedPeers)
        var localPriv: Data?, localPub: Data?
        var botPriv: [PlayerID: Data] = [:]
        for p in m.players where m.active.contains(p.id) {
            guard let priv = try? m.runtime.privateViewData(for: p.id) else {
                NetworkLog.log("host: could not encode private view for \(p.id)")
                continue
            }
            let changed = priv != m.lastPrivate[p.id]
            m.lastPrivate[p.id] = priv
            if p.id == me.id {
                if changed { localPriv = priv }
            } else if m.bots[p.id] != nil {
                if changed { botPriv[p.id] = priv }
            } else if changed || resend, let peer = peerOfPlayer[p.id] {
                send(.privateView(priv, seq: seq), to: [peer], mode: mode, connected: connected)
            }
        }
        if let pub = try? m.runtime.publicViewData() {
            let changed = pub != m.lastPublic
            m.lastPublic = pub
            if changed {
                localPub = pub
                for watcher in m.habitWatchers.values { watcher.observe(publicView: pub) }
            }
            if changed || resend {
                send(.publicView(pub, seq: seq), to: activePeers(m), mode: mode, connected: connected)
            }
        } else {
            NetworkLog.log("host: could not encode public view")
        }
        if localPub != nil || localPriv != nil { deliverLocal(m, publicView: localPub, privateView: localPriv) }
        for p in m.players {
            guard let bot = m.bots[p.id], m.active.contains(p.id), match === m else { continue }
            let priv = botPriv[p.id]
            guard localPub != nil || priv != nil else { continue }
            do {
                try bot.receive(publicView: localPub, privateView: priv)
            } catch {
                NetworkLog.log("host: bot \(p.id) rejected views: \(error)")
            }
        }
    }

    /// Feeds the host's own runtime and queues any auto actions it returns.
    func deliverLocal(_ m: HostMatch, publicView: Data?, privateView: Data?) {
        guard let local = m.localRuntime else { return }
        do {
            for action in try local.receive(publicView: publicView, privateView: privateView) {
                local.sendAction(action)
            }
        } catch {
            NetworkLog.log("host: local runtime rejected views: \(error)")
        }
    }

    // MARK: - Effects and time

    func deliver(_ effect: GameEffect, match m: HostMatch) {
        switch effect {
        case let .scheduleTick(after):
            scheduleTick(after: after, match: m)
        case .announce:
            send(.effect(effect), to: activePeers(m))
            surface(effect)
        case let .haptic(_, players):
            var seen = Set<PlayerID>()
            let targets = (players.isEmpty ? m.players.map(\.id) : players)
                .filter { m.active.contains($0) && seen.insert($0).inserted }
            if targets.contains(me.id) { surface(effect) }
            send(.effect(effect), to: targets.compactMap { $0 == me.id ? nil : peerOfPlayer[$0] })
        }
    }

    private func scheduleTick(after: TimeInterval, match m: HostMatch) {
        m.scheduledTick?.cancel()
        m.scheduledTickGeneration += 1
        let generation = m.scheduledTickGeneration
        // `max` maps NaN to 0; the upper clamp keeps `Duration` from trapping on huge or infinite delays.
        let delay = min(max(0, after), Self.maxScheduledTickDelay)
        m.scheduledTickDelay = delay
        m.scheduledTickWaited = 0
        guard !m.clockPaused else { return }   // waits for `resumeClocks`
        armScheduledTick(m, wait: delay, generation: generation)
    }

    /// Starts the wait for the pending scheduled tick. `elapsed` is what it waited in all, paused time excluded.
    private func armScheduledTick(_ m: HostMatch, wait: TimeInterval, generation: Int) {
        let start = ContinuousClock.now
        m.scheduledTickStart = start
        m.scheduledTick = Task { [weak self, weak m] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self, let m else { return }
            let waited = m.scheduledTickWaited + (ContinuousClock.now - start).timeInterval
            let elapsed = Self.clampedScheduledElapsed(waited, delay: m.scheduledTickDelay ?? wait)
            self.pump.perform { [weak self] in self?.fireScheduledTick(m, generation: generation, elapsed: elapsed) }
        }
    }

    func fireScheduledTick(_ m: HostMatch, generation: Int, elapsed: TimeInterval) {
        guard match === m, !m.isFinished, !m.clockPaused, m.scheduledTickGeneration == generation,
              m.scheduledTickDelay != nil else { return }
        m.scheduledTickDelay = nil
        m.scheduledTick = nil
        m.scheduledTickWaited = 0
        apply(.tick(elapsed: elapsed), source: .system)
    }

    /// Real-time games: deliver `.tick` at `tickRate`, with the actually measured elapsed time (a gap long enough
    /// to mean the app was suspended reports one ordinary interval instead: `clampedTickElapsed`). A game played at
    /// a `GameInfo.timeScale` hears game seconds: the measured time at that rate, a tick every game step.
    private func startTickLoop(_ m: HostMatch) {
        guard let rate = m.game.info.tickRate, rate > 0 else { return }   // also rejects NaN
        guard m.tickLoop == nil, !m.clockPaused else { return }
        let clockRate = m.game.info.clockRate
        let interval = Self.tickInterval(rate: rate, clockRate: clockRate)
        m.tickLoop = Task { [weak self, weak m] in
            let clock = ContinuousClock()
            var last = clock.now
            var next = last
            while !Task.isCancelled {
                next = next.advanced(by: .seconds(interval))
                try? await Task.sleep(until: next, clock: .continuous)
                guard !Task.isCancelled, let self, let m, self.match === m, !m.isFinished else { return }
                let now = clock.now
                let elapsed = Self.clampedTickElapsed((now - last).timeInterval, interval: interval) * clockRate
                last = now
                // After a long suspension (app backgrounded) don't fire a burst of catch-up ticks.
                if (now - next).timeInterval > interval * 3 { next = now }
                self.pump.perform { [weak self] in
                    guard let self else { return }
                    self.apply(.tick(elapsed: elapsed), source: .system)
                    self.tickBots(m, elapsed: elapsed)
                }
            }
        }
    }
}
