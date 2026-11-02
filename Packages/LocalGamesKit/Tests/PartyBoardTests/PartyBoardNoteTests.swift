import XCTest
import GameCore
@testable import PartyBoard

/// Toasts read right on every phone (and keep recipes secret), zero-score minigame ties, and the late-input grace.
final class PartyBoardNoteTests: XCTestCase {

    /// Puts `p` on `space` as the current player and resolves the landing.
    func land(_ t: inout Table, _ p: PlayerID, on space: Int) {
        t.state.turn = p
        t.state.turnLines = []
        t.state.racers[p]?.space = space
        _ = PB.land(&t.state)
    }

    let ingredientNames = Ingredient.allCases.map(\.title)

    func leaksIngredient(_ lines: [String]) -> Bool {
        lines.contains { line in ingredientNames.contains { line.contains($0) } }
    }

    // MARK: Secrets

    func testCollectingAnIngredientDoesNotNameItPublicly() throws {
        var t = Table(players: 3)
        let (a, b) = (t[0], t[1])
        t.state.racers[a]?.recipe = [.carrot, .fish, .egg]
        land(&t, a, on: 2)   // carrot
        let note = try XCTUnwrap(t.view.note)
        XCTAssertTrue(note.lines.allSatisfy { $0.secret == nil }, "secrets never ride the public view")
        let others = t.phrased(note, for: b).lines
        XCTAssertFalse(leaksIngredient(others), "\(others)")
        XCTAssertFalse(others.joined().contains("recipe"))
        XCTAssertTrue(others.contains("\(t.players[0].name) collected an ingredient"), "\(others)")
        // The public bytes don't carry it either.
        let bytes = String(decoding: try JSONEncoder().encode(note.lines), as: UTF8.self)
        XCTAssertFalse(bytes.contains("Carrot"))

        // Only the collector's own phone learns which one.
        let mine = try XCTUnwrap(t.privateView(a).note)
        XCTAssertEqual(mine.seq, note.seq)
        XCTAssertTrue(t.phrased(mine, for: a).lines.contains { $0.contains("Carrot") })
        XCTAssertNil(t.privateView(b).note)

        // Not needed any more: sold, without saying it's off the recipe.
        land(&t, a, on: 2)
        let sold = t.phrased(t.view.note, for: b).lines
        XCTAssertFalse(leaksIngredient(sold))
        XCTAssertFalse(sold.joined().contains("recipe"), "\(sold)")
    }

    func testIngredientsPickedUpOnTheWayStaySecret() {
        var t = Table(players: 2)
        let p = t[0]
        t.state.racers[p]?.recipe = [.carrot, .herbs, .egg]
        t.move(p, from: 1, steps: 4)
        XCTAssertEqual(t.state.racer(p).collected, [.carrot, .herbs])
        let publicLines = t.state.turnLines.map(\.text)
        XCTAssertFalse(leaksIngredient(publicLines), "\(publicLines)")
        XCTAssertTrue(t.state.turnLines.compactMap(\.secret).contains { $0.contains("Carrot") })
    }

    func testSecretIngredientFortuneStaysSecret() {
        var t = Table(players: 2)
        let a = t[0]
        t.state.turn = a
        t.state.turnLines = []
        t.state.racers[a]?.recipe = [.honey, .fish, .cheese]
        _ = PB.applyFortune(.secretIngredient, &t.state, a)
        XCTAssertFalse(leaksIngredient(t.state.turnLines.map(\.text)))
    }

    // MARK: Per-viewer phrasing

    func testStandoffReadsRightOnEveryPhone() throws {
        var t = Table(players: 3, seed: 5)
        let (a, b, c) = (t[0], t[1], t[2])
        let (an, bn) = (t.players[0].name, t.players[1].name)
        land(&t, a, on: 10)
        try t.send(.duel(b), as: a)
        let note = try XCTUnwrap(t.view.note)

        let mine = t.phrased(note, for: a)
        XCTAssertEqual(mine.title, "Standoff vs \(bn)")
        XCTAssertTrue(mine.lines[0].hasPrefix("You rolled"), mine.lines[0])
        XCTAssertTrue(mine.lines[0].contains("\(bn) rolled"))

        let rival = t.phrased(note, for: b)
        XCTAssertEqual(rival.title, "Standoff vs you")
        XCTAssertTrue(rival.lines[0].hasPrefix("\(an) rolled"), rival.lines[0])
        XCTAssertTrue(rival.lines[0].contains("you rolled"))

        let watcher = t.phrased(note, for: c)
        XCTAssertTrue(watcher.lines[0].hasPrefix("\(an) rolled"))
        XCTAssertTrue(watcher.lines[0].contains("\(bn) rolled"))
        for line in watcher.lines + [watcher.title] {
            XCTAssertFalse(line.contains("You") || line.contains(" you"), "a bystander is never addressed: \(line)")
            XCTAssertFalse(line.contains("{"), "no template tokens left: \(line)")
            for id in [a, b, c] { XCTAssertFalse(line.contains(id.rawValue), "no raw ids: \(line)") }
        }
    }

