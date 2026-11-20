import XCTest
import GameCore
@testable import Networking

/// The host's app goes to the background and comes back: clients wait up to 90 s with the match on hold, the host
/// advertises again and takes its players back, and no game hears the time away as one huge `elapsed`.
/// Every scenario runs on the local radio and with FaceTime-like lag.
@MainActor
final class HostLifecycleTests: XCTestCase {
    func testClientsWaitForASuspendedHostAndGetBackIntoTheMatch() async throws {
        for lag in localPlayLagProfiles {
            let t = LocalPlayTable(clients: 2, lag: lag)
            let started = await t.start("tally")
            XCTAssertTrue(started, "\(lag)")
            t.context(TallyGame.self, t.clients[0])?.send(.bump)
            _ = await waitUntil(timeout: t.timeout) { (try? t.tallyState().counts) == t.tally([1: 1]) }

            t.host.enterBackground()
            t.dropHost()
            XCTAssertTrue(t.host.isInBackground)
            XCTAssertTrue(t.clients.allSatisfy(\.isReconnecting), "\(lag): every phone shows Waiting for the host")
            XCTAssertTrue(t.clients.allSatisfy { $0.phase.kind == .playing }, "\(lag): the game stays on screen")
            XCTAssertEqual(t.host.awayPlayers.count, 2, "\(lag): the host holds both seats")

            t.clock.advance(by: 60)
            XCTAssertTrue(t.clients.allSatisfy(\.isReconnecting), "\(lag): still waiting after a minute")
            XCTAssertEqual(t.host.awayPlayers.count, 2, "\(lag): no seat runs out while the host is away")

            t.host.returnToForeground()
            XCTAssertEqual(t.hostTransport.restarts, 1, "\(lag): advertising starts again")
            t.reconnectHost()
            let back = await waitUntil(timeout: t.timeout) {
                t.clients.allSatisfy { !$0.isReconnecting && $0.phase.kind == .playing } && t.host.awayPlayers.isEmpty
            }
            XCTAssertTrue(back, "\(lag): everyone is back in the match")
            XCTAssertEqual(try t.tallyState().left, [], "\(lag): the game never heard anyone leave")
            let ctx = try XCTUnwrap(t.context(TallyGame.self, t.clients[0]))
            XCTAssertEqual(ctx.publicView.counts, t.tally([1: 1]), "\(lag): full resync of the running match")
            ctx.send(.bump)
            let moved = await waitUntil(timeout: t.timeout) { (try? t.tallyState().counts) == t.tally([1: 2]) }
            XCTAssertTrue(moved, "\(lag): play goes on")
            t.host.leave()
        }
    }

    /// A brief trip to the background, before the radio drops: every phone hears that the real-time match is
    /// paused, so none keeps playing (or sending inputs) against a host that stopped; the host ignores what still
    /// arrives, and everything plays on when it is back. A turn-based match never pauses.
    func testHostGoingToTheBackgroundPausesEveryPhoneInARealtimeMatch() async throws {
        for lag in localPlayLagProfiles {
            let t = LocalPlayTable(clients: 2, lag: lag)
            let started = await t.start("fast-tally")
            XCTAssertTrue(started, "\(lag)")
            let phone = try XCTUnwrap(t.context(FastTally.self, t.clients[0]))

            t.host.enterBackground()
            XCTAssertTrue(t.host.lobby.isMatchPaused, "\(lag)")
            let told = await waitUntil(timeout: t.timeout) {
                t.clients.allSatisfy(\.lobby.isMatchPaused) && phone.isPaused
            }
            XCTAssertTrue(told, "\(lag): every phone pauses before the radio goes")
            phone.send(.bump)
            try await Task.sleep(for: .milliseconds(lag == .off ? 50 : 400))
            let state = try GameCoding.decode(FastTally.State.self, from: XCTUnwrap(t.host.debugStateData()))
            XCTAssertEqual(state.counts, [0, 0, 0], "\(lag): a late input is ignored, not queued")

            t.host.returnToForeground()
            XCTAssertFalse(t.host.lobby.isMatchPaused, "\(lag)")
            let back = await waitUntil(timeout: t.timeout) { !phone.isPaused && phone.resumeCount == 1 }
            XCTAssertTrue(back, "\(lag): and plays on when the host is back")
            t.host.leave()
        }

        let t = LocalPlayTable(clients: 1, lag: .off)
        let started = await t.start("tally")
        XCTAssertTrue(started)
        t.host.enterBackground()
        await t.network.settle()
        XCTAssertFalse(t.host.lobby.isMatchPaused, "turn-based matches never pause")
        XCTAssertFalse(t.clients[0].lobby.isMatchPaused)
        t.host.leave()
    }

