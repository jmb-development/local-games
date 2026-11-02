import XCTest
import GameCore
@testable import MemoryMatch

final class MemoryMatchTests: XCTestCase {

    // MARK: - Setup

    func testInfo() {
        let info = MemoryMatch.info
        XCTAssertEqual(info.id, "memory-match")
        XCTAssertEqual(info.minPlayers, 1)
        XCTAssertEqual(info.maxPlayers, 6)
        XCTAssertEqual(info.minimumAge, 4)
        XCTAssertEqual(info.estimatedMinutes, 8)
        XCTAssertEqual(Set(info.categories), [.kids, .solo, .party])
        XCTAssertNil(info.tickRate)
        XCTAssertFalse(info.sendsViewsUnreliably)
        XCTAssertGreaterThanOrEqual(info.rules.components(separatedBy: "\n\n").count, 5)
    }

    func testGridSizesAndExactlyTwoOfEachSymbol() {
        let expected: [Int: (columns: Int, cards: Int)] = [1: (4, 16), 2: (4, 16), 3: (4, 20), 4: (4, 20), 5: (5, 30), 6: (5, 30)]
        for seed: UInt64 in [1, 2, 3, 77] {
            for (count, want) in expected {
                let sim = GameSimulator<MemoryMatch>(playerCount: count, seed: seed)
                XCTAssertEqual(sim.view.columns, want.columns, "\(count) players")
                XCTAssertEqual(sim.view.cells.count, want.cards, "\(count) players")
                XCTAssertEqual(sim.state.columns * sim.state.rows, want.cards)
                XCTAssertEqual(sim.view.rows, want.cards / want.columns)
                XCTAssertEqual(sim.view.pairsLeft, want.cards / 2)
                var counts: [String: Int] = [:]
                for t in sim.state.tiles { counts[t.symbol, default: 0] += 1 }
                XCTAssertEqual(counts.count, want.cards / 2)
                XCTAssertTrue(counts.values.allSatisfy { $0 == 2 }, "every picture exactly twice")
                let theme = MemoryMatch.themes.first { $0.name == sim.view.themeName }
                XCTAssertNotNil(theme)
                XCTAssertEqual(theme?.icon, sim.view.themeSymbol)
                XCTAssertTrue(Set(counts.keys).isSubset(of: Set(theme?.faces ?? [])), "all pictures from one theme")
                XCTAssertTrue(sim.state.tiles.allSatisfy { $0.matchedBy == nil })
                XCTAssertEqual(sim.view.moves, 0)
                XCTAssertFalse(sim.view.pendingFlipBack)
                XCTAssertNotNil(sim.current)
            }
        }
    }

    func testThemesAreValid() {
        XCTAssertGreaterThanOrEqual(MemoryMatch.themes.count, 4)
        XCTAssertEqual(Set(MemoryMatch.themes.map(\.name)).count, MemoryMatch.themes.count)
        for theme in MemoryMatch.themes {
            XCTAssertEqual(Set(theme.faces).count, theme.faces.count, "\(theme.name) has duplicates")
            XCTAssertGreaterThanOrEqual(theme.faces.count, MemoryMatch.maxPairs, theme.name)
            XCTAssertFalse(theme.faces.contains(theme.icon), "\(theme.name) icon would hint at a hidden card")
            for face in theme.faces {
                XCTAssertNotNil(theme.faceNames[face], "\(face) has a spoken name")
                XCTAssertTrue(face.allSatisfy { $0.isASCII }, "\(face) is an SF Symbol name, not an emoji")
                // A hidden face must never be findable inside the public JSON via another face or the icon.
                for other in theme.faces + [theme.icon] where other != face {
                    XCTAssertFalse(other.contains(face), "\(face) is part of \(other) in \(theme.name)")
                }
            }
        }
        XCTAssertEqual(MemoryMatch.gridSize(forPlayerCount: 9).columns * MemoryMatch.gridSize(forPlayerCount: 9).rows,
                       MemoryMatch.maxPairs * 2)
    }

    func testDealIsDeterministicAndThemesVary() {
        let a = GameSimulator<MemoryMatch>(playerCount: 3, seed: 11)
        let b = GameSimulator<MemoryMatch>(playerCount: 3, seed: 11)
        XCTAssertEqual(a.state, b.state)
        let themes = Set((1...60).map { GameSimulator<MemoryMatch>(playerCount: 2, seed: UInt64($0)).view.themeName })
        XCTAssertGreaterThan(themes.count, 3, "the RNG picks different themes")
        let layouts = Set((1...20).map { GameSimulator<MemoryMatch>(playerCount: 2, seed: UInt64($0)).state.tiles.map(\.symbol) })
        XCTAssertGreaterThan(layouts.count, 15)
        let starters = Set((1...30).map { GameSimulator<MemoryMatch>(playerCount: 3, seed: UInt64($0)).current })
        XCTAssertEqual(starters.count, 3, "any seat can start")
    }

