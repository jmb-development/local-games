import XCTest
import GameCore
import RealtimeKit
@testable import PartyBoard

/// Every minigame's rules and scoring, deterministic (seeded rng, the host tick clock as a fake clock).
final class PartyBoardMinigameTests: XCTestCase {

    func results(_ t: Table) -> [PlayerID: PB.MiniResultLine] {
        Dictionary(uniqueKeysWithValues: t.state.miniResults.map { ($0.player, $0) })
    }

    // MARK: Fair timing

    func testReportedTimesAreClampedToWhatTheHostSaw() throws {
        var t = Table(players: 2)
        t.forceMinigame(.eggTimer)
        t.advance(1.0)
        // Claims 9 s after only 1 s of play: clamped to 1 s (+ slack).
        try t.send(.mark(0, t: 9), as: t[0])
        let stop = try XCTUnwrap(t.game(EggTimer.self)?.stops[t[0]])
        XCTAssertEqual(stop, 1.0 + PB.reportSlack, accuracy: 0.051)
        try t.send(.mark(0, t: -3), as: t[1])
        XCTAssertEqual(t.game(EggTimer.self)?.stops[t[1]], 0)
    }

    func testTapsDuringTheIntroAreRejected() throws {
        var t = Table(players: 2)
        try t.playToMinigame()
        XCTAssertEqual(t.state.phase, .miniIntro)
        XCTAssertThrowsError(try t.send(.mark(0, t: 1), as: t[0]))
        XCTAssertThrowsError(try t.send(.answer(0, t: 1), as: t[0]))
        XCTAssertNoThrow(try t.send(.stick(x: 1, y: 0, seq: 1), as: t[0]), "sticks stream; they're just dropped")
    }

    func testLateTapsAfterTheBuzzerAreIgnored() throws {
        var t = Table(players: 2)
        t.forceMinigame(.whiskRace)
        t.advance(until: { $0.phase == .miniResults }, limit: 12)
        XCTAssertNoThrow(try t.send(.taps(30), as: t[0]))
        XCTAssertNoThrow(try t.send(.mark(0, t: 1), as: t[0]))
        XCTAssertEqual(t.state.miniResults.first { $0.player == t[0] }?.detail, "0 whisks")
    }

    // MARK: Crumb Grab

    func testCrumbGrabCollectsAndGoldIsWorthThree() throws {
        var t = Table(players: 2)
        t.forceMinigame(.crumbGrab)
        guard case var .crumbGrab(g)? = t.state.mini else { return XCTFail() }
        let p = try XCTUnwrap(g.bodies[t[0]]?.p)
        g.crumbs = [CrumbGrab.Crumb(id: 900, p: p, value: 3), CrumbGrab.Crumb(id: 901, p: p + Vec2(2, 0), value: 1)]
        t.state.mini = .crumbGrab(g)
        t.tick()
        XCTAssertEqual(t.game(CrumbGrab.self)?.points[t[0]], 4)
        XCTAssertEqual(t.game(CrumbGrab.self)?.points[t[1]], 0)
        t.advance(until: { $0.phase == .miniResults }, limit: 25)
        XCTAssertEqual(results(t)[t[0]]?.place, 1)
    }

    func testCrumbGrabStickMovesAndOldInputsAreIgnored() throws {
        var t = Table(players: 2)
        t.forceMinigame(.crumbGrab)
        let start = try XCTUnwrap(t.game(CrumbGrab.self)?.bodies[t[0]]?.p)
        try t.send(.stick(x: 1, y: 0, seq: 5), as: t[0])
        try t.send(.stick(x: -1, y: 0, seq: 4), as: t[0])   // late and out of order
        t.advance(1)
        let p = try XCTUnwrap(t.game(CrumbGrab.self)?.bodies[t[0]]?.p)
        XCTAssertGreaterThan(p.x - start.x, 30)
        XCTAssertLessThanOrEqual(p.length, CrumbGrab.plateRadius)
    }

