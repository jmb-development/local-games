import XCTest
import GameCore
@testable import Networking

/// A phone whose app was closed (or crashed) mid-match opens again with a new radio identity and the same
/// `PlayerID`: inside the seat hold it gets its seat back with the whole match re-sent; after it, it lands in the
/// lobby and is told the round went on without it. Every scenario runs on the local radio and with FaceTime-like lag.
@MainActor
final class RelaunchRejoinTests: XCTestCase {
    func testRelaunchedPhoneGetsItsSeatBackWithAFullResync() async throws {
        for lag in localPlayLagProfiles {
            let t = LocalPlayTable(clients: 2, lag: lag)
            let started = await t.start("tally")
            XCTAssertTrue(started, "\(lag)")
            t.context(TallyGame.self, t.clients[0])?.send(.bump)
            _ = await waitUntil(timeout: t.timeout) { (try? t.tallyState().counts) == t.tally([1: 1]) }
            t.context(TallyGame.self, t.clients[0])?.send(.bump)
            _ = await waitUntil(timeout: t.timeout) { (try? t.tallyState().counts) == t.tally([1: 2]) }
            let matchID = try XCTUnwrap(t.clients[0].currentMatchID, "\(lag)")
            XCTAssertEqual(matchID, ClientSession.matchID(gameID: "tally", seed: 1))

            let fresh = t.relaunch(client: 0, rejoiningMatchID: matchID)
            t.clock.advance(by: 60)   // a minute to find the app and open it again: still inside the 90 s hold
            let back = await waitUntil(timeout: t.timeout) {
                fresh.hasJoined && fresh.phase.kind == .playing && t.host.awayPlayers.isEmpty
            }
            XCTAssertTrue(back, "\(lag): back in the match inside the hold")
            XCTAssertFalse(fresh.missedRound, "\(lag)")
            XCTAssertEqual(fresh.currentMatchID, matchID, "\(lag)")
            let ctx = try XCTUnwrap(t.context(TallyGame.self, fresh), "\(lag)")
            XCTAssertEqual(ctx.publicView.counts, t.tally([1: 2]), "\(lag): the whole match is re-sent")
            XCTAssertEqual(try t.tallyState().left, [], "\(lag): the game never heard Ben leave")
            XCTAssertEqual(t.host.lobby.players.count, 3, "\(lag): same seat, no duplicate")
            ctx.send(.bump)
            let moved = await waitUntil(timeout: t.timeout) { (try? t.tallyState().counts) == t.tally([1: 3]) }
            XCTAssertTrue(moved, "\(lag): and plays on from the new radio identity")
            t.host.leave()
        }
    }

    func testOldLinkThatStillLooksConnectedIsReplacedAfterThreeSeconds() async throws {
        for lag in localPlayLagProfiles {
            let t = LocalPlayTable(clients: 1, lag: lag)
            let started = await t.start("tally")
            XCTAssertTrue(started, "\(lag)")
            let oldPeer = t.radios[1].localPeer
            let fresh = t.relaunch(client: 0, zombie: true, rejoiningMatchID: t.clients[0].currentMatchID)
            // The hello arrives while the radio still thinks the old app is there: the host pings the old link.
            let probing = await waitUntil(timeout: t.timeout) { !t.host.linkProbes.isEmpty }
            XCTAssertTrue(probing, "\(lag)")
            XCTAssertFalse(fresh.hasJoined, "\(lag): not yet")
            XCTAssertNotEqual(fresh.phase, .disconnected, "\(lag): not refused either")
            // Nothing answers on the old link.
            try await Task.sleep(for: .milliseconds(lag == .off ? 50 : 600))
            t.clock.advance(by: HostSession.staleLinkTimeout)
            let back = await waitUntil(timeout: t.timeout) { fresh.hasJoined && fresh.phase.kind == .playing }
            XCTAssertTrue(back, "\(lag): the dead link gives way to the relaunched phone")
            XCTAssertNotEqual(t.host.peerOfPlayer[t.players[1].id], oldPeer, "\(lag)")
            XCTAssertTrue(t.host.linkProbes.isEmpty, "\(lag)")
            XCTAssertEqual(try t.tallyState().left, [], "\(lag)")
            t.host.leave()
        }
    }

    func testASecondLivePhoneWithTheSamePlayerIsStillRefused() async throws {
        for lag in localPlayLagProfiles {
            let t = LocalPlayTable(clients: 1, lag: lag)
            let joined = await t.joined()
            XCTAssertTrue(joined, "\(lag)")
            // The same player on another phone, while the first one is alive and answers the ping.
            let twin = ClientSession(transport: LocalPlayTable.wrap(t.network.addPeer(named: "twin"), lag: lag),
                                     me: t.players[1], games: t.host.games, host: t.radios[0].localPeer)
            twin.clock = t.clock
            let refused = await waitUntil(timeout: t.timeout) { twin.phase == .disconnected }
            XCTAssertTrue(refused, "\(lag): the first phone answered")
            XCTAssertEqual(twin.endReason, ClientSession.EndReason(kickReason: ClientSession.EndReason.alreadyJoinedMessage),
                           "\(lag)")
            XCTAssertTrue(t.clients[0].hasJoined && t.clients[0].phase == .lobby, "\(lag): the first phone keeps its seat")
            XCTAssertTrue(t.host.linkProbes.isEmpty, "\(lag)")
            t.host.leave()
        }
    }

    func testRelaunchAfterTheHoldLandsInTheLobbyWithANote() async throws {
        for lag in localPlayLagProfiles {
            let t = LocalPlayTable(clients: 2, lag: lag)
            let started = await t.start("tally")
            XCTAssertTrue(started, "\(lag)")
            let matchID = t.clients[0].currentMatchID
            let ben = t.players[1].id
            t.radios[1].onEvent = nil   // the app is gone
            t.drop(client: 0)
            _ = await waitUntil(timeout: t.timeout) { t.host.awayPlayers.contains(ben) }
            XCTAssertTrue(t.host.awayPlayers.contains(ben), "\(lag)")
            t.clock.advance(by: HostSession.defaultReconnectGrace)
            XCTAssertFalse(t.host.awayPlayers.contains(ben), "\(lag): the seat is given up")

            let fresh = t.relaunch(client: 0, rejoiningMatchID: matchID)
            let inLobby = await waitUntil(timeout: t.timeout) { fresh.hasJoined }
            XCTAssertTrue(inLobby, "\(lag)")
            XCTAssertEqual(fresh.phase, .lobby, "\(lag): waits for the next round")
            XCTAssertTrue(fresh.missedRound, "\(lag)")
            XCTAssertTrue(fresh.toasts.contains { $0.message == ClientSession.missedRoundNote }, "\(lag)")
            t.host.leave()
        }
    }

    func testMatchIDsAreTheSameOnEveryPhone() async throws {
        let t = LocalPlayTable(clients: 2, lag: .off)
        let started = await t.start("tally")
        XCTAssertTrue(started)
        XCTAssertNotNil(t.clients[0].currentMatchID)
        XCTAssertEqual(t.clients[0].currentMatchID, t.clients[1].currentMatchID)
        t.host.returnToLobby()
        let back = await waitUntil(timeout: t.timeout) { t.clients.allSatisfy { $0.phase == .lobby } }
        XCTAssertTrue(back)
        XCTAssertNil(t.clients[0].currentMatchID)
        t.host.leave()
    }
}
