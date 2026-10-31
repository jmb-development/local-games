import XCTest
import GameCore
import Networking
@testable import AppUI

@MainActor
final class AppModelTests: XCTestCase {
    var network: InMemoryNetwork!
    var hostTransports: [InMemoryTransport] = []

    func makeModel(name: String = "Ava", games: [AnyGame]? = nil) -> AppModel {
        if network == nil { network = InMemoryNetwork() }
        let store = InMemoryProfileStore(profile: PlayerProfile(id: PlayerID("player-\(name.lowercased())"),
                                                                name: name, avatar: "hare.fill", favoriteColorIndex: 2))
        return AppModel(games: games ?? [AnyGame(BumpGame.self), AnyGame(DuelGame.self)], store: store) { [unowned self] display, _ in
            let t = self.network.addPeer(named: "\(display)-host\(self.hostTransports.count)")
            self.hostTransports.append(t)
            return t
        }
    }

    func testProfileUpdatesAreSanitizedAndSaved() async {
        let store = InMemoryProfileStore()
        let model = AppModel(games: [], store: store)
        let original = model.profile
        model.updateProfile(name: "  Zoe  ", avatar: "dog.fill", favoriteColorIndex: 9)
        XCTAssertEqual(model.profile.name, "Zoe")
        XCTAssertEqual(model.profile.avatar, "dog.fill")
        XCTAssertEqual(model.profile.favoriteColorIndex, 1)
        XCTAssertEqual(model.profile.id, original.id)
        XCTAssertEqual(store.profile, model.profile)
        let saves = store.saveCount
        model.updateProfile(name: "   ", avatar: "not a symbol")
        XCTAssertEqual(model.profile.name, "Zoe", "invalid input keeps the old values")
        XCTAssertEqual(model.profile.avatar, "dog.fill")
        XCTAssertEqual(store.saveCount, saves, "no change, no save")
    }

    func testFilteredGamesAndCategories() async {
        let model = makeModel()
        XCTAssertEqual(model.filteredGames.map(\.id), ["bump", "duel"])
        model.filter = CatalogFilter(category: .solo)
        XCTAssertEqual(model.filteredGames.map(\.id), ["bump"])
        XCTAssertEqual(model.categories, [.cards, .party, .kids, .solo])
        XCTAssertEqual(model.game(id: "duel")?.info.title, "Duel")
        XCTAssertNil(model.game(id: nil))
    }

    func testHostingPresentsALobbyAndPopsNavigation() async {
        let model = makeModel()
        model.path = [.hostSetup(gameID: "duel")]
        let host = model.host(sessionName: "  Friday night  ", gameID: "duel")
        XCTAssertEqual(model.path, [])
        XCTAssertTrue(model.activeSession?.session === host)
        XCTAssertTrue(model.activeSession?.host === host)
        XCTAssertNil(model.activeSession?.client)
        XCTAssertEqual(host.lobby.sessionName, "Friday night")
        XCTAssertEqual(host.lobby.selectedGameID, "duel")
        XCTAssertEqual(host.me.colorIndex, 2, "favourite colour is requested")
        XCTAssertEqual(host.startBlockedReason, "Waiting for 1 more player. Friends can join.")
        XCTAssertEqual(hostTransports.count, 1)
        XCTAssertTrue(hostTransports[0].isStarted)
    }

    func testBlankSessionNameFallsBackToDefault() async {
        let model = makeModel()
        let host = model.host(sessionName: "   ")
        XCTAssertEqual(host.lobby.sessionName, "Ava's game")
        XCTAssertNil(host.lobby.selectedGameID)
    }

