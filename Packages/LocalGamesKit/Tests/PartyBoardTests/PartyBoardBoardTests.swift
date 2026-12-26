import XCTest
import GameCore
@testable import PartyBoard

/// Turns, walking, choices, spaces, items, the thief, the map's trick and the rush.
final class PartyBoardBoardTests: XCTestCase {

    // MARK: Turns and walking

    func testSeatOrderThenMinigameForEveryone() throws {
        var t = Table(players: 3, seed: 4)
        try t.playToMinigame()
        XCTAssertEqual(t.state.movedThisRound, t.ids)
        XCTAssertNil(t.state.turn)
        let panel = try XCTUnwrap(t.view.mini)
        XCTAssertNotNil(t.view.mini?.view, "everyone stands in their places behind the card")
        XCTAssertTrue(t.advance(until: { $0.phase == .miniResults }, limit: 60))
        XCTAssertEqual(t.view.mini?.results.count, 3)
        XCTAssertTrue(t.advance(until: { $0.phase == .roll }, limit: 10))
        XCTAssertEqual(t.state.round, 2)
        XCTAssertEqual(t.state.turn, t[0])
    }

    func testTheOrderIsDrawnButALessonStartsWithThePerson() {
        let players = [PlayerInfo].sample(4)
        let orders = Set((1...12 as ClosedRange<UInt64>).map { PB.initialState(players: players, seed: $0).active })
        XCTAssertGreaterThan(orders.count, 3)
        for seed in 1...12 as ClosedRange<UInt64> {
            let s = PB.initialState(players: players, seed: seed, settings: GameSetting.withLesson([:]))
            XCTAssertEqual(s.active, players.map(\.id))
        }
    }

    func testTheHostPicksTheLength() {
        let players = [PlayerInfo].sample(2)
        XCTAssertEqual(PB.initialState(players: players, seed: 1).totalRounds, 10)
        XCTAssertEqual(PB.initialState(players: players, seed: 1, settings: ["length": "short"]).totalRounds, 6)
        XCTAssertEqual((1...10).filter { PB.isRush(round: $0, of: 10) }, [8, 9, 10])
        XCTAssertEqual((1...6).filter { PB.isRush(round: $0, of: 6) }, [5, 6])
    }

    func testAMoveStopsAtAForkAndGoesOnTheWayPicked() throws {
        var t = Table(players: 2)
        t.state.spoons = [0]
        t.state.racers[t[0]]?.crumbs = 0
        t.move(t[0], from: 8, steps: 4)
        t.settle()
        XCTAssertEqual(t.state.phase, .ask)
        XCTAssertEqual(t.state.ask?.kind, .fork)
        XCTAssertEqual(t.view.stepsLeft, 3)
        XCTAssertThrowsError(try t.pick(nil, as: t[0]), "a fork has to be answered")
        XCTAssertThrowsError(try t.pick(0, as: t[1]))
        let bridge = try XCTUnwrap(t.state.ask?.options.firstIndex { t.state.map[$0.to!].isRisky })
        try t.pick(bridge, as: t[0])
        XCTAssertEqual(t.state.path, [9, 23, 24, 25])
        XCTAssertEqual(t.state.racer(t[0]).space, 25)
    }

    func testAStaleOrDoubledPickIsIgnored() throws {
        var t = Table(players: 2)
        t.move(t[0], from: 9, steps: 3)
        let seq = try XCTUnwrap(t.state.ask).seq
        try t.send(.pick(0, ask: seq), as: t[0])
        let before = t.state.pathSeq
        XCTAssertNoThrow(try t.send(.pick(0, ask: seq), as: t[0]))
        XCTAssertEqual(t.state.pathSeq, before)
    }

    func testPassingTheStartPaysOnTheWay() {
        var t = Table(players: 2)
        t.move(t[0], from: 22, steps: 3)
        t.settle()
        XCTAssertEqual(t.state.racer(t[0]).crumbs, PB.startingCrumbs + PB.startBonus, "paid as the piece gets there")
        t.advance(until: { $0.phase == .event })
        XCTAssertEqual(t.state.racer(t[0]).space, 2)
    }

