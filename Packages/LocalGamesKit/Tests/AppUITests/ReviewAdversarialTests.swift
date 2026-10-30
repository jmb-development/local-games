import XCTest
import GameCore
import Networking
import Cards
@testable import AppUI

/// Edge cases found in review: traps on extreme values, sanitizing gaps, double substitution, duplicate rows,
/// and sessions ending at every phase as seen through `AppModel`.
final class ReviewPureTests: XCTestCase {

    // MARK: - Traps on extreme values

    func testOrdinalAndScoreTextSurviveIntMin() {
        // abs(Int.min) traps; a game using Int.min as an "eliminated" score must not crash the standings screen.
        XCTAssertEqual(StandingsFormatter.scoreText(Int.min), "\(Int.min) pts")
        XCTAssertTrue(StandingsFormatter.ordinal(Int.min).hasSuffix("th"))
        XCTAssertEqual(StandingsFormatter.scoreText(-1), "-1 pt")
        XCTAssertEqual(StandingsFormatter.ordinal(-2), "-2nd")
    }

    func testCountdownWithAbsurdDurationsDoesNotTrap() {
        let huge = Countdown(remaining: 1e300, total: 1e300)
        XCTAssertGreaterThan(huge.displaySeconds, 0)
        XCTAssertEqual(huge.fraction, 1)
        let inf = Countdown(remaining: .infinity, total: 30)
        XCTAssertEqual(inf.displaySeconds, 0, "non-finite remaining is treated as 0")
        XCTAssertTrue(inf.isFinished)
        let noTotal = Countdown(remaining: 5, total: .nan)
        XCTAssertEqual(noTotal.displaySeconds, 5, "a missing total must not hide the real time left")
        XCTAssertEqual(noTotal.fraction, 1)
        XCTAssertEqual(Countdown(remaining: 5, total: 0).displaySeconds, 5)
    }

    func testCatalogFilterToleratesAnInvertedPlayerRange() {
        var broken = info("broken", min: 2, max: 4, categories: [.party])
        broken.maxPlayers = 1   // GameInfo fields are `var`; a decoded or edited info can bypass the init check
        XCTAssertFalse(CatalogFilter(playerCount: 2).matches(broken))
        XCTAssertFalse(CatalogFilter(playerCount: 1).matches(broken))
        XCTAssertTrue(CatalogFilter().matches(broken))
    }

    // MARK: - Names

    func testInvisibleOrControlOnlyNamesAreRejected() {
        XCTAssertNil(PlayerProfile.sanitizedName("\u{200B}"), "zero-width space only")
        XCTAssertNil(PlayerProfile.sanitizedName("\u{200B}\u{200D}\u{FE0F}"))
        XCTAssertNil(PlayerProfile.sanitizedName("\u{7}\u{1B}"), "control characters only")
        XCTAssertNil(PlayerProfile.sanitizedName("\u{202E}  \u{2066}"), "bidi overrides only")
        XCTAssertNil(PlayerProfile.sanitizedName("\u{0301}"), "a lone combining mark draws nothing")
        XCTAssertEqual(PlayerProfile.sanitizedName("A\u{0}va\u{7}"), "Ava")
        XCTAssertEqual(PlayerProfile.sanitizedName("\u{202E}Ava"), "Ava", "no right-to-left override")
        XCTAssertEqual(PlayerProfile.sanitizedName("Zo\u{0065}\u{0301}"), "Zoe\u{0301}", "combining marks on letters stay")
        XCTAssertEqual(PlayerProfile.sanitizedName("👨‍👩‍👧 crew"), "👨‍👩‍👧 crew", "ZWJ emoji sequences survive")
        XCTAssertEqual(PlayerProfile.sanitizedName("Ava\tBen\r\nCleo"), "Ava Ben Cleo")
        XCTAssertEqual(PlayerProfile.sanitizedName("❤️"), "❤️")
    }

    func testNameCutKeepsWholeCharacters() {
        let name = String(repeating: "👍🏽", count: 25)
        let cut = try! XCTUnwrap(PlayerProfile.sanitizedName(name))
        XCTAssertEqual(cut.count, PlayerProfile.maxNameLength)
        XCTAssertTrue(cut.allSatisfy { $0 == "👍🏽" })
    }