    func testCrumbGrabBumpKnocksACrumbLoose() throws {
        var t = Table(players: 2)
        t.forceMinigame(.crumbGrab)
        guard case var .crumbGrab(g)? = t.state.mini else { return XCTFail() }
        g.crumbs = []
        g.points[t[1]] = 5
        g.bodies[t[0]]?.p = Vec2(-10, 0)
        g.bodies[t[0]]?.v = Vec2(60, 0)
        g.bodies[t[0]]?.stick = Vec2(1, 0)
        g.bodies[t[1]]?.p = Vec2(4, 0)
        g.bodies[t[1]]?.v = .zero
        t.state.mini = .crumbGrab(g)
        t.tick()
        XCTAssertEqual(t.game(CrumbGrab.self)?.points[t[1]], 4, "the rammed player drops one")
        XCTAssertFalse(t.game(CrumbGrab.self)?.crumbs.isEmpty ?? true)
    }

    // MARK: Plate Shove

    func testPlateShoveLastOneStandingWins() throws {
        var t = Table(players: 3)
        t.forceMinigame(.plateShove)
        guard case var .plateShove(g)? = t.state.mini else { return XCTFail() }
        g.bodies[t[0]]?.p = Vec2(PlateShove.startRadius + 1, 0)
        t.state.mini = .plateShove(g)
        t.advance(0.5)
        XCTAssertNotNil(t.game(PlateShove.self)?.fellAt[t[0]])
        XCTAssertEqual(t.state.phase, .miniPlay)
        guard case var .plateShove(g2)? = t.state.mini else { return XCTFail() }
        g2.bodies[t[1]]?.p = Vec2(0, -PlateShove.startRadius - 1)
        t.state.mini = .plateShove(g2)
        t.tick()
        XCTAssertEqual(t.state.phase, .miniResults, "one left standing ends it")
        let r = results(t)
        XCTAssertEqual(r[t[2]]?.place, 1)
        XCTAssertEqual(r[t[1]]?.place, 2, "fell later")
        XCTAssertEqual(r[t[0]]?.place, 3)
    }

    func testPlateShrinksAndDashHasACooldown() throws {
        XCTAssertEqual(PlateShove.radius(at: 0), PlateShove.startRadius)
        XCTAssertEqual(PlateShove.radius(at: 100), PlateShove.endRadius)
        var t = Table(players: 2)
        t.forceMinigame(.plateShove)
        try t.send(.stick(x: 0, y: 1, seq: 1), as: t[0])
        try t.send(.dash, as: t[0])
        let v1 = try XCTUnwrap(t.game(PlateShove.self)?.bodies[t[0]]?.v)
        XCTAssertGreaterThan(v1.length, 100)
        try t.send(.dash, as: t[0])   // still cooling down: no extra burst
        XCTAssertEqual(t.game(PlateShove.self)?.bodies[t[0]]?.v, v1)
    }

    func testPlateShoveSurvivorsShareFirst() {
        var t = Table(players: 2)
        t.forceMinigame(.plateShove)
        t.advance(until: { $0.phase == .miniResults }, limit: 30)
        XCTAssertEqual(t.state.miniResults.map(\.place), [1, 1])
    }

    // MARK: Pea Roll

    func testPeaHitsCostLivesThenOut() throws {
        var t = Table(players: 2)
        t.forceMinigame(.peaDodge)
        func drop() {
            guard case var .peaDodge(g)? = t.state.mini, let p = g.bodies[t[0]]?.p else { return }
            g.peas.append(PeaDodge.Pea(id: 10_000 + g.nextID, p: p, v: .zero))
            g.nextID += 1
            t.state.mini = .peaDodge(g)
        }
        drop()
        t.tick()
        XCTAssertEqual(t.game(PeaDodge.self)?.lives[t[0]], 2)
        drop()
        t.tick()
        XCTAssertEqual(t.game(PeaDodge.self)?.lives[t[0]], 2, "safe for a moment after a hit")
        t.advance(PeaDodge.safeSeconds)
        for _ in 0..<2 {
            drop()
            t.tick()
            t.advance(PeaDodge.safeSeconds + 0.05)
        }
        XCTAssertNotNil(t.game(PeaDodge.self)?.outAt[t[0]])
    }

