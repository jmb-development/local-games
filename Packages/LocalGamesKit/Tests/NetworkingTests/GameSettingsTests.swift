import XCTest
import GameCore
@testable import Networking

/// `TallyGame` with one lobby setting: how many bumps win.
enum GoalTally: GameDefinition {
    typealias Action = TallyGame.Action
    typealias PrivateView = TallyGame.PrivateView

    struct State: Codable, Sendable {
        var tally: TallyGame.State
        var goal: Int
    }

    struct PublicView: Codable, Equatable, Sendable {
        var counts: [Int]
        var goal: Int
    }

    static let info = GameInfo(id: "goal-tally", title: "Goal Tally", tagline: "Count to the goal", rules: "Bump.",
                               symbol: "star.fill", categories: [.party], minPlayers: 1, maxPlayers: 4)

    static let settings = [GameSetting(id: "goal", title: "Goal",
                                       choices: [GameSetting.Choice(id: "3", title: "Three", detail: "Short."),
                                                 GameSetting.Choice(id: "5", title: "Five", detail: "Long.")],
                                       defaultChoice: "3")]

    static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        State(tally: TallyGame.initialState(players: players, seed: seed), goal: 3)
    }

    static func initialState(players: [PlayerInfo], seed: UInt64, settings: GameSettingValues) -> State {
        var state = initialState(players: players, seed: seed)
        state.goal = Int(settings["goal"] ?? "") ?? -1   // resolved by the host: never missing or invalid here
        return state
    }

    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        try TallyGame.reduce(&state.tally, input)
    }

    static func publicView(_ state: State) -> PublicView { PublicView(counts: state.tally.counts, goal: state.goal) }
    static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        TallyGame.privateView(state.tally, for: player)
    }
    static func result(_ state: State) -> GameResult? { nil }
}

#if os(iOS)
import SwiftUI
extension GoalTally: GameUI {
    @MainActor static func makeView(_ context: GameViewContext<GoalTally>) -> some View { Text("Goal Tally") }
}
#else
extension GoalTally: GameUI {}
#endif

@MainActor
final class GameSettingsTests: XCTestCase {
    func testResolveKeepsValidPicksAndDefaultsTheRest() async {
        let settings = GoalTally.settings
        XCTAssertEqual(GameSetting.resolve([:], for: settings), ["goal": "3"])
        XCTAssertEqual(GameSetting.resolve(["goal": "5"], for: settings), ["goal": "5"])
        XCTAssertEqual(GameSetting.resolve(["goal": "7", "other": "x"], for: settings), ["goal": "3"])
        XCTAssertEqual(GameSetting.resolve(["goal": "5"], for: []), [:])
        XCTAssertEqual(settings[0].choice("5")?.title, "Five")
        XCTAssertNil(settings[0].choice("7"))
        XCTAssertEqual(TallyGame.settings, [], "a game without settings has none")
    }