    func testResolverNeverSubstitutesTwice() {
        // Ben's raw ID is "p1"; another player chose the *name* "p1". Their name must not be resolved again.
        let players = [PlayerInfo(id: PlayerID("p1"), name: "Ben"), PlayerInfo(id: PlayerID("p10"), name: "p1")]
        XCTAssertEqual(PlayerNameResolver.replacingIDs(in: "p10 beat p1", players: players), "p1 beat Ben")
    }

    func testResolverEdgeCases() {
        let players = [PlayerInfo(id: PlayerID("player-ab12"), name: "Ava"),
                       PlayerInfo(id: PlayerID("player-ab"), name: "Ben"),
                       PlayerInfo(id: PlayerID(""), name: "Ghost")]
        XCTAssertEqual(PlayerNameResolver.replacingIDs(in: "player-ab12 and player-ab", players: players), "Ava and Ben")
        XCTAssertEqual(PlayerNameResolver.replacingIDs(in: "player-ab123 player-abc", players: players),
                       "player-ab123 player-abc", "only whole tokens")
        XCTAssertEqual(PlayerNameResolver.replacingIDs(in: "", players: players), "")
        XCTAssertEqual(PlayerNameResolver.replacingIDs(in: "(player-ab12)!", players: players), "(Ava)!")
        XCTAssertEqual(PlayerNameResolver.replacingIDs(in: "player-ab12", players: []), "player-ab12")
        XCTAssertEqual(PlayerNameResolver.replacingIDs(in: "🎉player-ab12🎉", players: players), "🎉Ava🎉")
    }

    // MARK: - Standings

    func testDuplicateStandingsKeepOneRowPerPlayer() {
        let p = [PlayerInfo].sample(2)
        let result = GameResult(standings: [PlayerStanding(playerID: p[0].id, rank: 1, score: 9),
                                            PlayerStanding(playerID: p[1].id, rank: 2),
                                            PlayerStanding(playerID: p[0].id, rank: 3, score: 1)],
                                headline: "x")
        let rows = StandingsFormatter.rows(for: result, players: p, me: p[1].id)
        XCTAssertEqual(rows.map(\.playerID), [p[0].id, p[1].id], "IDs unique, so ForEach identity holds")
        XCTAssertEqual(rows[0].scoreText, "9 pts", "the best entry wins")
        XCTAssertEqual(rows[0].rankText, "1st", "a duplicate doesn't count as a tie")
    }

    func testEmptyResult() {
        let rows = StandingsFormatter.rows(for: GameResult(standings: [], headline: ""), players: [], me: PlayerID("x"))
        XCTAssertEqual(rows, [])
        XCTAssertEqual(StandingsFormatter.podium(rows), [])
        XCTAssertNil(StandingsFormatter.personalSummary(rows))
    }

    func testPlayerCountTextNeverClaimsMoreThanTheCap() {
        let lobby = LobbyState(sessionName: "s", hostID: PlayerID("p1"), players: .sample(3))
        XCTAssertEqual(LobbyText.playerCount(lobby, game: DuelGame.info), "3 players (max 2)")
        XCTAssertEqual(LobbyText.playerCount(lobby, game: BumpGame.info), "3 of 4 players")
    }

