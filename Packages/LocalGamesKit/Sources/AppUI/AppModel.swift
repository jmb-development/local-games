import Foundation
import GameCore
import Networking
import Observation

/// Screens pushed on the home navigation stack.
public enum AppRoute: Hashable, Sendable {
    /// Name the session (optionally with a game already chosen), then open the lobby.
    case hostSetup(gameID: String?)
    /// Browse for nearby hosts.
    case join
    /// Find the host of the saved rejoin record (`AppModel.rejoinOffer`) and join it again.
    case rejoin
}

/// The session currently on screen. Identifiable so it can drive `fullScreenCover(item:)`.
public struct ActiveSession: Identifiable {
    /// Unique per session started in this app run.
    public let id: Int
    /// The live session (a `HostSession` or `ClientSession`).
    public let session: any PlaySession

    /// The session as a host, if this device hosts it.
    @MainActor public var host: HostSession? { session as? HostSession }
    /// The session as a client, if this device joined it.
    @MainActor public var client: ClientSession? { session as? ClientSession }
}

/// App-wide state behind `RootView`: the profile, the game list, navigation, and the session in progress.
///
/// Pure Swift (no SwiftUI), so hosting, solo play, joining and leaving are unit-tested on Linux with
/// `InMemoryNetwork`. On device `makeHostTransport` returns a `DirectLinkTransport` in the host role.
@MainActor
@Observable
public final class AppModel {
    /// Creates the transport a hosted session advertises on: `(displayName, sessionName) -> Transport`.
    public typealias HostTransportFactory = @MainActor (_ displayName: String, _ sessionName: String) -> any Transport

    /// The local player's profile (always sanitized).
    public private(set) var profile: PlayerProfile
    /// Every game the app offers, in catalog order.
    public let games: [AnyGame]
    /// The home navigation stack.
    public var path: [AppRoute] = []
    /// The session being shown full screen, if any.
    public var activeSession: ActiveSession?
    /// A game being started from a sheet on Home (vs Computer, solo): its curtain ("Starting …", see `GameCurtain`)
    /// covers Home while the sheet slides away, until the session's own identical curtain is on screen. Cleared by
    /// the session screen, by `closeSession`, or by Home when the game could not start.
    public var launchingGame: AnyGame?
    /// The home screen's category / player-count filter.
    public var filter = CatalogFilter()
    /// Whether experimental games (Home's Labs section) are listed and hostable. Off by default; saved in
    /// `preferences` when the model has one.
    /// Always off where `labsAvailable` is false (App Store builds).
    public var showsExperimentalGames: Bool {
        didSet {
            if showsExperimentalGames && !labsAvailable { showsExperimentalGames = false; return }
            preferences?.set(showsExperimentalGames, forKey: Self.experimentalGamesKey)
        }
    }
    /// Whether Labs (experimental games) and the switch for it exist at all: debug builds and `--labs` TestFlight
    /// builds only, so an App Store build can't host or browse a Labs game. It can still join one a TestFlight friend hosts.
    public let labsAvailable: Bool
    /// The `UserDefaults` key for `showsExperimentalGames`.
    public static let experimentalGamesKey = "LocalGames.showExperimentalGames"
    /// Testing aid: made-up lag on nearby (radio) games, to feel a FaceTime game with everyone in one room. Every
    /// phone in the game should have it on. Never applies to SharePlay; saved in `preferences`. Always off where
    /// `labsAvailable` is false, and only applied while `showsExperimentalGames` is on (where its picker shows).
    public var simulatedLag: SimulatedLag {
        didSet {
            if simulatedLag != .off && !labsAvailable { simulatedLag = .off; return }
            preferences?.set(simulatedLag.rawValue, forKey: Self.simulatedLagKey)
        }
    }
    /// The lag nearby games actually get now: `simulatedLag`, unless Labs is off or hidden.
    public var activeSimulatedLag: SimulatedLag {
        labsAvailable && showsExperimentalGames ? simulatedLag : .off
    }
    /// The `UserDefaults` key for `simulatedLag`.
    public static let simulatedLagKey = "LocalGames.simulatedLag"
    /// A client transport for the Join and Rejoin screens (nil where no radio exists).
    public func makeNearbyClient() -> (any NearbyTransport)? {
        if let nearbyClientForTests { return nearbyClientForTests() }
        return NearbyRadio.make(displayName: profile.name, role: .client)
    }
    /// Stand in for the radio, and for the clock sessions time their waits on, in tests.
    @ObservationIgnored var nearbyClientForTests: (@MainActor () -> (any NearbyTransport)?)?
    @ObservationIgnored var sessionClockForTests: (any SessionClock)?
    /// True in a debug build, or a Release build made with the `KTG_LABS` flag (`scripts/testflight.sh --labs`):
    /// these get Labs and testing aids like `simulatedLag`. A plain Release build (the one for the App Store) is
    /// false. A compile-time flag, not a runtime check, because App Review runs builds in the same sandbox as
    /// TestFlight and a runtime check would show them Labs.
    public nonisolated static let isTestBuild: Bool = {
        #if DEBUG || KTG_LABS
        return true
        #else
        return false
        #endif
    }()
    /// Everyone seen in the current session (lobby and match rosters), so standings can name players who left.
    public private(set) var knownPlayers: [PlayerID: PlayerInfo] = [:]
    /// What the last finished vs-computer match did to the player's level and record (results screen).
    public private(set) var lastComputerOutcome: ComputerMatchOutcome?
    /// Bumps whenever a computer record is saved, so views showing records refresh.
    public private(set) var computerRecordsVersion = 0
    /// A nearby game this phone was in a moment ago and may get back into ("Rejoin Ava's game?"): the saved
    /// `RejoinRecord` while it is fresh and no session is on screen. Refreshed at launch, when a session closes and by
    /// `refreshRejoinOffer()` (Home, coming back to the foreground).
    public private(set) var rejoinOffer: RejoinRecord?
    /// The games this phone has played a match of (the lobby's how-to card starts closed for them). Saved in
    /// `preferences` when the model has one.
    public private(set) var playedGames: PlayedGames

