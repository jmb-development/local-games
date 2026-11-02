import XCTest
import GameCore
import Cards
import MentalPoker
@testable import HoldEm

final class HoldEmGameTests: XCTestCase {
    override func setUp() {
        super.setUp()
        HoldEm.configuration = .fast
    }

    override func tearDown() {
        HoldEm.configuration = .standard
        super.tearDown()
    }

    func testInfo() {
        XCTAssertEqual(HoldEm.info.id, "hold-em")
        XCTAssertEqual(HoldEm.info.minPlayers, 2)
        XCTAssertEqual(HoldEm.info.maxPlayers, 6)
        XCTAssertEqual(HoldEm.info.minimumAge, 12)
        XCTAssertEqual(HoldEm.info.categories, [.cards, .party])
        XCTAssertTrue(HoldEm.info.rules.contains("\n\n"))
        XCTAssertEqual(HoldEm.Configuration.standard.group, .oakley1024, "production uses the 1024-bit group")
    }

    func testInitialStateWaitsThenDealsTheFirstHand() throws {
        let sim = makeSim(3)
        let view = sim.publicView()
        XCTAssertEqual(view.phase, .waiting)
        XCTAssertEqual(view.handNumber, 0)
        XCTAssertEqual(view.seats.map(\.chips), [1000, 1000, 1000])
        XCTAssertEqual(view.hostID, sim.host)
        XCTAssertNil(sim.privateView(for: sim[1]).deck)
        XCTAssertEqual(sim.state.group, .testing128)
        // Nobody has to tap anything: the first hand deals itself.
        var auto = sim
        try auto.fireScheduledTick()
        XCTAssertEqual(auto.publicView().handNumber, 1)
        XCTAssertEqual(auto.phase, .preflop)
    }

    func testNormalPreflopShowsOnePotAndNoSidePots() throws {
        var sim = makeSim(3, seed: 7)
        try sim.deal()
        let view = sim.publicView()
        XCTAssertEqual(view.phase, .preflop)
        XCTAssertEqual(view.pot, 30)
        XCTAssertEqual(view.pots, [], "the blinds' uncalled difference is not a side pot")
        XCTAssertGreaterThan(sim.state.table.pots().count, 1, "the engine still splits it internally")
    }

    func testFirstHandCountdownIsShortWhenEveryoneElseIsABot() {
        let players = [PlayerInfo(id: PlayerID("me"), name: "Me"),
                       PlayerInfo(id: PlayerID("b1"), name: "Bot 1", isBot: true),
                       PlayerInfo(id: PlayerID("b2"), name: "Bot 2", isBot: true)]
        let state = HoldEm.initialState(players: players, seed: 1)
        XCTAssertEqual(HoldEm.initialEffects(state), [.scheduleTick(after: HoldEm.firstDealDelayVsBots)])
        XCTAssertEqual(HoldEm.publicView(state).timer?.seconds, HoldEm.firstDealDelayVsBots)
        var mixed = players
        mixed[2].isBot = false
        XCTAssertEqual(HoldEm.initialEffects(HoldEm.initialState(players: mixed, seed: 1)),
                       [.scheduleTick(after: HoldEm.firstDealDelay)])
    }

    // MARK: Full hands through the protocol

