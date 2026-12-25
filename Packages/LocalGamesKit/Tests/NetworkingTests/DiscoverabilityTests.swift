import XCTest
import GameCore
@testable import Networking

/// When the host advertises ("join me"): always in the lobby and after a match, quiet during a match with everyone
/// here, and on again the moment anyone might be looking for it (a drop, a held seat, a relaunched phone's old link
/// being checked, a link gone silent). Checked on the session's wish and on what the radio was told.
@MainActor
final class DiscoverabilityTests: XCTestCase {
    private func table(clients: Int = 2, grace: TimeInterval = 30) -> (Table, ManualBotClock) {
        let t = Table(clients: clients, reconnectGrace: grace)
        let clock = ManualBotClock()
        t.host.clock = clock
        for c in t.clients { c.clock = clock }
        return (t, clock)
    }

    /// The host's radio, as the session sees it.
    private func radio(_ t: Table) -> InMemoryTransport { t.network[0] }

    private func assertAdvertising(_ t: Table, _ expected: Bool, _ why: String,
                                   file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(t.host.isDiscoverable, expected, "session: \(why)", file: file, line: line)
        XCTAssertEqual(radio(t).isDiscoverable, expected, "radio: \(why)", file: file, line: line)
    }

    func testLobbyAdvertisesAndAMatchWithEveryoneHereGoesQuiet() async {
        let (t, _) = table()
        assertAdvertising(t, true, "the lobby is where friends join")
        t.host.selectGame("tally")
        XCTAssertTrue(t.host.startGame(seed: 1))
        assertAdvertising(t, false, "everyone is here")
        t.host.returnToLobby()
        assertAdvertising(t, true, "back in the lobby")
    }

    func testGameOverAdvertises() async {
        let (t, _) = table(clients: 1)
        t.host.selectGame("tally")
        t.host.startGame(seed: 1)
        let ctx = t.host.phase.runtime as? GameViewContext<TallyGame>
        for _ in 0..<3 { ctx?.send(.bump) }
        XCTAssertEqual(t.host.phase.kind, .gameOver)
        assertAdvertising(t, true, "between rounds friends can join")
    }

    func testADropAdvertisesAtOnceAndTheRejoinGoesQuietAgain() async {
        let (t, _) = table()
        t.host.selectGame("tally")
        t.host.startGame(seed: 1)
        assertAdvertising(t, false, "everyone is here")

        t.network.disconnect(t.network[1])
        XCTAssertEqual(t.host.awayPlayers, [t.clients[0].me.id])
        assertAdvertising(t, true, "the dropped phone has to find the host")

        t.network.connect(t.network[1], to: t.network[0])
        XCTAssertTrue(t.host.awayPlayers.isEmpty)
        XCTAssertEqual(t.clients[0].phase.kind, .playing, "back in the running match")
        assertAdvertising(t, false, "everyone is back")
    }

    func testRealtimeMatchDropAndRejoin() async {
        let (t, _) = table()
        t.host.selectGame("fast-tally")
        t.host.startGame(seed: 1)
        assertAdvertising(t, false, "everyone is here")
        t.network.disconnect(t.network[2])
        XCTAssertTrue(t.host.lobby.isMatchPaused)
        assertAdvertising(t, true, "paused for the dropped phone, which has to find the host")
        t.network.connect(t.network[2], to: t.network[0])
        XCTAssertFalse(t.host.lobby.isMatchPaused)
        assertAdvertising(t, false, "everyone is back")
        t.host.leave()
    }

    func testKeepPlayingWithoutThemGoesQuietAgain() async {
        let (t, _) = table(clients: 3)
        t.host.selectGame("tally")
        t.host.startGame(seed: 1)
        t.network.disconnect(t.network[1])
        assertAdvertising(t, true, "a seat is held")
        XCTAssertEqual(t.host.continueWithoutAwayOutcome?.endsGame, false)
        t.host.continueWithoutAwayPlayers()
        XCTAssertEqual(t.host.phase.kind, .playing)
        XCTAssertTrue(t.host.awayPlayers.isEmpty)
        assertAdvertising(t, false, "the seat was given up: nobody left to wait for")
    }

    func testHoldRunningOutGoesQuietAgain() async {
        let (t, clock) = table(clients: 3)
        t.host.selectGame("tally")
        t.host.startGame(seed: 1)
        t.network.disconnect(t.network[1])
        assertAdvertising(t, true, "a seat is held")
        clock.advance(by: 31)
        XCTAssertTrue(t.host.awayPlayers.isEmpty)
        XCTAssertEqual(t.host.phase.kind, .playing)
        assertAdvertising(t, false, "the hold ran out and play goes on with everyone here")
    }

    func testAnswersKeepItQuietForAWholeMatch() async {
        let (t, clock) = table()
        t.host.selectGame("tally")
        t.host.startGame(seed: 1)
        for _ in 0..<60 {
            clock.advance(by: 1)
            assertAdvertising(t, false, "phones that answer the pings are here")
        }
        XCTAssertEqual(radio(t).discoverableChanges, 1, "one switch off at the start, no flapping")
        XCTAssertEqual(Set(t.host.roundTripTimes.keys), Set(t.clients.map(\.me.id)), "the pings are measured")
    }