    func testClientsGiveUpAfterNinetySecondsWithoutTheHost() async throws {
        for lag in localPlayLagProfiles {
            let t = LocalPlayTable(clients: 2, lag: lag)
            let started = await t.start("tally")
            XCTAssertTrue(started, "\(lag)")
            XCTAssertEqual(ClientSession.defaultReconnectGrace, 90)

            t.host.enterBackground()
            t.dropHost()
            t.clock.advance(by: 89.5)
            XCTAssertTrue(t.clients.allSatisfy(\.isReconnecting), "\(lag): still waiting at 89.5 s")
            t.clock.advance(by: 0.5)
            XCTAssertTrue(t.clients.allSatisfy { $0.phase == .disconnected }, "\(lag): gave up at 90 s")
            XCTAssertTrue(t.clients.allSatisfy { $0.endReason == .lostConnection }, "\(lag)")

            // The host comes back later: the seats get a fresh hold, so a phone that rejoins still finds its seat.
            t.host.returnToForeground()
            XCTAssertEqual(t.host.awayPlayers.count, 2, "\(lag)")
            t.clock.advance(by: t.host.reconnectGrace - 1)
            XCTAssertEqual(t.host.awayPlayers.count, 2, "\(lag): a fresh hold from the moment the host is back")
            t.clock.advance(by: 1)
            XCTAssertTrue(t.host.awayPlayers.isEmpty, "\(lag)")
            XCTAssertEqual(Set(try t.tallyState().left), Set(t.players.dropFirst().map(\.id)),
                           "\(lag): only now does the game hear they left")
            t.host.leave()
        }
    }

    func testAClientInTheBackgroundDoesNotCountDownItsWait() async throws {
        for lag in localPlayLagProfiles {
            let t = LocalPlayTable(clients: 1, lag: lag)
            let started = await t.start("tally")
            XCTAssertTrue(started, "\(lag)")
            let client = t.clients[0]
            client.enterBackground()
            t.dropHost()
            XCTAssertTrue(client.isReconnecting)
            t.clock.advance(by: 600)
            XCTAssertTrue(client.isReconnecting, "\(lag): a suspended phone can't look, so nothing runs out")
            client.returnToForeground()
            t.clock.advance(by: 89)
            XCTAssertTrue(client.isReconnecting, "\(lag): a fresh 90 s from coming back")
            t.clock.advance(by: 1)
            XCTAssertEqual(client.endReason, .lostConnection, "\(lag)")
            t.host.leave()
        }
    }

    func testRealtimeTicksStopWhileTheHostIsAwayAndResumeWithoutAJump() async throws {
        for lag in localPlayLagProfiles {
            let t = LocalPlayTable(clients: 1, lag: lag)
            let started = await t.start("fast-tally")
            XCTAssertTrue(started, "\(lag)")
            func state() throws -> TallyGame.State {
                try GameCoding.decode(TallyGame.State.self, from: XCTUnwrap(t.host.debugStateData()))
            }
            let ticking = await waitUntil(timeout: t.timeout) { ((try? state().ticks) ?? 0) > 3 }
            XCTAssertTrue(ticking, "\(lag)")

            t.host.enterBackground()
            XCTAssertTrue(t.host.debugClocksPaused, "\(lag)")
            let frozen = try state().ticks
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(try state().ticks, frozen, "\(lag): no ticks while the host is in the background")
            t.host.debugTick(elapsed: 5)
            XCTAssertEqual(try state().ticks, frozen, "\(lag): not even a stray one")

            t.host.returnToForeground()
            XCTAssertFalse(t.host.debugClocksPaused, "\(lag)")
            let resumed = await waitUntil(timeout: t.timeout) { ((try? state().ticks) ?? 0) > frozen }
            XCTAssertTrue(resumed, "\(lag): ticks come back")
            XCTAssertLessThan(try state().lastElapsed, HostSession.maxTickGap,
                              "\(lag): the first tick after the pause is an ordinary step, not the time away")
            t.host.leave()
        }
    }

