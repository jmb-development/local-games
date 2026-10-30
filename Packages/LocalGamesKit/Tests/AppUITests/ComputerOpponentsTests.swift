import XCTest
import GameCore
import Networking
@testable import AppUI

/// 2–4 players with idle bots: whoever sends `.finish` decides the result at once (tests drive outcomes).
enum VerdictGame: GameUI, BotPlayable {
    struct State: Codable, Sendable { var players: [PlayerID]; var verdict: Verdict? }
    enum Verdict: Codable, Sendable, Equatable { case win, lose, draw }
    enum Action: Codable, Sendable { case finish(Verdict) }
    struct PublicView: Codable, Equatable, Sendable { var done: Bool }
    struct PrivateView: Codable, Equatable, Sendable {}

    static let info = GameInfo(id: "verdict", title: "Verdict", tagline: "", rules: "Decide.", symbol: "star.fill",
                               categories: [.party], minPlayers: 2, maxPlayers: 4)

    static func initialState(players: [PlayerInfo], seed: UInt64) -> State { State(players: players.map(\.id)) }
    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        guard case let .action(.finish(v), from: p) = input else { return [] }
        guard state.verdict == nil else { throw GameError.gameOver }
        guard p == state.players.first else { throw GameError.notYourTurn }
        state.verdict = v
        return []
    }
    static func publicView(_ s: State) -> PublicView { PublicView(done: s.verdict != nil) }
    static func privateView(_ s: State, for player: PlayerID) -> PrivateView { PrivateView() }
    static func result(_ s: State) -> GameResult? {
        guard let v = s.verdict, let me = s.players.first else { return nil }
        let others = s.players.dropFirst()
        switch v {
        case .win: return .winner(me, among: s.players, headline: "win")
        case .draw: return GameResult(standings: s.players.map { PlayerStanding(playerID: $0, rank: 1) }, headline: "draw")
        case .lose:
            return GameResult(standings: others.map { PlayerStanding(playerID: $0, rank: 1) }
                              + [PlayerStanding(playerID: me, rank: 2)], headline: "lose")
        }
    }
    static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> IdleBot<VerdictGame> {
        IdleBot()
    }
}

private extension GameInfo {
    /// `self` as `AnyGame` would describe a game with computer opponents.
    var withBots: GameInfo {
        var info = self
        info.botSupport = BotSupport(opponents: 1...3, defaultOpponents: 1)
        return info
    }
}

final class AdaptiveDifficultyTests: XCTestCase {
    let a = PlayerID("a"), b = PlayerID("b"), c = PlayerID("c"), d = PlayerID("d")

