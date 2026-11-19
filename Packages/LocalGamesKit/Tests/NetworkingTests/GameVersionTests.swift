import XCTest
import GameCore
@testable import Networking

/// The lobby knows which version of each game every phone speaks, says who needs to update, and the host won't
/// start a game that someone can't play.
final class GameVersionTests: XCTestCase {
    func player(_ id: String, bot: Bool = false) -> PlayerInfo {
        var p = PlayerInfo(id: PlayerID(id), name: id.capitalized)
        p.isBot = bot
        return p
    }

    func testGapNamesWhoIsBehindAndIgnoresBots() throws {
        let ava = player("ava"), ben = player("ben"), cleo = player("cleo"), bot = player("bot", bot: true)
        var lobby = LobbyState(sessionName: "t", hostID: ava.id, players: [ava, ben, cleo, bot])
        lobby.gameVersions = ["ava": ["racing": 2, "chess": 1], "ben": ["racing": 1, "chess": 1], "cleo": ["racing": 2]]
        XCTAssertNil(lobby.versionGap(for: "unknown"), "nobody has it: nothing to compare")
        let racing = try XCTUnwrap(lobby.versionGap(for: "racing"))
        XCTAssertEqual(racing.behind.map(\.id), [ben.id])
        XCTAssertEqual(racing.newest.map(\.id), [ava.id, cleo.id])
        XCTAssertEqual(racing.message(gameTitle: "Racing", viewer: ava.id), "Ben needs to update KTG to play Racing.")
        XCTAssertEqual(racing.message(gameTitle: "Racing", viewer: ben.id),
                       "Ava has a newer version of KTG. Update yours to play Racing.")
        let chess = try XCTUnwrap(lobby.versionGap(for: "chess"), "a phone without the game counts as behind")
        XCTAssertEqual(chess.behind.map(\.id), [cleo.id])
        lobby.gameVersions["cleo"]?["chess"] = 1
        XCTAssertNil(lobby.versionGap(for: "chess"))
        lobby.gameVersions["ben"]?["racing"] = 2
        lobby.gameVersions["cleo"] = nil
        XCTAssertEqual(lobby.versionGap(for: "racing")?.message(gameTitle: "Racing", viewer: ava.id),
                       "Cleo needs to update KTG to play Racing.")
    }

    func testListJoinsNames() {
        XCTAssertEqual(GameVersions.list([]), "")
        XCTAssertEqual(GameVersions.list(["A", "B"]), "A and B")
        XCTAssertEqual(GameVersions.list(["A", "B", "C"]), "A, B and C")
    }

    func testOlderLobbyWithoutVersionsStillDecodes() throws {
        let lobby = LobbyState(sessionName: "t", hostID: PlayerID("a"), players: [player("a")])
        var json = try JSONSerialization.jsonObject(with: GameCoding.encode(lobby)) as! [String: Any]
        json["gameVersions"] = nil
        let back = try GameCoding.decode(LobbyState.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(back.gameVersions, [:])
    }

    @MainActor
    func testHostWontStartAGameSomeoneIsBehindOn() async throws {
        let t = Table(clients: 1)
        t.host.selectGame("tic-tac-toe")
        XCTAssertTrue(t.host.canStart, "real clients send their versions, so everyone matches")
        let id = t.clients[0].me.id.rawValue
        XCTAssertEqual(t.host.lobby.gameVersions[id]?["tic-tac-toe"], 1)
        // Pretend the guest's phone has an older Tic-Tac-Toe.
        t.host.lobby.gameVersions[id]?["tic-tac-toe"] = 0
        XCTAssertFalse(t.host.canStart)
        XCTAssertFalse(t.host.startGame(seed: 1))
    }
}