    func testTheToasterThrowsAndTheTowelSlides() {
        let map = BoardMap.counter
        XCTAssertEqual(map.seconds(along: [11, 30]), BoardMap.seconds(.launch))
        XCTAssertEqual(map.seconds(along: [10, 11]), BoardMap.seconds(.hop))
    }

    // MARK: Golden spoons

    func testBuyingASpoonMovesItAndTheWalkGoesOn() throws {
        var t = Table(players: 2)
        let stop = t.state.map.spoonStops[1].space
        t.state.spoons = [1]
        t.state.racers[t[0]]?.crumbs = 25
        t.move(t[0], from: stop - 1, steps: 3)
        t.settle()
        XCTAssertEqual(t.state.ask?.kind, .spoon)
        XCTAssertEqual(t.state.stepsLeft, 2)
        try t.pick(0, as: t[0])
        XCTAssertEqual(t.state.racer(t[0]).spoons, 1)
        XCTAssertEqual(t.state.racer(t[0]).crumbs, 5)
        XCTAssertNotEqual(t.state.spoons, [1])
        XCTAssertEqual(t.view.note?.moment, .spoon)
        XCTAssertEqual(t.view.note?.space, stop)
        t.advance(until: { $0.phase == .moving })
        XCTAssertEqual(t.state.racer(t[0]).space, stop + 2)
    }

    func testASpoonOutOfReachDoesntAsk() {
        var t = Table(players: 2)
        let stop = t.state.map.spoonStops[1].space
        t.state.spoons = [1]
        t.state.racers[t[0]]?.crumbs = PB.spoonPrice - 1
        t.state.racers[t[0]]?.space = stop
        XCTAssertEqual(StageInput(t.view).crumbsShort(t[0], on: t.state.map), 1)
        XCTAssertNil(StageInput(t.view).crumbsShort(t[1], on: t.state.map))
        t.move(t[0], from: stop - 1, steps: 2)
        t.advance(until: { $0.phase == .ask || $0.phase == .event })
        XCTAssertEqual(t.state.phase, .event)
        XCTAssertEqual(t.state.racer(t[0]).space, stop + 1)
    }

    func testAnIdlePlayerStillBuysTheSpoon() {
        var t = Table(players: 2)
        t.state.spoons = [1]
        t.state.racers[t[0]]?.crumbs = 20
        let stop = t.state.map.spoonStops[1].space
        t.move(t[0], from: stop - 1, steps: 1)
        t.advance(until: { $0.phase == .event }, limit: 30)
        XCTAssertEqual(t.state.racer(t[0]).spoons, 1)
    }

    // MARK: Spaces

    func testCookiesAndSpillsCountDoubleInTheRush() {
        var t = Table(players: 2)
        t.land(t[0], on: t.space(.crumbs))
        XCTAssertEqual(t.state.racer(t[0]).crumbs, 13)
        XCTAssertEqual(t.state.racer(t[0]).side, .blue)
        t.land(t[0], on: t.space(.spill))
        XCTAssertEqual(t.state.racer(t[0]).crumbs, 10)
        XCTAssertEqual(t.state.racer(t[0]).side, .red)
        t.state.round = t.state.totalRounds
        t.land(t[0], on: t.space(.crumbs))
        XCTAssertEqual(t.state.racer(t[0]).crumbs, 16)
        t.state.racers[t[0]]?.crumbs = 2
        t.land(t[0], on: t.space(.spill))
        XCTAssertEqual(t.state.racer(t[0]).crumbs, 0, "never below nothing")
    }

