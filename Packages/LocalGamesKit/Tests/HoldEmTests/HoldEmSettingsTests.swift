import XCTest
import GameCore
import Cards
import MentalPoker
@testable import HoldEm

/// The host's table settings: defaults that are exactly the old game, old payloads still decoding, and every
/// setting (starting chips, blinds, how fast they rise, ante, turn timer, rebuys) doing what it says, with the
/// computer players playing whole tournaments under them.
final class HoldEmSettingsTests: XCTestCase {
    typealias Settings = HoldEm.TableSettings

    override func setUp() {
        super.setUp()
        HoldEm.configuration = .fast
        HoldEm.testSecretsSeed = 0x5EED
    }

    override func tearDown() {
        HoldEm.testSecretsSeed = nil
        HoldEm.configuration = .standard
        super.tearDown()
    }

    // MARK: Defaults are today's game

    func testDefaultsAreTheOriginalRules() {
        let s = Settings()
        XCTAssertEqual(s, .standard)
        XCTAssertEqual(s.startingChips, BettingTable.startingStack)
        XCTAssertEqual(s.smallBlind, 10)
        XCTAssertEqual(s.bigBlind, 20)
        XCTAssertEqual(s.handsPerLevel, BlindLevel.handsPerLevel)
        XCTAssertEqual(s.ante, 0)
        XCTAssertEqual(TimeInterval(s.turnSeconds), HoldEm.actionClock)
        XCTAssertEqual(s.rebuys, 0)
        XCTAssertNil(s.problem)
        XCTAssertEqual(s.preset?.name, "Standard")
        for hand in 1...200 {
            XCTAssertEqual(s.blinds(forHand: hand), BlindLevel.forHand(hand), "hand \(hand)")
            XCTAssertEqual(s.handsLeft(atHand: hand), BlindLevel.handsLeft(atHand: hand), "hand \(hand)")
            XCTAssertEqual(s.ante(forHand: hand), 0)
        }
    }

    func testANewTableUsesTheDefaults() throws {
        var sim = makeSim(3, seed: 300)
        let view = sim.publicView()
        XCTAssertEqual(view.settings, .standard)
        XCTAssertEqual(view.tableSettings, .standard)
        XCTAssertEqual(view.ante, 0)
        XCTAssertEqual(view.blinds, BlindLevel(small: 10, big: 20))
        XCTAssertEqual(view.handsUntilBlindsRise, 10)
        XCTAssertEqual(view.seats.map(\.chips), [1000, 1000, 1000])
        XCTAssertEqual(view.seats.map(\.rebuysLeft), [nil, nil, nil], "no rebuy counter without rebuys")
        XCTAssertNotNil(view.timer, "the first hand still deals itself")
        try sim.deal()
        XCTAssertEqual(sim.scheduledTick, 60, "a minute to act")
        XCTAssertEqual(sim.publicView().pot, 30, "blinds only, no ante")
    }

    // MARK: Older builds

