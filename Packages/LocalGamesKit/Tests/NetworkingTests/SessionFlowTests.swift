import XCTest
import GameCore
@testable import Networking

/// What the session tells the UI about waiting and endings: away players and bot strengths in the lobby,
/// toast symbols, and why a client's session ended.
@MainActor
final class SessionFlowTests: XCTestCase {
    func testAwayPlayersAreSharedInTheLobbyWithToasts() async throws {
        let t = Table(clients: 2, reconnectGrace: 30)
        t.host.selectGame("tally")
        t.host.startGame(seed: 1)
        let dropped = t.clients[0], watcher = t.clients[1]

        t.network.disconnect(t.network[1])
        XCTAssertEqual(t.host.lobby.awayPlayerIDs, [dropped.me.id.rawValue])
        XCTAssertEqual(watcher.lobby.awayPlayerIDs, [dropped.me.id.rawValue])
        XCTAssertEqual(watcher.lobby.awayPlayers.map(\.id), [dropped.me.id])
        let lost = try XCTUnwrap(watcher.toasts.last)
        XCTAssertEqual(lost.message, "\(dropped.me.name) lost connection. Waiting for them to come back…")
        XCTAssertEqual(lost.symbol, ToastSymbol.lostConnection)
        XCTAssertEqual(watcher.toasts.filter { $0.message.contains("lost connection") }.count, 1, "said once")
        XCTAssertEqual(t.host.toasts.last?.symbol, ToastSymbol.lostConnection)

        t.network.connect(t.network[1], to: t.network[0])
        XCTAssertEqual(watcher.lobby.awayPlayerIDs, [])
        XCTAssertEqual(watcher.toasts.last?.message, "\(dropped.me.name) is back")
        XCTAssertEqual(watcher.toasts.last?.symbol, ToastSymbol.back)
        XCTAssertEqual(t.host.toasts.last?.symbol, ToastSymbol.back)
    }

    func testLeavingUsesTheLeftSymbol() async {
        let t = Table(clients: 2)
        t.clients[0].leave()
        XCTAssertEqual(t.host.toasts.last?.symbol, ToastSymbol.left)
        XCTAssertEqual(t.clients[1].toasts.last?.symbol, ToastSymbol.left)
        XCTAssertEqual(t.clients[1].toasts.last?.resolvedSymbol, "person.fill.xmark")
        XCTAssertEqual(Toast(id: 1, message: "Hi").resolvedSymbol, "sparkles")
        XCTAssertEqual(Toast(id: 2, message: "No", style: .error).resolvedSymbol, "exclamationmark.triangle.fill")
    }

    func testBotSkillsReachEveryPhone() async throws {
        let t = Table(clients: 1)
        let bot = try XCTUnwrap(t.host.addBot(skill: .easy))
        XCTAssertEqual(t.clients[0].lobby.botSkill(bot.id), .easy)
        t.host.setBotSkill(bot.id, .hard)
        XCTAssertEqual(t.clients[0].lobby.botSkill(bot.id), .hard)
        t.host.removeBot(bot.id)
        XCTAssertNil(t.clients[0].lobby.botSkill(bot.id))
    }

    func testBlockedReasonsSayWhatToDo() async {
        let t = Table(clients: 1)
        t.host.selectGame("tally")
        t.host.addBot()
        XCTAssertEqual(t.host.startBlockedReason, "Tally needs real people. Remove the computer players to start.")
    }

    func testEndReasons() async {
        XCTAssertEqual(ClientSession.EndReason(kickReason: "The host ended the session"), .hostEnded)
        XCTAssertEqual(ClientSession.EndReason(kickReason: "The host removed you from the session"), .removed)
        XCTAssertEqual(ClientSession.EndReason(kickReason: "This session is full"), .full)
        XCTAssertEqual(ClientSession.EndReason(kickReason: ClientSession.EndReason.versionMismatch.message), .versionMismatch)
        XCTAssertEqual(ClientSession.EndReason(
            kickReason: "This phone and the host run different versions of KTG. Update both to play together."), .versionMismatch)
        XCTAssertEqual(ClientSession.EndReason(kickReason: ClientSession.EndReason.alreadyJoinedMessage),
                       .other("You're already in this game on another device."))

        let t = Table(clients: 1)
        t.host.leave()
        XCTAssertEqual(t.clients[0].endReason, .hostEnded)

        let u = Table(clients: 1)
        u.host.kick(u.clients[0].me.id)
        XCTAssertEqual(u.clients[0].endReason, .removed)

        let v = Table(clients: 1)
        v.clients[0].leave()
        XCTAssertNil(v.clients[0].endReason, "a normal leave is not an error")
    }

    func testOlderLobbySnapshotsStillDecode() async throws {
        let old = #"{"sessionName":"Ava's game","hostID":"a","players":[],"maxPlayers":8,"isGameInProgress":false}"#
        let lobby = try JSONDecoder().decode(LobbyState.self, from: Data(old.utf8))
        XCTAssertEqual(lobby.awayPlayerIDs, [])
        XCTAssertEqual(lobby.botSkills, [:])
        var full = lobby
        full.awayPlayerIDs = ["b"]
        full.botSkills = ["c": .hard]
        XCTAssertEqual(try JSONDecoder().decode(LobbyState.self, from: JSONEncoder().encode(full)), full)
    }
}
