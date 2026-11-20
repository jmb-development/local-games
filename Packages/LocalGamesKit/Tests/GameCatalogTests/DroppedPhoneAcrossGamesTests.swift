import XCTest
import GameCore
import Networking
@testable import GameCatalog

/// Every 1.0 game, played by real sessions over the in-memory radio: three phones (two for Chess, its limit), one
/// drops mid-match. A real-time game pauses and a turn-based one goes on; the dropped phone comes back with a full
/// resync (a fresh runtime built from the host's views); then it drops again, the host keeps playing without it,
/// and 600 more ticks leave a valid match (still playing, or over with a result) that the remaining phones follow.
@MainActor
final class DroppedPhoneAcrossGamesTests: XCTestCase {
    /// The ten games of 1.0, by id.
    static let launchGames = ["racing", "football", "party-board", "splat-pack", "bumper", "baseball",
                              "who-said-it", "sketch", "chess", "memory-match"]

    func testTheLaunchGamesAreAllInTheCatalog() async {
        let ids = Set(GameCatalog.all.map(\.id))
        for id in Self.launchGames { XCTAssertTrue(ids.contains(id), id) }
    }

    func testADroppedPhoneInEveryLaunchGame() async throws {
        var paths: [String: Path] = [:]
        for id in Self.launchGames {
            let game = try XCTUnwrap(GameCatalog.all.first { $0.id == id }, id)
            paths[id] = try await runDropScenario(game)
        }
        // Every game ran the whole scenario. Chess (two phones) and Who Said It (needs three) end when the host
        // keeps playing without the dropped phone; a game whose own rules end it then (Spoon Ball, when the phone
        // that left was a whole team) does too; the rest play 600 more ticks.
        for id in Self.launchGames {
            if ["chess", "who-said-it"].contains(id) {
                XCTAssertEqual(paths[id], .endedWhenKeptPlaying, id)
            } else {
                XCTAssertTrue([.endedWhenKeptPlaying, .played600Ticks].contains(paths[id]), "\(id): \(String(describing: paths[id]))")
            }
        }
        let played = Self.launchGames.filter { paths[$0] == .played600Ticks }
        XCTAssertGreaterThanOrEqual(played.count, 6, "most games play on: \(played)")
    }

    // MARK: - The scenario

    /// How far the scenario got.
    enum Path: Equatable {
        case stoppedEarly(String)
        case endedWhenKeptPlaying
        case played600Ticks
    }