    func testPeaRollRanksSurvivorsByLives() {
        var t = Table(players: 2)
        t.forceMinigame(.peaDodge)
        guard case var .peaDodge(g)? = t.state.mini else { return XCTFail() }
        g.lives[t[0]] = 1
        g.outAt[t[1]] = 3.5
        g.lives[t[1]] = 0
        t.state.mini = .peaDodge(g)
        let o = g.outcomes()
        XCTAssertGreaterThan(o[t[0]]!.score, o[t[1]]!.score)
    }

    // MARK: Pancake Flip

    func testPancakeFlipScoresTotalError() throws {
        var t = Table(players: 3)
        t.forceMinigame(.pancakeFlip)
        let golden = try XCTUnwrap(t.game(PancakeFlip.self)?.golden)
        t.advance(golden.max()! + 0.5)
        for (pan, g) in golden.enumerated() {
            try t.send(.mark(pan, t: g), as: t[0])                // perfect
            try t.send(.mark(pan, t: g + 0.3), as: t[1])          // 0.3 late each
        }
        XCTAssertThrowsError(try t.send(.mark(0, t: 1), as: t[0]), "already flipped")
        XCTAssertThrowsError(try t.send(.mark(5, t: 1), as: t[2]), "no such pan")
        XCTAssertThrowsError(try t.send(.answer(0, t: 1), as: t[2]))
        try t.send(.mark(0, t: golden[0]), as: t[2])                // flips one, misses two
        t.advance(until: { $0.phase == .miniResults }, limit: 15)
        let r = results(t)
        XCTAssertEqual(r[t[0]]?.place, 1)
        XCTAssertEqual(r[t[1]]?.place, 2)
        XCTAssertEqual(r[t[2]]?.place, 3)
        XCTAssertEqual(PancakeFlip.error([golden[0] + 0.3, golden[1] + 0.3, golden[2] + 0.3], golden: golden), 0.9,
                       accuracy: 1e-9)
        XCTAssertEqual(PancakeFlip.error([nil, nil, nil], golden: golden), 3 * PancakeFlip.missPenalty)
    }

    func testPancakeEndsEarlyWhenEveryoneFlipped() throws {
        var t = Table(players: 2)
        t.forceMinigame(.pancakeFlip)
        t.advance(1)
        for p in t.ids { for pan in 0..<3 { try t.send(.mark(pan, t: 1), as: p) } }
        XCTAssertEqual(t.state.phase, .miniResults)
    }

    // MARK: Egg Timer

    func testEggTimerClosestWins() throws {
        var t = Table(players: 3)
        t.forceMinigame(.eggTimer)
        let target = try XCTUnwrap(t.game(EggTimer.self)?.target)
        t.advance(target + 1)
        try t.send(.mark(0, t: target + 0.4), as: t[0])
        try t.send(.mark(0, t: target - 0.1), as: t[1])
        XCTAssertThrowsError(try t.send(.mark(0, t: target), as: t[1]), "one stop")
        XCTAssertThrowsError(try t.send(.mark(1, t: target), as: t[2]))
        t.advance(until: { $0.phase == .miniResults }, limit: 10)
        let r = results(t)
        XCTAssertEqual(r[t[1]]?.place, 1)
        XCTAssertEqual(r[t[0]]?.place, 2)
        XCTAssertEqual(r[t[2]]?.place, 3)
        XCTAssertEqual(r[t[2]]?.detail, "Didn't stop it")
        XCTAssertTrue((5.0...9.0).contains(target))
    }

    // MARK: Ice Cube Curl

    func testIceCubePowerBar() {
        XCTAssertEqual(IceCubeCurl.power(at: 0), 0)
        XCTAssertEqual(IceCubeCurl.power(at: IceCubeCurl.period / 2), 1, accuracy: 1e-9)
        XCTAssertEqual(IceCubeCurl.power(at: IceCubeCurl.period / 4), 0.5, accuracy: 1e-9)
        XCTAssertEqual(IceCubeCurl.power(at: IceCubeCurl.period), 0, accuracy: 1e-9)
        XCTAssertEqual(IceCubeCurl.miss(at: IceCubeCurl.period / 4, target: 0.5), 0, accuracy: 1e-9)
    }

