import XCTest
import GameCore
import Networking
@testable import AppUI

/// Hosting and joining over SharePlay through `AppModel` (the GroupActivities glue feeds it transports on device;
/// here an `InMemorySharePlayCall` does).
@MainActor
final class SharePlayAppModelTests: XCTestCase {
    let token = UUID()
    let games = [AnyGame(BumpGame.self), AnyGame(DuelGame.self)]

    private func model(_ name: String) -> AppModel {
        let store = InMemoryProfileStore(profile: PlayerProfile(id: PlayerID("player-\(name.lowercased())"),
                                                                name: name, avatar: "hare.fill"))
        return AppModel(games: games, store: store)
    }

    private func transport(_ call: InMemorySharePlayCall, _ role: SharePlayTransport.Role, _ name: String) -> SharePlayTransport {
        SharePlayTransport(channel: call.addParticipant(), role: role, displayName: name, hostToken: token, hostName: "Ava")
    }

    func testHostAndJoinOverSharePlay() async throws {
        let call = InMemorySharePlayCall()
        let ava = model("Ava"), ben = model("Ben")
        ava.path = [.hostSetup(gameID: nil)]
        let host = ava.hostOverSharePlay(transport(call, .host, "Ava"), sessionName: "  ", gameID: "duel")
        XCTAssertEqual(ava.path, [])
        XCTAssertTrue(ava.isOnSharePlay)
        XCTAssertEqual(host.lobby.sessionName, "Ava's game", "blank name falls back")
        XCTAssertEqual(host.lobby.selectedGameID, "duel")

        let client = ben.joinOverSharePlay(transport(call, .client, "Ben"))
        XCTAssertTrue(ben.isOnSharePlay)
        XCTAssertTrue(client.hasJoined, "no browsing: the host is found by itself")
        XCTAssertEqual(host.lobby.players.map(\.name), ["Ava", "Ben"])
        XCTAssertTrue(host.canStart)

        // Nearby play is unaffected.
        let local = model("Cleo")
        local.host(sessionName: "Nearby")
        XCTAssertFalse(local.isOnSharePlay)
    }

    func testSharePlayEndingClosesTheSessionWithANotice() async {
        let call = InMemorySharePlayCall()
        let ava = model("Ava"), ben = model("Ben")
        ava.hostOverSharePlay(transport(call, .host, "Ava"), sessionName: "Game")
        ben.joinOverSharePlay(transport(call, .client, "Ben"))
        call.endForEveryone()
        XCTAssertNil(ava.activeSession)
        XCTAssertNil(ben.activeSession)
        XCTAssertEqual(ava.sharePlayNotice, "SharePlay ended, so the game did too.")
        XCTAssertNotNil(ben.sharePlayNotice)
    }

    func testHostLeavingShowsWhyInsteadOfTheNotice() async {
        let call = InMemorySharePlayCall()
        let ava = model("Ava"), ben = model("Ben")
        ava.hostOverSharePlay(transport(call, .host, "Ava"), sessionName: "Game")
        let client = ben.joinOverSharePlay(transport(call, .client, "Ben"))
        ava.leaveSession()
        XCTAssertNil(ava.activeSession)
        XCTAssertEqual(client.connectionError, "The host ended the session")
        XCTAssertNotNil(ben.activeSession, "the client keeps its \"session ended\" screen")
        XCTAssertNil(ben.sharePlayNotice)
    }
}