    func testSettingsDecodeWithDefaultsForMissingFields() throws {
        let empty = try GameCoding.decode(Settings.self, from: Data("{}".utf8))
        XCTAssertEqual(empty, .standard)
        let partial = try GameCoding.decode(Settings.self, from: Data(#"{"startingChips":3000,"rebuys":2}"#.utf8))
        XCTAssertEqual(partial, Settings(startingChips: 3000, rebuys: 2))
        for preset in Settings.presets {
            XCTAssertEqual(try GameCoding.decode(Settings.self, from: GameCoding.encode(preset.settings)), preset.settings)
        }
    }

    /// A view from a host on an older build (no settings, no ante, no rebuy counters) still decodes, as the defaults.
    func testAnOlderHostsViewStillDecodes() throws {
        var sim = makeSim(3, seed: 301)
        try sim.deal()
        let data = try GameCoding.encode(sim.publicView())
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["settings"] = nil
        json["ante"] = nil
        json["seats"] = (json["seats"] as? [[String: Any]])?.map { seat -> [String: Any] in
            var seat = seat
            seat["rebuysLeft"] = nil
            return seat
        }
        let old = try GameCoding.decode(HoldEm.PublicView.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old.settings)
        XCTAssertNil(old.ante)
        XCTAssertEqual(old.tableSettings, .standard)
        XCTAssertEqual(old.seats.count, 3)
    }

    /// A view from a newer host round-trips with its settings.
    func testViewsCarryTheSettings() throws {
        var sim = makeSim(2, seed: 302)
        try sim.send(.configure(.long), as: sim.host)
        let view = sim.publicView()
        let decoded = try GameCoding.decode(HoldEm.PublicView.self, from: GameCoding.encode(view))
        XCTAssertEqual(decoded, view)
        XCTAssertEqual(decoded.settings, .long)
        _ = try sim.codableRoundTrip()
    }

    // MARK: Who can change them, and when

    func testOnlyTheHostConfiguresAndOnlyBeforeTheFirstHand() throws {
        var sim = makeSim(3, seed: 303)
        XCTAssertThrowsError(try sim.send(.configure(.quick), as: sim[1])) {
            XCTAssertEqual(($0 as? GameError)?.message, "Only the host can change the table settings")
        }
        try sim.send(.configure(.quick), as: sim.host)
        XCTAssertEqual(sim.publicView().settings, .quick)
        try sim.deal()
        XCTAssertThrowsError(try sim.send(.configure(.standard), as: sim.host)) {
            XCTAssertEqual(($0 as? GameError)?.message, "The table settings are fixed once the first hand is dealt")
        }
        try sim.playHand()
        try sim.finishHandAndVerify()
        XCTAssertEqual(sim.phase, .waiting)
        XCTAssertThrowsError(try sim.send(.configure(.standard), as: sim.host), "not between later hands either")
        XCTAssertEqual(sim.publicView().settings, .quick)
    }

    func testBrokenSettingsAreRefused() throws {
        var sim = makeSim(2, seed: 304)
        let bad: [Settings] = [
            Settings(startingChips: 50),
            Settings(startingChips: 1_000_000),
            Settings(smallBlind: 0),
            Settings(smallBlind: 30, bigBlind: 20),
            Settings(startingChips: 500, smallBlind: 100, bigBlind: 200),
            Settings(handsPerLevel: -1),
            Settings(ante: -5),
            Settings(ante: 50),
            Settings(turnSeconds: 3),
            Settings(turnSeconds: 5000),
            Settings(rebuys: -1),
            Settings(rebuys: 99),
        ]
        for settings in bad {
            XCTAssertNotNil(settings.problem, "\(settings)")
            XCTAssertThrowsError(try sim.send(.configure(settings), as: sim.host), "\(settings)")
        }
        XCTAssertEqual(sim.publicView().settings, .standard, "nothing changed")
        XCTAssertNotNil(sim.state.timer, "and the countdown still runs")
    }

    func testEveryChoiceInTheSheetIsAllowed() {
        for chips in Settings.startingChipChoices {
            for blinds in Settings.blindChoices where blinds.big * 4 <= chips {
                for ante in Settings.anteChoices where ante <= blinds.big {
                    var s = Settings(startingChips: chips, smallBlind: blinds.small, bigBlind: blinds.big, ante: ante)
                    for hands in Settings.handsPerLevelChoices {
                        s.handsPerLevel = hands
                        for seconds in Settings.turnSecondsChoices {
                            s.turnSeconds = seconds
                            for rebuys in Settings.rebuyChoices {
                                s.rebuys = rebuys
                                XCTAssertNil(s.problem, "\(s)")
                            }
                        }
                    }
                }
            }
        }
        for preset in Settings.presets { XCTAssertNil(preset.settings.problem, preset.name) }
    }

    /// Configuring stops the first-hand countdown: the host deals when ready.
    func testConfiguringPausesTheFirstDeal() throws {
        var sim = makeSim(3, seed: 305)
        XCTAssertNotNil(sim.publicView().timer)
        try sim.send(.configure(.quick), as: sim.host)
        XCTAssertNil(sim.publicView().timer)
        XCTAssertNil(sim.state.timer)
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.phase, .waiting, "the old countdown no longer deals")
        try sim.deal()
        XCTAssertEqual(sim.publicView().handNumber, 1)
    }

    // MARK: Starting chips

    func testStartingChips() throws {
        var sim = makeSim(4, seed: 306)
        try sim.send(.configure(Settings(startingChips: 3000)), as: sim.host)
        XCTAssertEqual(sim.publicView().seats.map(\.chips), [3000, 3000, 3000, 3000])
        try sim.deal()
        try sim.playHand()
        XCTAssertEqual(sim.state.table.totalChips, 12_000, "chips are conserved")
    }

    // MARK: Blinds

    func testCustomBlindsArePostedAndRiseOnTheSameSchedule() throws {
        let s = Settings(startingChips: 5000, smallBlind: 25, bigBlind: 50, handsPerLevel: 5)
        XCTAssertEqual(s.blinds(forHand: 1), BlindLevel(small: 25, big: 50))
        XCTAssertEqual(s.blinds(forHand: 5), BlindLevel(small: 25, big: 50))
        XCTAssertEqual(s.blinds(forHand: 6), BlindLevel(small: 50, big: 100))
        XCTAssertEqual(s.blinds(forHand: 11), BlindLevel(small: 75, big: 150))
        XCTAssertEqual(s.blinds(forHand: 16), BlindLevel(small: 125, big: 250))
        XCTAssertEqual(s.blinds(forHand: 31), BlindLevel(small: 1000, big: 2000), "doubling after the table")
        XCTAssertEqual(s.handsLeft(atHand: 1), 5)
        XCTAssertEqual(s.handsLeft(atHand: 5), 1)
        XCTAssertEqual(s.handsLeft(atHand: 6), 5)

        var sim = makeSim(3, seed: 307)
        try sim.send(.configure(s), as: sim.host)
        XCTAssertEqual(sim.publicView().blinds, BlindLevel(small: 25, big: 50))
        XCTAssertEqual(sim.publicView().handsUntilBlindsRise, 5)
        try sim.deal()
        XCTAssertEqual(sim.publicView().pot, 75)
        XCTAssertEqual(sim.publicView().legal?.callAmount, 50)
        XCTAssertEqual(sim.publicView().legal?.minRaiseTo, 100)
        for hand in 1...5 {
            try sim.playHand(.custom { _, legal in legal.canCheck ? .check : .fold })
            try sim.finishHandAndVerify()
            XCTAssertEqual(sim.phase, .waiting)
            if hand < 5 { try sim.fireScheduledTick() }
        }
        XCTAssertEqual(sim.publicView().blinds, BlindLevel(small: 50, big: 100), "the next hand's level")
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.state.table.blinds, BlindLevel(small: 50, big: 100))
        XCTAssertTrue(sim.effects.contains(.announce("Blinds are up: 50/100")), "\(sim.effects)")
    }

