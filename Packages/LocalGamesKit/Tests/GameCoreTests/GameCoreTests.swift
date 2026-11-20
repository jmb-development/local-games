import XCTest
@testable import GameCore
import TicTacToe

final class GameRNGTests: XCTestCase {
    func testDeterministic() {
        var a = GameRNG(seed: 99), b = GameRNG(seed: 99)
        XCTAssertEqual((0..<10).map { _ in a.next() }, (0..<10).map { _ in b.next() })
        var c = GameRNG(seed: 100)
        XCTAssertNotEqual(a.next(), c.next())
    }

    func testCodableRoundTripContinuesSequence() throws {
        var rng = GameRNG(seed: 5)
        _ = rng.next()
        var copy = try GameCoding.decode(GameRNG.self, from: GameCoding.encode(rng))
        XCTAssertEqual(rng.next(), copy.next())
    }

    func testShuffleIsPermutation() {
        var rng = GameRNG(seed: 1)
        let s = rng.shuffled(Array(0..<52))
        XCTAssertEqual(Set(s).count, 52)
        XCTAssertNotEqual(s, Array(0..<52))
    }
}

final class GameResultTests: XCTestCase {
    func testRankedTies() {
        let a = PlayerID("a"), b = PlayerID("b"), c = PlayerID("c")
        let r = GameResult.ranked(byScore: [a: 10, b: 10, c: 3], names: [a: "Ava"])
        XCTAssertEqual(r.standings.map(\.rank), [1, 1, 3])
        XCTAssertEqual(r.winners, [a, b])
        XCTAssertEqual(r.headline, "It's a tie!")
        XCTAssertEqual(GameResult.ranked(byScore: [a: 2, b: 1], names: [a: "Ava"]).headline, "Ava wins!")
    }
}

@MainActor
final class RuntimeTests: XCTestCase {
    func testHostAndClientRuntimesRoundTripThroughData() async throws {
        let game = AnyGame(TicTacToe.self)
        let players: [PlayerInfo] = .sample(2)
        let host = game.makeHostRuntime(players: players, seed: 1)
        let pub = try GameCoding.decode(TicTacToe.PublicView.self, from: host.publicViewData())
        let x = pub.seats[0]
        let client = try game.makeClientRuntime(me: x, players: players, isHost: true,
                                                publicView: host.publicViewData(),
                                                privateView: host.privateViewData(for: x))
        var sent: [Data] = []
        client.sendAction = { sent.append($0) }
        let ctx = client as! GameViewContext<TicTacToe>
        ctx.send(.place(4))
        XCTAssertEqual(sent.count, 1)
        let effects = try host.apply(.action(sent[0], from: x))
        XCTAssertTrue(effects.isEmpty)
        let auto = try client.receive(publicView: host.publicViewData(), privateView: nil)
        XCTAssertTrue(auto.isEmpty)
        XCTAssertEqual(ctx.publicView.board[4], .x)
        XCTAssertEqual(ctx.updateCount, 1)

        // Illegal action leaves state unchanged and surfaces a GameError.
        XCTAssertThrowsError(try host.apply(.action(sent[0], from: x))) { error in
            XCTAssertTrue(error is GameError)
        }
        client.actionRejected("nope")
        XCTAssertEqual(ctx.lastError, "nope")
        XCTAssertNil(host.result)
    }

    /// The session tells the game when the match's clocks stop and start again; the game measures the pause on
    /// its own game clock (`timeline`), which stands still meanwhile.
    func testThePauseSignalStopsTheGamesOwnClock() async throws {
        let raw = RawTime(100)
        let saved = MatchTimeline.uptime
        MatchTimeline.uptime = { raw.value }
        defer { MatchTimeline.uptime = saved }
        let game = AnyGame(TicTacToe.self)
        let players: [PlayerInfo] = .sample(2)
        let host = game.makeHostRuntime(players: players, seed: 1)
        let client = try game.makeClientRuntime(me: players[0].id, players: players, isHost: false,
                                                publicView: host.publicViewData(),
                                                privateView: host.privateViewData(for: players[0].id))
        let ctx = client as! GameViewContext<TicTacToe>
        XCTAssertFalse(ctx.isPaused)
        client.matchResumed()
        XCTAssertEqual(ctx.resumeCount, 0, "no resume without a pause")
        XCTAssertEqual(ctx.timeline.now(), 100)

        raw.value = 101
        client.matchPaused()
        XCTAssertTrue(ctx.isPaused)
        XCTAssertTrue(ctx.timeline.isPaused)
        raw.value = 113.5
        XCTAssertEqual(ctx.timeline.now(), 101, "game time stands still while paused")
        client.matchResumed()
        XCTAssertFalse(ctx.isPaused)
        XCTAssertEqual(ctx.resumeCount, 1)
        XCTAssertEqual(ctx.lastPauseSpan, 12.5)
        XCTAssertEqual(ctx.timeline.now(), 101, "and carries on from where it stopped")

        client.matchPaused()
        client.matchPaused()   // twice: still one pause
        raw.value = 116.5
        client.matchResumed()
        XCTAssertEqual(ctx.resumeCount, 2)
        XCTAssertEqual(ctx.lastPauseSpan, 3)
        XCTAssertEqual(ctx.pausedTotal, 15.5)
        raw.value = 120
        XCTAssertEqual(ctx.timeline.now(), 104.5)
    }

    func testTimelineReadsGameTimeAtAnyRawReading() async {
        let raw = RawTime(10)
        let line = MatchTimeline(rawNow: { raw.value })
        XCTAssertEqual(line.time(at: 12), 12)
        raw.value = 20
        line.pause()
        XCTAssertEqual(line.time(at: 18), 18, "a reading from before the pause is untouched")
        XCTAssertEqual(line.time(at: 25), 20)
        raw.value = 50
        XCTAssertEqual(line.resume(), 30)
        XCTAssertEqual(line.resume(), 0, "not paused")
        XCTAssertEqual(line.time(at: 60), 30)
        XCTAssertEqual(line.pausedTotal, 30)
    }

    func testMalformedActionIsDecodingError() async throws {
        let host = AnyGame(TicTacToe.self).makeHostRuntime(players: .sample(2), seed: 1)
        XCTAssertThrowsError(try host.apply(.action(Data("garbage".utf8), from: PlayerID("p1")))) { error in
            XCTAssertTrue(error is DecodingError)
        }
    }
}

/// A raw clock reading a test sets by hand (`MatchTimeline`).
final class RawTime: @unchecked Sendable {
    var value: Double
    init(_ value: Double) { self.value = value }
}