    func testPerformanceFromPlacement() {
        func perf(_ ranks: [(PlayerID, Int)], _ p: PlayerID) -> Double? {
            AdaptiveDifficulty.performance(of: p, in: GameResult(standings: ranks.map { PlayerStanding(playerID: $0.0, rank: $0.1) },
                                                                 headline: ""))
        }
        XCTAssertEqual(perf([(a, 1), (b, 2)], a), 1)
        XCTAssertEqual(perf([(a, 1), (b, 2)], b), 0)
        XCTAssertEqual(perf([(a, 1), (b, 1)], a), 0.5, "a 1v1 draw is the target")
        XCTAssertEqual(perf([(a, 1), (b, 2), (c, 3), (d, 4)], b)!, 2.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(perf([(a, 1), (b, 2), (c, 3), (d, 4)], d), 0)
        // b and c tie for 2nd of 4: positions 1 and 2 → average 1.5 → 1 - 1.5/3.
        XCTAssertEqual(perf([(a, 1), (b, 2), (c, 2), (d, 4)], c)!, 0.5, accuracy: 1e-9)
        // Everyone tied: the middle.
        XCTAssertEqual(perf([(a, 1), (b, 1), (c, 1)], c)!, 0.5, accuracy: 1e-9)
        XCTAssertNil(perf([(a, 1)], a), "nobody to compare with")
        XCTAssertNil(perf([(a, 1), (b, 2)], c), "not in the standings")
        // Duplicated entries count once.
        XCTAssertEqual(perf([(a, 1), (a, 1), (b, 2)], a), 1)
    }

    func testGainShrinksFromCalibrationToSteady() {
        XCTAssertEqual(AdaptiveDifficulty.gain(afterGames: 0), AdaptiveDifficulty.initialGain, accuracy: 1e-12)
        var last = Double.infinity
        for g in 0..<40 {
            let gain = AdaptiveDifficulty.gain(afterGames: g)
            XCTAssertLessThan(gain, last)
            XCTAssertGreaterThanOrEqual(gain, AdaptiveDifficulty.minimumGain)
            last = gain
        }
        XCTAssertEqual(AdaptiveDifficulty.gain(afterGames: 100), AdaptiveDifficulty.minimumGain, accuracy: 1e-6)
        XCTAssertEqual(AdaptiveDifficulty.gain(afterGames: -5), AdaptiveDifficulty.initialGain, accuracy: 1e-12)
    }

    func testNextLevelMovesTowardKeepingTheGameEven() {
        let l = 0.5
        XCTAssertEqual(AdaptiveDifficulty.nextLevel(from: l, performance: 1, gamesPlayed: 0), l + 0.15, accuracy: 1e-9)
        XCTAssertEqual(AdaptiveDifficulty.nextLevel(from: l, performance: 0, gamesPlayed: 0), l - 0.15, accuracy: 1e-9)
        XCTAssertEqual(AdaptiveDifficulty.nextLevel(from: l, performance: 0.5, gamesPlayed: 3), l, accuracy: 1e-12)
        XCTAssertLessThan(AdaptiveDifficulty.nextLevel(from: l, performance: 1, gamesPlayed: 20) - l,
                          AdaptiveDifficulty.nextLevel(from: l, performance: 1, gamesPlayed: 0) - l, "settles down")
        XCTAssertEqual(AdaptiveDifficulty.nextLevel(from: 0.99, performance: 1, gamesPlayed: 0), 1)
        XCTAssertEqual(AdaptiveDifficulty.nextLevel(from: 0.06, performance: 0, gamesPlayed: 0), 0.05)
        XCTAssertEqual(AdaptiveDifficulty.nextLevel(from: .nan, performance: .nan, gamesPlayed: 0), AdaptiveDifficulty.startingLevel)
    }

    /// Simulated player who wins with probability `1 - level` against a bot of `level`: the adaptive level
    /// settles near 0.5 and the player wins about half the time once calibrated.
    func testConvergesToAnEvenMatch() {
        var rng = GameRNG(seed: 4)
        for strength in [0.25, 0.5, 0.8] {
            var record = ComputerRecord()
            var lateWins = 0
            for game in 0..<400 {
                let winChance = min(1, max(0, 0.5 + (strength - record.level)))
                let won = Double.random(in: 0..<1, using: &rng) < winChance
                let result = GameResult.winner(won ? a : b, among: [a, b], headline: "")
                record = AdaptiveDifficulty.record(record, after: result, for: a, difficulty: .adaptive)
                if game >= 200, won { lateWins += 1 }
            }
            XCTAssertEqual(record.level, strength, accuracy: 0.2, "strength \(strength)")
            XCTAssertEqual(Double(lateWins) / 200, 0.5, accuracy: 0.12, "strength \(strength)")
        }
    }

    func testDisplayLevelIsMonotonicFrom1To20() {
        XCTAssertEqual(AdaptiveDifficulty.displayLevel(0), 1)
        XCTAssertEqual(AdaptiveDifficulty.displayLevel(0.05), 1)
        XCTAssertEqual(AdaptiveDifficulty.displayLevel(1), 20)
        XCTAssertEqual(AdaptiveDifficulty.displayLevel(7), 20)
        XCTAssertEqual(AdaptiveDifficulty.displayLevel(AdaptiveDifficulty.startingLevel), 6)
        var last = 0
        for i in 0...1000 {
            let level = AdaptiveDifficulty.displayLevel(Double(i) / 1000)
            XCTAssertGreaterThanOrEqual(level, last)
            last = level
        }
        XCTAssertEqual(Set((0...1000).map { AdaptiveDifficulty.displayLevel(Double($0) / 1000) }).count, 20)
    }

    func testRecordAlwaysCountsButOnlyAdaptiveMovesTheLevel() {
        let win = GameResult.winner(a, among: [a, b], headline: "")
        let loss = GameResult.winner(b, among: [a, b], headline: "")
        let draw = GameResult(standings: [PlayerStanding(playerID: a, rank: 1), PlayerStanding(playerID: b, rank: 1)], headline: "")
        var r = ComputerRecord()
        r = AdaptiveDifficulty.record(r, after: win, for: a, difficulty: .hard)
        XCTAssertEqual(r.level, AdaptiveDifficulty.startingLevel)
        XCTAssertEqual(r.adaptiveGames, 0)
        XCTAssertEqual(r.lastDifficulty, .hard)
        r = AdaptiveDifficulty.record(r, after: loss, for: a, difficulty: .adaptive)
        XCTAssertLessThan(r.level, AdaptiveDifficulty.startingLevel)
        r = AdaptiveDifficulty.record(r, after: draw, for: a, difficulty: .adaptive)
        XCTAssertEqual([r.games, r.wins, r.losses, r.draws, r.adaptiveGames], [3, 1, 1, 1, 2])
        XCTAssertEqual(r.summary, "1 win, 1 loss, 1 draw")
        XCTAssertEqual(ComputerRecord().summary, "No games yet")
    }

    func testTeamWinsCountAsWinsNotDraws() {
        // Werewolf-shaped: the whole winning side shares first place.
        let village = GameResult(standings: [a, b].map { PlayerStanding(playerID: $0, rank: 1) }
                                 + [c, d].map { PlayerStanding(playerID: $0, rank: 2) }, headline: "Village wins")
        let won = AdaptiveDifficulty.record(ComputerRecord(), after: village, for: a, difficulty: .hard)
        XCTAssertEqual([won.wins, won.losses, won.draws], [1, 0, 0])
        let lost = AdaptiveDifficulty.record(ComputerRecord(), after: village, for: c, difficulty: .hard)
        XCTAssertEqual([lost.wins, lost.losses, lost.draws], [0, 1, 0])
        let everyone = GameResult(standings: [a, b, c].map { PlayerStanding(playerID: $0, rank: 1) }, headline: "")
        let drew = AdaptiveDifficulty.record(ComputerRecord(), after: everyone, for: a, difficulty: .hard)
        XCTAssertEqual([drew.wins, drew.losses, drew.draws], [0, 0, 1])
    }

    func testGainScaleSlowsLuckHeavyGames() {
        let full = AdaptiveDifficulty.nextLevel(from: 0.5, performance: 1, gamesPlayed: 0)
        let half = AdaptiveDifficulty.nextLevel(from: 0.5, performance: 1, gamesPlayed: 0, gainScale: 0.5)
        XCTAssertEqual(half - 0.5, (full - 0.5) / 2, accuracy: 1e-12)
        XCTAssertEqual(AdaptiveDifficulty.nextLevel(from: 0.5, performance: 1, gamesPlayed: 0, gainScale: .nan), full)
    }

    func testQuittingCountsAsALossAndLowersOnlyAdaptive() {
        let start = ComputerRecord()
        let adaptive = AdaptiveDifficulty.recordQuit(start, difficulty: .adaptive)
        XCTAssertEqual([adaptive.games, adaptive.losses, adaptive.adaptiveGames], [1, 1, 1])
        XCTAssertLessThan(adaptive.level, start.level)
        let fixed = AdaptiveDifficulty.recordQuit(start, difficulty: .expert)
        XCTAssertEqual([fixed.games, fixed.losses, fixed.adaptiveGames], [1, 1, 0])
        XCTAssertEqual(fixed.level, start.level)
    }

    func testTeamGamesDontOfferAdaptive() {
        var info = VerdictGame.info
        info.botSupport = BotSupport(opponents: 1...3, defaultOpponents: 1)
        XCTAssertEqual(BotDifficulty.choices(for: info), BotDifficulty.allCases)
        XCTAssertEqual(BotDifficulty.adaptive.offered(by: info), .adaptive)
        info.botSupport = BotSupport(opponents: 1...3, defaultOpponents: 1, adaptsLevel: false)
        XCTAssertFalse(BotDifficulty.choices(for: info).contains(.adaptive))
        XCTAssertEqual(BotDifficulty.adaptive.offered(by: info), BotDifficulty.fixedFallback)
        XCTAssertEqual(BotDifficulty.easy.offered(by: info), .easy)
    }

    func testLevelNamesRelateToThePresets() {
        XCTAssertEqual(BotDifficulty.easy.displayLevel, 3)
        XCTAssertEqual(BotDifficulty.medium.displayLevel, 9)
        XCTAssertEqual(BotDifficulty.hard.displayLevel, 15)
        XCTAssertEqual(BotDifficulty.expert.displayLevel, 20)
        XCTAssertNil(BotDifficulty.adaptive.displayLevel)
        XCTAssertEqual(BotDifficulty.relativeName(of: 0.05), "gentler than Easy")
        XCTAssertEqual(BotDifficulty.relativeName(of: 0.15), "Easy")
        XCTAssertEqual(BotDifficulty.relativeName(of: 0.3), "between Easy and Medium")
        XCTAssertEqual(BotDifficulty.relativeName(of: 0.9), "between Hard and Expert")
        XCTAssertEqual(BotDifficulty.relativeName(of: 1), "Expert")
    }

    func testBotSupportDecodesWithoutTheNewerFields() throws {
        let old = Data(#"{"opponents":[1,3],"defaultOpponents":2}"#.utf8)
        let support = try JSONDecoder().decode(BotSupport.self, from: old)
        XCTAssertEqual(support, BotSupport(opponents: 1...3, defaultOpponents: 2))
        XCTAssertTrue(support.adaptsLevel)
        XCTAssertEqual(support.adaptiveGain, 1)
        let round = try JSONDecoder().decode(BotSupport.self, from: JSONEncoder().encode(
            BotSupport(opponents: 3...7, defaultOpponents: 5, adaptsLevel: false, adaptiveGain: 0.5)))
        XCTAssertFalse(round.adaptsLevel)
        XCTAssertEqual(round.adaptiveGain, 0.5)
    }

    func testDifficultyPresets() {
        XCTAssertEqual(BotDifficulty.allCases.first, .adaptive)
        XCTAssertNil(BotDifficulty.adaptive.presetSkill)
        XCTAssertEqual(BotDifficulty.adaptive.skill(adaptiveLevel: 0.42), BotSkill(level: 0.42))
        XCTAssertEqual(BotDifficulty.expert.skill(adaptiveLevel: 0.42), .expert)
        XCTAssertEqual(Set(BotDifficulty.allCases.map(\.symbol)).count, BotDifficulty.allCases.count)
    }

    func testRecordDecodesLeniently() throws {
        let r = try JSONDecoder().decode(ComputerRecord.self, from: Data(#"{"level":"x","wins":4}"#.utf8))
        XCTAssertEqual(r.level, AdaptiveDifficulty.startingLevel)
        XCTAssertEqual(r.wins, 4)
        XCTAssertEqual(r.lastDifficulty, .adaptive)
        let clamped = try JSONDecoder().decode(ComputerRecord.self, from: Data(#"{"level":9}"#.utf8))
        XCTAssertEqual(clamped.level, 1)
    }
}

@MainActor
final class ComputerRecordStoreTests: XCTestCase {
    func testUserDefaultsStoreRoundTrips() async throws {
        let suite = "ComputerRecordStoreTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDefaultsComputerRecordStore(defaults: defaults)
        XCTAssertNil(store.record(gameID: "g", player: PlayerID("p")))
        var r = ComputerRecord()
        r.wins = 3
        store.save(r, gameID: "g", player: PlayerID("p"))
        store.save(ComputerRecord(level: 0.9), gameID: "h", player: PlayerID("p"))
        let reloaded = UserDefaultsComputerRecordStore(defaults: defaults)
        XCTAssertEqual(reloaded.record(gameID: "g", player: PlayerID("p")), r)
        XCTAssertEqual(reloaded.record(gameID: "h", player: PlayerID("p"))?.level, 0.9)
        XCTAssertNil(reloaded.record(gameID: "g", player: PlayerID("q")), "per player")
        defaults.set(Data("junk".utf8), forKey: reloaded.key)
        XCTAssertNil(UserDefaultsComputerRecordStore(defaults: defaults).record(gameID: "g", player: PlayerID("p")))
    }
}

@MainActor
final class VsComputerModelTests: XCTestCase {
    let verdict = AnyGame(VerdictGame.self)

    func makeModel(records: InMemoryComputerRecordStore? = nil) -> AppModel {
        let store = InMemoryProfileStore(profile: PlayerProfile(id: PlayerID("player-ava"), name: "Ava", avatar: "hare.fill"))
        return AppModel(games: [AnyGame(BumpGame.self), verdict], store: store, computerRecords: records ?? InMemoryComputerRecordStore()) { _, _ in
            XCTFail("vs computer must never create a radio transport")
            return InMemoryNetwork().addPeer(named: "unused")
        }
    }

    func send(_ verdict: VerdictGame.Verdict, in session: HostSession) {
        (session.phase.runtime as? GameViewContext<VerdictGame>)?.send(.finish(verdict))
    }

    func testPlayVsComputerStartsAnOfflineMatchWithBots() async throws {
        let model = makeModel()
        XCTAssertEqual(model.botGames.map(\.id), ["verdict"])
        XCTAssertNil(model.playVsComputer(AnyGame(BumpGame.self)))
        let session = try XCTUnwrap(model.playVsComputer(verdict, opponents: 2, difficulty: .hard))
        XCTAssertTrue(model.activeSession?.session === session)
        XCTAssertTrue(session.isVsComputer)
        XCTAssertEqual(session.phase.kind, .playing)
        XCTAssertEqual(session.bots.count, 2)
        XCTAssertEqual(Set(session.botSkills.values), [.hard])
        // Clamped into the game's range.
        let many = try XCTUnwrap(model.playVsComputer(verdict, opponents: 99))
        XCTAssertEqual(many.bots.count, 3)
        XCTAssertEqual(session.phase, .disconnected, "presenting a new session left the old one")
    }

    func testAdaptiveResultUpdatesLevelRecordAndRematchSkill() async throws {
        let records = InMemoryComputerRecordStore()
        let model = makeModel(records: records)
        XCTAssertEqual(model.computerRecord(gameID: "verdict").displayLevel, 6)
        let session = try XCTUnwrap(model.playVsComputer(verdict, opponents: 1, difficulty: .adaptive))
        XCTAssertEqual(session.botSkills.values.first, BotSkill(level: AdaptiveDifficulty.startingLevel))
        send(.win, in: session)
        XCTAssertEqual(session.phase.kind, .gameOver)
        let outcome = try XCTUnwrap(model.lastComputerOutcome)
        XCTAssertEqual(outcome.performance, 1)
        XCTAssertEqual(outcome.after.wins, 1)
        XCTAssertGreaterThan(outcome.after.level, outcome.before.level)
        XCTAssertEqual(outcome.levelText, "Level 6 to Level 9")
        XCTAssertEqual(model.computerRecord(gameID: "verdict"), outcome.after)
        XCTAssertEqual(session.botSkills.values.first, BotSkill(level: outcome.after.level), "the rematch is harder")

        XCTAssertTrue(session.playAgain())
        send(.lose, in: session)
        let second = try XCTUnwrap(model.lastComputerOutcome)
        XCTAssertLessThan(second.after.level, second.before.level)
        XCTAssertEqual(second.after.losses, 1)
        XCTAssertEqual(second.after.games, 2)

        model.closeSession()
        XCTAssertNil(model.lastComputerOutcome)
        // The last choices are remembered for the setup sheet.
        XCTAssertEqual(model.computerRecord(gameID: "verdict").lastDifficulty, .adaptive)
        XCTAssertEqual(model.suggestedOpponents(for: verdict), 1)
    }

    func testFixedDifficultyRecordsWithoutMovingTheLevel() async throws {
        let model = makeModel()
        let session = try XCTUnwrap(model.playVsComputer(verdict, opponents: 3, difficulty: .expert))
        send(.draw, in: session)
        let outcome = try XCTUnwrap(model.lastComputerOutcome)
        XCTAssertNil(outcome.levelText)
        XCTAssertEqual(outcome.after.level, outcome.before.level)
        XCTAssertEqual(outcome.after.draws, 1)
        XCTAssertEqual(Set(session.botSkills.values), [.expert], "a preset never changes")
        XCTAssertEqual(model.suggestedOpponents(for: verdict), 3)
        XCTAssertEqual(model.botSkill(.adaptive, gameID: "verdict"), BotSkill(level: AdaptiveDifficulty.startingLevel))
        XCTAssertEqual(model.botSkill(.easy, gameID: nil), .easy)
    }

    func testCatalogFilterForComputerOpponents() async {
        let model = makeModel()
        model.filter.computerOpponents = true
        XCTAssertEqual(model.filteredGames.map(\.id), ["verdict"])
        XCTAssertFalse(model.filter.isEmpty)
        XCTAssertTrue(model.filter.wantsComputer(for: VerdictGame.info.withBots))
    }

    func testJustMeAndSoloIncludeGamesWithComputerOpponents() async {
        let model = makeModel()
        model.filter = CatalogFilter(playerCount: 1)
        XCTAssertTrue(model.filteredGames.map(\.id).contains("verdict"), "Verdict needs 2 players, but bots fill in")
        XCTAssertTrue(model.filter.wantsComputer(for: verdict.info))
        model.filter = CatalogFilter(category: .solo)
        XCTAssertTrue(model.filteredGames.map(\.id).contains("verdict"))
        model.filter = CatalogFilter(playerCount: 2)
        XCTAssertFalse(model.filter.wantsComputer(for: verdict.info), "browsing for 2 people opens the details")
    }

    func testQuittingAVsComputerMatchCountsAsALoss() async throws {
        let model = makeModel()
        let session = try XCTUnwrap(model.playVsComputer(verdict, opponents: 1, difficulty: .adaptive))
        XCTAssertEqual(session.phase.kind, .playing)
        XCTAssertTrue(model.isMidComputerMatch)
        model.leaveSession()
        let record = model.computerRecord(gameID: "verdict")
        XCTAssertEqual([record.games, record.losses, record.adaptiveGames], [1, 1, 1])
        XCTAssertLessThan(record.level, AdaptiveDifficulty.startingLevel)
        XCTAssertFalse(model.isMidComputerMatch)

        // Leaving from the results screen doesn't count again.
        let again = try XCTUnwrap(model.playVsComputer(verdict, opponents: 1, difficulty: .expert))
        send(.win, in: again)
        model.leaveSession()
        let after = model.computerRecord(gameID: "verdict")
        XCTAssertEqual([after.games, after.wins, after.losses], [2, 1, 1])
    }
}