    @ObservationIgnored private let store: any ProfileStore
    @ObservationIgnored private let preferences: UserDefaults?
    @ObservationIgnored private let computerRecords: any ComputerRecordStore
    @ObservationIgnored private let habitStore: any PlayerHabitStore
    /// The running vs-computer session's difficulty and adaptive gain (to count a quit as a loss).
    @ObservationIgnored private var computerMatch: (session: HostSession, difficulty: BotDifficulty, gain: Double)?
    @ObservationIgnored private let makeHostTransport: HostTransportFactory
    @ObservationIgnored private var nextSessionID = 1
    @ObservationIgnored private let rejoinStore: any RejoinStore
    @ObservationIgnored private let now: () -> Date

    /// Creates the model, loading (or creating and saving) the profile from `store`.
    /// - Parameter hostTransport: how hosted sessions get their transport; defaults to `DirectLinkTransport` where
    ///   Network.framework exists, otherwise a private in-memory transport.
    /// - Parameter computerRecords: where vs-computer levels and records live; in memory unless given (the app
    ///   passes a `UserDefaultsComputerRecordStore`).
    /// - Parameter labsAvailable: whether Labs exists in this build (`isTestBuild` unless given).
    /// - Parameter rejoin: where the rejoin record lives; in `preferences` when given, else in memory.
    /// - Parameter now: the wall clock, for the rejoin record's age (tests pass their own).
    /// - Parameter learnedHabits: where what computer players learned about the player lives; by default next to
    ///   `computerRecords` (the same `UserDefaults` when that is a `UserDefaultsComputerRecordStore`, else memory).
    public init(games: [AnyGame], store: any ProfileStore, computerRecords: (any ComputerRecordStore)? = nil,
                learnedHabits: (any PlayerHabitStore)? = nil, hostTransport: HostTransportFactory? = nil,
                preferences: UserDefaults? = nil, labsAvailable: Bool = AppModel.isTestBuild,
                rejoin: (any RejoinStore)? = nil, now: @escaping () -> Date = { Date() }) {
        self.games = games
        self.store = store
        self.preferences = preferences
        self.labsAvailable = labsAvailable
        self.showsExperimentalGames = labsAvailable && (preferences?.bool(forKey: Self.experimentalGamesKey) ?? false)
        self.simulatedLag = labsAvailable
            ? preferences?.string(forKey: Self.simulatedLagKey).flatMap(SimulatedLag.init(rawValue:)) ?? .off
            : .off
        self.computerRecords = computerRecords ?? InMemoryComputerRecordStore()
        if let learnedHabits {
            habitStore = learnedHabits
        } else if let defaults = (computerRecords as? UserDefaultsComputerRecordStore)?.defaults {
            habitStore = UserDefaultsPlayerHabitStore(defaults: defaults)
        } else {
            habitStore = InMemoryPlayerHabitStore()
        }
        self.profile = store.loadOrCreate()
        self.makeHostTransport = hostTransport ?? AppModel.defaultHostTransport
        self.rejoinStore = rejoin ?? preferences.map { UserDefaultsRejoinStore(defaults: $0) } ?? InMemoryRejoinStore()
        self.now = now
        self.playedGames = PlayedGames.load(from: preferences)
        refreshRejoinOffer()
    }