    func checkFullHand(players: Int, seed: UInt64) throws {
        var sim = makeSim(players, seed: seed)
        try sim.deal()
        XCTAssertEqual(sim.phase, .preflop, "the protocol completes by itself after the host deals")
        let deck = try XCTUnwrap(sim.state.deck)
        XCTAssertTrue(deck.isReady)
        // Every player's decrypted hole cards are real, distinct, and match the truth from all secrets.
        var all: [Card] = []
        for (i, id) in sim.ids.enumerated() {
            let hole = try XCTUnwrap(sim.hole(id), "player \(i) has no cards")
            XCTAssertEqual(hole.count, 2)
            XCTAssertEqual(hole, [sim.truth(position: 2 * i), sim.truth(position: 2 * i + 1)].compactMap { $0 })
            all += hole
        }
        XCTAssertEqual(Set(all).count, 2 * players)
        // Play passively to showdown.
        var truthHole: [PlayerID: [Card]] = [:]
        for (i, id) in sim.ids.enumerated() { truthHole[id] = [2 * i, 2 * i + 1].compactMap { sim.truth(position: $0) } }
        let truthBoard = (0..<5).compactMap { sim.truth(position: 2 * players + $0) }
        try sim.playHand(.passive)
        XCTAssertEqual(sim.phase, .handComplete)
        let view = sim.publicView()
        XCTAssertEqual(view.community, truthBoard)
        XCTAssertTrue(Set(view.community).isDisjoint(with: all), "community cards are distinct from hole cards")
        // Showdown: everyone revealed, the right winner was paid.
        for seat in view.seats {
            XCTAssertEqual(seat.revealedHand, truthHole[seat.playerID])
            XCTAssertEqual(seat.handName, PokerHandEvaluator.evaluate(truthHole[seat.playerID]! + truthBoard).name)
        }
        let expected = PokerHandEvaluator.winners(truthHole.mapValues { $0 + truthBoard })
        let winners = Set(view.seats.filter { ($0.won ?? 0) > 0 }.map(\.playerID))
        XCTAssertEqual(winners, expected)
        XCTAssertEqual(view.seats.reduce(0) { $0 + $1.chips }, 1000 * players, "chips are conserved")
        XCTAssertEqual(view.lastHand?.verification, .pending)
        // Verification: everyone publishes all keys, the audit passes, and the host records it.
        try sim.finishHandAndVerify()
        XCTAssertEqual(sim.phase, .waiting)
        let finalDeck = try XCTUnwrap(sim.publicView().verificationDeck)
        XCTAssertEqual(finalDeck.phase, .finished)
        XCTAssertEqual(finalDeck.shuffleRounds.count, players, "the transcript travels once, between hands")
        XCTAssertEqual(HoldEm.audit(finalDeck), .verified)
        XCTAssertTrue(verifyHand(finalDeck).isValid)
        try sim.send(.verificationReport(handID: finalDeck.handID, ok: true, culprits: []), as: sim[1])
        XCTAssertEqual(sim.publicView().lastHand?.verification, .verified)
        XCTAssertEqual(sim.scheduledTick, HoldEm.autoDealDelay)
        // The auto-deal timer starts the next hand.
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.publicView().handNumber, 2)
        XCTAssertEqual(sim.phase, .preflop)
        XCTAssertNil(sim.publicView().verificationDeck)
    }

    func testFullHandThreePlayers() throws { try checkFullHand(players: 3, seed: 7) }
    func testFullHandSixPlayers() throws { try checkFullHand(players: 6, seed: 99) }
    func testFullHandHeadsUp() throws { try checkFullHand(players: 2, seed: 5) }

    func testFullGamesReachAResult() throws {
        for (players, seed) in [(3, UInt64(1)), (3, 2), (5, 3), (5, 4)] {
            var sim = makeSim(players, seed: seed)
            try sim.deal()
            var hands = 0
            while !sim.isOver && hands < 60 {
                try sim.playHand(.shove)
                try sim.finishHandAndVerify()
                if !sim.isOver {
                    XCTAssertEqual(sim.phase, .waiting)
                    try sim.fireScheduledTick()
                }
                hands += 1
            }
            let result = try XCTUnwrap(sim.result, "\(players) players seed \(seed) did not finish")
            XCTAssertEqual(result.winners.count, 1)
            let winner = result.winners[0]
            XCTAssertEqual(sim.publicView().seat(winner)?.chips, 1000 * players)
            XCTAssertEqual(result.standings.first?.score, 1000 * players)
            XCTAssertEqual(result.scoreUnit.format(1000 * players), "\(1000 * players) chips")
            XCTAssertTrue(result.standings.dropFirst().allSatisfy { $0.detail?.hasPrefix("Knocked out in hand ") == true })
            XCTAssertEqual(result.headline, "\(sim.players.first { $0.id == winner }!.name) wins the tournament!")
            XCTAssertEqual(Set(result.standings.map(\.rank)).count, players, "elimination order ranks everyone")
        }
    }

    func testAllInRunOutAndElimination() throws {
        var sim = makeSim(2, seed: 11)
        try sim.deal()
        // Heads-up: dealer (p1) shoves, big blind calls → both hands are turned face up and the board runs out
        // one street at a time, with a pause (a scheduled tick) between streets.
        try sim.send(.allIn, as: sim.publicView().actor!)
        try sim.send(.call, as: sim.publicView().actor!)
        XCTAssertEqual(sim.phase, .flop)
        XCTAssertNil(sim.publicView().actor)
        XCTAssertEqual(sim.publicView().community.count, 3)
        XCTAssertTrue(sim.publicView().seats.allSatisfy { $0.revealedHand?.count == 2 && $0.handName != nil },
                      "all-in hands are tabled before the run-out")
        XCTAssertEqual(sim.scheduledTick, HoldEm.runOutDelay)
        XCTAssertEqual(sim.publicView().progressText, "All in — running out the board")
        XCTAssertThrowsError(try sim.send(.check, as: sim[0]))
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.phase, .turn)
        XCTAssertEqual(sim.publicView().community.count, 4)
        try sim.runOut()
        XCTAssertEqual(sim.phase, .handComplete)
        let view = sim.publicView()
        XCTAssertEqual(view.community.count, 5)
        XCTAssertTrue(view.seats.allSatisfy { $0.revealedHand?.count == 2 })
        let chips = view.seats.map(\.chips)
        try sim.finishHandAndVerify()
        if chips.contains(0) {
            // One of them busted: tournament over.
            XCTAssertTrue(sim.isOver)
            XCTAssertEqual(sim.phase, .gameOver)
            let result = try XCTUnwrap(sim.result)
            XCTAssertEqual(result.standings.last?.detail, "Knocked out in hand 1")
        } else {
            XCTAssertEqual(chips, [1000, 1000], "a split pot")
            XCTAssertFalse(sim.isOver)
        }
    }

    func testRunOutWhenEveryoneIsAllInAfterTheFlop() throws {
        var sim = makeSim(3, seed: 21)
        try sim.deal()
        try sim.playHand(.custom { view, legal in
            if view.community.count < 3 { return legal.canCheck ? .check : .call }
            return legal.callAmount > 0 || legal.canRaise ? .allIn : .check
        })
        XCTAssertEqual(sim.phase, .handComplete)
        XCTAssertEqual(sim.publicView().community.count, 5)
        XCTAssertEqual(sim.publicView().seats.reduce(0) { $0 + $1.chips }, 3000)
    }

    func testFoldToWinSkipsShowdownAndFoldersReleaseKeys() throws {
        var sim = makeSim(3, seed: 3)
        try sim.deal()
        let first = sim.publicView().actor!
        try sim.send(.fold, as: first)
        // The folder's phone hands over its keys automatically.
        let firstIndex = try XCTUnwrap(sim.state.deck?.index(of: first.rawValue))
        XCTAssertNotNil(sim.state.deck?.releasedKeys[firstIndex])
        XCTAssertFalse(sim.privateView(for: first).releaseKeys)
        let second = sim.publicView().actor!
        try sim.send(.fold, as: second)
        XCTAssertEqual(sim.phase, .handComplete)
        let view = sim.publicView()
        XCTAssertTrue(view.community.isEmpty)
        XCTAssertTrue(view.seats.allSatisfy { $0.revealedHand == nil }, "nobody shows when everyone folds")
        XCTAssertTrue(view.headline.contains("everyone else folded"), view.headline)
        let bb = view.seats.first { ($0.won ?? 0) > 0 }!
        XCTAssertEqual(bb.won, 30)
        XCTAssertEqual(bb.chips, 1010)
        try sim.finishHandAndVerify()
        XCTAssertEqual(HoldEm.audit(try XCTUnwrap(sim.publicView().verificationDeck)), .verified)
    }

    func testFoldedPlayersCardsAreNeverRevealed() throws {
        var sim = makeSim(3, seed: 8)
        try sim.deal()
        let folder = sim.publicView().actor!
        try sim.send(.fold, as: folder)
        try sim.playHand(.passive)
        XCTAssertEqual(sim.phase, .handComplete)
        let index = sim.ids.firstIndex(of: folder)!
        let deck = try XCTUnwrap(sim.state.deck)
        XCTAssertNil(deck.revealedCards[2 * index])
        XCTAssertNil(deck.revealedCards[2 * index + 1])
        XCTAssertFalse(deck.requests[2 * index]!.isPublic)
        XCTAssertNil(sim.publicView().seat(folder)?.revealedHand)
    }

    // MARK: Host controls and timers

    func testHostControls() throws {
        var sim = makeSim(3)
        XCTAssertThrowsError(try sim.send(.deal, as: sim[1])) { XCTAssertEqual(($0 as? GameError)?.message, "Only the host can deal") }
        XCTAssertThrowsError(try sim.send(.endGame, as: sim[2]))
        try sim.deal()
        XCTAssertThrowsError(try sim.send(.deal, as: sim.host)) {
            XCTAssertEqual(($0 as? GameError)?.message, "A hand is already being played")
        }
        // Make the stacks differ, then the host ends the game mid-hand: bets are refunded, ranked by chips.
        try sim.playHand(.custom { view, legal in
            view.seats.contains { $0.lastAction?.hasPrefix("Raise") == true } ? .fold : .raise(to: legal.minRaiseTo)
        })
        try sim.finishHandAndVerify()
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.phase, .preflop)
        let before = sim.state.table.seats.map { $0.chips + $0.committed }
        try sim.send(.endGame, as: sim.host)
        XCTAssertTrue(sim.isOver)
        XCTAssertEqual(sim.state.table.seats.map(\.chips), before, "bets in the current hand are returned")
        let result = try XCTUnwrap(sim.result)
        let best = before.max()!
        XCTAssertEqual(result.standings.first?.score, best)
        XCTAssertTrue(result.headline.contains("wins with \(best) chips"), result.headline)
        XCTAssertThrowsError(try sim.send(.check, as: sim[1])) { XCTAssertEqual(($0 as? GameError), .gameOver) }
    }

    func testHostCanCallTheLastHand() throws {
        var sim = makeSim(3)
        XCTAssertThrowsError(try sim.send(.lastHand(true), as: sim[1]))
        try sim.deal()
        try sim.send(.lastHand(true), as: sim.host)
        XCTAssertTrue(sim.publicView().lastHandCalled)
        // Taking it back and calling it again is fine; the hand itself plays out normally.
        try sim.send(.lastHand(false), as: sim.host)
        XCTAssertFalse(sim.publicView().lastHandCalled)
        try sim.send(.lastHand(true), as: sim.host)
        try sim.playHand(.custom { view, legal in
            view.seats.contains { $0.lastAction?.hasPrefix("Raise") == true } ? .fold : .raise(to: legal.minRaiseTo)
        })
        try sim.finishHandAndVerify()
        XCTAssertTrue(sim.isOver, "the game ends once the last hand is done")
        XCTAssertFalse(sim.publicView().lastHandCalled)
        let chips = sim.state.table.seats.map(\.chips)
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.standings.first?.score, chips.max())
        XCTAssertEqual(result.scoreUnit.format(2), "2 chips")
    }

    func testTimersAutoDealAndVerification() throws {
        var sim = makeSim(3, seed: 4)
        XCTAssertEqual(sim.scheduledTick, HoldEm.firstDealDelay, "the first hand deals itself (initialEffects)")
        XCTAssertEqual(sim.publicView().timer, HoldEm.TimerView(label: "First hand", seconds: HoldEm.firstDealDelay))
        try sim.deal()   // the host may deal sooner
        XCTAssertEqual(sim.scheduledTick, HoldEm.actionClock, "betting is on the clock")
        // A stale stall tick while betting does nothing.
        var copy = sim.state
        copy.timer = .stall(progress: copy.protocolProgress)
        XCTAssertEqual(try HoldEm.reduce(&copy, .tick(elapsed: HoldEm.protocolStallTimeout)), [])
        XCTAssertEqual(HoldEm.publicView(copy).phase, .preflop)
        XCTAssertNotNil(HoldEm.publicView(copy).actor)
        try sim.playHand(.passive)
        XCTAssertEqual(sim.scheduledTick, HoldEm.handCompleteDelay)
        XCTAssertEqual(sim.publicView().timer?.seconds, HoldEm.handCompleteDelay)
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.phase, .waiting)
        XCTAssertEqual(sim.scheduledTick, HoldEm.autoDealDelay)
        XCTAssertEqual(sim.publicView().timer?.label, "Next hand")
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.phase, .preflop)
        XCTAssertEqual(sim.publicView().handNumber, 2)
        XCTAssertEqual(sim.state.table.dealer, 1, "the button moved")
    }

    func testAFoldedOutHandMovesOnSoonerThanAShowdown() throws {
        XCTAssertLessThan(HoldEm.uncontestedCompleteDelay, HoldEm.handCompleteDelay)
        var sim = makeSim(3, seed: 9)
        try sim.deal()
        // Everyone folds to the big blind: nothing is shown, so the result stays up for the shorter time.
        try sim.playHand(.custom { _, legal in legal.canCheck ? .check : .fold })
        XCTAssertEqual(sim.phase, .handComplete)
        XCTAssertTrue(sim.publicView().seats.allSatisfy { $0.revealedHand == nil })
        XCTAssertEqual(sim.scheduledTick, HoldEm.uncontestedCompleteDelay)
        XCTAssertEqual(sim.publicView().timer?.seconds, HoldEm.uncontestedCompleteDelay)
    }

    func testBlindsRiseEveryTenHands() throws {
        var sim = makeSim(2, seed: 12)
        try sim.deal()
        for _ in 1...10 {
            try sim.playHand(.custom { _, legal in legal.canCheck ? .check : .fold })
            try sim.finishHandAndVerify()
            try sim.fireScheduledTick()
        }
        XCTAssertEqual(sim.publicView().handNumber, 11)
        XCTAssertEqual(sim.publicView().blinds, BlindLevel(small: 20, big: 40))
        XCTAssertTrue(sim.effects.contains(.announce("Blinds are up: 20/40")))
    }

    func testStalledPhoneIsSatOutAndHandCancelled() throws {
        // Drive the reducer directly so that one phone never answers.
        HoldEm.configuration = .fast
        let players = [PlayerInfo].sample(3)
        var state = HoldEm.initialState(players: players, seed: 1)
        _ = try HoldEm.reduce(&state, .action(.deal, from: players[0].id))
        var clients = [DeckClient(), DeckClient()]
        for i in 0..<2 {
            for m in clients[i].messages(me: players[i].id.rawValue, state: state.deck!) {
                _ = try HoldEm.reduce(&state, .action(.deck(m), from: players[i].id))
            }
        }
        XCTAssertEqual(state.deck?.waitingOn, [2])
        XCTAssertEqual(HoldEm.publicView(state).progressText, "Shuffling the cards")
        // The first stall check sees progress since it was scheduled and waits again; the second gives up.
        XCTAssertEqual(try HoldEm.reduce(&state, .tick(elapsed: HoldEm.protocolStallTimeout)),
                       [.scheduleTick(after: HoldEm.protocolStallTimeout)])
        let effects = try HoldEm.reduce(&state, .tick(elapsed: HoldEm.protocolStallTimeout))
        XCTAssertTrue(effects.contains(.announce("Hand cancelled — Cleo stopped responding")))
        XCTAssertEqual(state.phase, .waiting)
        XCTAssertTrue(state.table.seats[2].isGone)
        XCTAssertEqual(state.table.seats.map(\.chips), [1000, 1000, 1000], "blinds refunded")
        XCTAssertEqual(state.history.last?.cancelled, true)
    }

    func testStallTickWithProgressReschedules() throws {
        let players = [PlayerInfo].sample(3)
        var state = HoldEm.initialState(players: players, seed: 1)
        _ = try HoldEm.reduce(&state, .action(.deal, from: players[0].id))
        var client = DeckClient()
        for m in client.messages(me: players[0].id.rawValue, state: state.deck!) {
            _ = try HoldEm.reduce(&state, .action(.deck(m), from: players[0].id))
        }
        let effects = try HoldEm.reduce(&state, .tick(elapsed: HoldEm.protocolStallTimeout))
        XCTAssertEqual(effects, [.scheduleTick(after: HoldEm.protocolStallTimeout)])
        XCTAssertEqual(state.phase, .shuffling)
    }

    func testCodableRoundTrip() throws {
        var sim = makeSim(4, seed: 9)
        let fresh = try sim.codableRoundTrip()
        XCTAssertEqual(fresh.order, sim.state.order)
        try sim.deal()
        try sim.send(.call, as: sim.publicView().actor!)
        let mid = try sim.codableRoundTrip()
        XCTAssertEqual(mid.deck, sim.state.deck)
        XCTAssertEqual(mid.table, sim.state.table)
        XCTAssertEqual(HoldEm.publicView(mid), sim.publicView())
        for id in sim.ids { XCTAssertEqual(HoldEm.privateView(mid, for: id), sim.privateView(for: id)) }
        // Views and actions survive the wire too.
        let pub = try GameCoding.decode(HoldEm.PublicView.self, from: GameCoding.encode(sim.publicView()))
        XCTAssertEqual(pub, sim.publicView())
        for action in [HoldEm.Action.raise(to: 80), .allIn, .deal, .holeCardsReady(handID: "x"),
                       .verificationReport(handID: "h", ok: false, culprits: [sim[1]])] {
            XCTAssertEqual(try GameCoding.decode(HoldEm.Action.self, from: GameCoding.encode(action)), action)
        }
    }
}