    func testAScheduledTimerWaitsOutTheTimeAway() async throws {
        for lag in localPlayLagProfiles {
            let t = LocalPlayTable(clients: 1, lag: lag)
            let started = await t.start("tally")
            XCTAssertTrue(started, "\(lag)")
            t.host.enterBackground()
            let hostCtx = try XCTUnwrap(t.context(TallyGame.self, t.host))
            hostCtx.send(.schedule(0.2))   // a timer set just as the app goes away
            XCTAssertEqual(t.host.debugPendingTick, 0.2)
            try await Task.sleep(for: .milliseconds(450))
            XCTAssertEqual(try t.tallyState().ticks, 0, "\(lag): the timer is on hold")
            t.host.debugFireScheduledTick()
            XCTAssertEqual(try t.tallyState().ticks, 0, "\(lag): even when poked")

            t.host.returnToForeground()
            let fired = await waitUntil(timeout: t.timeout) { (try? t.tallyState().ticks) == 1 }
            XCTAssertTrue(fired, "\(lag): it fires once the host is back")
            let elapsed = try t.tallyState().lastElapsed
            XCTAssertGreaterThanOrEqual(elapsed, 0.15, "\(lag)")
            XCTAssertLessThan(elapsed, 0.2 + HostSession.maxTickGap, "\(lag): the time away is not counted")
            t.host.leave()
        }
    }

    /// A game played at a `GameInfo.timeScale` ticks once a game step: less often in real time when it is slower,
    /// each tick worth one game step (`elapsed` times the rate), so the game steps exactly as in real time.
    @MainActor
    func testASlowerGameTicksOnceAGameStep() async {
        XCTAssertEqual(HostSession.tickInterval(rate: 30, clockRate: 1), 1.0 / 30, accuracy: 1e-15)
        let slow = HostSession.tickInterval(rate: 30, clockRate: 0.75)
        XCTAssertEqual(slow, 1.0 / 22.5, accuracy: 1e-15)
        XCTAssertEqual(slow * 0.75, 1.0 / 30, accuracy: 1e-15)
        XCTAssertEqual(HostSession.tickInterval(rate: 1e6, clockRate: 4), 1.0 / 120, "never faster than the cap")
    }

    func testElapsedIsClampedAfterASuspension() async {
        let interval = 1.0 / 30
        XCTAssertEqual(HostSession.clampedTickElapsed(interval, interval: interval), interval)
        XCTAssertEqual(HostSession.clampedTickElapsed(0.2, interval: interval), 0.2, "a stall is passed on as is")
        XCTAssertEqual(HostSession.clampedTickElapsed(45, interval: interval), interval, "a suspension is not")
        XCTAssertEqual(HostSession.clampedTickElapsed(.nan, interval: interval), interval)
        XCTAssertEqual(HostSession.clampedTickElapsed(-1, interval: interval), interval)
        XCTAssertEqual(HostSession.clampedTickElapsed(1.5, interval: 1), 1.5, "slow tick rates may wait two intervals")
        XCTAssertEqual(HostSession.clampedTickElapsed(2.5, interval: 1), 1)

        XCTAssertEqual(HostSession.clampedScheduledElapsed(10.1, delay: 10), 10.1)
        XCTAssertEqual(HostSession.clampedScheduledElapsed(70, delay: 10), 10, "a turn timer never hears the time away")
        XCTAssertEqual(HostSession.clampedScheduledElapsed(.infinity, delay: 3), 3)
    }

    func testForegroundWithoutBackgroundChangesNothing() async throws {
        let t = LocalPlayTable(clients: 1, lag: .off)
        let started = await t.start("tally")
        XCTAssertTrue(started)
        t.host.returnToForeground()
        t.clients[0].returnToForeground()
        XCTAssertEqual(t.hostTransport.restarts, 0)
        XCTAssertFalse(t.host.isInBackground)
        t.host.enterBackground()
        t.host.enterBackground()
        t.host.returnToForeground()
        XCTAssertEqual(t.hostTransport.restarts, 1, "idempotent")
        t.host.leave()
        t.host.enterBackground()
        XCTAssertFalse(t.host.isInBackground, "a session that ended ignores the app's lifecycle")
    }
}