    // MARK: - Turns

    func testFirstFlipRevealsOnlyThatCard() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 2, seed: 4)
        let p = try XCTUnwrap(sim.current)
        try sim.send(.flip(5), as: p)
        let view = sim.view
        XCTAssertTrue(view.cells[5].faceUp)
        XCTAssertEqual(view.cells[5].symbol, sim.state.tiles[5].symbol)
        XCTAssertEqual(view.cells.filter { $0.symbol != nil }.count, 1)
        XCTAssertEqual(view.faceUpCount, 1)
        XCTAssertEqual(view.moves, 0, "a move is two flips")
        XCTAssertEqual(view.currentPlayer, p)
        XCTAssertNil(sim.scheduledTick)
        assertNoLeak(sim)
    }

    func testMatchKeepsTheTurnAndScores() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 2, seed: 5)
        let p = try XCTUnwrap(sim.current)
        let (a, b) = try XCTUnwrap(sim.faceDownPair())
        try sim.send(.flip(a), as: p)
        try sim.send(.flip(b), as: p)
        let view = sim.view
        XCTAssertEqual(view.currentPlayer, p, "a match keeps the turn")
        XCTAssertEqual(view.pairs(of: p), 1)
        XCTAssertEqual(view.moves, 1)
        XCTAssertFalse(view.pendingFlipBack)
        for i in [a, b] {
            XCTAssertEqual(view.cells[i].matchedBy, p)
            XCTAssertFalse(view.cells[i].faceUp)
            XCTAssertEqual(view.cells[i].symbol, sim.state.tiles[a].symbol)
        }
        XCTAssertEqual(view.lastEvent?.kind, .match)
        XCTAssertEqual(view.lastEvent?.player, p)
        XCTAssertEqual(view.lastEvent?.symbol, sim.state.tiles[a].symbol)
        XCTAssertTrue(sim.effects.contains(.haptic(.success, players: [p])))
        XCTAssertNil(sim.scheduledTick)
        // Still their turn: they can keep flipping.
        try sim.matchOne()
        XCTAssertEqual(sim.view.pairs(of: p), 2)
        XCTAssertEqual(sim.current, p)
        assertNoLeak(sim)
    }

    func testMismatchSchedulesFlipBackAndRejectsFlipsUntilItFires() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 3, seed: 6)
        let p = try XCTUnwrap(sim.current)
        let seat = try XCTUnwrap(sim.state.seats.firstIndex(of: p))
        let next = sim.state.seats[(seat + 1) % 3]
        let (a, b) = try XCTUnwrap(sim.faceDownMismatch())
        try sim.send(.flip(a), as: p)
        try sim.send(.flip(b), as: p)

        XCTAssertEqual(sim.scheduledTick, MemoryMatch.flipBackDelay)
        XCTAssertEqual(MemoryMatch.flipBackDelay, 1.2)
        XCTAssertTrue(sim.view.pendingFlipBack)
        XCTAssertEqual(sim.view.currentPlayer, p, "the turn passes only when the cards flip back")
        XCTAssertEqual(sim.view.moves, 1)
        XCTAssertTrue(sim.view.cells[a].faceUp && sim.view.cells[b].faceUp)
        XCTAssertNotNil(sim.view.cells[a].symbol)
        XCTAssertNotNil(sim.view.cells[b].symbol)
        XCTAssertEqual(sim.view.lastEvent?.kind, .miss)
        assertNoLeak(sim)

        // Every flip, by anyone, on any card, waits.
        let frozen = sim.state
        let other = (0..<sim.state.tiles.count).first { $0 != a && $0 != b }!
        for (player, index) in [(p, other), (next, other), (p, a), (next, 99)] {
            XCTAssertThrowsError(try sim.send(.flip(index), as: player)) { error in
                XCTAssertEqual((error as? GameError)?.message, "Wait for the cards to flip back")
            }
        }
        XCTAssertEqual(sim.state, frozen, "rejections change nothing")

        try sim.fireScheduledTick()
        XCTAssertFalse(sim.view.pendingFlipBack)
        XCTAssertFalse(sim.view.cells[a].faceUp)
        XCTAssertNil(sim.view.cells[a].symbol)
        XCTAssertNil(sim.view.cells[b].symbol)
        XCTAssertEqual(sim.view.currentPlayer, next)
        XCTAssertEqual(sim.view.pairs(of: p), 0)
        assertNoLeak(sim)
        XCTAssertThrowsError(try sim.send(.flip(other), as: p)) { error in
            XCTAssertEqual(error as? GameError, .notYourTurn)
        }
        try sim.send(.flip(other), as: next)
        XCTAssertTrue(sim.view.cells[other].faceUp)
    }

    func testSoloFlipSkipsTheMismatchWait() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 1, seed: 6)
        let p = try XCTUnwrap(sim.current)
        let (a, b) = try XCTUnwrap(sim.faceDownMismatch())
        try sim.send(.flip(a), as: p)
        try sim.send(.flip(b), as: p)
        XCTAssertTrue(sim.view.pendingFlipBack)
        XCTAssertTrue(sim.view.canSkipFlipBack)

        // Tapping one of the mismatched cards again: the pair turns back over, then that card flips up alone.
        try sim.send(.flip(a), as: p)
        XCTAssertFalse(sim.view.pendingFlipBack)
        XCTAssertEqual(sim.view.faceUpCount, 1)
        XCTAssertTrue(sim.view.cells[a].faceUp)
        XCTAssertFalse(sim.view.cells[b].faceUp)
        XCTAssertNil(sim.view.cells[b].symbol)
        XCTAssertEqual(sim.view.moves, 1, "skipping the wait is not a move")
        XCTAssertEqual(sim.current, p)
        assertNoLeak(sim)

        // The flip-back tick that was scheduled for the skipped mismatch changes nothing now.
        let before = sim.state
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.state, before)
    }

    func testSkippingTheWaitNeedsEveryoneElseGone() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 2, seed: 6)
        let p = try XCTUnwrap(sim.current)
        let q = try XCTUnwrap(sim.state.seats.first { $0 != p })
        let (a, b) = try XCTUnwrap(sim.faceDownMismatch())
        try sim.send(.flip(a), as: p)
        try sim.send(.flip(b), as: p)
        XCTAssertFalse(sim.view.canSkipFlipBack, "the other player still needs time to look")
        XCTAssertThrowsError(try sim.send(.flip(a), as: p))
        try sim.playerLeft(q)
        XCTAssertTrue(sim.view.canSkipFlipBack, "alone at the table now")
        try sim.send(.flip(a), as: p)
        XCTAssertEqual(sim.view.faceUpCount, 1)
    }

    func testRulesNameEveryTheme() {
        let rules = MemoryMatch.info.rules.lowercased()
        for theme in MemoryMatch.themes {
            XCTAssertTrue(rules.contains(theme.name.lowercased()), "rules should mention \(theme.name)")
        }
    }

    func testStaleTicksAreIgnored() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 2, seed: 8)
        let before = sim.state
        try sim.tick(5)
        XCTAssertEqual(sim.state, before)
        let p = try XCTUnwrap(sim.current)
        try sim.send(.flip(0), as: p)
        let oneUp = sim.state
        try sim.tick(1.2)
        XCTAssertEqual(sim.state, oneUp, "a tick never flips a lone card back")
    }

    // MARK: - Illegal flips

    func testIllegalFlipsAreRejectedWithoutChangingState() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 2, seed: 9)
        let p = try XCTUnwrap(sim.current)
        let q = try XCTUnwrap(sim.state.seats.first { $0 != p })

        func expect(_ action: MemoryMatch.Action, as player: PlayerID, _ message: String,
                    line: UInt = #line) {
            let before = sim.state
            XCTAssertThrowsError(try sim.send(action, as: player), line: line) { error in
                XCTAssertEqual((error as? GameError)?.message, message, line: line)
            }
            XCTAssertEqual(sim.state, before, "rejected flip changed the state", line: line)
        }

        expect(.flip(-1), as: p, "There's no card there")
        expect(.flip(16), as: p, "There's no card there")
        expect(.flip(Int.max), as: p, "There's no card there")
        expect(.flip(0), as: q, GameError.notYourTurn.message)
        expect(.flip(0), as: PlayerID("stranger"), GameError.unknownPlayer.message)

        // Already matched.
        try sim.matchOne()
        let matched = try XCTUnwrap(sim.matchedIndex())
        expect(.flip(matched), as: p, "That pair has already been found")

        // Already face up.
        let (a, _) = try XCTUnwrap(sim.faceDownMismatch())
        try sim.send(.flip(a), as: p)
        expect(.flip(a), as: p, "That card is already face up — pick another one")
        expect(.flip(matched), as: p, "That pair has already been found")

        // A player who left.
        try sim.playerLeft(q)
        expect(.flip(0), as: q, "You've left this game")
    }

    func testFlipsAfterTheLastPairAreRejected() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 1, seed: 10)
        let p = sim[0]
        try sim.match(8)
        XCTAssertTrue(sim.view.isComplete)
        XCTAssertNil(sim.view.currentPlayer)
        XCTAssertThrowsError(try sim.send(.flip(0), as: p)) { error in
            XCTAssertEqual(error as? GameError, .gameOver)
        }
        try sim.fireScheduledTick()
        XCTAssertNotNil(sim.result)
        XCTAssertThrowsError(try sim.send(.flip(0), as: p)) { error in
            XCTAssertEqual(error as? GameError, .gameOver)
        }
    }

    // MARK: - Scoring and results

    func testMostPairsWins() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 2, seed: 12)
        let first = try XCTUnwrap(sim.current)
        try sim.match(3)
        try sim.missOne()
        let second = try XCTUnwrap(sim.current)
        XCTAssertNotEqual(first, second)
        try sim.match(5)
        XCTAssertTrue(sim.view.isComplete)
        XCTAssertNil(sim.result)
        XCTAssertEqual(sim.scheduledTick, MemoryMatch.celebrationDelay)
        XCTAssertTrue(sim.effects.contains(.haptic(.success, players: [])))
        try sim.fireScheduledTick()

        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.winners, [second])
        XCTAssertEqual(result.headline, "\(sim.state.names[second]!) wins with 5 pairs!")
        XCTAssertEqual(result.standings.map(\.playerID), [second, first])
        XCTAssertEqual(result.standings.map(\.rank), [1, 2])
        XCTAssertEqual(result.standings.map(\.score), [5, 3])
        XCTAssertEqual(result.standings.compactMap(\.score).map(result.scoreUnit.format), ["5 pairs", "3 pairs"])
        XCTAssertFalse(result.headline.contains("p1") || result.headline.contains("p2"), "no raw IDs")
    }

    func testTiesShareFirstPlace() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 2, seed: 13)
        try sim.match(4)
        try sim.missOne()
        try sim.match(4)
        try sim.fireScheduledTick()
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.standings.map(\.rank), [1, 1])
        XCTAssertEqual(Set(result.winners), Set(sim.ids))
        XCTAssertEqual(result.headline, "Ava and Ben tie with 4 pairs each!")
    }

    func testThreePlayerRankingSkipsAfterATie() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 3, seed: 14)
        let a = try XCTUnwrap(sim.current)
        try sim.match(4); try sim.missOne()
        let b = try XCTUnwrap(sim.current)
        try sim.match(2); try sim.missOne()
        let c = try XCTUnwrap(sim.current)
        try sim.match(4)
        try sim.fireScheduledTick()
        let result = try XCTUnwrap(sim.result)
        let rank = Dictionary(uniqueKeysWithValues: result.standings.map { ($0.playerID, $0.rank) })
        XCTAssertEqual(rank[a], 1)
        XCTAssertEqual(rank[c], 1)
        XCTAssertEqual(rank[b], 3)
        XCTAssertTrue(result.headline.hasSuffix("tie with 4 pairs each!"))
    }

    func testSoloResultCountsMoves() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 1, seed: 15)
        let me = sim[0]
        try sim.missOne()
        XCTAssertEqual(sim.current, me, "solo keeps the turn after a miss")
        try sim.missOne()
        try sim.match(8)
        XCTAssertEqual(sim.view.moves, 10)
        try sim.fireScheduledTick()
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.headline, "Done in 10 moves")
        XCTAssertEqual(result.standings, [PlayerStanding(playerID: me, rank: 1, score: 10, detail: "All 8 pairs found")])
    }

    func testFullGamesForSeveralSeedsAndPlayerCounts() throws {
        for seed: UInt64 in [1, 2, 31] {
            for count in [1, 2, 3, 4, 5, 6] {
                var sim = GameSimulator<MemoryMatch>(playerCount: count, seed: seed)
                try sim.playToEnd(missEvery: 2 + Int(seed % 3))
                let result = try XCTUnwrap(sim.result, "seed \(seed), \(count) players")
                XCTAssertEqual(result.standings.count, count)
                XCTAssertEqual(Set(result.standings.map(\.playerID)), Set(sim.ids))
                XCTAssertTrue(result.standings.contains { $0.rank == 1 })
                let pairs = sim.state.tiles.count / 2
                XCTAssertEqual(sim.view.scores.map(\.pairs).reduce(0, +), pairs)
                XCTAssertEqual(sim.view.pairsLeft, 0)
                XCTAssertTrue(sim.view.cells.allSatisfy { $0.symbol != nil && $0.matchedBy != nil })
                if count == 1 {
                    XCTAssertEqual(result.headline, "Done in \(sim.view.moves) moves")
                    XCTAssertEqual(result.standings.first?.score, sim.view.moves)
                } else {
                    XCTAssertEqual(result.standings.map(\.score).compactMap { $0 }.reduce(0, +), pairs)
                }
                XCTAssertNoThrow(try sim.codableRoundTrip())
            }
        }
    }

    // MARK: - Views and coding

    func testNoFaceDownPictureEverLeaks() throws {
        for seed: UInt64 in [3, 4] {
            var sim = GameSimulator<MemoryMatch>(playerCount: 4, seed: seed)
            assertNoLeak(sim)
            let p = try XCTUnwrap(sim.current)
            let (a, b) = try XCTUnwrap(sim.faceDownMismatch())
            try sim.send(.flip(a), as: p)
            assertNoLeak(sim)                      // one card up (its partner stays hidden)
            try sim.send(.flip(b), as: p)
            assertNoLeak(sim)                      // pending flip-back
            try sim.fireScheduledTick()
            assertNoLeak(sim)                      // flipped back: nothing shows
            XCTAssertTrue(sim.view.cells.allSatisfy { $0.symbol == nil })
            try sim.matchOne()
            assertNoLeak(sim)                      // one pair found
            XCTAssertEqual(sim.view.cells.filter { $0.symbol != nil }.count, 2)
            for player in sim.ids {
                XCTAssertEqual(try GameCoding.encode(sim.privateView(for: player)), Data("{}".utf8))
            }
        }
    }

    func testCodableRoundTripMidGame() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 3, seed: 16)
        try sim.matchOne()
        try sim.playerLeft(sim[2])
        try sim.missOne(fireTick: false)
        let copy = try sim.codableRoundTrip()
        XCTAssertEqual(copy, sim.state)
        let view = sim.view
        XCTAssertEqual(try GameCoding.decode(MemoryMatch.PublicView.self, from: GameCoding.encode(view)), view)
        let action = MemoryMatch.Action.flip(7)
        XCTAssertEqual(try GameCoding.decode(MemoryMatch.Action.self, from: GameCoding.encode(action)), action)
    }

    func testPublicViewStaysSmallAndStable() throws {
        let sim = GameSimulator<MemoryMatch>(playerCount: 6, seed: 17)
        let data = try GameCoding.encode(sim.view)
        XCTAssertLessThan(data.count, 2_000, "30 face-down cards should be a small view")
        XCTAssertEqual(try GameCoding.encode(MemoryMatch.publicView(sim.state)), data, "same state, same bytes")
    }
}

