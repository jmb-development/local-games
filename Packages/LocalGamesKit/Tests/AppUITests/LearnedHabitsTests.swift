import XCTest
import GameCore
import Networking
@testable import AppUI

/// 2-4 players. The first player ends the match with `.finish`, saying whether they bluffed; each bot reports, as
/// its first move, what it was told about the first player's bluffing (so tests can see what bots know).
enum TellGame: GameUI, HabitLearningGame {
    struct State: Codable, Sendable { var players: [PlayerID]; var won: Bool?; var bluffed: Bool?; var botKnew: [Double] = [] }
    enum Action: Codable, Sendable { case finish(won: Bool, bluffed: Bool), report(Double) }
    struct PublicView: Codable, Equatable, Sendable { var done: Bool; var bluffed: Bool?; var botKnew: [Double] }
    struct PrivateView: Codable, Equatable, Sendable {}

    struct Habits: PlayerHabits {
        var bluffs = HabitRate()
        init() {}
        func scaled(by f: Double) -> Habits { var h = self; h.bluffs = bluffs.scaled(by: f); return h }
        func adding(_ o: Habits) -> Habits { var h = self; h.bluffs = bluffs + o.bluffs; return h }
        var evidence: Double { bluffs.trials }
    }

    struct Watcher: HabitWatcher {
        typealias Game = TellGame
        var observed = Habits()
        var seen = false
        mutating func observe(_ view: PublicView) {
            guard let b = view.bluffed, !seen else { return }
            seen = true
            observed.bluffs.record(b)
        }
    }

    struct Bot: GameBot {
        typealias Game = TellGame
        let known: Double
        var reported = false
        mutating func act(_ context: BotContext<TellGame>) -> BotDecision<Action> {
            guard !reported else { return .wait }
            reported = true
            return .play(.report(known))
        }
    }

    static let info = GameInfo(id: "tell", title: "Tell", tagline: "", rules: "Tell.", symbol: "star.fill",
                               categories: [.party], minPlayers: 2, maxPlayers: 4)
    static var habitsVersion: Int { 3 }

    static func initialState(players: [PlayerInfo], seed: UInt64) -> State { State(players: players.map(\.id)) }
    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        guard state.won == nil else { throw GameError.gameOver }
        switch input {
        case let .action(.finish(won, bluffed), from: p):
            guard p == state.players.first else { throw GameError.notYourTurn }
            state.bluffed = bluffed
            state.won = won
        case let .action(.report(value), _):
            state.botKnew.append(value)
        default: break
        }
        return []
    }
    static func publicView(_ s: State) -> PublicView { PublicView(done: s.won != nil, bluffed: s.bluffed, botKnew: s.botKnew) }
    static func privateView(_ s: State, for player: PlayerID) -> PrivateView { PrivateView() }
    static func result(_ s: State) -> GameResult? {
        guard let won = s.won, let me = s.players.first else { return nil }
        if won { return .winner(me, among: s.players, headline: "win") }
        return GameResult(standings: s.players.dropFirst().map { PlayerStanding(playerID: $0, rank: 1) }
                          + [PlayerStanding(playerID: me, rank: 2)], headline: "lose")
    }

    static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> Bot {
        makeBot(me: me, players: players, skill: skill, seed: seed, habits: [:])
    }
    static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64, habits: [PlayerID: Habits]) -> Bot {
        Bot(known: players.first.flatMap { habits[$0.id] }?.bluffs.raw ?? -1)
    }
    static func makeHabitWatcher(watching player: PlayerID, players: [PlayerInfo]) -> Watcher { Watcher() }
    static func habitInsight(before: Habits, after: Habits) -> String? {
        let now = (after.bluffs.raw ?? 0) >= 0.5, then = (before.bluffs.raw ?? 0) >= 0.5
        return now && !then ? "The computer noticed you bluff a lot." : nil
    }
    static func suggestedLevel(for habits: Habits) -> Double? { habits.bluffs.raw.map { $0 > 0.5 ? 1 : nil } ?? nil }
}

@MainActor
final class LearnedHabitsTests: XCTestCase {
    let tell = AnyGame(TellGame.self)
    let ava = PlayerID("player-ava")

    func makeModel(habits: InMemoryPlayerHabitStore? = nil) -> AppModel {
        let store = InMemoryProfileStore(profile: PlayerProfile(id: ava, name: "Ava", avatar: "hare.fill"))
        return AppModel(games: [tell], store: store, computerRecords: InMemoryComputerRecordStore(),
                        learnedHabits: habits ?? InMemoryPlayerHabitStore()) { _, _ in
            XCTFail("vs computer must never create a radio transport")
            return InMemoryNetwork().addPeer(named: "unused")
        }
    }