    func testJoinThenPlayThroughToStandings() async {
        let hostModel = makeModel(name: "Ava")
        let host = hostModel.host(sessionName: "Game night", gameID: "duel")
        let clientModel = makeModel(name: "Ben")
        let clientTransport = network.addPeer(named: "Ben")
        let client = clientModel.join(transport: clientTransport, host: hostTransports[0].localPeer)
        await network.settle()
        XCTAssertTrue(client.hasJoined)
        XCTAssertTrue(clientModel.activeSession?.client === client)
        XCTAssertEqual(host.lobby.players.map(\.name), ["Ava", "Ben"])
        XCTAssertEqual(LobbyText.playerCount(client.lobby, game: DuelGame.info), "2 of 2 players")
        XCTAssertEqual(LobbyText.clientWaiting(client.lobby, game: DuelGame.info), "Waiting for Ava to start Duel…")
        clientModel.remember(client.lobby.players)

        XCTAssertTrue(host.startGame(seed: 1))
        await network.settle()
        XCTAssertEqual(client.phase.kind, .playing)
        // Ben bumps three times through his runtime and wins.
        let rt = try! XCTUnwrap(client.gameRuntime)
        for _ in 0..<3 { rt.sendAction(try! GameCoding.encode(BumpGame.Action.bump)) }
        await network.settle()
        let result = try! XCTUnwrap(client.phase.result)
        let roster = clientModel.rosterForStandings(lobby: client.lobby.players)
        let rows = StandingsFormatter.rows(for: result, players: roster, me: client.me.id)
        XCTAssertEqual(rows.first?.name, "Ben")
        XCTAssertEqual(StandingsFormatter.personalSummary(rows), "You won!")
        XCTAssertEqual(StandingsFormatter.headline(for: result, players: roster), "player-ben wins!".replacingOccurrences(of: "player-ben", with: "Ben"))
    }

    func testDepartedPlayersStayNamedForStandings() async {
        let model = makeModel()
        let ava = PlayerInfo(id: PlayerID("a"), name: "Ava"), ben = PlayerInfo(id: PlayerID("b"), name: "Ben")
        model.remember([ava, ben])
        XCTAssertEqual(model.rosterForStandings(lobby: [ava]).map(\.name), ["Ava", "Ben"])
        model.closeSession()
        XCTAssertEqual(model.knownPlayers, [:])
    }

    func testPlaySoloStartsImmediately() async {
        let model = makeModel()
        let solo = try! XCTUnwrap(model.playSolo(AnyGame(BumpGame.self)))
        XCTAssertEqual(solo.phase.kind, .playing)
        XCTAssertEqual(solo.lobby.maxPlayers, 1)
        XCTAssertTrue(model.activeSession?.session === solo)
        XCTAssertTrue(hostTransports.isEmpty, "solo never touches the radio transport")
        XCTAssertNil(model.playSolo(AnyGame(DuelGame.self)), "two-player games can't be played solo")
        XCTAssertTrue(model.activeSession?.session === solo, "a refused solo start keeps the current session")
    }

    func testLeaveEndsTheSessionAndReturnsHome() async {
        let model = makeModel()
        let host = model.host(sessionName: "x")
        model.leaveSession()
        XCTAssertNil(model.activeSession)
        XCTAssertEqual(host.phase, .disconnected)
        XCTAssertFalse(hostTransports[0].isStarted)
    }

    func testStartingAnotherSessionLeavesThePreviousOne() async {
        let model = makeModel()
        let first = model.host(sessionName: "one")
        let firstID = model.activeSession?.id
        let second = model.host(sessionName: "two")
        XCTAssertEqual(first.phase, .disconnected)
        XCTAssertTrue(model.activeSession?.session === second)
        XCTAssertNotEqual(model.activeSession?.id, firstID)
    }

    func testClientWaitingTexts() async {
        var lobby = LobbyState(sessionName: "s", hostID: PlayerID("a"), players: [PlayerInfo(id: PlayerID("a"), name: "Ava")])
        XCTAssertEqual(LobbyText.playerCount(lobby), "Just you")
        XCTAssertEqual(LobbyText.clientWaiting(lobby, game: nil), "Waiting for Ava to pick a game…")
        lobby.isGameInProgress = true
        XCTAssertEqual(LobbyText.clientWaiting(lobby, game: BumpGame.info), "A round of Bump is on. You'll join the next one.")
        lobby.players.append(PlayerInfo(id: PlayerID("b"), name: "Ben"))
        XCTAssertEqual(LobbyText.playerCount(lobby), "2 players")
        XCTAssertEqual(LobbyText.playerCount(LobbyState(sessionName: "", hostID: PlayerID("z"), players: [])), "0 players")
    }
}