    func testALunchBagHoldsAnItemOrCrumbsForFullHands() {
        var t = Table(players: 2)
        t.land(t[0], on: t.space(.bag))
        XCTAssertEqual(t.state.racer(t[0]).items.count, 1)
        XCTAssertEqual(t.view.note?.item, t.state.racer(t[0]).items[0])
        t.state.racers[t[0]]?.items = [.trap, .trap, .trap]
        t.land(t[0], on: t.space(.bag))
        XCTAssertEqual(t.state.racer(t[0]).items.count, 3)
        XCTAssertEqual(t.state.racer(t[0]).crumbs, PB.startingCrumbs + PB.fullHandsCrumbs)
    }

    func testWhoeverIsBehindFindsBetterItems() {
        var t = Table(players: 4)
        t.state.racers[t[0]]?.spoons = 2
        let first = Set((0..<40).map { _ in PB.drawItem(for: t[0], &t.state) })
        let last = Set((0..<40).map { _ in PB.drawItem(for: t[3], &t.state) })
        XCTAssertFalse(first.contains(.cup) || first.contains(.swap))
        XCTAssertTrue(last.isSuperset(of: [.cup, .swap]))
    }

    /// Two of three face up; the third has nothing to do with it.
    private func duel() throws -> Table {
        var t = Table(players: 3)
        t.state.racers[t[1]]?.crumbs = 4
        t.land(t[0], on: t.space(.duel))
        XCTAssertEqual(t.state.ask?.options.map(\.player), [t[1], t[2]])
        try t.pick(0, as: t[0])
        XCTAssertEqual(t.state.phase, .duel)
        XCTAssertEqual(t.view.duel, .init(challenger: t[0], rival: t[1], isLive: false, done: []))
        XCTAssertEqual(StageShotKind.now(StageInput(t.view)), .pair(t[0], t[1]))
        return t
    }

    func testTheFasterTapWinsADuel() throws {
        for (mine, theirs, won) in [(300, 420, true), (510, 330, false)] {
            var t = try duel()
            XCTAssertTrue(t.advance(until: { $0.clock >= ($0.duel?.goAt ?? .infinity) }, limit: PB.duelWait.upperBound + 0.1))
            XCTAssertEqual(t.view.duel?.isLive, true)
            t.advance(0.6)
            try t.send(.draw(mine), as: t[0])
            XCTAssertEqual(t.state.phase, .duel, "the other's may be on its way")
            try t.send(.draw(100), as: t[2])
            try t.send(.draw(theirs), as: t[1])
            XCTAssertEqual(t.state.phase, .event)
            XCTAssertEqual(t.state.racer(t[0]).crumbs, won ? 14 : 0)
            XCTAssertEqual(t.state.racer(t[1]).crumbs, won ? 0 : 14)
            XCTAssertEqual(t.state.racer(t[won ? 0 : 1]).duelsWon, 1)
            XCTAssertNil(t.view.duel)
        }
    }

    func testATapTooSoonLosesAndNobodyIsFasterThanAPersonCanBe() throws {
        var t = try duel()
        // The finger that picked the rival may still be there.
        try t.send(.draw(nil), as: t[0])
        try t.send(.draw(nil), as: t[1])
        XCTAssertEqual(t.state.phase, .duel)
        XCTAssertEqual(t.state.duel?.times, [:])
        t.advance(PB.duelSettle + 0.05)
        try t.send(.draw(nil), as: t[0])
        XCTAssertEqual(t.state.note?.title, "{A} tapped too soon")
        XCTAssertEqual(t.state.racer(t[0]).crumbs, 0)
        t = try duel()
        t.advance(PB.duelSettle + 0.05)
        try t.send(.draw(250), as: t[1])
        XCTAssertEqual(t.state.note?.title, "{B} tapped too soon", "no word yet, whatever the phone says")
        t = try duel()
        t.advance(until: { $0.clock >= ($0.duel?.goAt ?? .infinity) }, limit: 5)
        t.advance(0.5)
        try t.send(.draw(20), as: t[1])
        XCTAssertEqual(t.state.note?.title, "{B} tapped too soon", "nobody is that quick")
    }

