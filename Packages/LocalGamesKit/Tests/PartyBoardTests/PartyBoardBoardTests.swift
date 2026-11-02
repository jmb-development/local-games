import XCTest
import GameCore
@testable import PartyBoard

/// Board layout, movement, forks and every space type.
final class PartyBoardBoardTests: XCTestCase {

    // MARK: Layout

    func testBoardShape() {
        XCTAssertEqual(Board.spaces.count, 30)
        for s in Board.spaces {
            XCTAssertEqual(Board.spaces[s.id].id, s.id)
            XCTAssertFalse(s.next.isEmpty)
            XCTAssertTrue(s.next.allSatisfy { Board.spaces.indices.contains($0) })
            XCTAssertTrue((0...1).contains(s.x) && (0...Board.aspect).contains(s.y), "space \(s.id) off the table")
            XCTAssertEqual(s.kind == .ingredient, s.ingredient != nil)
        }
        XCTAssertEqual(Board.space(Board.bridgeFork).next, [7, Board.bridgeEntry])
        XCTAssertEqual(Board.space(Board.sugarFork).next, [19, Board.sugarBowlSpace])
        XCTAssertEqual(Board.spaces.filter { $0.next.count > 1 }.count, 2)
        XCTAssertEqual(Board.space(28).next, [Board.bridgeExit])
        XCTAssertEqual(Board.space(Board.sugarBowlSpace).next, [0])
        XCTAssertEqual(Board.space(Board.toasterSpace).launchTo, Board.toasterTarget)
        for ing in Ingredient.allCases {
            XCTAssertEqual(Board.spaces(with: ing).count, 2, "\(ing) should have two spaces")
        }
        // Spaces don't sit on top of each other.
        for a in Board.spaces {
            for b in Board.spaces where b.id > a.id {
                XCTAssertGreaterThan(hypot(a.x - b.x, a.y - b.y), 0.05, "spaces \(a.id) and \(b.id) overlap")
            }
        }
    }

    func testSetup() {
        let t = Table(players: 4, seed: 9)
        XCTAssertEqual(t.state.phase, .roll)
        XCTAssertEqual(t.state.turn, t[0])
        XCTAssertEqual(t.state.round, 1)
        XCTAssertEqual(t.state.awardPicks.count, PB.awardCount)
        XCTAssertEqual(Set(t.state.awardPicks).count, PB.awardCount)
        XCTAssertEqual(Set(t.state.miniBag), Set(MinigameKind.allCases))
        for id in t.ids {
            let r = t.state.racer(id)
            XCTAssertEqual(r.crumbs, PB.startingCrumbs)
            XCTAssertEqual(r.space, 0)
            XCTAssertEqual(r.recipe.count, PB.recipeSize)
            XCTAssertEqual(Set(r.recipe).count, PB.recipeSize)
        }
        XCTAssertEqual(t.privateView(t[1]).recipe, t.state.racer(t[1]).recipe)
    }

    func testOnePlayerCannotStart() {
        let t = Table(players: 1)
        XCTAssertEqual(t.state.phase, .finished)
        XCTAssertEqual(t.state.endReason, .notEnoughPlayers)
        XCTAssertNotNil(t.result)
    }

    // MARK: Movement

    func testRollMovesAndAnimates() throws {
        var t = Table(players: 2, seed: 3)
        let p = t[0]
        try t.send(.roll, as: p)
        let die = try XCTUnwrap(t.state.die)
        XCTAssertTrue((1...6).contains(die))
        XCTAssertEqual(t.state.phase, .moving)
        XCTAssertEqual(t.state.path.first, 0)
        XCTAssertEqual(t.state.path.count, die + 1)
        XCTAssertEqual(t.state.racer(p).space, die)
        XCTAssertEqual(t.state.racer(p).moved, die)
        XCTAssertEqual(t.view.rollSeq, 1)
        // The die shows, the piece hops, then the space resolves.
        t.advance(until: { $0.phase != .moving })
        XCTAssertEqual(t.state.phase, .event)   // spaces 1–6 hold no choices
    }