    func testBlindsThatNeverRise() throws {
        let s = Settings(handsPerLevel: 0)
        XCTAssertFalse(s.blindsRise)
        for hand in [1, 10, 11, 100, 10_000] {
            XCTAssertEqual(s.blinds(forHand: hand), BlindLevel(small: 10, big: 20))
            XCTAssertEqual(s.handsLeft(atHand: hand), 0)
        }
        var sim = makeSim(2, seed: 308)
        try sim.send(.configure(s), as: sim.host)
        XCTAssertEqual(sim.publicView().handsUntilBlindsRise, 0)
        try sim.deal()
        for hand in 1...12 {
            try sim.playHand(.custom { _, legal in legal.canCheck ? .check : .fold })
            try sim.finishHandAndVerify()
            if hand < 12 { try sim.fireScheduledTick() }
        }
        XCTAssertEqual(sim.publicView().blinds, BlindLevel(small: 10, big: 20))
        XCTAssertFalse(sim.effects.contains { if case let .announce(text) = $0 { return text.hasPrefix("Blinds are up") }; return false })
    }

    // MARK: Ante

    func testAntesAreDeadMoneyInThePot() throws {
        var t = BettingTable(players: [PlayerID("a"), PlayerID("b"), PlayerID("c")])
        XCTAssertTrue(t.startHand(blinds: BlindLevel(small: 10, big: 20), ante: 5))
        XCTAssertEqual(t.potTotal, 45)
        XCTAssertEqual(t.currentBet, 20, "the ante is not part of the bet to call")
        let actor = try XCTUnwrap(t.actor)
        let legal = try XCTUnwrap(t.legalActions(for: actor))
        XCTAssertEqual(legal.callAmount, 20)
        XCTAssertEqual(legal.minRaiseTo, 40)
        XCTAssertEqual(t.seats[actor].chips, 995)
        XCTAssertEqual(t.seats[actor].lastAction, "Ante 5")
        XCTAssertEqual(t.totalChips, 3000)
    }