    /// The player this device announces.
    public var me: PlayerInfo { profile.playerInfo }

    /// The games this player can browse and host: the catalog minus experimental games unless they're turned on.
    /// Joining still accepts any catalog game, so a friend hosting an experimental game can always be joined.
    public var visibleGames: [AnyGame] {
        showsExperimentalGames ? games : games.filter { !$0.info.isExperimental }
    }

    /// Visible games passing `filter`.
    public var filteredGames: [AnyGame] { filter.apply(to: visibleGames) }

    /// Visible games grouped into Home's sections (used when no filter is set).
    public var homeSections: [HomeSectionGroup] {
        HomeSection.group(visibleGames, showExperimental: showsExperimentalGames)
    }

    /// Category chips worth showing for the visible games.
    public var categories: [GameCategory] { CatalogFilter.categories(in: visibleGames.map(\.info)) }

    /// The game with this id.
    public func game(id: String?) -> AnyGame? {
        guard let id else { return nil }
        return games.first { $0.id == id }
    }

    // MARK: - Profile

    /// Updates and saves the profile. Invalid input falls back (empty name keeps the old one, an unknown avatar
    /// keeps the old one). A session already running keeps the info it was started with; the change applies to
    /// the next session hosted or joined.
    public func updateProfile(name: String, avatar: String, favoriteColorIndex: Int? = nil, look: AvatarLook? = nil) {
        var updated = profile
        if let clean = PlayerProfile.sanitizedName(name) { updated.name = clean }
        if PlayerProfile.isValidAvatar(avatar) { updated.avatar = avatar }
        if let c = favoriteColorIndex { updated.favoriteColorIndex = PlayerTint.wrappedIndex(c) }
        if let look { updated.look = look }
        updated = updated.sanitized()
        guard updated != profile else { return }
        profile = updated
        store.save(updated)
    }

    // MARK: - Played games

    /// True when this phone has played a match of `gameID`.
    public func hasPlayed(gameID: String) -> Bool { playedGames.contains(gameID) }

    /// Records that a match of `gameID` started on this phone (call when a match begins).
    public func markPlayed(gameID: String) {
        guard playedGames.insert(gameID) else { return }
        playedGames.save(to: preferences)
    }

    // MARK: - Sessions

    /// Longest session name kept (player names are shorter, so "<name>'s game" always fits).
    public static let maxSessionNameLength = 40

    /// Hosts a session for nearby phones and shows its lobby. Preselects `gameID` if given.
    /// A blank (or invisible) name falls back to "<name>'s game".
    @discardableResult
    public func host(sessionName: String, gameID: String? = nil) -> HostSession {
        let name = PlayerProfile.sanitizedText(sessionName, maxLength: Self.maxSessionNameLength)
            ?? profile.defaultSessionName
        let radio = makeHostTransport(profile.name, name)
        // Fresh for this game and advertised, so a friend's phone that was closed mid-game finds this host again
        // (`RejoinRecord`) without the host's lasting player id going out to everyone nearby.
        let rejoinToken = HostSession.makeRejoinToken()
        if let nearby = radio as? any NearbyTransport { nearby.rejoinToken = rejoinToken }
        let transport = withSimulatedLag(radio)
        let session = HostSession(transport: transport, me: me, sessionName: name, games: visibleGames,
                                  rejoinToken: rejoinToken)
        if let gameID { session.selectGame(gameID) }
        learnHabits(in: session)
        followIfReplaced(session)
        present(session)
        return session
    }