    private func runDropScenario(_ game: AnyGame) async throws -> Path {
        let id = game.id
        let isRealtime = game.info.tickRate != nil
        let phones = min(3, game.info.maxPlayers)
        let net = InMemoryNetwork(peerCount: phones)
        let clock = ManualBotClock()
        let people = (0..<phones).map { i in
            PlayerInfo(id: PlayerID("p\(i)"), name: ["Ava", "Ben", "Cam"][i], colorIndex: i)
        }
        let host = HostSession(transport: net[0], me: people[0], sessionName: "Ava's game", games: GameCatalog.all)
        host.clock = clock
        let clients = (1..<phones).map { i in
            let c = ClientSession(transport: net[i], me: people[i], games: GameCatalog.all)
            c.clock = clock
            return c
        }
        defer { host.leave() }

        // Everyone in, the game picked and started.
        let joined = await waitFor { clients.allSatisfy(\.hasJoined) && host.lobby.players.count == phones }
        XCTAssertTrue(joined, "\(id): everyone joined")
        host.selectGame(id)
        _ = await waitFor { clients.allSatisfy { $0.lobby.selectedGameID == id } }
        XCTAssertNil(host.startBlockedReason, "\(id)")
        XCTAssertTrue(host.startGame(seed: 7), "\(id)")
        let playing = await waitFor { host.phase.kind == .playing && clients.allSatisfy { $0.phase.kind == .playing } }
        XCTAssertTrue(playing, "\(id): every phone plays")
        guard playing else { return .stoppedEarly("never started") }
        // A little play first: half a second of a real-time game, one turn timer of a turn-based one.
        try await tick(host, game: game, times: isRealtime ? 30 : 1)
        await net.settle()
        XCTAssertEqual(host.phase.kind, .playing, "\(id): still going before the drop")
        guard host.phase.kind == .playing, clients[0].phase.kind == .playing else {
            return .stoppedEarly("ended before the drop")
        }

        // One phone drops: its seat is held; a real-time game pauses, a turn-based one goes on.
        let dropped = clients[0], stayed = clients.dropFirst()
        let oldRuntime = try XCTUnwrap(dropped.phase.runtime, id)
        net.disconnect(net[1])
        XCTAssertEqual(host.awayPlayers, [people[1].id], "\(id): the seat is held")
        XCTAssertEqual(host.lobby.isMatchPaused, isRealtime, "\(id): only real-time games pause")
        XCTAssertEqual(host.debugClocksPaused, isRealtime, "\(id)")
        if isRealtime {
            let before = host.debugStateData()
            host.debugTick(elapsed: 1 / Double(game.info.tickRate ?? 30))
            await net.settle()
            XCTAssertEqual(host.debugStateData(), before, "\(id): no ticks while paused")
        } else {
            try await tick(host, game: game, times: 2)   // play goes on: its timers still run
            XCTAssertNotEqual(host.phase.kind, .disconnected, "\(id)")
        }
        let told = await waitFor { stayed.allSatisfy { $0.lobby.awayPlayerIDs == [people[1].id.rawValue] } }
        XCTAssertTrue(told, "\(id): the other phones know who is away")

        // It comes back: a full resync, a fresh runtime from the host's views, and a real-time game resumes.
        net.connect(net[1], to: net[0])
        let back = await waitFor {
            host.awayPlayers.isEmpty && !dropped.isReconnecting
                && (dropped.phase.kind != .playing || dropped.phase.runtime !== oldRuntime)
                && (host.phase.kind != .playing || dropped.phase.kind == .playing)
        }
        XCTAssertTrue(back, "\(id): back in, resynced")
        if host.phase.kind == .playing {
            XCTAssertTrue(dropped.phase.runtime !== oldRuntime, "\(id): a new runtime from a full resync")
            XCTAssertFalse(host.lobby.isMatchPaused, "\(id)")
            XCTAssertFalse(host.debugClocksPaused, "\(id)")
        }

        // It drops again and the host keeps playing without it.
        guard host.phase.kind == .playing else { return .stoppedEarly("ended while the phone was away") }
        net.disconnect(net[1])
        XCTAssertEqual(host.awayPlayers, [people[1].id], "\(id)")
        let outcome = try XCTUnwrap(host.continueWithoutAwayOutcome, id)
        // Chess (two phones) is left with one player; Who Said It? ends itself below three. Others decide by their
        // own rules (Spoon Ball ends when a whole team has gone).
        if ["chess", "who-said-it"].contains(id) { XCTAssertTrue(outcome.endsGame, "\(id)") }
        XCTAssertEqual(outcome.endsGame, outcome.result != nil, "\(id)")
        host.continueWithoutAwayPlayers()
        await net.settle()
        XCTAssertTrue(host.awayPlayers.isEmpty, "\(id)")
        XCTAssertFalse(host.lobby.isMatchPaused, "\(id)")
        if outcome.endsGame {
            XCTAssertEqual(host.phase.kind, .gameOver, "\(id): too few left, so it ended")
            if case let .gameOver(_, result) = host.phase {
                XCTAssertEqual(result, outcome.result, "\(id): exactly the ending the confirmation showed")
                XCTAssertEqual(Set(result.winners), Set(outcome.winners), "\(id)")
            }
            let told = await waitFor { stayed.allSatisfy { $0.phase.kind == .gameOver } }
            XCTAssertTrue(told, "\(id): the others see it end")
            return .endedWhenKeptPlaying
        }

        // 600 more ticks leave a valid match, and the phones still at the table follow it.
        try await tick(host, game: game, times: 600)
        XCTAssertTrue([.playing, .gameOver].contains(host.phase.kind), "\(id): \(host.phase.kind)")
        if host.phase.kind == .playing {
            XCTAssertNotNil(host.debugStateData(), "\(id): the state still encodes")
            XCTAssertFalse(host.debugClocksPaused, "\(id)")
        }
        let followed = await waitFor { stayed.allSatisfy { $0.phase.kind == host.phase.kind } }
        XCTAssertTrue(followed, "\(id): the others still play along (\(host.phase.kind))")
        return .played600Ticks
    }

    /// `times` steps of the game's clock: a tick at its rate for a real-time game; for a turn-based one its pending
    /// scheduled tick (a turn timer) when it has one, else a plain tenth-of-a-second tick. Stops if the match ends.
    private func tick(_ host: HostSession, game: AnyGame, times: Int) async throws {
        for i in 0..<times {
            if host.phase.kind != .playing { return }
            if let rate = game.info.tickRate {
                host.debugTick(elapsed: 1 / Double(rate))
            } else if host.debugPendingTick != nil {
                host.debugFireScheduledTick()
            } else {
                host.debugTick(elapsed: 0.1)
            }
            if i % 50 == 49 { await Task.yield() }
        }
        await Task.yield()
    }

    private func waitFor(timeout: TimeInterval = 4, _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(Int(timeout * 1000)))
        while !condition() {
            if ContinuousClock.now > deadline { return false }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return true
    }
}