    func testIceCubeBestOfTwo() throws {
        var t = Table(players: 2)
        t.forceMinigame(.iceCubeCurl)
        let target = try XCTUnwrap(t.game(IceCubeCurl.self)?.target)
        t.advance(6)
        let perfect = PartyBoardBot.nextTime(atPower: target, after: 2)
        XCTAssertEqual(IceCubeCurl.power(at: perfect), target, accuracy: 1e-9)
        XCTAssertThrowsError(try t.send(.mark(1, t: 1), as: t[0]), "in order")
        try t.send(.mark(0, t: 1.0), as: t[0])
        XCTAssertThrowsError(try t.send(.mark(1, t: 0.5), as: t[0]), "not before the first")
        try t.send(.mark(1, t: perfect), as: t[0])
        XCTAssertThrowsError(try t.send(.mark(2, t: 5), as: t[0]))
        try t.send(.mark(0, t: perfect + 0.1), as: t[1])
        XCTAssertEqual(t.game(IceCubeCurl.self)?.best(t[0]) ?? 99, 0, accuracy: 0.6)
        t.advance(until: { $0.phase == .miniResults }, limit: 10)
        XCTAssertEqual(results(t)[t[0]]?.place, 1)
        guard case let .iceCubeCurl(v)? = t.view.mini?.view else { return XCTFail() }
        XCTAssertEqual(v.slides.count, 3)
    }

    // MARK: Sprinkle Count

    func testSprinkleCountRightAndFastWins() throws {
        var t = Table(players: 3)
        t.forceMinigame(.sprinkleCount)
        let g = try XCTUnwrap(t.game(SprinkleCount.self))
        XCTAssertEqual(g.options.count, 4)
        XCTAssertEqual(Set(g.options).count, 4)
        XCTAssertEqual(g.options[g.correctIndex], g.counts[g.asked])
        XCTAssertThrowsError(try t.send(.answer(g.correctIndex, t: 0.2), as: t[0]), "still counting")
        t.advance(SprinkleCount.showFor + 3)
        let wrong = (g.correctIndex + 1) % 4
        try t.send(.answer(g.correctIndex, t: SprinkleCount.showFor + 2.0), as: t[0])
        try t.send(.answer(g.correctIndex, t: SprinkleCount.showFor + 1.0), as: t[1])
        XCTAssertThrowsError(try t.send(.answer(wrong, t: 5), as: t[1]), "one answer")
        XCTAssertThrowsError(try t.send(.answer(9, t: 5), as: t[2]))
        try t.send(.answer(wrong, t: SprinkleCount.showFor + 0.5), as: t[2])
        XCTAssertEqual(t.state.phase, .miniResults, "everyone answered")
        let r = results(t)
        XCTAssertEqual(r[t[1]]?.place, 1)
        XCTAssertEqual(r[t[0]]?.place, 2)
        XCTAssertEqual(r[t[2]]?.place, 3)
    }

    func testSprinkleLayoutIsDeterministicAndComplete() {
        let counts = [5, 9, 3, 11]
        let a = SprinkleCount.layout(seed: 77, counts: counts)
        XCTAssertEqual(a, SprinkleCount.layout(seed: 77, counts: counts))
        XCTAssertEqual(a.count, counts.reduce(0, +))
        for (c, n) in counts.enumerated() { XCTAssertEqual(a.filter { $0.color == c }.count, n) }
        XCTAssertTrue(a.allSatisfy { hypot($0.x, $0.y) <= 0.9 })
    }

    func testSprinkleViewCarriesTheHostsLayout() throws {
        var t = Table(players: 2)
        t.forceMinigame(.sprinkleCount)
        let g = try XCTUnwrap(t.game(SprinkleCount.self))
        guard case let .sprinkleCount(sent) = g.view(elapsed: 0, final: false) else { return XCTFail("wrong view") }
        // Round trip through the wire: the phone draws exactly the host's sprinkles, whatever its own seed layout.
        var got = try GameCoding.decode(SprinkleCount.View.self, from: GameCoding.encode(sent))
        XCTAssertEqual(got.drawnSprinkles, g.sprinkles)
        got.seed &+= 1
        XCTAssertEqual(got.drawnSprinkles, g.sprinkles, "the seed is only a fallback")
        XCTAssertEqual(g.sprinkles.count, g.counts.reduce(0, +))
        // A host that only sends the seed still works.
        got.sprinkles = nil
        XCTAssertEqual(got.drawnSprinkles.count, g.counts.reduce(0, +))
        XCTAssertLessThan(try GameCoding.encode(sent).count, 1000, "a full cupcake stays small")
    }