    /// Starts `game` alone on this phone (no radio). Returns `nil` if the game can't be played solo.
    @discardableResult
    public func playSolo(_ game: AnyGame) -> HostSession? {
        guard game.info.supportsSolo else { return nil }
        let session = HostSession.solo(me: me, games: [game], sessionName: "\(game.info.title) solo")
        session.selectGame(game.id)
        guard session.startGame() else {
            session.leave()
            return nil
        }
        present(session)
        return session
    }

    // MARK: - Learn

    /// The game has a Learn lesson: steps in `LessonCatalog`, and a way to play them (computer players to learn
    /// against, or a walk-through of its own, `AnyGame.hasLessonDemo`).
    public func hasLesson(_ game: AnyGame) -> Bool {
        guard !LessonCatalog.steps(for: game.id).isEmpty else { return false }
        #if os(iOS)
        if game.hasLessonDemo { return true }
        #endif
        return game.supportsBots
    }

    /// Starts `game`'s Learn lesson: a match on this phone against the fewest easy computer players, who wait
    /// (real-time games) until the lesson brings them in. The session container shows the steps
    /// (`LessonCoachOverlay`). Nothing is recorded against the computer. `nil` for a game without computer players
    /// (its lesson is a walk-through, `AnyGame.makeLessonDemo`).
    @discardableResult
    public func playLesson(_ game: AnyGame) -> HostSession? {
        guard let support = game.info.botSupport,
              let session = HostSession.lesson(me: me, game: game, opponents: support.opponents.lowerBound) else {
            return nil
        }
        guard session.startGame() else {
            session.leave()
            return nil
        }
        present(session)
        return session
    }

    // MARK: - Computer opponents

    /// Games that offer computer opponents, in catalog order.
    public var botGames: [AnyGame] { visibleGames.filter(\.supportsBots) }

    /// This player's level and record against the computer in `gameID` (a fresh record if none is stored).
    public func computerRecord(gameID: String) -> ComputerRecord {
        _ = computerRecordsVersion   // observed, so views refresh after a save
        return computerRecords.record(gameID: gameID, player: profile.id) ?? ComputerRecord()
    }

    /// The bot strength `difficulty` means for this player in `gameID` (adaptive uses their stored level).
    /// Also what a LAN host's "Add computer player" uses.
    public func botSkill(_ difficulty: BotDifficulty, gameID: String?) -> BotSkill {
        guard let gameID else { return difficulty.skill(adaptiveLevel: AdaptiveDifficulty.startingLevel) }
        return difficulty.skill(adaptiveLevel: computerRecord(gameID: gameID).level)
    }

    /// The difficulty the setup sheet starts with: the last one picked, if `game` still offers it.
    public func suggestedDifficulty(for game: AnyGame) -> BotDifficulty {
        computerRecord(gameID: game.id).lastDifficulty.offered(by: game.info)
    }

    /// The opponent count the setup sheet starts with: the last one picked if still allowed, else the game's
    /// default.
    public func suggestedOpponents(for game: AnyGame) -> Int {
        guard let support = game.info.botSupport else { return 1 }
        if let last = computerRecord(gameID: game.id).lastOpponents, support.opponents.contains(last) { return last }
        return support.defaultOpponents
    }

