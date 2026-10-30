import XCTest
import GameCore
@testable import AppUI

final class StandingsTests: XCTestCase {
    let players: [PlayerInfo] = .sample(4)

    func testOrdinals() {
        let expected = [1: "1st", 2: "2nd", 3: "3rd", 4: "4th", 11: "11th", 12: "12th", 13: "13th",
                        21: "21st", 22: "22nd", 23: "23rd", 101: "101st", 111: "111th", 112: "112th"]
        for (n, s) in expected { XCTAssertEqual(StandingsFormatter.ordinal(n), s) }
    }

    func testMedalsAndScores() {
        XCTAssertEqual(StandingsFormatter.medal(forRank: 1), .gold)
        XCTAssertEqual(StandingsFormatter.medal(forRank: 3), .bronze)
        XCTAssertNil(StandingsFormatter.medal(forRank: 4))
        XCTAssertEqual(StandingsFormatter.scoreText(1), "1 pt")
        XCTAssertEqual(StandingsFormatter.scoreText(0), "0 pts")
        XCTAssertEqual(StandingsFormatter.scoreText(-1), "-1 pt")
        XCTAssertEqual(StandingsFormatter.scoreText(12), "12 pts")
        XCTAssertNil(StandingsFormatter.scoreText(nil))
    }

    func testRowsUseNamesTiesAndMe() {
        let ids = players.map(\.id)
        let result = GameResult.ranked(byScore: [ids[0]: 5, ids[1]: 9, ids[2]: 5, ids[3]: 1])
        let rows = StandingsFormatter.rows(for: result, players: players, me: ids[2])
        XCTAssertEqual(rows.map(\.name), ["Ben", "Ava", "Cleo", "Dev"])
        XCTAssertEqual(rows.map(\.rankText), ["1st", "=2nd", "=2nd", "4th"])
        XCTAssertEqual(rows.map(\.medal), [.gold, .silver, .silver, nil])
        XCTAssertEqual(rows.map(\.scoreText), ["9 pts", "5 pts", "5 pts", "1 pt"])
        XCTAssertEqual(rows.filter(\.isMe).map(\.name), ["Cleo"])
        XCTAssertEqual(rows.filter(\.isWinner).map(\.name), ["Ben"])
        XCTAssertEqual(rows[0].avatar, [PlayerInfo].sample(2)[1].avatar)
        XCTAssertEqual(rows[0].colorIndex, 1)
        XCTAssertEqual(StandingsFormatter.personalSummary(rows), "You tied for 2nd")
    }

    func testDepartedPlayersGetAPlaceholder() {
        let gone = PlayerID("player-gone")
        let result = GameResult(standings: [PlayerStanding(playerID: players[0].id, rank: 1),
                                            PlayerStanding(playerID: gone, rank: 2, detail: "left")],
                                headline: "x")
        let rows = StandingsFormatter.rows(for: result, players: players, me: players[0].id)
        XCTAssertEqual(rows[1].name, StandingsFormatter.departedName)
        XCTAssertEqual(rows[1].detail, "left")
        XCTAssertNil(rows[1].scoreText)
        XCTAssertEqual(StandingsFormatter.personalSummary(rows), "You won!")
    }

    func testPersonalSummaryVariants() {
        let ids = players.map(\.id)
        let tie = GameResult(standings: ids.prefix(2).map { PlayerStanding(playerID: $0, rank: 1) }, headline: "Draw")
        XCTAssertEqual(StandingsFormatter.personalSummary(StandingsFormatter.rows(for: tie, players: players, me: ids[0])),
                       "You tied for 1st!")
        let win = GameResult.winner(ids[0], among: Array(ids.prefix(3)), headline: "")
        let rows = StandingsFormatter.rows(for: win, players: players, me: ids[1])
        XCTAssertEqual(StandingsFormatter.personalSummary(rows), "You tied for 2nd")
        XCTAssertNil(StandingsFormatter.personalSummary(StandingsFormatter.rows(for: win, players: players, me: ids[3])))
        let solo = GameResult(standings: [PlayerStanding(playerID: ids[0], rank: 1),
                                          PlayerStanding(playerID: ids[1], rank: 2),
                                          PlayerStanding(playerID: ids[2], rank: 3)], headline: "")
        XCTAssertEqual(StandingsFormatter.personalSummary(StandingsFormatter.rows(for: solo, players: players, me: ids[2])),
                       "You came 3rd")
    }

    func testPodiumOrder() {
        let ids = players.map(\.id)
        let result = GameResult.ranked(byScore: [ids[0]: 4, ids[1]: 3, ids[2]: 2, ids[3]: 1])
        let rows = StandingsFormatter.rows(for: result, players: players, me: ids[0])
        XCTAssertEqual(StandingsFormatter.podium(rows).map(\.rank), [2, 1, 3])
        XCTAssertEqual(StandingsFormatter.podium(Array(rows.prefix(2))).map(\.rank), [2, 1])
        XCTAssertEqual(StandingsFormatter.podium(Array(rows.prefix(1))).map(\.rank), [1])
        XCTAssertEqual(StandingsFormatter.podium([]), [])
    }

    func testHeadlineReplacesRawIDs() {
        let p = [PlayerInfo(id: PlayerID("player-k3f9x2m7q8wd"), name: "Ava"),
                 PlayerInfo(id: PlayerID("p1"), name: "Ben"),
                 PlayerInfo(id: PlayerID("p12"), name: "Cleo")]
        let r = GameResult(standings: [], headline: "player-k3f9x2m7q8wd wins!")
        XCTAssertEqual(StandingsFormatter.headline(for: r, players: p), "Ava wins!")
        XCTAssertEqual(PlayerNameResolver.replacingIDs(in: "p12 beat p1, not p1x or xp1.", players: p),
                       "Cleo beat Ben, not p1x or xp1.")
        XCTAssertEqual(PlayerNameResolver.replacingIDs(in: "p1p1 p1", players: p), "p1p1 Ben")
        XCTAssertEqual(PlayerNameResolver.replacingIDs(in: "Nobody here", players: []), "Nobody here")
        XCTAssertEqual(PlayerNameResolver.replacingIDs(in: "", players: p), "")
    }
}