    func testShoppingListViewCarriesTheHostsLabels() throws {
        var t = Table(players: 2)
        t.forceMinigame(.shoppingList)
        let g = try XCTUnwrap(t.game(ShoppingList.self))
        guard case let .shoppingList(sent) = g.view(elapsed: 0, final: false) else { return XCTFail("wrong view") }
        var got = try GameCoding.decode(ShoppingList.View.self, from: GameCoding.encode(sent))
        for item in g.grid { XCTAssertEqual(got.label(item).name, ShoppingList.items[item].name) }
        // A phone whose own table differs still shows what the host meant.
        got.labels = got.labels?.map { ShoppingList.Label(name: "Host " + $0.name, symbol: $0.symbol) }
        for item in g.list { XCTAssertTrue(got.label(item).name.hasPrefix("Host ")) }
        // Without labels (older host) it falls back to this build's table, and never crashes on a strange id.
        got.labels = nil
        XCTAssertEqual(got.label(g.list[0]).name, ShoppingList.items[g.list[0]].name)
        XCTAssertEqual(got.label(999).name, "Item")
    }

    // MARK: Shopping List

    func testShoppingListScoring() throws {
        var t = Table(players: 3)
        t.forceMinigame(.shoppingList)
        let g = try XCTUnwrap(t.game(ShoppingList.self))
        XCTAssertEqual(Set(g.list).isSubset(of: Set(g.grid)), true)
        let right = g.grid.indices.filter { g.list.contains(g.grid[$0]) }
        let wrong = g.grid.indices.filter { !g.list.contains(g.grid[$0]) }
        XCTAssertEqual(right.count, ShoppingList.listSize)
        XCTAssertThrowsError(try t.send(.answer(right[0], t: 1), as: t[0]), "memorize first")
        t.advance(ShoppingList.showFor + 5)
        for (i, cell) in right.enumerated() { try t.send(.answer(cell, t: ShoppingList.showFor + Double(i + 1)), as: t[0]) }
        XCTAssertThrowsError(try t.send(.answer(wrong[0], t: 9), as: t[0]), "done")
        try t.send(.answer(right[0], t: 5), as: t[1])
        XCTAssertThrowsError(try t.send(.answer(right[0], t: 5), as: t[1]), "picked already")
        try t.send(.answer(wrong[0], t: 5), as: t[2])
        try t.send(.answer(wrong[1], t: 6), as: t[2])
        XCTAssertTrue(t.privateView(t[2]).mini?.done ?? false, "two wrong and you're done")
        XCTAssertEqual(t.privateView(t[1]).mini?.picks, [right[0]])
        t.advance(until: { $0.phase == .miniResults }, limit: 15)
        let r = results(t)
        XCTAssertEqual(r[t[0]]?.place, 1)
        XCTAssertEqual(r[t[1]]?.place, 2)
        XCTAssertEqual(r[t[2]]?.place, 3)
    }

    // MARK: Whisk Race

    func testWhiskRaceCapsImpossibleCounts() throws {
        var t = Table(players: 2)
        t.forceMinigame(.whiskRace)
        t.advance(1)
        try t.send(.taps(200), as: t[0])
        let capped = try XCTUnwrap(t.game(WhiskRace.self)?.taps[t[0]])
        XCTAssertLessThanOrEqual(capped, Int(WhiskRace.maxRate * 1.6))
        try t.send(.taps(5), as: t[0])
        XCTAssertEqual(t.game(WhiskRace.self)?.taps[t[0]], capped, "counts never go down")
        XCTAssertThrowsError(try t.send(.taps(-1), as: t[1]))
        XCTAssertThrowsError(try t.send(.taps(10_000), as: t[1]))
    }

    // MARK: Bubble Trouble