    /// Starts `game` offline against `opponents` computer players (clamped to the game's range) and shows it,
    /// like `playSolo`. No radio, no Local Network prompt: works in airplane mode. After every match the
    /// player's record is updated (and, for `.adaptive`, their level, which also applies to the rematch).
    /// Leaving mid-match counts as a loss (see `leaveSession`). `.adaptive` becomes
    /// `BotDifficulty.fixedFallback` for games that don't adapt (`BotSupport.adaptsLevel`).
    /// Returns `nil` if the game has no computer players. `seed`: a fixed match, for tests and screenshots.
    @discardableResult
    public func playVsComputer(_ game: AnyGame, opponents: Int? = nil, difficulty requested: BotDifficulty = .adaptive,
                               seed: UInt64? = nil) -> HostSession? {
        guard let support = game.info.botSupport else { return nil }
        let difficulty = requested.offered(by: game.info)
        let count = min(max(opponents ?? suggestedOpponents(for: game), support.opponents.lowerBound),
                        support.opponents.upperBound)
        var record = computerRecord(gameID: game.id)
        if record.lastDifficulty != difficulty || record.lastOpponents != count {
            record.lastDifficulty = difficulty
            record.lastOpponents = count
            saveComputerRecord(record, gameID: game.id)
        }
        guard let session = HostSession.vsComputer(me: me, game: game, opponents: count,
                                                   skill: difficulty.skill(adaptiveLevel: record.level)) else { return nil }
        let player = profile.id
        learnHabits(in: session)
        session.onMatchFinished = { [weak self, weak session] finished, result in
            guard let self else { return }
            let insight = session.flatMap { self.saveLearnedHabits(from: $0, game: finished) }
            let suggested = self.learnedHabits(gameID: finished.id).flatMap { finished.habitLearner?.suggestedLevel($0) }
            let before = self.computerRecords.record(gameID: finished.id, player: player) ?? ComputerRecord()
            let after = AdaptiveDifficulty.record(before, after: result, for: player, difficulty: difficulty,
                                                  gainScale: support.adaptiveGain, suggestedLevel: suggested)
            self.saveComputerRecord(after, gameID: finished.id)
            self.lastComputerOutcome = ComputerMatchOutcome(
                gameID: finished.id, difficulty: difficulty,
                performance: AdaptiveDifficulty.performance(of: player, in: result), before: before, after: after,
                learningInsight: insight)
            if difficulty == .adaptive { session?.setAllBotSkills(BotSkill(level: after.level)) }
        }
        guard session.startGame(seed: seed) else {
            session.leave()
            return nil
        }
        present(session)
        computerMatch = (session, difficulty, support.adaptiveGain)
        return session
    }

    /// True while a vs-computer match is being played: leaving now counts as a loss.
    public var isMidComputerMatch: Bool {
        guard let host = activeSession?.session as? HostSession, host.isVsComputer,
              computerMatch?.session === host, case .playing = host.phase else { return false }
        return true
    }

    /// Counts quitting a running vs-computer match as a loss (and, for Adaptive, lowers the level).
    private func recordComputerForfeit() {
        guard isMidComputerMatch, let match = computerMatch, match.session === activeSession?.session,
              case let .playing(game, _) = match.session.phase else { return }
        let before = computerRecord(gameID: game.id)
        let after = AdaptiveDifficulty.recordQuit(before, difficulty: match.difficulty, gainScale: match.gain)
        saveComputerRecord(after, gameID: game.id)
        _ = saveLearnedHabits(from: match.session, game: game)
    }

    // MARK: - What the computer learned

    /// What computer players have learned about this player's habits in `gameID` (`nil`: nothing, or the game's
    /// bots don't learn, or it was stored by an older version of the game).
    public func learnedHabits(gameID: String) -> LearnedHabits? {
        _ = computerRecordsVersion
        guard let learner = game(id: gameID)?.habitLearner,
              let stored = habitStore.habits(gameID: gameID, player: profile.id), learner.isCurrent(stored) else { return nil }
        return stored
    }

    /// How many matches the computer has learned this player's habits from in `gameID`.
    public func learnedMatches(gameID: String) -> Int { learnedHabits(gameID: gameID)?.matches ?? 0 }

    /// Forgets everything the computer learned about this player in `gameID`.
    public func resetLearnedHabits(gameID: String) {
        habitStore.removeHabits(gameID: gameID, player: profile.id)
        computerRecordsVersion += 1
    }

    /// Lets the session's computer players learn this player's habits (and know what was learned before).
    private func learnHabits(in session: HostSession) {
        let player = profile.id
        session.learnsHabitsOf = [player]
        session.knownHabits = { [weak self] gameID, id in
            guard let self, id == player else { return nil }
            return self.learnedHabits(gameID: gameID)
        }
        if session.onMatchFinished == nil {
            // A hosted session: keep what was learned in matches that had computer players.
            session.onMatchFinished = { [weak self, weak session] finished, _ in
                guard let self, let session else { return }
                _ = self.saveLearnedHabits(from: session, game: finished)
            }
        }
    }

    /// Saves what the session's bots learned this match; returns the results-card line, if any.
    private func saveLearnedHabits(from session: HostSession, game: AnyGame) -> String? {
        guard let learner = game.habitLearner, let learned = session.learnedHabits(for: profile.id) else { return nil }
        let before = learnedHabits(gameID: game.id)
        habitStore.save(learned, gameID: game.id, player: profile.id)
        computerRecordsVersion += 1
        return learner.insight(before: before, after: learned)
    }

    private func saveComputerRecord(_ record: ComputerRecord, gameID: String) {
        computerRecords.save(record, gameID: gameID, player: profile.id)
        computerRecordsVersion += 1
    }