    func testPassingTheNapkinPaysAndLandingToo() {
        var t = Table(players: 2)
        let p = t[0]
        t.state.racers[p]?.recipe = []
        t.move(p, from: 24, steps: 3)
        XCTAssertEqual(t.state.racer(p).space, 1)
        XCTAssertEqual(t.state.path, [24, 25, 0, 1])
        XCTAssertEqual(t.state.racer(p).crumbs, PB.startingCrumbs + PB.startBonus)
        t.move(p, from: 25, steps: 1)
        XCTAssertEqual(t.state.racer(p).space, 0)
        XCTAssertEqual(t.state.racer(p).crumbs, PB.startingCrumbs + 2 * PB.startBonus)
    }

    func testForkStopsAndAsks() throws {
        var t = Table(players: 2)
        let p = t[0]
        t.state.racers[p]?.recipe = []
        t.move(p, from: 4, steps: 4)
        XCTAssertEqual(t.state.racer(p).space, 6)
        XCTAssertEqual(t.state.pendingSteps, 2)
        XCTAssertEqual(t.state.phase, .moving)
        t.advance(until: { $0.phase != .moving })
        XCTAssertEqual(t.state.phase, .fork)
        XCTAssertEqual(t.view.forkOptions, [7, Board.bridgeEntry])
        XCTAssertThrowsError(try t.send(.path(2), as: p))
        XCTAssertThrowsError(try t.send(.path(0), as: t[1]))
        try t.send(.path(1), as: p)             // the Cutlery Bridge
        XCTAssertEqual(t.state.path, [6, 26, 27])
        XCTAssertEqual(t.state.racer(p).space, 27)
        t.advance(until: { $0.phase != .moving })
        XCTAssertEqual(t.state.phase, .event)
        XCTAssertEqual(t.state.racer(p).crumbs, PB.startingCrumbs + PB.sugarCubeBonus)
    }

    func testBridgeRejoinsTheLoop() {
        var t = Table(players: 2)
        let p = t[0]
        t.move(p, from: 6, steps: 5, firstStep: Board.bridgeEntry)
        XCTAssertEqual(t.state.path, [6, 26, 27, 28, 13, 14])
    }

    func testStandingOnAForkAsksFirst() {
        var t = Table(players: 2)
        let p = t[0]
        t.move(p, from: 6, steps: 3)
        XCTAssertEqual(t.state.racer(p).space, 6)
        XCTAssertEqual(t.state.pendingSteps, 3)
        XCTAssertEqual(t.state.path, [6])
    }

    func testIdleForkTakesTheFirstPath() {
        var t = Table(players: 2)
        let p = t[0]
        t.move(p, from: 5, steps: 2)
        t.advance(until: { $0.phase == .fork })
        t.advance(PB.forkTimeout + 0.2)
        XCTAssertEqual(t.state.racer(p).space, 7)   // the placemat lane
    }

    func testSugarBowlTollAndShortcut() throws {
        var t = Table(players: 2)
        let p = t[0]
        t.state.racers[p]?.recipe = []
        t.move(p, from: 16, steps: 4)
        t.advance(until: { $0.phase == .fork })
        XCTAssertEqual(t.view.forkOptions, [19, Board.sugarBowlSpace])
        let jar = t.state.jar
        try t.send(.path(1), as: p)
        XCTAssertEqual(t.state.path, [18, 29, 0])
        // −3 toll, +3 for the napkin.
        XCTAssertEqual(t.state.racer(p).crumbs, PB.startingCrumbs - Board.sugarToll + PB.startBonus)
        XCTAssertEqual(t.state.jar, jar + Board.sugarToll)
        XCTAssertEqual(t.state.racer(p).spent, Board.sugarToll)
    }

    func testNoFerryWithoutTheToll() {
        var t = Table(players: 2)
        let p = t[0]
        t.state.racers[p]?.crumbs = 2
        t.move(p, from: 16, steps: 4)
        XCTAssertEqual(t.state.pendingSteps, 0, "a fork you can't pay for is no choice")
        XCTAssertEqual(t.state.racer(p).space, 20)
    }

    // MARK: Spaces

    /// Puts `p` on `space` as the current player and resolves the landing.
    func land(_ t: inout Table, _ p: PlayerID, on space: Int) {
        t.state.turn = p
        t.state.turnLines = []
        t.state.racers[p]?.space = space
        _ = PB.land(&t.state)
    }