    func testAnAnteCanPutAShortStackAllIn() throws {
        var t = BettingTable(players: [PlayerID("a"), PlayerID("b"), PlayerID("c")])
        t.seats[2].chips = 3
        XCTAssertTrue(t.startHand(blinds: BlindLevel(small: 10, big: 20), ante: 5))
        XCTAssertEqual(t.seats[2].status, .allIn)
        XCTAssertEqual(t.seats[2].committed, 3)
        XCTAssertFalse(t.needsToAct(2))
        // Everyone else calls down; the short stack can only win what it put in from each player.
        while let actor = t.actor, let legal = t.legalActions(for: actor) {
            try t.apply(legal.canCheck ? .check : .call, by: actor)
        }
        let pots = t.pots()
        XCTAssertEqual(pots.first?.amount, 9, "3 from each of three players")
        XCTAssertEqual(pots.first?.eligible.count, 3)
        let total = t.totalChips
        t.award { _ in [2] }
        XCTAssertEqual(t.totalChips, total, "chips are conserved")
        XCTAssertEqual(t.seats[2].chips, 9)
    }

    func testAnteRisesWithTheBlinds() throws {
        let s = Settings(handsPerLevel: 10, ante: 5)
        XCTAssertEqual(s.ante(forHand: 1), 5)
        XCTAssertEqual(s.ante(forHand: 11), 10)
        XCTAssertEqual(s.ante(forHand: 31), 25)

        var sim = makeSim(3, seed: 309)
        try sim.send(.configure(s), as: sim.host)
        XCTAssertEqual(sim.publicView().ante, 5)
        try sim.deal()
        XCTAssertEqual(sim.publicView().pot, 45, "10 + 20 + three antes of 5")
        XCTAssertEqual(sim.publicView().legal?.callAmount, 20)
        try sim.playHand()
        XCTAssertEqual(sim.state.table.totalChips, 3000)
    }

    // MARK: Turn timer