    /// Joins the host at `host` over an already-connected (or connecting) `transport` and shows the lobby. From
    /// the host's welcome on, a `RejoinRecord` is kept so the game can be found again if the app is closed.
    /// `rejoining` is the record this join came from (`AppRoute.rejoin`): the host puts the player back into the
    /// match if their seat is still held, else in the lobby with a note that the round went on without them.
    @discardableResult
    public func join(transport: any Transport, host: PeerID, rejoining: RejoinRecord? = nil) -> ClientSession {
        let session = ClientSession(transport: withSimulatedLag(transport), me: me, games: games, host: host,
                                    rejoiningMatchID: rejoining?.matchID)
        takeOverIfNeeded(session)
        present(session)
        session.onProgress = { [weak self] client in self?.recordProgress(of: client) }
        recordProgress(of: session)   // an in-memory host may have answered already
        return session
    }

    // MARK: - Passing the host on (`HostTakeover`)

    /// If `client`'s host drops while this phone is the stand-in, this phone goes on hosting the game, on the same
    /// screen.
    private func takeOverIfNeeded(_ client: ClientSession) {
        client.onTakeOver = { [weak self, weak client] game in
            guard let self, let client, self.activeSession?.session === client else { return }
            let transport: any Transport
            if let call = client.transport as? SharePlayTransport {
                client.retire()
                call.becomeHost()
                transport = call
            } else {
                client.retire()
                client.transport.stop()
                let radio = self.makeHostTransport(self.profile.name, game.lobby.sessionName)
                if let nearby = radio as? any NearbyTransport { nearby.rejoinToken = game.lobby.rejoinToken }
                transport = self.withSimulatedLag(radio)
            }
            let host = HostSession(takingOver: game, transport: transport, me: self.me, games: self.games,
                                   clock: self.sessionClockForTests)
            self.learnHabits(in: host)
            if client.isInBackground { host.enterBackground() }
            self.followIfReplaced(host)
            self.swapSession(host)
        }
    }

    /// If another phone took over from `host` while it was away, this phone joins that one, on the same screen.
    private func followIfReplaced(_ host: HostSession) {
        host.onYield = { [weak self, weak host] game in
            guard let self, let host, self.activeSession?.session === host else { return }
            let transport: any Transport
            if let call = host.transport as? SharePlayTransport {
                call.becomeClient()
                transport = call
            } else {
                host.transport.stop()
                guard let radio = self.makeNearbyClient() else { return self.closeSession() }
                transport = self.withSimulatedLag(radio)
            }
            let client = ClientSession(following: game, transport: transport, me: self.me, games: self.games,
                                       clock: self.sessionClockForTests)
            if host.isInBackground { client.enterBackground() }
            self.takeOverIfNeeded(client)
            self.swapSession(client)
            client.onProgress = { [weak self] client in self?.recordProgress(of: client) }
        }
    }

    /// Puts `session` in the place of the one on screen, which has already ended quietly. The screen stays up.
    private func swapSession(_ session: any PlaySession) {
        guard let current = activeSession else { return }
        remember(session.lobby.players)
        activeSession = ActiveSession(id: current.id, session: session)
    }

    /// Who would host if this phone's player left now; `nil` when leaving would end the game (or this isn't the host).
    public var standIn: PlayerInfo? { activeSession?.host?.standIn }

    /// Leaves a game this phone hosts and lets the stand-in go on with it. Ends it for everyone if nobody can.
    public func leaveToStandIn() {
        saveHostedHabitsOnLeave()
        rejoinStore.clear()
        activeSession?.host?.leaveToStandIn()
        closeSession()
    }

    // MARK: - Rejoining

    /// Re-reads the saved rejoin record: offered while fresh and nothing is on screen; a stale one is forgotten.
    public func refreshRejoinOffer() {
        guard let record = rejoinStore.load() else {
            if rejoinOffer != nil { rejoinOffer = nil }
            return
        }
        guard record.isFresh(at: now()) else {
            rejoinStore.clear()
            if rejoinOffer != nil { rejoinOffer = nil }
            return
        }
        let offer = activeSession == nil ? record : nil
        if rejoinOffer != offer { rejoinOffer = offer }
    }