    func testCrumbPileAndSpill() {
        var t = Table(players: 2)
        let p = t[0]
        land(&t, p, on: 1)
        XCTAssertEqual(t.state.racer(p).crumbs, PB.startingCrumbs + PB.crumbPile)
        XCTAssertEqual(t.state.phase, .event)
        XCTAssertEqual(t.view.note?.tone, .good)
        let jar = t.state.jar
        land(&t, p, on: 8)
        XCTAssertEqual(t.state.racer(p).crumbs, PB.startingCrumbs + PB.crumbPile - PB.spillLoss)
        XCTAssertEqual(t.state.jar, jar + PB.spillLoss)
        XCTAssertEqual(t.view.note?.tone, .bad)
        t.state.racers[p]?.crumbs = 1
        land(&t, p, on: 16)
        XCTAssertEqual(t.state.racer(p).crumbs, 0, "a spill never goes below zero")
    }

    func testTipJar() {
        var t = Table(players: 2)
        let p = t[0]
        t.state.jar = 11
        land(&t, p, on: 24)
        XCTAssertEqual(t.state.racer(p).crumbs, PB.startingCrumbs + 11)
        XCTAssertEqual(t.state.jar, 0)
    }

    func testSugarBowlSpace() {
        var t = Table(players: 2)
        land(&t, t[0], on: Board.sugarBowlSpace)
        XCTAssertEqual(t.state.racer(t[0]).crumbs, PB.startingCrumbs + PB.sugarBowlBonus)
    }

    func testIngredientNeededAndNot() {
        var t = Table(players: 2)
        let p = t[0]
        t.state.racers[p]?.recipe = [.carrot, .fish, .egg]
        land(&t, p, on: 2)   // carrot
        XCTAssertEqual(t.state.racer(p).collected, [.carrot])
        XCTAssertEqual(t.state.racer(p).crumbs, PB.startingCrumbs)
        XCTAssertEqual(t.view.seat(p)?.recipe, 1)
        land(&t, p, on: 2)   // carrot again: not needed any more
        XCTAssertEqual(t.state.racer(p).collected, [.carrot])
        XCTAssertEqual(t.state.racer(p).crumbs, PB.startingCrumbs + PB.sellBonus)
    }

    func testRecipeCompletionScoresASpoon() {
        var t = Table(players: 2)
        let p = t[0]
        t.state.racers[p]?.recipe = [.carrot, .fish, .egg]
        t.state.racers[p]?.collected = [.carrot, .fish]
        land(&t, p, on: 14)  // egg
        let r = t.state.racer(p)
        XCTAssertEqual(r.spoons, 1)
        XCTAssertEqual(r.recipesDone, 1)
        XCTAssertEqual(r.crumbs, PB.startingCrumbs + PB.recipeBonusCrumbs)
        XCTAssertEqual(r.collected, [])
        XCTAssertEqual(r.recipe.count, PB.recipeSize)
        XCTAssertLessThanOrEqual(Set(r.recipe).intersection([.carrot, .fish, .egg]).count, 1, "a fresh card")
        XCTAssertEqual(t.view.note?.tone, .spoon)
    }

    func testPassingANeededIngredientBuysIt() {
        var t = Table(players: 2)
        let p = t[0]
        t.state.racers[p]?.recipe = [.carrot, .herbs, .egg]
        t.move(p, from: 1, steps: 4)       // passes carrot (2) and herbs (4)? lands on 5
        XCTAssertEqual(t.state.racer(p).space, 5)
        XCTAssertEqual(t.state.racer(p).collected, [.carrot, .herbs])
        XCTAssertEqual(t.state.racer(p).crumbs, PB.startingCrumbs - 2 * PB.passBuyPrice)
        XCTAssertEqual(t.state.racer(p).spent, 2 * PB.passBuyPrice)
    }

    func testPassingWithoutCrumbsBuysNothing() {
        var t = Table(players: 2)
        let p = t[0]
        t.state.racers[p]?.recipe = [.carrot, .herbs, .egg]
        t.state.racers[p]?.crumbs = 3
        t.move(p, from: 1, steps: 2)
        XCTAssertEqual(t.state.racer(p).collected, [])
        XCTAssertEqual(t.state.racer(p).crumbs, 3)
    }