    func testADuelEndsWhoeverTaps() throws {
        var t = try duel()
        XCTAssertTrue(t.advance(until: { $0.phase == .event }, limit: PB.duelWait.upperBound + PB.duelWindow + 0.2))
        XCTAssertEqual(t.state.note?.title, "Nobody tapped")
        XCTAssertEqual(t.ids.map { t.state.racer($0).crumbs }, [10, 4, 10])
        t = try duel()
        t.advance(until: { $0.clock >= ($0.duel?.goAt ?? .infinity) }, limit: 5)
        t.advance(0.4)
        try t.send(.draw(350), as: t[1])
        XCTAssertTrue(t.advance(until: { $0.phase == .event }, limit: PB.duelGrace + 0.1))
        XCTAssertEqual(t.state.racer(t[1]).crumbs, 14)
        // Either of them leaving ends it.
        for k in 0...1 {
            t = try duel()
            t.leave(t[k])
            XCTAssertNil(t.state.duel)
            XCTAssertEqual(t.state.phase, .roll)
        }
        t = try duel()
        t.leave(t[2])
        XCTAssertEqual(t.state.phase, .duel)
    }

    func testEveryFortuneKeepsTheBooksStraight() {
        for fortune in PB.Fortune.allCases {
            var t = Table(players: 3)
            t.state.racers[t[1]]?.crumbs = 30
            t.state.racers[t[2]]?.crumbs = 0
            PB.apply(fortune, to: t[0], &t.state)
            XCTAssertTrue(t.ids.allSatisfy { t.state.racer($0).crumbs >= 0 })
            XCTAssertEqual(t.view.note?.moment, .fortune)
            switch fortune {
            case .leaderPays:
                XCTAssertEqual(t.state.racer(t[1]).crumbs, 22)
                XCTAssertEqual(t.state.racer(t[2]).crumbs, 8)
            case .butter:
                XCTAssertEqual(t.ids.map { t.state.racer($0).buttered }, [false, true, true])
            case .jackpot, .crumble, .item: break
            }
        }
    }

    // MARK: Items

    func testDoubleDiceRollTwo() throws {
        var t = Table(players: 2)
        t.state.racers[t[0]]?.items = [.doubleDice, .cup]
        try t.send(.use(.doubleDice, on: nil, number: nil), as: t[0])
        XCTAssertEqual(t.state.phase, .roll)
        XCTAssertEqual(t.view.diceCount, 2)
        XCTAssertThrowsError(try t.send(.use(.cup, on: nil, number: 4), as: t[0]), "one item a turn")
        try t.send(.roll, as: t[0])
        XCTAssertEqual(t.view.dice.count, 2)
        XCTAssertEqual(t.view.stepsLeft, t.view.dice.reduce(0, +))
        XCTAssertEqual(t.view.seat(t[0])?.items, [.cup])
    }

    func testTheMeasuringCupMovesExactly() throws {
        var t = Table(players: 2)
        t.state.racers[t[0]]?.items = [.cup]
        t.state.racers[t[0]]?.buttered = true
        XCTAssertThrowsError(try t.send(.use(.cup, on: nil, number: 9), as: t[0]))
        XCTAssertThrowsError(try t.send(.use(.cup, on: nil, number: nil), as: t[0]))
        try t.send(.use(.cup, on: nil, number: 5), as: t[0])
        XCTAssertEqual(t.state.phase, .rolling)
        t.advance(until: { $0.phase == .event })
        XCTAssertEqual(t.state.racer(t[0]).space, 5)
        XCTAssertFalse(t.state.racer(t[0]).buttered)
    }