    func finish(won: Bool, bluffed: Bool, in session: HostSession) {
        (session.phase.runtime as? GameViewContext<TellGame>)?.send(.finish(won: won, bluffed: bluffed))
    }

    func botReports(_ session: HostSession) -> [Double] {
        (session.phase.runtime as? GameViewContext<TellGame>)?.publicView.botKnew ?? []
    }

    func testLearnsAcrossMatchesShowsAnInsightAndResets() async throws {
        let model = makeModel()
        XCTAssertNotNil(tell.habitLearner)
        XCTAssertEqual(model.learnedMatches(gameID: "tell"), 0)
        let session = try XCTUnwrap(model.playVsComputer(tell, opponents: 2, difficulty: .hard))
        XCTAssertEqual(botReports(session), [-1, -1], "nothing known yet")
        finish(won: false, bluffed: true, in: session)
        XCTAssertEqual(session.phase.kind, .gameOver)
        let outcome = try XCTUnwrap(model.lastComputerOutcome)
        XCTAssertEqual(outcome.learningInsight, "The computer noticed you bluff a lot.")
        XCTAssertEqual(model.learnedMatches(gameID: "tell"), 1)

        // The rematch's bots start knowing it.
        XCTAssertTrue(session.playAgain())
        XCTAssertEqual(botReports(session), [1, 1])
        finish(won: true, bluffed: false, in: session)
        XCTAssertNil(model.lastComputerOutcome?.learningInsight, "nothing new worth saying")
        XCTAssertEqual(model.learnedMatches(gameID: "tell"), 2)
        // One bluff then one honest match: the older match faded, so the rate is just under a half.
        XCTAssertTrue(session.playAgain())
        let rate = try XCTUnwrap(botReports(session).first)
        XCTAssertEqual(rate, HabitLearning.matchDecay / (HabitLearning.matchDecay + 1), accuracy: 1e-9)
        finish(won: true, bluffed: false, in: session)

        model.resetLearnedHabits(gameID: "tell")
        XCTAssertEqual(model.learnedMatches(gameID: "tell"), 0)
        XCTAssertNil(model.learnedHabits(gameID: "tell"))
        XCTAssertTrue(session.playAgain())
        XCTAssertEqual(botReports(session), [-1, -1], "forgotten")
    }

    func testHabitsFromAnotherVersionAreIgnored() async throws {
        let store = InMemoryPlayerHabitStore()
        var h = TellGame.Habits()
        h.bluffs.record(true)
        store.save(LearnedHabits(version: 2, matches: 5, payload: try JSONEncoder().encode(h)), gameID: "tell", player: ava)
        let model = makeModel(habits: store)
        XCTAssertNil(model.learnedHabits(gameID: "tell"))
        let session = try XCTUnwrap(model.playVsComputer(tell, opponents: 1, difficulty: .hard))
        XCTAssertEqual(botReports(session), [-1])
        finish(won: true, bluffed: false, in: session)
        XCTAssertEqual(model.learnedMatches(gameID: "tell"), 1, "starts over at the current version")
        XCTAssertEqual(model.learnedHabits(gameID: "tell")?.version, 3)
    }

    func testQuittingStillKeepsWhatWasLearnedAndAdaptiveLeansToTheSuggestedLevel() async throws {
        let model = makeModel()
        let session = try XCTUnwrap(model.playVsComputer(tell, opponents: 1, difficulty: .adaptive))
        // Nothing observed about the player yet: quitting stores nothing.
        model.leaveSession()
        XCTAssertEqual(model.learnedMatches(gameID: "tell"), 0)
        _ = session

        let again = try XCTUnwrap(model.playVsComputer(tell, opponents: 1, difficulty: .adaptive))
        let before = model.computerRecord(gameID: "tell").level
        finish(won: false, bluffed: true, in: again)
        // A loss lowers the level, but the suggested level (1) pulls it back up a quarter of the way.
        let plain = AdaptiveDifficulty.nextLevel(from: before, performance: 0, gamesPlayed: 1)
        let expected = plain + AdaptiveDifficulty.suggestedLevelPull * (1 - plain)
        XCTAssertEqual(model.computerRecord(gameID: "tell").level, expected, accuracy: 1e-9)
    }

    func testLANHostLearnsOnlyInMatchesWithComputerPlayers() async throws {
        let store = InMemoryProfileStore(profile: PlayerProfile(id: ava, name: "Ava", avatar: "hare.fill"))
        let model = AppModel(games: [tell], store: store, learnedHabits: InMemoryPlayerHabitStore()) { _, _ in
            InMemoryNetwork().addPeer(named: "host")
        }
        let session = model.host(sessionName: "Table", gameID: "tell")
        session.addBot(skill: .hard)
        XCTAssertTrue(session.startGame())
        XCTAssertEqual(botReports(session), [-1])
        finish(won: true, bluffed: true, in: session)
        XCTAssertEqual(model.learnedMatches(gameID: "tell"), 1)
    }

