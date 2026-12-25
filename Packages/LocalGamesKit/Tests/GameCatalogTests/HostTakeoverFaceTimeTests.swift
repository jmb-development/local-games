import XCTest
import GameCore
import GameCatalog
@testable import AppUI
@testable import Networking

/// Host takeover on a FaceTime call: `AppModel` over an `InMemorySharePlayCall`. Everyone can reach everyone there, and
/// a phone whose app sleeps can still count as a participant.
@MainActor
final class HostTakeoverFaceTimeTests: XCTestCase {
    private let token = UUID()
    private var call: InMemorySharePlayCall!
    private var clock: ManualBotClock!

    override func setUp() async throws {
        call = InMemorySharePlayCall()
        call.holdsMessages = true
        clock = ManualBotClock()
    }

    private func model(_ name: String) -> AppModel {
        let store = InMemoryProfileStore(profile: PlayerProfile(id: PlayerID("player-\(name)"), name: name, avatar: "hare.fill"))
        let model = AppModel(games: GameCatalog.all, store: store)
        model.sessionClockForTests = clock
        return model
    }

    private func transport(_ role: SharePlayTransport.Role, _ name: String) -> SharePlayTransport {
        SharePlayTransport(channel: call.addParticipant(), role: role, displayName: name, hostToken: token, hostName: "Ava")
    }

    /// Delivers everything on the call, except to and from `asleep` participants (kept for when they wake).
    private var asleep: Set<UUID> = []
    private func settle() {
        for _ in 0..<500 {
            let awake = call.held.contains { !asleep.contains($0.to) }
            guard awake else { return }
            var kept: [InMemorySharePlayCall.HeldMessage] = []
            call.deliverHeld { all in
                kept = all.filter { self.asleep.contains($0.to) }
                return all.filter { !self.asleep.contains($0.to) }
            }
            waiting += kept
        }
        XCTFail("the call never settles")
    }
    private var waiting: [InMemorySharePlayCall.HeldMessage] = []

    private func pass(_ seconds: TimeInterval) {
        for _ in 0..<Int(seconds * 5) {
            clock.advance(by: 0.2)
            settle()
        }
    }

    private func table(_ game: String = "bumper") throws -> [AppModel] {
        let models = ["Ava", "Ben", "Cam"].map(model)
        models[0].hostOverSharePlay(transport(.host, "Ava"), sessionName: "Ava's game", gameID: game)
        settle()
        for (m, name) in zip(models.dropFirst(), ["Ben", "Cam"]) {
            m.joinOverSharePlay(transport(.client, name))
            settle()
        }
        XCTAssertEqual(models[0].activeSession?.host?.standIn?.name, "Ben")
        XCTAssertTrue(models[0].activeSession?.host?.startGame(seed: 3) ?? false)
        settle()
        for m in models { XCTAssertEqual(m.activeSession?.session.phase.kind, .playing) }
        return models
    }

    private func assertOneTable(_ models: [AppModel], host: AppModel, line: UInt = #line) {
        XCTAssertEqual(models.filter { $0.activeSession?.host != nil }.map(\.profile.name), [host.profile.name], line: line)
        for m in models {
            XCTAssertEqual(m.activeSession?.session.lobby, host.activeSession?.session.lobby, m.profile.name, line: line)
            XCTAssertEqual(m.activeSession?.session.phase.kind, .playing, m.profile.name, line: line)
            XCTAssertNotEqual(m.activeSession?.client?.isReconnecting, true, m.profile.name, line: line)
        }
        XCTAssertEqual(host.activeSession?.host?.awayPlayers, [], line: line)
        XCTAssertEqual(host.activeSession?.session.lobby.players.map(\.name), ["Ava", "Ben", "Cam"], line: line)
    }

    func testTheHostDropsOffTheCallAndRelaunches() async throws {
        let models = try table()
        call.channels[0].leave()   // the app is gone; the call goes on
        settle()
        pass(12)
        XCTAssertNotNil(models[1].activeSession?.host)
        XCTAssertEqual(models[2].activeSession?.session.lobby.hostID, models[1].profile.id)
        XCTAssertFalse(call.channels.dropFirst().contains(where: \.didLeave), "SharePlay goes on")

        // Opened again, Ava's phone remembers that it started this activity, so it comes back as its host.
        let ava = model("Ava")
        ava.hostOverSharePlay(transport(.host, "Ava"), sessionName: "Ava's game", gameID: "bumper")
        settle()
        pass(1)
        assertOneTable([ava, models[1], models[2]], host: models[1])
    }

    func testTheHostsAppSleepsButStaysOnTheCall() async throws {
        let models = try table()
        models[0].activeSession?.host?.enterBackground()
        settle()
        asleep = [call.channels[0].localParticipant]
        pass(13)
        XCTAssertNotNil(models[1].activeSession?.host)
        XCTAssertEqual(models[2].activeSession?.session.lobby.hostID, models[1].profile.id, "Cam doesn't wait for a sleeping phone")
        XCTAssertNotEqual(models[2].activeSession?.client?.isReconnecting, true)

        asleep = []
        models[0].activeSession?.host?.returnToForeground()
        settle()
        pass(1)
        assertOneTable(models, host: models[1])
        pass(60)
        assertOneTable(models, host: models[1])
    }

    func testAShortSleepChangesNothing() async throws {
        let models = try table()
        models[0].activeSession?.host?.enterBackground()
        settle()
        pass(5)
        models[0].activeSession?.host?.returnToForeground()
        settle()
        pass(30)
        assertOneTable(models, host: models[0])
    }

    func testLeavingDoesNotEndTheCallsGame() async throws {
        let models = try table()
        models[0].leaveToStandIn()
        settle()
        try await Task.sleep(for: SharePlayService.flushDelay + .milliseconds(200))
        settle()
        XCTAssertTrue(call.channels[0].didLeave)
        XCTAssertFalse(call.channels[0].didEnd)
        XCTAssertNotNil(models[1].activeSession?.host)
        XCTAssertEqual(models[1].activeSession?.session.lobby.players.map(\.name), ["Ben", "Cam"])
        XCTAssertEqual(models[2].activeSession?.session.lobby.players.map(\.name), ["Ben", "Cam"])
        XCTAssertEqual(models[2].activeSession?.session.phase.kind, .playing)

        models[1].leaveSession()   // the new host ends it for everyone, as any host can
        settle()
        try await Task.sleep(for: SharePlayService.flushDelay + .milliseconds(200))
        XCTAssertTrue(call.channels[1].didEnd)
    }
}
