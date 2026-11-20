import XCTest
import GameCore
import Networking
@testable import AppUI

/// The rejoin record: saved when joining, kept up to date with the match, cleared by a proper Leave or any ending
/// but a lost connection, offered on Home for about ten minutes, and used to find the same host again.
@MainActor
final class RejoinRecordTests: XCTestCase {
    var network: InMemoryNetwork!
    var hostTransports: [InMemoryTransport] = []
    var clock = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        network = InMemoryNetwork()
        hostTransports = []
    }

    func makeModel(name: String, store: InMemoryRejoinStore? = nil) -> AppModel {
        let profiles = InMemoryProfileStore(profile: PlayerProfile(id: PlayerID("player-\(name.lowercased())"),
                                                                   name: name, avatar: "hare.fill"))
        return AppModel(games: [AnyGame(BumpGame.self), AnyGame(DuelGame.self)], store: profiles,
                        hostTransport: { [unowned self] display, _ in
                            let t = self.network.addPeer(named: "\(display)-host\(self.hostTransports.count)")
                            self.hostTransports.append(t)
                            return t
                        }, rejoin: store ?? InMemoryRejoinStore(), now: { [unowned self] in self.clock })
    }

    /// Ava hosts "Game night"; Ben joins it. Returns both sessions and Ben's model and store.
    func joinedTable() async -> (HostSession, ClientSession, AppModel, InMemoryRejoinStore) {
        let host = makeModel(name: "Ava").host(sessionName: "Game night", gameID: "bump")
        let store = InMemoryRejoinStore()
        let ben = makeModel(name: "Ben", store: store)
        let client = ben.join(transport: network.addPeer(named: "Ben"), host: hostTransports[0].localPeer)
        await network.settle()
        return (host, client, ben, store)
    }

    func testJoiningSavesTheRecordAndMatchesKeepItCurrent() async throws {
        let (host, client, ben, store) = await joinedTable()
        XCTAssertTrue(client.hasJoined)
        let saved = try XCTUnwrap(store.record)
        XCTAssertEqual(saved.hostPlayerID, PlayerID("player-ava"))
        XCTAssertEqual(saved.sessionName, "Game night")
        XCTAssertNil(saved.matchID)
        XCTAssertEqual(saved.savedAt, clock)
        XCTAssertNil(ben.rejoinOffer, "nothing to offer while the session is on screen")

        clock += 30
        XCTAssertTrue(host.startGame(seed: 7))
        await network.settle()
        XCTAssertEqual(store.record?.matchID, ClientSession.matchID(gameID: "bump", seed: 7))
        XCTAssertEqual(store.record?.savedAt, clock)
        host.returnToLobby()
        await network.settle()
        XCTAssertNil(store.record?.matchID)
    }

    func testProperLeaveClearsTheRecord() async {
        let (_, _, ben, store) = await joinedTable()
        XCTAssertNotNil(store.record)
        ben.leaveSession()
        XCTAssertNil(store.record)
        XCTAssertNil(ben.rejoinOffer)
    }

    func testHostEndingTheSessionClearsTheRecord() async {
        let (host, client, ben, store) = await joinedTable()
        host.leave()
        await network.settle()
        XCTAssertEqual(client.endReason, .hostEnded)
        XCTAssertNil(store.record)
        ben.closeSession()
        XCTAssertNil(ben.rejoinOffer)
    }

    func testLostConnectionKeepsTheRecordAndHomeOffersIt() async throws {
        let (host, client, ben, store) = await joinedTable()
        XCTAssertTrue(host.startGame(seed: 3))
        await network.settle()
        client.reconnectGrace = 0   // give up at once when the host drops
        clock += 5
        network.disconnect(hostTransports[0])
        XCTAssertEqual(client.endReason, .lostConnection)
        let kept = try XCTUnwrap(store.record)
        XCTAssertEqual(kept.matchID, ClientSession.matchID(gameID: "bump", seed: 3))
        XCTAssertEqual(kept.savedAt, clock, "counted from the moment the host was lost")
        XCTAssertNil(ben.rejoinOffer)
        ben.closeSession()   // "Back to home"
        XCTAssertEqual(ben.rejoinOffer, kept)
        XCTAssertEqual(ben.rejoinOffer?.question, "Rejoin Game night?")
    }

    func testGoingToTheBackgroundRestampsTheRecordSoLongMatchesStillOfferRejoin() async throws {
        let (host, _, ben, store) = await joinedTable()
        XCTAssertTrue(host.startGame(seed: 4))
        await network.settle()
        let started = try XCTUnwrap(store.record?.savedAt)
        clock += 11 * 60                       // a long match: nothing re-saved the record meanwhile
        XCTAssertFalse(try XCTUnwrap(store.record).isFresh(at: clock), "without the stamp it would be stale")
        ben.sceneDidEnterBackground()          // the kid leaves the app; iOS may kill it from here
        let stamped = try XCTUnwrap(store.record)
        XCTAssertEqual(stamped.savedAt, clock)
        XCTAssertGreaterThan(stamped.savedAt, started)
        XCTAssertEqual(stamped.matchID, ClientSession.matchID(gameID: "bump", seed: 4), "still the same match")

        // Killed; opened again a minute later: Home offers to rejoin.
        clock += 60
        let relaunched = makeModel(name: "Ben", store: store)
        XCTAssertEqual(relaunched.rejoinOffer, stamped)
    }

    func testBackgroundWithoutAJoinedGameSavesNothing() async {
        let store = InMemoryRejoinStore()
        let ben = makeModel(name: "Ben", store: store)
        ben.sceneDidEnterBackground()
        XCTAssertNil(store.record)
        let ava = makeModel(name: "Ava", store: store)
        _ = ava.host(sessionName: "Mine", gameID: "bump")
        ava.sceneDidEnterBackground()
        XCTAssertNil(store.record, "a host has nothing to rejoin")
    }

    func testOfferExpiresAfterAboutTenMinutes() async {
        let store = InMemoryRejoinStore(record: RejoinRecord(hostPlayerID: PlayerID("player-ava"), sessionName: "Ava's game",
                                                             matchID: "bump#1", savedAt: clock))
        clock += 60
        let ben = makeModel(name: "Ben", store: store)
        XCTAssertEqual(ben.rejoinOffer?.sessionName, "Ava's game", "offered at launch")
        clock += RejoinRecord.freshness - 61
        ben.refreshRejoinOffer()
        XCTAssertNotNil(ben.rejoinOffer, "still fresh just under ten minutes")
        clock += 1
        ben.refreshRejoinOffer()
        XCTAssertNil(ben.rejoinOffer, "stale after ten minutes")
        XCTAssertNil(store.record, "and forgotten")

        let fromTheFuture = RejoinRecord(hostPlayerID: PlayerID("h"), sessionName: "x", matchID: nil, savedAt: clock + 3600)
        XCTAssertFalse(fromTheFuture.isFresh(at: clock), "a clock that went backwards doesn't keep it forever")
    }

    func testNotNowAndStartingSomethingElseForgetTheRecord() async {
        let record = RejoinRecord(hostPlayerID: PlayerID("player-ava"), sessionName: "Ava's game", matchID: nil, savedAt: clock)
        let store = InMemoryRejoinStore(record: record)
        let ben = makeModel(name: "Ben", store: store)
        XCTAssertNotNil(ben.rejoinOffer)
        ben.dismissRejoinOffer()
        XCTAssertNil(ben.rejoinOffer)
        XCTAssertNil(store.record)

        store.record = record
        ben.refreshRejoinOffer()
        XCTAssertNotNil(ben.rejoinOffer)
        _ = ben.host(sessionName: "Mine")
        XCTAssertNil(ben.rejoinOffer, "hosting your own game replaces the old one")
        XCTAssertNil(store.record)
    }

    func testRecordFindsTheSameHostByPlayerNotByRadioName() async {
        let record = RejoinRecord(hostPlayerID: PlayerID("player-ava"), sessionName: "Ava's game", matchID: nil, savedAt: clock)
        let other = DiscoveredHost(peer: PeerID("Ava#k3f9"), sessionName: "Ava's game", hostPlayerID: PlayerID("player-ava2"))
        let unnamed = DiscoveredHost(peer: PeerID("Ava#zzzz"), sessionName: "Ava's game")
        let same = DiscoveredHost(peer: PeerID("Ava#new1"), sessionName: "Renamed", hostPlayerID: PlayerID("player-ava"))
        XCTAssertEqual(record.host(in: [other, unnamed, same]), same)
        XCTAssertNil(record.host(in: [other, unnamed]), "a same-named game by someone else is not it")
    }

    func testUserDefaultsStoreSurvivesARelaunch() async throws {
        let suite = "RejoinRecordTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let record = RejoinRecord(hostPlayerID: PlayerID("player-ava"), sessionName: "Ava's game", matchID: "bump#9",
                                  savedAt: clock)
        UserDefaultsRejoinStore(defaults: defaults).save(record)
        XCTAssertEqual(UserDefaultsRejoinStore(defaults: defaults).load(), record)
        UserDefaultsRejoinStore(defaults: defaults).clear()
        XCTAssertNil(UserDefaultsRejoinStore(defaults: defaults).load())
    }

    func testRejoiningAfterTheHoldLandsInTheLobbyWithANote() async throws {
        let (host, client, ben, _) = await joinedTable()
        XCTAssertTrue(host.startGame(seed: 5))
        await network.settle()
        let record = RejoinRecord(hostPlayerID: host.me.id, sessionName: host.lobby.sessionName,
                                  matchID: client.currentMatchID, savedAt: clock)
        // Ben's app is closed; the host gives the seat up; Ben opens the app again and rejoins.
        network.transports.first { $0.localPeer == PeerID("Ben") }?.onEvent = nil
        network.disconnect(network.transports.first { $0.localPeer == PeerID("Ben") }!)
        host.continueWithoutAwayPlayers()
        let rejoined = ben.join(transport: network.addPeer(named: "Ben-again"), host: hostTransports[0].localPeer,
                                rejoining: record)
        await network.settle()
        XCTAssertTrue(rejoined.hasJoined)
        XCTAssertEqual(rejoined.phase, .lobby)
        XCTAssertTrue(rejoined.missedRound)
        XCTAssertTrue(rejoined.toasts.contains { $0.message == ClientSession.missedRoundNote })
    }
}