    func testLazySusanSwaps() {
        var t = Table(players: 2)
        let (a, b) = (t[0], t[1])
        t.state.racers[b]?.space = 9
        land(&t, a, on: 20)
        XCTAssertEqual(t.state.racer(a).space, 9)
        XCTAssertEqual(t.state.racer(b).space, 20)
    }

    func testToasterLaunchesAndResolvesTheTarget() {
        var t = Table(players: 2)
        let p = t[0]
        t.state.racers[t[1]]?.space = Board.toasterTarget   // so a fortune swap would leave us there too
        land(&t, p, on: Board.toasterSpace)
        XCTAssertEqual(t.state.racer(p).space, Board.toasterTarget)
        XCTAssertEqual(t.state.racer(p).fortunes, 1, "the target is a Fortune Cookie, and it opens")
        XCTAssertTrue(t.state.turnLines.first?.text.contains("toaster") ?? false)
        XCTAssertEqual(t.state.phase, .event)
    }

    func testFortuneEvents() {
        var t = Table(players: 3)
        let (a, b, c) = (t[0], t[1], t[2])
        t.state.turn = a
        _ = PB.applyFortune(.stash, &t.state, a)
        XCTAssertEqual(t.state.racer(a).crumbs, PB.startingCrumbs + 6)
        let jar = t.state.jar
        _ = PB.applyFortune(.butterfingers, &t.state, a)
        XCTAssertEqual(t.state.racer(a).crumbs, PB.startingCrumbs + 2)
        XCTAssertEqual(t.state.jar, jar + 4)
        t.state.racers[b]?.crumbs = 1
        _ = PB.applyFortune(.potluck, &t.state, a)
        XCTAssertEqual(t.state.racer(a).crumbs, PB.startingCrumbs + 2 + 3)
        XCTAssertEqual(t.state.racer(b).crumbs, 0)
        XCTAssertEqual(t.state.racer(c).crumbs, PB.startingCrumbs - 2)
        t.state.racers[a]?.space = 3
        t.state.racers[b]?.space = 11
        t.state.racers[c]?.space = 11
        _ = PB.applyFortune(.swap, &t.state, a)
        XCTAssertEqual(t.state.racer(a).space, 11)
        t.state.racers[a]?.recipe = [.honey, .fish, .cheese]
        t.state.racers[a]?.collected = [.honey, .fish]
        _ = PB.applyFortune(.secretIngredient, &t.state, a)
        XCTAssertEqual(t.state.racer(a).spoons, 1, "the secret ingredient completes the recipe")
    }

    func testStandoffWithTwoPlayersResolvesAtOnce() {
        var t = Table(players: 2, seed: 5)
        let (a, b) = (t[0], t[1])
        land(&t, a, on: 10)
        XCTAssertEqual(t.state.phase, .event)
        let total = t.state.racer(a).crumbs + t.state.racer(b).crumbs
        XCTAssertEqual(total, 2 * PB.startingCrumbs, "crumbs only change hands")
        let diff = abs(t.state.racer(a).crumbs - t.state.racer(b).crumbs)
        XCTAssertTrue(diff == 0 || diff == 2 * PB.duelStake)
        XCTAssertEqual(t.state.racer(a).duelsWon + t.state.racer(b).duelsWon, diff == 0 ? 0 : 1)
    }

    func testStandoffPicksARival() throws {
        var t = Table(players: 3, seed: 5)
        let (a, b) = (t[0], t[1])
        land(&t, a, on: 10)
        XCTAssertEqual(t.state.phase, .duel)
        XCTAssertThrowsError(try t.send(.duel(a), as: a), "not yourself")
        XCTAssertThrowsError(try t.send(.duel(b), as: b), "not your standoff")
        XCTAssertThrowsError(try t.send(.duel(PlayerID("ghost")), as: a))
        try t.send(.duel(b), as: a)
        XCTAssertEqual(t.state.phase, .event)
        XCTAssertTrue(t.title(of: t.view.note, for: a).contains(t.players[1].name))
    }

    func testIdleStandoffPicksTheRichest() {
        var t = Table(players: 3, seed: 5)
        let a = t[0]
        t.state.racers[t[2]]?.crumbs = 40
        land(&t, a, on: 10)
        t.advance(PB.duelTimeout + 0.1)
        XCTAssertTrue(t.title(of: t.view.note, for: a).contains(t.players[2].name))
    }
}