    func testAJamTrapPaysWhoeverLaidIt() throws {
        var t = Table(players: 2)
        t.state.racers[t[0]]?.items = [.trap]
        XCTAssertThrowsError(try t.send(.use(.trap, on: nil, number: nil), as: t[0]), "not on the start")
        let spot = t.space(.crumbs)
        t.state.racers[t[0]]?.space = spot
        try t.send(.use(.trap, on: nil, number: nil), as: t[0])
        XCTAssertEqual(t.view.traps, [PB.Trap(space: spot, owner: t[0])])
        t.move(t[0], from: spot - 1, steps: 1)
        t.settle()
        XCTAssertEqual(t.state.traps.count, 1, "not for its owner")
        t.move(t[1], from: spot - 1, steps: 2)
        t.settle()
        XCTAssertEqual(t.view.note?.moment, .trap, "walking over it is enough")
        XCTAssertEqual(t.state.racer(t[1]).crumbs, 4)
        XCTAssertEqual(t.state.racer(t[0]).crumbs, 10 + 3 + 6)
        XCTAssertTrue(t.state.traps.isEmpty)
        t.advance(until: { $0.phase == .moving })
        XCTAssertEqual(t.state.racer(t[1]).space, spot + 1, "then the walk goes on")
    }

    func testSwapTradesPlaces() throws {
        var t = Table(players: 3)
        t.state.racers[t[0]]?.items = [.swap]
        t.state.racers[t[2]]?.space = 14
        XCTAssertThrowsError(try t.send(.use(.swap, on: t[0], number: nil), as: t[0]))
        try t.send(.use(.swap, on: t[2], number: nil), as: t[0])
        XCTAssertEqual(t.state.racer(t[0]).space, 14)
        XCTAssertEqual(t.state.racer(t[2]).space, 0)
        t.advance(until: { $0.phase == .roll })
        XCTAssertEqual(t.state.turn, t[0], "then they roll")
        XCTAssertTrue(t.view.usedItem)
    }

    func testButterfingersWorkOnAnyonesTurn() throws {
        var t = Table(players: 3)
        t.state.racers[t[1]]?.items = [.butter, .butter]
        try t.send(.use(.butter, on: t[0], number: nil), as: t[1])
        XCTAssertEqual(t.state.phase, .roll, "the turn carries on")
        XCTAssertEqual(t.view.seat(t[0])?.buttered, true)
        XCTAssertThrowsError(try t.send(.use(.butter, on: t[0], number: nil), as: t[1]))
        try t.send(.roll, as: t[0])
        XCTAssertLessThanOrEqual(t.view.stepsLeft, PB.butterSides)
        XCTAssertEqual(t.view.seat(t[0])?.buttered, false)
        t.forceMinigame(.peaDodge)
        XCTAssertThrowsError(try t.send(.use(.butter, on: t[2], number: nil), as: t[1]))
    }

    func testTheOvenMittBlocksTrapsAndTheThief() throws {
        var t = Table(players: 2)
        t.state.racers[t[1]]?.items = [.mitt]
        XCTAssertThrowsError(try t.send(.use(.mitt, on: nil, number: nil), as: t[1]))
        t.state.traps = [PB.Trap(space: 1, owner: t[0])]
        t.move(t[1], from: 0, steps: 2)
        t.settle()
        XCTAssertEqual(t.view.note?.moment, .blocked)
        XCTAssertEqual(t.state.racer(t[1]).crumbs, 10)
        XCTAssertEqual(t.state.racer(t[1]).items, [])

        t.state.racers[t[1]]?.items = [.mitt]
        t.state.racers[t[1]]?.spoons = 1
        t.state.racers[t[0]]?.crumbs = 40
        t.state.turn = t[0]
        _ = PB.stealSpoon(&t.state, t[0], from: t[1])
        XCTAssertEqual(t.state.racer(t[1]).spoons, 1)
        XCTAssertEqual(t.state.racer(t[1]).items, [])
        XCTAssertEqual(t.state.racer(t[0]).crumbs, 10, "the Mouse keeps the fee")
    }