    func testProfileEncodingIsUnchanged() throws {
        let p = PlayerProfile(id: PlayerID("player-x"), name: "Ava", avatar: "hare.fill", favoriteColorIndex: 3)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as? [String: Any]
        XCTAssertEqual(Set(try XCTUnwrap(json).keys), ["id", "name", "avatar", "favoriteColorIndex"])
        XCTAssertEqual(try JSONDecoder().decode(PlayerProfile.self, from: JSONEncoder().encode(p)), p)
        XCTAssertThrowsError(try JSONDecoder().decode(PlayerProfile.self, from: Data(#"{"name":"x"}"#.utf8)),
                             "without an id there is nothing worth keeping")
    }

    // MARK: - Small helpers

    func testHandSelectionDegenerateLimits() {
        let a = Card("AS")!, b = Card("KH")!
        XCTAssertEqual(HandSelection.toggle(a, in: [], limit: 0), [])
        XCTAssertEqual(HandSelection.toggle(a, in: [], limit: -3), [])
        XCTAssertEqual(HandSelection.toggle(a, in: [a, b], limit: 1), [b], "deselecting always works")
    }

    func testToastQueueClampsAndForgetsDismissedToasts() {
        var q = ToastQueue(maxVisible: 0)
        XCTAssertEqual(q.maxVisible, 1)
        let t0 = Date(timeIntervalSince1970: 0)
        q.sync([Toast(id: 1, message: "a"), Toast(id: 2, message: "b")], now: t0)
        XCTAssertEqual(q.visible.map(\.id), [2])
        XCTAssertEqual(q.expired(now: t0), [1])
        q.sync([], now: t0)
        XCTAssertNil(q.nextDeadline)
        XCTAssertEqual(q.firstSeen, [:])
    }
}

/// Sessions ending at each phase, seen through `AppModel` (what the full-screen cover shows).
@MainActor
final class ReviewSessionTests: XCTestCase {
    var network: InMemoryNetwork!
    var hostTransports: [InMemoryTransport] = []

    func makeModel(name: String, games: [AnyGame] = [AnyGame(BumpGame.self), AnyGame(DuelGame.self)]) -> AppModel {
        if network == nil { network = InMemoryNetwork() }
        let store = InMemoryProfileStore(profile: PlayerProfile(id: PlayerID("player-\(name.lowercased())"),
                                                                name: name, avatar: "hare.fill", favoriteColorIndex: 2))
        return AppModel(games: games, store: store) { [unowned self] display, _ in
            let t = self.network.addPeer(named: "\(display)-host\(self.hostTransports.count)")
            self.hostTransports.append(t)
            return t
        }
    }

    func joined(_ hostModel: AppModel, name: String) async -> (AppModel, ClientSession) {
        let m = makeModel(name: name)
        let c = m.join(transport: network.addPeer(named: name), host: hostTransports[0].localPeer)
        await network.settle()
        return (m, c)
    }

    // MARK: - Profile storage

    func testStoredProfileMissingFieldsKeepsItsID() async throws {
        let suite = "AppUITests.partial.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // e.g. saved by a build before favoriteColorIndex existed, with a mistyped avatar
        defaults.set(Data(#"{"id":"player-keepme","name":"Zed","avatar":42}"#.utf8), forKey: "k")
        let profile = UserDefaultsProfileStore(defaults: defaults, key: "k").loadOrCreate()
        XCTAssertEqual(profile.id, PlayerID("player-keepme"))
        XCTAssertEqual(profile.name, "Zed")
        XCTAssertTrue(PlayerProfile.isValidAvatar(profile.avatar))
        XCTAssertEqual(profile.favoriteColorIndex, 0)
        let again = UserDefaultsProfileStore(defaults: defaults, key: "k").load()
        XCTAssertEqual(again, profile, "the repaired profile was saved")
    }

    func testEmptyStoredIDIsReplacedOnce() async {
        let store = InMemoryProfileStore(profile: PlayerProfile(id: PlayerID("  "), name: "Ava", avatar: "hare.fill"))
        let first = store.loadOrCreate(), second = store.loadOrCreate()
        XCTAssertTrue(first.id.rawValue.hasPrefix("player-"))
        XCTAssertEqual(first, second, "the new ID is saved and then stable")
        XCTAssertEqual(first.name, "Ava")
    }

    func testLongDefaultSessionNameIsNotCutToTheNameLimit() async {
        let model = makeModel(name: "Alexandra Montgomery")   // 20 characters, the longest allowed name
        let host = model.host(sessionName: model.profile.defaultSessionName)
        XCTAssertEqual(host.lobby.sessionName, "Alexandra Montgomery's game")
        let long = model.host(sessionName: String(repeating: "x", count: 60))
        XCTAssertEqual(long.lobby.sessionName.count, AppModel.maxSessionNameLength)
        let invisible = model.host(sessionName: "\u{200B}\u{200B}")
        XCTAssertEqual(invisible.lobby.sessionName, "Alexandra Montgomery's game")
    }

    func testCloseSessionNeverLeavesTheRadioRunning() async {
        let model = makeModel(name: "Ava")
        let host = model.host(sessionName: "x")
        model.closeSession()
        XCTAssertNil(model.activeSession)
        XCTAssertEqual(host.phase, .disconnected)
        XCTAssertFalse(hostTransports[0].isStarted)
        model.closeSession()
        model.leaveSession()   // both idempotent with nothing active
    }

    func testKickedInTheLobbyShowsTheReasonUntilClosed() async {
        let hostModel = makeModel(name: "Ava")
        let host = hostModel.host(sessionName: "Night", gameID: "duel")
        let (benModel, ben) = await joined(hostModel, name: "Ben")
        XCTAssertTrue(ben.hasJoined)
        host.kick(ben.me.id)
        await network.settle()
        XCTAssertEqual(ben.phase, .disconnected)
        XCTAssertEqual(ben.connectionError, "The host removed you from the session")
        XCTAssertTrue(benModel.activeSession?.session === ben, "the cover stays up to show why")
        benModel.closeSession()
        XCTAssertNil(benModel.activeSession)
        XCTAssertEqual(host.lobby.players.map(\.name), ["Ava"])
    }

    func testJoiningAFullSessionEndsWithAFriendlyReason() async {
        let hostModel = makeModel(name: "Ava")
        let host = hostModel.host(sessionName: "Night")
        _ = await joined(hostModel, name: "Ben")
        // Fill the lobby to the cap with more guests.
        var guests: [ClientSession] = []
        for i in 0..<(host.lobby.maxPlayers - 2) {
            let (_, g) = await joined(hostModel, name: "G\(i)")
            guests.append(g)
        }
        XCTAssertTrue(host.lobby.isFull)
        let (lateModel, late) = await joined(hostModel, name: "Late")
        XCTAssertFalse(late.hasJoined)
        XCTAssertEqual(late.phase, .disconnected)
        XCTAssertEqual(late.connectionError, "This session is full")
        XCTAssertTrue(lateModel.activeSession?.client === late)
    }

    func testHostEndingMidGameDisconnectsClients() async throws {
        let hostModel = makeModel(name: "Ava")
        let host = hostModel.host(sessionName: "Night", gameID: "duel")
        let (_, ben) = await joined(hostModel, name: "Ben")
        XCTAssertTrue(host.startGame(seed: 3))
        await network.settle()
        XCTAssertEqual(ben.phase.kind, .playing)
        hostModel.leaveSession()
        await network.settle()
        XCTAssertNil(hostModel.activeSession)
        XCTAssertEqual(ben.phase, .disconnected)
        XCTAssertNotNil(ben.connectionError)
        XCTAssertNil(ben.gameRuntime)
    }

    func testGuestLeavingMidGameIsStillNamedInStandings() async throws {
        let hostModel = makeModel(name: "Ava")
        let host = hostModel.host(sessionName: "Night", gameID: "bump")
        let (benModel, ben) = await joined(hostModel, name: "Ben")
        let (_, cleo) = await joined(hostModel, name: "Cleo")
        XCTAssertTrue(host.startGame(seed: 1))
        await network.settle()
        // What SessionContainerView does on phase change.
        hostModel.remember(try XCTUnwrap(host.gameRuntime).players)
        cleo.leave()
        await network.settle()
        XCTAssertEqual(host.lobby.players.map(\.name), ["Ava", "Ben"])
        let rt = try XCTUnwrap(ben.gameRuntime)
        for _ in 0..<3 { rt.sendAction(try GameCoding.encode(BumpGame.Action.bump)) }
        await network.settle()
        let result = try XCTUnwrap(host.phase.result)
        let roster = hostModel.rosterForStandings(lobby: host.lobby.players)
        let rows = StandingsFormatter.rows(for: result, players: roster, me: host.me.id)
        XCTAssertEqual(Set(rows.map(\.name)), ["Ava", "Ben", "Cleo"], "Cleo left but is still named")
        XCTAssertFalse(rows.contains { $0.name == StandingsFormatter.departedName })
        XCTAssertEqual(benModel.activeSession?.session.phase.kind, .gameOver)
        // Play again with the two who are left, then the host sends everyone back to the lobby.
        XCTAssertTrue(host.playAgain(seed: 2))
        await network.settle()
        XCTAssertEqual(ben.phase.kind, .playing)
        host.returnToLobby()
        await network.settle()
        XCTAssertEqual(ben.phase, .lobby)
        XCTAssertEqual(host.phase, .lobby)
    }

    func testGuestLeavingTwoPlayerGameEndsItForTheHost() async throws {
        let hostModel = makeModel(name: "Ava")
        let host = hostModel.host(sessionName: "Night", gameID: "duel")
        let (benModel, ben) = await joined(hostModel, name: "Ben")
        XCTAssertTrue(host.startGame(seed: 1))
        await network.settle()
        hostModel.remember(try XCTUnwrap(host.gameRuntime).players)
        benModel.leaveSession()
        await network.settle()
        XCTAssertNil(benModel.activeSession)
        XCTAssertEqual(ben.phase, .disconnected)
        let result = try XCTUnwrap(host.phase.result, "the host isn't left stuck in a two-player game alone")
        let rows = StandingsFormatter.rows(for: result, players: hostModel.rosterForStandings(lobby: host.lobby.players),
                                           me: host.me.id)
        XCTAssertEqual(StandingsFormatter.personalSummary(rows), "You won!")
        XCTAssertEqual(rows.last?.name, "Ben")
        XCTAssertNotNil(host.startBlockedReason, "Duel can't be replayed alone")
        XCTAssertFalse(host.playAgain())
    }

    func testSoloPlayThroughAndReplay() async throws {
        let model = makeModel(name: "Ava")
        let solo = try XCTUnwrap(model.playSolo(AnyGame(BumpGame.self)))
        XCTAssertEqual(solo.lobby.sessionName, "Bump solo")
        let rt = try XCTUnwrap(solo.gameRuntime)
        for _ in 0..<3 { rt.sendAction(try GameCoding.encode(BumpGame.Action.bump)) }
        let result = try XCTUnwrap(solo.phase.result)
        let rows = StandingsFormatter.rows(for: result, players: model.rosterForStandings(lobby: solo.lobby.players),
                                           me: solo.me.id)
        XCTAssertEqual(StandingsFormatter.personalSummary(rows), "You won!")
        XCTAssertTrue(solo.playAgain(seed: 9))
        XCTAssertEqual(solo.phase.kind, .playing)
        rt.sendAction(try GameCoding.encode(BumpGame.Action.bump))   // the old runtime is dead
        XCTAssertEqual(solo.phase.kind, .playing)
        model.leaveSession()
        XCTAssertEqual(solo.phase, .disconnected)
        XCTAssertNil(model.activeSession)
    }

    func testJoiningReplacesAHostedSession() async {
        let model = makeModel(name: "Ava")
        let hosted = model.host(sessionName: "mine")
        let other = makeModel(name: "Ben").host(sessionName: "theirs")
        _ = other
        let client = model.join(transport: network.addPeer(named: "Ava-client"), host: hostTransports[1].localPeer)
        await network.settle()
        XCTAssertEqual(hosted.phase, .disconnected, "the old session is ended, not leaked")
        XCTAssertTrue(model.activeSession?.client === client)
        XCTAssertTrue(client.hasJoined)
    }

    func testRememberOnlyWritesChanges() async {
        let model = makeModel(name: "Ava")
        let ava = PlayerInfo(id: PlayerID("a"), name: "Ava")
        model.remember([ava, ava])
        var renamed = ava
        renamed.name = "Ava B"
        model.remember([renamed])
        XCTAssertEqual(model.knownPlayers[ava.id]?.name, "Ava B")
        XCTAssertEqual(model.rosterForStandings(lobby: [renamed]).count, 1, "no duplicate for someone in the lobby")
    }
}