final class MemoryMatchRuntimeTests: XCTestCase {
    /// The type-erased path the session layer uses: host runtime, JSON actions and views, client context.
    @MainActor
    func testHostAndClientRuntimesOverJSON() async throws {
        let game = AnyGame(MemoryMatch.self)
        XCTAssertEqual(game.id, "memory-match")
        let players = [PlayerInfo].sample(2)
        let host = game.makeHostRuntime(players: players, seed: 41)
        let client = try game.makeClientRuntime(me: players[0].id, players: players, isHost: true,
                                                publicView: host.publicViewData(),
                                                privateView: host.privateViewData(for: players[0].id))
        let context = try XCTUnwrap(client as? GameViewContext<MemoryMatch>)
        let current = try XCTUnwrap(context.publicView.currentPlayer)
        _ = try host.apply(.action(GameCoding.encode(MemoryMatch.Action.flip(2)), from: current))
        _ = try context.receive(publicView: host.publicViewData(), privateView: nil)
        XCTAssertTrue(context.publicView.cells[2].faceUp)
        XCTAssertNotNil(context.publicView.cells[2].symbol)
        XCTAssertEqual(context.updateCount, 1)
        XCTAssertThrowsError(try host.apply(.action(GameCoding.encode(MemoryMatch.Action.flip(2)), from: current)))
        XCTAssertNil(host.result)
        XCTAssertNoThrow(try host.stateData())
    }
}