    func testThePantrySellsWhatYouCanAfford() throws {
        var t = Table(players: 2)
        let shop = t.state.map.shops[0].space
        t.state.racers[t[0]]?.crumbs = 4
        t.move(t[0], from: shop - 1, steps: 1)
        t.settle()
        let ask = try XCTUnwrap(t.state.ask)
        XCTAssertEqual(ask.kind, .shop)
        XCTAssertTrue(ask.options.allSatisfy { $0.price! <= 4 })
        try t.pick(0, as: t[0])
        XCTAssertEqual(t.state.racer(t[0]).items.first, ask.options[0].item)
        XCTAssertEqual(t.view.note?.moment, .fortune, "then the space it stands by")

        t.state.racers[t[1]]?.items = [.mitt, .mitt, .mitt]
        t.move(t[1], from: shop - 1, steps: 1)
        t.settle()
        XCTAssertNotEqual(t.state.phase, .ask, "full hands walk past")
    }

    // MARK: The thief

    func testTheMouseStealsCrumbsOrASpoon() throws {
        var t = Table(players: 3)
        let den = t.state.map.thieves[0].space
        t.state.racers[t[0]]?.crumbs = 40
        t.state.racers[t[1]]?.crumbs = 20
        t.state.racers[t[1]]?.spoons = 1
        t.state.racers[t[2]]?.crumbs = 0
        t.move(t[0], from: den - 1, steps: 1)
        t.settle()
        let ask = try XCTUnwrap(t.state.ask)
        XCTAssertEqual(ask.kind, .thief)
        XCTAssertEqual(ask.options, [.init(player: t[1], spoon: true, price: 30), .init(player: t[1], price: 5)])
        var other = t
        try t.pick(0, as: t[0])
        XCTAssertEqual(t.state.racer(t[0]).spoons, 1)
        XCTAssertEqual(t.state.racer(t[1]).spoons, 0)
        XCTAssertEqual(t.state.racer(t[0]).crumbs, 10)
        try other.pick(1, as: t[0])
        let taken = 20 - other.state.racer(t[1]).crumbs
        XCTAssertTrue(PB.theftTake.contains(taken))
        XCTAssertEqual(other.state.racer(t[0]).crumbs, 35 + taken)
    }

    // MARK: The flood

    func testTheSinkFloodsOneTurnAfterTheTap() throws {
        var t = Table(players: 3)
        let bridge = t.space(.crumbs, risky: true)
        t.state.racers[t[1]]?.space = bridge
        t.state.racers[t[2]]?.space = 30   // the shelf is dry
        t.state.traps = [PB.Trap(space: bridge, owner: t[2]), PB.Trap(space: 3, owner: t[2])]
        t.land(t[0], on: t.space(.trick))
        XCTAssertEqual(t.view.note?.moment, .trickSet)
        XCTAssertTrue(t.view.trickSet)
        let second = t[1]
        t.advance(until: { $0.phase == .roll && $0.turn == second })
        XCTAssertEqual(t.state.racer(t[1]).space, bridge, "they get a turn to get off")
        // They only get as far as the far end of the bridge.
        t.state.racers[t[1]]?.space = bridge - 1
        t.move(t[1], from: bridge - 1, steps: 1)
        t.advance(until: { $0.note?.moment == .trick }, limit: 30)
        XCTAssertEqual(t.view.note?.swept, [t[1]])
        XCTAssertEqual(t.state.racer(t[1]).space, 9)
        XCTAssertEqual(t.state.racer(t[2]).space, 30)
        XCTAssertEqual(t.state.traps.map(\.space), [3])
        XCTAssertFalse(t.view.trickSet)
        t.advance(until: { $0.phase == .roll })
        XCTAssertEqual(t.state.turn, t[2])
    }

    // MARK: The rush and the end

    func testTheRushPutsOutASecondSpoonAndHelpsWhoeverIsLast() throws {
        var t = Table(players: 3)
        t.state.round = 7
        t.state.racers[t[2]]?.crumbs = 1
        t.effects += PB.nextRound(&t.state)
        XCTAssertEqual(t.state.phase, .rush)
        XCTAssertEqual(Set(t.view.spoons).count, 2)
        XCTAssertEqual(t.state.racer(t[2]).crumbs, 11)
        XCTAssertEqual(t.state.racer(t[2]).items, [.cup])
        t.advance(until: { $0.phase == .roll })
        XCTAssertEqual(t.state.round, 8)
        t.effects += PB.nextRound(&t.state)
        XCTAssertEqual(t.state.phase, .roll, "announced once")
    }