    /// "Not now" on the rejoin card: forgets the record.
    public func dismissRejoinOffer() {
        rejoinStore.clear()
        rejoinOffer = nil
    }

    /// The app is going to the background, which is where every kill comes from: re-save the rejoin record with
    /// the time now, so a phone closed deep into a long match (Chess can take half an hour) still gets "Rejoin" for
    /// the next ten minutes. A host whose game can go on without it (`standIn`) keeps one too: closed and reopened,
    /// it finds its seat with the new host.
    public func sceneDidEnterBackground() {
        if let host = activeSession?.host {
            if host.standIn != nil, let token = host.lobby.rejoinToken {
                rejoinStore.save(RejoinRecord(rejoinToken: token, sessionName: host.lobby.sessionName,
                                              matchID: host.currentMatchID, savedAt: now()))
            } else {
                rejoinStore.clear()   // closed now, the game is over
            }
        }
        guard let client = activeSession?.client else { return }
        recordProgress(of: client)
    }

    /// Keeps the rejoin record in step with a joined session: saved (with the current match) while the session
    /// lives, kept after a lost connection (that is when it is wanted), cleared by any other ending.
    private func recordProgress(of client: ClientSession) {
        guard activeSession?.session === client else { return }
        if client.phase == .disconnected {
            guard client.endReason == .lostConnection else {
                rejoinStore.clear()
                return
            }
        }
        // Only a game that advertises a token can be found again (not FaceTime, not an older host).
        guard client.hasJoined, let token = client.lobby.rejoinToken, !token.isEmpty else { return }
        rejoinStore.save(RejoinRecord(rejoinToken: token, sessionName: client.lobby.sessionName,
                                      matchID: client.currentMatchID, savedAt: now()))
    }

    /// `transport`, behind the simulated lag when it is on (`activeSimulatedLag`).
    private func withSimulatedLag(_ transport: any Transport) -> any Transport {
        guard let settings = activeSimulatedLag.settings else { return transport }
        return LaggedTransport(wrapping: transport, settings: settings)
    }

    // MARK: - SharePlay (FaceTime)

    /// The SharePlay transport of the session on screen, if it runs over SharePlay rather than the local radio.
    public var sharePlayTransport: SharePlayTransport? {
        guard let session = activeSession?.session else { return nil }
        return ((session as? HostSession)?.transport ?? (session as? ClientSession)?.transport) as? SharePlayTransport
    }

    /// True when the session on screen is played over SharePlay (a FaceTime or Messages group).
    public var isOnSharePlay: Bool { sharePlayTransport != nil }

    /// Why the last SharePlay game closed by itself (the call or SharePlay ended); Home shows it once.
    public var sharePlayNotice: String?

    /// Hosts a session over SharePlay on `transport` (role `.host`) and shows its lobby. Everyone else in the
    /// group session joins it automatically. A blank name falls back to "<name>'s game".
    @discardableResult
    public func hostOverSharePlay(_ transport: SharePlayTransport, sessionName: String, gameID: String? = nil) -> HostSession {
        let name = PlayerProfile.sanitizedText(sessionName, maxLength: Self.maxSessionNameLength)
            ?? profile.defaultSessionName
        watchSharePlayEnd(transport)
        let session = HostSession(transport: transport, me: me, sessionName: name, games: visibleGames)
        if let gameID, game(id: gameID)?.info.supportsMultiplayer == true { session.selectGame(gameID) }
        learnHabits(in: session)
        followIfReplaced(session)
        present(session)
        return session
    }

    /// Joins the SharePlay host on `transport` (role `.client`) and shows the lobby; the transport finds the
    /// host by itself, so there is no browsing screen.
    @discardableResult
    public func joinOverSharePlay(_ transport: SharePlayTransport) -> ClientSession {
        watchSharePlayEnd(transport)
        let session = ClientSession(transport: transport, me: me, games: games)
        takeOverIfNeeded(session)
        present(session)
        return session
    }

    private func watchSharePlayEnd(_ transport: SharePlayTransport) {
        sharePlayNotice = nil
        transport.onEnded = { [weak self, weak transport] in
            guard let self, let transport, self.sharePlayTransport === transport,
                  let session = self.activeSession?.session else { return }
            // A client that was already told why (e.g. "The host ended the session") keeps that screen.
            guard session.phase != .disconnected else { return }
            self.sharePlayNotice = "SharePlay ended, so the game did too."
            self.closeSession()
        }
    }