    func testLobbySettingsRoundTripAndOlderLobbiesDecode() async throws {
        let people = [PlayerInfo].sample(1)
        var lobby = LobbyState(sessionName: "t", hostID: people[0].id, players: people)
        lobby.gameSettings = ["goal-tally": ["goal": "5"]]
        let back = try GameCoding.decode(LobbyState.self, from: GameCoding.encode(lobby))
        XCTAssertEqual(back, lobby)
        XCTAssertEqual(back.settings(for: AnyGame(GoalTally.self)), ["goal": "5"])
        XCTAssertEqual(back.settings(for: AnyGame(TallyGame.self)), [:])

        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: GameCoding.encode(lobby)) as? [String: Any])
        XCTAssertNotNil(json["gameSettings"])
        // A lobby with no picks sends what it did before settings existed.
        var plain = lobby
        plain.gameSettings = [:]
        let plainJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: GameCoding.encode(plain)) as? [String: Any])
        XCTAssertNil(plainJSON["gameSettings"])
        XCTAssertEqual(Set(plainJSON.keys), ["sessionName", "hostID", "players", "maxPlayers", "isGameInProgress",
                                            "awayPlayerIDs", "botSkills", "gameVersions"])
        XCTAssertEqual(try GameCoding.decode(LobbyState.self, from: GameCoding.encode(plain)), plain)
        json["gameSettings"] = nil
        let older = try GameCoding.decode(LobbyState.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(older.gameSettings, [:])
        XCTAssertEqual(older.settings(for: AnyGame(GoalTally.self)), ["goal": "3"])
    }

    func testHostPicksASettingAndTheMatchStartsWithIt() async throws {
        let games = allTestGames + [AnyGame(GoalTally.self)]
        let t = Table(clients: 1, games: games)
        t.host.selectGame("goal-tally")
        await drain()
        XCTAssertEqual(t.clients[0].lobby.settings(for: games.last!), ["goal": "3"])
        // Not a setting or not a choice: ignored.
        t.host.setGameSetting("goal", to: "7")
        t.host.setGameSetting("speed", to: "5")
        await drain()
        XCTAssertEqual(t.host.lobby.gameSettings, [:])
        t.host.setGameSetting("goal", to: "5")
        await drain()
        XCTAssertEqual(t.clients[0].lobby.gameSettings, ["goal-tally": ["goal": "5"]])
        XCTAssertTrue(t.host.startGame(seed: 3))
        await drain()
        let contexts = t.contexts(GoalTally.self)
        XCTAssertEqual(contexts.count, 2)
        XCTAssertTrue(contexts.allSatisfy { $0.publicView.goal == 5 })
        // Locked while playing.
        t.host.setGameSetting("goal", to: "3")
        await drain()
        XCTAssertEqual(t.host.lobby.gameSettings["goal-tally"], ["goal": "5"])
        // A game with no setting picked still gets its defaults.
        t.host.returnToLobby()
        await drain()
        t.host.lobby.gameSettings = [:]
        XCTAssertTrue(t.host.startGame(seed: 4))
        await drain()
        XCTAssertTrue(t.contexts(GoalTally.self).allSatisfy { $0.publicView.goal == 3 })
    }

    func testResultExtrasRoundTripAndStayOffWhenEmpty() async throws {
        var result = GameResult(standings: [PlayerStanding(playerID: PlayerID("a"), rank: 1)], headline: "A wins")
        let plain = try XCTUnwrap(JSONSerialization.jsonObject(with: GameCoding.encode(result)) as? [String: Any])
        XCTAssertEqual(Set(plain.keys), ["standings", "headline", "scoreUnit"], "a game without extras sends what it always did")
        result.tables = [ResultTable(title: "Runs", columns: ["1", "R"], spokenColumns: ["Inning 1", "Runs"],
                                     rows: [ResultTable.Row(label: "a", playerID: PlayerID("a"), cells: ["2", "2"]),
                                            ResultTable.Row(label: "Total", cells: ["2", "2"], isTotal: true)])]
        result.spotlight = ResultSpotlight(title: "Star", playerID: PlayerID("a"), reason: "2 runs")
        let back = try GameCoding.decode(WireMessage.self, from: GameCoding.encode(WireMessage.gameOver(result)))
        XCTAssertEqual(back, .gameOver(result))
        XCTAssertEqual(result.tables[0].spoken(result.tables[0].rows[0], label: "Ava"), "Ava, Inning 1 2, Runs 2")
        // Only what a row needs goes on the wire: no label that is the player's id, no `isTotal` when false.
        let wire = try XCTUnwrap(JSONSerialization.jsonObject(with: GameCoding.encode(result)) as? [String: Any])
        let rows = try XCTUnwrap(((wire["tables"] as? [[String: Any]])?.first?["rows"]) as? [[String: Any]])
        XCTAssertEqual(Set(rows[0].keys), ["playerID", "cells"])
        XCTAssertEqual(Set(rows[1].keys), ["label", "cells", "isTotal"])
        var named = result
        named.tables[0].rows[0].label = "Someone else"
        let namedBack = try GameCoding.decode(GameResult.self, from: GameCoding.encode(named))
        XCTAssertEqual(namedBack.tables[0].rows[0].label, "Someone else", "a label of its own is kept")
        let bare = Data("{\"cells\":[\"1\"]}".utf8)
        XCTAssertThrowsError(try GameCoding.decode(ResultTable.Row.self, from: bare), "a row with neither a label nor a player")
        // An older phone's result (no extras) still decodes.
        let older = try GameCoding.decode(GameResult.self, from: JSONSerialization.data(withJSONObject: plain))
        XCTAssertEqual(older.tables, [])
        XCTAssertNil(older.spotlight)
    }
}