    func testTheMatchEndsAfterTheLastRound() {
        var t = Table(players: 2)
        t.state.round = t.state.totalRounds
        t.effects += PB.nextRound(&t.state)
        // The cake for everyone, then the winner.
        XCTAssertEqual(t.state.phase, .miniIntro)
        XCTAssertEqual(t.state.mini?.kind, .cakeClimb)
        XCTAssertNil(t.state.teams)
        XCTAssertTrue(t.advance(until: { $0.phase == .finale }, limit: 90))
        XCTAssertNil(t.result)
        t.advance(PB.finaleSeconds + 0.1)
        XCTAssertNotNil(t.result)
    }

    // MARK: Teams

    func testLandingColoursMakeTheTeams() {
        var t = Table(players: 4)
        func sides(_ s: [PB.Side]) { for (id, side) in zip(t.players.map(\.id), s) { t.state.racers[id]?.side = side } }
        sides([.red, .blue, .red, .blue])
        XCTAssertEqual(PB.drawTeams(t.state), [[t[0], t[2]], [t[1], t[3]]])
        sides([.red, .blue, .blue, .blue])
        XCTAssertNil(PB.drawTeams(t.state))
        sides([.red, .blue, .red, .blue])
        for _ in 0..<6 {
            _ = PB.startMinigame(&t.state)
            XCTAssertTrue(PB.teamGames.contains(t.state.mini!.kind))
            if let tug = t.game(NoodleTug.self) { XCTAssertEqual(tug.teams, t.state.teams) }
        }
    }

    func testTeamsArePaidTogether() {
        let ids = ["a", "b", "c", "d"].map { PlayerID($0) }
        func out(_ s: Double) -> MiniOutcome { MiniOutcome(score: s, detail: "", failed: s == 0) }
        let lines = PB.rank([ids[0]: out(9), ids[1]: out(5), ids[2]: out(0), ids[3]: out(6)],
                            teams: [[ids[0], ids[2]], [ids[1], ids[3]]], addsUp: true)
        XCTAssertEqual(lines.map(\.player), [ids[1], ids[3], ids[0], ids[2]])
        XCTAssertEqual(lines.map(\.place), [1, 1, 2, 2])
        XCTAssertEqual(lines.map(\.crumbs), [10, 10, 3, 3])
        let draw = PB.rank([ids[0]: out(4), ids[1]: out(4)], teams: [[ids[0]], [ids[1]]], addsUp: true)
        XCTAssertEqual(draw.map(\.crumbs), [6, 6])
        // A side's own score counts the same with one of them gone, and a side with nobody left loses.
        let short = PB.rank([ids[0]: out(3), ids[1]: out(2), ids[3]: out(2)], teams: [[ids[0], ids[2]], [ids[1], ids[3]]], addsUp: false)
        XCTAssertEqual(short.map(\.player), [ids[0], ids[1], ids[3]])
        XCTAssertEqual(short.map(\.place), [1, 2, 2])
        let alone = PB.rank([ids[0]: out(0), ids[2]: out(0)], teams: [[ids[0], ids[2]], [ids[1], ids[3]]], addsUp: false)
        XCTAssertEqual(alone.map(\.place), [1, 1])
    }

    func testMinigamesTakeTurns() {
        var t = Table(players: 3)
        var seen: [MinigameKind] = []
        for _ in 0..<12 { seen.append(PB.drawMinigame(&t.state)) }
        XCTAssertEqual(Set(seen.prefix(4)).count, 4)
        for (a, b) in zip(seen, seen.dropFirst()) { XCTAssertNotEqual(a, b) }
    }
}