    /// Leaves the current session (ending it for everyone when hosting) and returns home. A proper Leave forgets
    /// the rejoin record.
    public func leaveSession() {
        recordComputerForfeit()
        saveHostedHabitsOnLeave()
        rejoinStore.clear()
        closeSession()   // leaves first, then clears
    }

    /// A LAN or SharePlay host leaving mid-match with computer players at the table still keeps what the bots
    /// learned so far (vs Computer is handled by `recordComputerForfeit`).
    private func saveHostedHabitsOnLeave() {
        guard let host = activeSession?.session as? HostSession, !host.isVsComputer,
              case let .playing(game, _) = host.phase else { return }
        _ = saveLearnedHabits(from: host, game: game)
    }

    /// Returns home after the session already ended (e.g. from the "disconnected" screen). If the session is somehow
    /// still live it is left first (`leave()` is idempotent), so a closed session never keeps the radio running.
    public func closeSession() {
        activeSession?.session.leave()
        activeSession = nil
        launchingGame = nil
        knownPlayers = [:]
        lastComputerOutcome = nil
        computerMatch = nil
        refreshRejoinOffer()   // back home after a lost connection: offer to rejoin
    }

    /// Records players so they can still be named after they leave (call on lobby and phase changes).
    public func remember(_ players: [PlayerInfo]) {
        // Only write on change: every write notifies observers, and views call this from `onChange`.
        for p in players where knownPlayers[p.id] != p { knownPlayers[p.id] = p }
    }

    /// Everyone to name on the standings screen: the current lobby first, then anyone remembered.
    public func rosterForStandings(lobby: [PlayerInfo]) -> [PlayerInfo] {
        let inLobby = Set(lobby.map(\.id))
        return lobby + knownPlayers.values.filter { !inLobby.contains($0.id) }.sorted { $0.id < $1.id }
    }

    private func present(_ session: any PlaySession) {
        activeSession?.session.leave()
        // Starting something else: an older game is no longer one to rejoin (a join saves its own record).
        rejoinStore.clear()
        rejoinOffer = nil
        knownPlayers = [:]
        lastComputerOutcome = nil
        computerMatch = nil
        remember(session.lobby.players)
        if let clock = sessionClockForTests {
            (session as? HostSession)?.clock = clock
            (session as? ClientSession)?.clock = clock
        }
        activeSession = ActiveSession(id: nextSessionID, session: session)
        nextSessionID += 1
        path = []
    }

    private static func defaultHostTransport(displayName: String, sessionName: String) -> any Transport {
        NearbyRadio.make(displayName: displayName, role: .host(sessionName: sessionName))
            ?? InMemoryNetwork().addPeer(named: displayName)
    }
}

public extension PlaySession {
    /// True for a session only this phone plays in: solo, or against computer players (`vsComputer`). Its
    /// screens offer "Home" instead of a lobby and leaving never ends anything for anyone else.
    var isOffline: Bool { lobby.maxPlayers == 1 || (self as? HostSession)?.isVsComputer == true }
}

/// Lobby wording shared by the host and client screens.
public enum LobbyText {
    /// "Just you", "2 players", "3 of 4 players" (when the selected game caps it), or "5 players (max 4)" when
    /// more people are in the lobby than the selected game allows.
    public static func playerCount(_ lobby: LobbyState, game: GameInfo? = nil) -> String {
        let n = lobby.players.count
        if n == 1 { return "Just you" }
        if let game, game.maxPlayers > 1 {
            if n > game.maxPlayers { return "\(n) players (max \(game.maxPlayers))" }
            return "\(n) of \(game.maxPlayers) players"
        }
        return "\(n) players"
    }

    /// What a client sees while the host decides: "Waiting for Ava to pick a game…" or
    /// "Waiting for Ava to start Tic-Tac-Toe…".
    public static func clientWaiting(_ lobby: LobbyState, game: GameInfo?, me: PlayerID? = nil) -> String {
        let host = lobby.host?.name ?? "the host"
        guard let game else { return "Waiting for \(host) to pick a game…" }
        if lobby.isGameInProgress { return "A round of \(game.title) is on. You'll join the next one." }
        if let me, let gap = lobby.versionGap(for: game.id) { return gap.message(gameTitle: game.title, viewer: me) }
        return "Waiting for \(host) to start \(game.title)…"
    }
}