    func testALinkThatGoesSilentAdvertisesAgain() async {
        let (t, clock) = table()
        t.host.selectGame("tally")
        t.host.startGame(seed: 1)
        assertAdvertising(t, false, "everyone is here")
        // The app on phone 1 is gone but the radio hasn't noticed: the link still looks connected, nothing answers.
        t.network[1].onEvent = nil
        clock.advance(by: HostSession.quietPeerTimeout - 1)
        assertAdvertising(t, false, "one late answer is no reason")
        clock.advance(by: HostSession.livenessPingInterval + 1)
        XCTAssertTrue(t.host.awayPlayers.isEmpty, "the radio still says connected: no seat hold yet")
        assertAdvertising(t, true, "a silent phone may be relaunching and looking for the host")
    }

    func testARelaunchedPhoneIsFoundWhileItsOldLinkIsChecked() async throws {
        let t = LocalPlayTable(clients: 2, lag: .off)
        let started = await t.start("tally")
        XCTAssertTrue(started)
        XCTAssertFalse(t.host.isDiscoverable, "everyone is here")
        let fresh = t.relaunch(client: 0, zombie: true, rejoiningMatchID: t.clients[0].currentMatchID)
        let probing = await waitUntil { !t.host.linkProbes.isEmpty }
        XCTAssertTrue(probing)
        XCTAssertTrue(t.host.isDiscoverable, "checking whether the old link is dead")
        XCTAssertEqual(t.hostTransport.discoverableCalls.last, true, "the radio was told")
        t.clock.advance(by: HostSession.staleLinkTimeout)
        let back = await waitUntil { fresh.hasJoined && fresh.phase.kind == .playing }
        XCTAssertTrue(back)
        XCTAssertFalse(t.host.isDiscoverable, "everyone is back")
        XCTAssertEqual(t.hostTransport.discoverableCalls.last, false)
        t.host.leave()
    }

    func testARelaunchAfterTheDropIsSeenGetsItsSeatBack() async throws {
        let t = LocalPlayTable(clients: 1, lag: .off)
        let started = await t.start("tally")
        XCTAssertTrue(started)
        let fresh = t.relaunch(client: 0, rejoiningMatchID: t.clients[0].currentMatchID)
        let back = await waitUntil { fresh.hasJoined && fresh.phase.kind == .playing && t.host.awayPlayers.isEmpty }
        XCTAssertTrue(back)
        XCTAssertFalse(t.host.isDiscoverable)
        XCTAssertEqual(t.hostTransport.discoverableCalls, [false, true, false], "off, on at the drop, off once back")
        t.host.leave()
    }

    func testBackgroundGoesQuietAndForegroundDecidesAgain() async {
        let (t, clock) = table()
        t.host.selectGame("tally")
        t.host.startGame(seed: 1)
        t.host.enterBackground()
        assertAdvertising(t, false, "a suspended host can't let anyone in, and a left-up advert outlives the app")
        t.host.returnToForeground()
        assertAdvertising(t, true, "links that died while it was away can still look connected: phones are looking")
        clock.advance(by: HostSession.quietPeerTimeout + 2 * HostSession.livenessPingInterval)
        assertAdvertising(t, false, "everyone answered: everyone stayed connected")
    }

    /// The host comes back after its players' links died unnoticed: it advertises from the moment it is back until
    /// the silence is seen, never a gap in between, so the phones looking for it find it.
    func testAHostBackFromTheBackgroundStaysFindableUntilSilentLinksAreSeen() async {
        let (t, clock) = table()
        t.host.selectGame("tally")
        t.host.startGame(seed: 1)
        t.host.enterBackground()
        for i in 1...2 { t.network[i].onEvent = nil }   // both phones gone; the radio hasn't noticed
        t.host.returnToForeground()
        for _ in 0..<20 {
            clock.advance(by: 0.5)
            assertAdvertising(t, true, "the silent phones may be looking for the host")
        }
    }

    /// A host in the lobby that goes to the background withdraws its game, so if iOS ends the app no ghost of it
    /// stays on other phones next to the game it starts on reopening.
    func testALobbyHostInTheBackgroundWithdrawsItsGameAndAdvertisesOnReturn() async {
        let (t, _) = table()
        assertAdvertising(t, true, "the lobby is open")
        t.host.enterBackground()
        assertAdvertising(t, false, "nothing left advertised while the app may be ended")
        t.host.returnToForeground()
        assertAdvertising(t, true, "back and open again")
    }

    func testAMatchWithNoOtherPhoneHasNobodyToWaitFor() async {
        let (t, _) = table(clients: 0)
        t.host.selectGame("tally")
        XCTAssertTrue(t.host.startGame(seed: 1))
        assertAdvertising(t, false, "nobody plays from another phone")
        XCTAssertNil(t.host.livenessTimer, "and nobody to ping")
    }

    func testATransportThatCantPauseIsNeverToldAndNeverPinged() async {
        let net = InMemoryNetwork(peerCount: 2)
        let people = testPlayers(2)
        let spy = DiscoverySpyTransport(wrapping: net[0], pausable: false)
        let host = HostSession(transport: spy, me: people[0], sessionName: "Call", games: allTestGames,
                               reconnectGrace: 30)
        let clock = ManualBotClock()
        host.clock = clock
        let client = ClientSession(transport: net[1], me: people[1], games: allTestGames, reconnectGrace: 30)
        XCTAssertTrue(client.hasJoined)
        host.selectGame("tally")
        host.startGame(seed: 1)
        clock.advance(by: 30)
        XCTAssertTrue(host.isDiscoverable)
        XCTAssertEqual(spy.discoverableCalls, [], "FaceTime has nothing to pause")
        let pings = spy.sent.compactMap { try? WireCodec.decode($0) }.filter { if case .ping = $0 { true } else { false } }
        XCTAssertEqual(pings.count, 0, "and no extra traffic on the call")
        host.leave()
    }
}