    func testTurnTimerLength() throws {
        var sim = makeSim(3, seed: 310)
        try sim.send(.configure(Settings(turnSeconds: 20)), as: sim.host)
        try sim.deal()
        XCTAssertEqual(sim.scheduledTick, 20)
        XCTAssertEqual(sim.publicView().timer, HoldEm.TimerView(label: "Time to act", seconds: 20))
        let actor = try XCTUnwrap(sim.publicView().actor)
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.publicView().seat(actor)?.status, .folded, "facing the big blind, time out folds")
    }

    func testNoTurnTimer() throws {
        var sim = makeSim(3, seed: 311)
        try sim.send(.configure(Settings(turnSeconds: 0)), as: sim.host)
        try sim.deal()
        XCTAssertTrue(sim.phase.isBetting)
        XCTAssertNil(sim.publicView().timer)
        XCTAssertNil(sim.state.timer)
        let actor = sim.publicView().actor
        let count = sim.state.actionCount
        try sim.tick(3600)
        XCTAssertEqual(sim.publicView().actor, actor, "nobody is hurried")
        XCTAssertEqual(sim.state.actionCount, count)
        try sim.playHand()
        XCTAssertNotEqual(sim.phase, .gameOver)
    }

    // MARK: Rebuys

    /// Takes every chip from seat `loser` while the hand's result is up, then lets the hand finish.
    private func bust(_ d: inout Driver, loser: Int, winner: Int) throws {
        if d.state.phase != .handComplete { try d.actPassively(times: 40) }
        XCTAssertEqual(d.state.phase, .handComplete)
        d.state.table.seats[winner].chips += d.state.table.seats[loser].chips
        d.state.table.seats[loser].chips = 0
        try d.input(.tick(elapsed: HoldEm.handCompleteDelay))
    }

    func testWithoutRebuysABustedPlayerIsOut() throws {
        var d = Driver(2, seed: 312)
        try d.send(.deal, as: d[0])
        try bust(&d, loser: 1, winner: 0)
        XCTAssertTrue(d.state.isOver)
        XCTAssertEqual(d.state.eliminationOrder, [d[1]])
    }

    func testRebuysBuyBackInUntilTheyRunOut() throws {
        var d = Driver(2, seed: 313)
        try d.send(.configure(Settings(startingChips: 1500, rebuys: 1)), as: d[0])
        XCTAssertEqual(d.view.seats.map(\.rebuysLeft), [1, 1])
        try d.send(.deal, as: d[0])
        try bust(&d, loser: 1, winner: 0)
        XCTAssertFalse(d.state.isOver)
        XCTAssertEqual(d.state.phase, .waiting)
        XCTAssertEqual(d.state.table.seats[1].chips, 1500, "a fresh starting stack")
        XCTAssertEqual(d.view.seat(d[1])?.rebuysLeft, 0)
        XCTAssertEqual(d.view.seat(d[0])?.rebuysLeft, 1)
        XCTAssertTrue(d.state.eliminationOrder.isEmpty)
        XCTAssertTrue(d.effects.contains(.announce("Ben rebuys for 1,500 chips (last rebuy)")), "\(d.effects)")

        // Out of rebuys: the next bust is final.
        try d.input(.tick(elapsed: HoldEm.autoDealDelay))
        XCTAssertEqual(d.state.handNumber, 2)
        try bust(&d, loser: 1, winner: 0)
        XCTAssertTrue(d.state.isOver)
        XCTAssertEqual(d.state.eliminationOrder, [d[1]])
    }

    func testNoRebuyOnTheLastHandOrWhenTheHostEndsTheGame() throws {
        var d = Driver(3, seed: 314)
        try d.send(.configure(Settings(rebuys: 2)), as: d[0])
        try d.send(.deal, as: d[0])
        try d.send(.lastHand(true), as: d[0])
        try bust(&d, loser: 2, winner: 0)
        XCTAssertTrue(d.state.isOver)
        XCTAssertEqual(d.state.table.seats[2].chips, 0)
        let result = try XCTUnwrap(HoldEm.result(d.state))
        XCTAssertEqual(result.standings.last?.playerID, d[2])
    }

    // MARK: Presets and words

    func testPresets() {
        XCTAssertEqual(Settings.presets.map(\.name), ["Quick", "Standard", "Long"])
        XCTAssertEqual(Settings.quick.preset?.name, "Quick")
        XCTAssertEqual(Settings.long.preset?.name, "Long")
        XCTAssertNil(Settings(startingChips: 3000).preset, "custom")
        XCTAssertLessThan(Settings.quick.startingChips, Settings.standard.startingChips)
        XCTAssertLessThan(Settings.standard.startingChips, Settings.long.startingChips)
    }

    func testPlainWords() {
        XCTAssertEqual(Settings.standard.headline, "1,000 chips · Blinds 10/20, up every 10 hands")
        XCTAssertEqual(Settings.standard.detailLine, "No ante · 60 seconds to act · No rebuys")
        XCTAssertEqual(Settings(handsPerLevel: 0, ante: 5, turnSeconds: 0, rebuys: 1).detailLine,
                       "Ante 5 · No turn timer · 1 rebuy each")
        XCTAssertEqual(Settings.formatted(1_234_567), "1,234,567")
        XCTAssertEqual(Settings.formatted(500), "500")
        XCTAssertEqual(Settings.clockText(0), "Off")
        XCTAssertEqual(Settings.riseText(0), "Never")
        XCTAssertEqual(Settings.standard.rows.count, 6)
    }

    // MARK: Chips on the table

    func testChipStacksGrowWithTheAmount() {
        XCTAssertEqual(HoldEmPresentation.chipStack(0), [])
        XCTAssertEqual(HoldEmPresentation.chipStack(-5), [])
        XCTAssertEqual(HoldEmPresentation.chipStack(3), [5], "less than the smallest stake still shows a button")
        XCTAssertEqual(HoldEmPresentation.chipStack(20), [5, 5])
        XCTAssertEqual(HoldEmPresentation.chipStack(340), [100, 100, 100, 25])
        XCTAssertEqual(HoldEmPresentation.chipStack(1_000_000), [500, 500, 500, 500, 500])
        var last = 0
        for amount in [1, 5, 10, 20, 50, 100, 400, 1000, 5000, 20_000] {
            let stack = HoldEmPresentation.chipStack(amount)
            XCTAssertGreaterThanOrEqual(stack.count, last)
            XCTAssertTrue((1...5).contains(stack.count))
            XCTAssertTrue(stack.allSatisfy(HoldEmPresentation.chipValues.contains))
            XCTAssertEqual(stack, stack.sorted(by: >), "largest at the bottom")
            last = stack.count
        }
    }

    func testBoardAreaContainsTheBoard() {
        for count in 2...6 {
            for (w, h) in [(375.0, 330.0), (430.0, 520.0), (320.0, 260.0)] {
                let layout = HoldEmPresentation.tableLayout(width: w, height: h, count: count, anchor: 0)
                XCTAssertLessThanOrEqual(layout.boardArea.minY, layout.boardBox.minY + 0.5)
                XCTAssertGreaterThanOrEqual(layout.boardArea.maxY, layout.boardBox.maxY - 0.5)
                for i in 1..<count {
                    if let seat = layout.seatBox(i) { XCTAssertLessThanOrEqual(seat.maxY, layout.boardArea.minY + 0.5) }
                }
            }
        }
    }

    // MARK: Computer players under every setting

    @MainActor func testBotsPlayWholeTournamentsUnderCustomSettings() async throws {
        let tables: [(Settings, [BotSkill])] = [
            (Settings(startingChips: 500, smallBlind: 25, bigBlind: 50, handsPerLevel: 5, ante: 10, turnSeconds: 20, rebuys: 1),
             [.easy, .medium, .expert]),
            (Settings(startingChips: 1000, smallBlind: 5, bigBlind: 10, handsPerLevel: 0, ante: 5, turnSeconds: 0, rebuys: 0),
             [.hard, .easy]),
            (.quick, [.medium, .medium, .hard, .easy]),
        ]
        for (i, (settings, skills)) in tables.enumerated() {
            let arena = BotArena<HoldEm>(skills: skills, seed: UInt64(400 + i))
            try arena.send(.configure(settings), as: arena.ids[0])
            try arena.send(.deal, as: arena.ids[0])
            let result = try XCTUnwrap(arena.run(timeLimit: 12 * 3600),
                                       "\(settings) did not finish (hand \(arena.state.handNumber))")
            XCTAssertEqual(arena.rejections.count, 0, "\(settings): \(arena.rejections)")
            XCTAssertEqual(Set(result.standings.map(\.playerID)), Set(arena.ids))
            let rebuys = arena.state.rebuysUsed.values.reduce(0, +)
            XCTAssertLessThanOrEqual(rebuys, settings.rebuys * skills.count)
            XCTAssertEqual(arena.state.table.totalChips, settings.startingChips * (skills.count + rebuys),
                           "chips are conserved (plus rebuys)")
        }
    }
}