    func testFortuneAndSwapLinesNameTheActorForOthers() throws {
        var t = Table(players: 2)
        let (a, b) = (t[0], t[1])
        t.state.racers[b]?.space = 9
        land(&t, a, on: 20)   // Lazy Susan
        let note = try XCTUnwrap(t.view.note)
        XCTAssertEqual(t.phrased(note, for: a).lines.last, "The Lazy Susan spins: you swapped places with \(t.players[1].name)")
        XCTAssertEqual(t.phrased(note, for: b).lines.last, "The Lazy Susan spins: \(t.players[0].name) swapped places with you")
    }

    func testUnknownPlayersNeverShowRawIDs() {
        let text = PB.phrase("{A} rolled 3, {b} rolled 5", actor: PlayerID("zz-123"), other: PlayerID("yy-456"),
                             viewer: nil, name: { _ in nil })
        XCTAssertEqual(text, "A player rolled 3, a player rolled 5")
    }

    // MARK: Zero-score ties

    func testAllZeroSprinkleCountPaysLastPlaceAndIsNobodysWin() {
        var t = Table(players: 3)
        t.forceMinigame(.sprinkleCount)
        t.advance(until: { $0.phase == .miniResults }, limit: 20)
        XCTAssertEqual(t.state.miniResults.map(\.place), [3, 3, 3])
        let lastPay = PB.minigamePayout[2]
        XCTAssertEqual(t.state.miniResults.map(\.crumbs), [lastPay, lastPay, lastPay])
        for id in t.ids {
            XCTAssertEqual(t.state.racer(id).crumbs, PB.startingCrumbs + lastPay)
            XCTAssertEqual(t.state.racer(id).minigameWins, 0)
        }
    }

    func testAllPoppedBubblesAreNobodysWin() throws {
        var t = Table(players: 2)
        t.forceMinigame(.bubbleGum)
        let g = try XCTUnwrap(t.game(BubbleGum.self))
        t.advance(g.popAt + 1)
        try t.send(.mark(0, t: g.popAt + 0.1), as: t[0])
        try t.send(.mark(0, t: g.popAt + 0.2), as: t[1])
        XCTAssertEqual(t.state.phase, .miniResults)
        XCTAssertEqual(t.state.miniResults.map(\.place), [2, 2])
        XCTAssertEqual(t.state.miniResults.map(\.crumbs), [PB.minigamePayout[1], PB.minigamePayout[1]])
        XCTAssertEqual(t.state.racer(t[0]).minigameWins + t.state.racer(t[1]).minigameWins, 0)
    }

    func testAScoreBeatsZeroesWhoShareLast() {
        let ids = [PlayerID("a"), PlayerID("b"), PlayerID("c"), PlayerID("d")]
        let outcomes: [PlayerID: MiniOutcome] = [
            ids[0]: MiniOutcome(score: 0, detail: "", failed: true), ids[1]: MiniOutcome(score: 97, detail: ""),
            ids[2]: MiniOutcome(score: 0, detail: "", failed: true), ids[3]: MiniOutcome(score: 95, detail: ""),
        ]
        let lines = PB.rank(outcomes, order: ids)
        XCTAssertEqual(lines.map(\.player), [ids[1], ids[3], ids[0], ids[2]])
        XCTAssertEqual(lines.map(\.place), [1, 2, 4, 4])
        XCTAssertEqual(lines.map(\.crumbs), [10, 6, 3, 3])
    }

    // MARK: Late input grace

    func testWhiskTapsArrivingWithinTheGraceCount() throws {
        XCTAssertGreaterThanOrEqual(PB.lateInputGrace, 0.9)
        var t = Table(players: 2)
        t.forceMinigame(.whiskRace)
        t.advance(WhiskRace.seconds + 0.7)   // the phones' buzzer went 0.7 s ago on the host's clock
        XCTAssertEqual(t.state.phase, .miniPlay, "still waiting for the final batches")
        try t.send(.taps(60), as: t[0])
        try t.send(.taps(40), as: t[1])
        t.advance(until: { $0.phase == .miniResults }, limit: 3)
        XCTAssertEqual(t.state.miniResults.first { $0.player == t[0] }?.detail, "60 whisks")
        XCTAssertEqual(t.state.miniResults.first { $0.player == t[1] }?.detail, "40 whisks")
    }

    // MARK: Rejoin timing

    func testLiveElapsedComesFromTheHostCountdown() throws {
        var t = Table(players: 2)
        t.forceMinigame(.eggTimer)
        t.advance(3.0)
        let panel = try XCTUnwrap(t.view.mini)
        let elapsed = try XCTUnwrap(panel.liveElapsed(secs: t.view.secs))
        XCTAssertLessThanOrEqual(elapsed, 3.0 + 1e-6)
        XCTAssertGreaterThan(elapsed, 2.0 - 1e-6)
    }

    // MARK: Results

    func testResultCountsGoldenSpoonsWithInformativeDetails() throws {
        var t = Table(players: 2)
        t.state.racers[t[0]]?.spoons = 2
        t.state.racers[t[0]]?.minigameWins = 3
        t.state.racers[t[0]]?.recipesDone = 1
        PB.finish(&t.state, reason: .completed)
        let result = try XCTUnwrap(t.result)
        XCTAssertEqual(result.scoreUnit, PB.spoonUnit)
        let top = try XCTUnwrap(result.standings.first)
        XCTAssertEqual(top.playerID, t[0])
        XCTAssertEqual(top.detail, "\(PB.startingCrumbs) crumbs, 1 recipe, 3 minigames won")
    }
}