    func testUserDefaultsStoreRoundTripsVersionsAndCaps() async throws {
        let suite = "PlayerHabitStoreTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDefaultsPlayerHabitStore(defaults: defaults)
        let p = PlayerID("p"), q = PlayerID("q")
        XCTAssertNil(store.habits(gameID: "g", player: p))
        let a = LearnedHabits(version: 1, matches: 3, payload: Data("{}".utf8))
        store.save(a, gameID: "g", player: p)
        store.save(LearnedHabits(version: 1, matches: 1, payload: Data("{}".utf8)), gameID: "h", player: p)
        let reloaded = UserDefaultsPlayerHabitStore(defaults: defaults)
        XCTAssertEqual(reloaded.habits(gameID: "g", player: p), a)
        XCTAssertNil(reloaded.habits(gameID: "g", player: q), "per player")
        reloaded.removeHabits(gameID: "g", player: p)
        XCTAssertNil(UserDefaultsPlayerHabitStore(defaults: defaults).habits(gameID: "g", player: p))
        XCTAssertNotNil(UserDefaultsPlayerHabitStore(defaults: defaults).habits(gameID: "h", player: p))

        // Oversized blobs are never stored.
        store.save(LearnedHabits(version: 1, matches: 1, payload: Data(count: HabitLearning.maxPayloadBytes + 1)),
                   gameID: "big", player: p)
        XCTAssertNil(UserDefaultsPlayerHabitStore(defaults: defaults).habits(gameID: "big", player: p))

        // Past the cap, other profiles' entries go before the saving profile's own.
        let capped = UserDefaultsPlayerHabitStore(defaults: defaults)
        for i in 0..<UserDefaultsPlayerHabitStore.maxEntries { capped.save(a, gameID: "game\(i)", player: q) }
        let full = UserDefaultsPlayerHabitStore(defaults: defaults)
        XCTAssertNil(full.habits(gameID: "h", player: p), "another profile's entry made room")
        XCTAssertNotNil(full.habits(gameID: "game0", player: q))
        capped.save(a, gameID: "new", player: p)
        let after = UserDefaultsPlayerHabitStore(defaults: defaults)
        XCTAssertNotNil(after.habits(gameID: "new", player: p))
        let kept = (0..<UserDefaultsPlayerHabitStore.maxEntries).filter { after.habits(gameID: "game\($0)", player: q) != nil }
        XCTAssertEqual(kept.count, UserDefaultsPlayerHabitStore.maxEntries - 1)

        // Junk, or a document of another format, reads as nothing learned.
        defaults.set(Data("junk".utf8), forKey: store.key)
        XCTAssertNil(UserDefaultsPlayerHabitStore(defaults: defaults).habits(gameID: "h", player: p))
        defaults.set(Data(#"{"format":99,"entries":{}}"#.utf8), forKey: store.key)
        XCTAssertNil(UserDefaultsPlayerHabitStore(defaults: defaults).habits(gameID: "h", player: p))
    }

    func testModelUsesUserDefaultsNextToTheComputerRecords() async throws {
        let suite = "PlayerHabitStoreTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func model() -> AppModel {
            AppModel(games: [tell], store: InMemoryProfileStore(profile: PlayerProfile(id: ava, name: "Ava", avatar: "hare.fill")),
                     computerRecords: UserDefaultsComputerRecordStore(defaults: defaults)) { _, _ in
                InMemoryNetwork().addPeer(named: "unused")
            }
        }
        let first = model()
        let session = try XCTUnwrap(first.playVsComputer(tell, opponents: 1, difficulty: .hard))
        finish(won: true, bluffed: true, in: session)
        first.closeSession()
        XCTAssertEqual(model().learnedMatches(gameID: "tell"), 1, "survives a relaunch")
    }

    func testSuggestedLevelPullOnlyForAdaptive() async {
        let r = ComputerRecord(level: 0.5)
        let win = GameResult.winner(PlayerID("a"), among: [PlayerID("a"), PlayerID("b")], headline: "")
        let fixed = AdaptiveDifficulty.record(r, after: win, for: PlayerID("a"), difficulty: .hard, suggestedLevel: 1)
        XCTAssertEqual(fixed.level, 0.5)
        let adaptive = AdaptiveDifficulty.record(r, after: win, for: PlayerID("a"), difficulty: .adaptive, suggestedLevel: 0.05)
        let plain = AdaptiveDifficulty.record(r, after: win, for: PlayerID("a"), difficulty: .adaptive)
        XCTAssertLessThan(adaptive.level, plain.level)
    }
}