    func testBubbleBiggestUnpoppedWins() throws {
        var t = Table(players: 3)
        t.forceMinigame(.bubbleGum)
        let g = try XCTUnwrap(t.game(BubbleGum.self))
        XCTAssertGreaterThanOrEqual(g.popAt - g.wobbleAt, BubbleGum.popGap.lowerBound - 0.01)
        XCTAssertLessThanOrEqual(g.popAt - g.wobbleAt, BubbleGum.popGap.upperBound + 0.01)
        guard case let .bubbleGum(live)? = t.view.mini?.view else { return XCTFail() }
        XCTAssertNil(live.popAt, "the pop is secret during play")
        t.advance(g.popAt + 1)
        try t.send(.mark(0, t: g.popAt - 0.2), as: t[0])
        try t.send(.mark(0, t: g.wobbleAt - 1), as: t[1])
        try t.send(.mark(0, t: g.popAt + 0.1), as: t[2])
        XCTAssertEqual(t.state.phase, .miniResults)
        let r = results(t)
        XCTAssertEqual(r[t[0]]?.place, 1)
        XCTAssertEqual(r[t[1]]?.place, 2)
        XCTAssertEqual(r[t[2]]?.place, 3)
        XCTAssertTrue(r[t[2]]?.detail.contains("Popped") ?? false)
        guard case let .bubbleGum(final)? = t.view.mini?.view else { return XCTFail() }
        XCTAssertEqual(final.popAt, g.popAt)
        XCTAssertEqual(final.bubbles.first { $0.player == t[2] }?.popped, true)
    }

    func testBubbleSlipOfTheFingerDoesNotEndYourTurn() throws {
        var t = Table(players: 2)
        t.forceMinigame(.bubbleGum)
        let g = try XCTUnwrap(t.game(BubbleGum.self))
        XCTAssertLessThan(BubbleGum.minHold, g.wobbleAt, "never blocks a real bubble")
        t.advance(0.5)
        XCTAssertThrowsError(try t.send(.mark(0, t: 0), as: t[0]), "a 0 s hold is a slip")
        XCTAssertThrowsError(try t.send(.mark(0, t: BubbleGum.minHold - 0.05), as: t[0]))
        XCTAssertNil(t.game(BubbleGum.self)?.holds[t[0]], "nothing banked")
        XCTAssertEqual(t.privateView(t[0]).mini?.done, false, "still my turn: press again")
        t.advance(2)
        try t.send(.mark(0, t: 1.2), as: t[0])
        XCTAssertEqual(t.game(BubbleGum.self)?.holds[t[0]], 1.2)
        XCTAssertThrowsError(try t.send(.mark(0, t: 1.5), as: t[0]), "one bubble")
    }

    func testBubblePressDuringTheIntroIsRefusedNotBanked() throws {
        var t = Table(players: 2)
        try t.playToMinigame()
        t.state.mini = MiniState(kind: .bubbleGum, players: t.state.active, rng: &t.state.rng)
        XCTAssertEqual(t.state.phase, .miniIntro)
        XCTAssertThrowsError(try t.send(.mark(0, t: 1), as: t[0]), "wait for GO")
        t.advance(until: { $0.phase == .miniPlay }, limit: 10)
        XCTAssertNil(t.game(BubbleGum.self)?.holds[t[0]], "the early press didn't use up the bubble")
        t.advance(1)
        try t.send(.mark(0, t: 0.8), as: t[0])
        XCTAssertEqual(t.game(BubbleGum.self)?.holds[t[0]], 0.8)
    }

    // MARK: All games

    func testEveryMinigameFinishesOnItsClockWithIdlePlayers() {
        for kind in MinigameKind.allCases {
            var t = Table(players: 4, seed: 6)
            t.forceMinigame(kind)
            let ok = t.advance(until: { $0.phase == .miniResults }, limit: 40)
            XCTAssertTrue(ok, "\(kind) never ended")
            XCTAssertEqual(t.state.miniResults.count, 4, "\(kind)")
        }
    }

    func testIntroCardsHaveText() {
        for kind in MinigameKind.allCases {
            XCTAssertFalse(kind.title.isEmpty)
            XCTAssertGreaterThan(kind.howTo.count, 20)
            XCTAssertFalse(kind.symbol.isEmpty)
        }
        XCTAssertGreaterThanOrEqual(MinigameKind.allCases.count, 8)
        XCTAssertEqual(Set(MinigameKind.allCases.map(\.style)).count, 5, "action, timing, thinking, mashing, dexterity")
    }
}
