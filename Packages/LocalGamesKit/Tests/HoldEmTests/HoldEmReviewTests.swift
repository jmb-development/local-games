import XCTest
import GameCore
import Cards
import MentalPoker
@testable import HoldEm

/// Regression tests for problems found in review.
final class HoldEmReviewTests: XCTestCase {
    override func setUp() {
        super.setUp()
        HoldEm.configuration = .fast
    }

    override func tearDown() {
        HoldEm.configuration = .standard
        super.tearDown()
    }

    /// One phone withholding its key shares while hole cards are dealt must not get the innocent players (who are
    /// simply waiting for their cards) sat out too — that used to end the whole tournament.
    func testStallWhileDealingOnlySitsOutTheStalledPhone() throws {
        var d = Driver(3, seed: 40)
        let cleo = d[2]
        d.tamper = { player, action in
            if player == cleo, case .deck(.keyShare) = action { return .holeCardsReady(handID: "withheld") }
            return action
        }
        try d.send(.deal, as: d[0])
        XCTAssertEqual(d.state.phase, .dealing)
        XCTAssertEqual(d.state.deck?.waitingOn, [2])
        _ = try HoldEm.reduce(&d.state, .tick(elapsed: HoldEm.protocolStallTimeout))   // progress seen: wait again
        let effects = try HoldEm.reduce(&d.state, .tick(elapsed: HoldEm.protocolStallTimeout))
        XCTAssertTrue(effects.contains(.announce("Hand cancelled — Cleo stopped responding")), "\(effects)")
        XCTAssertFalse(d.state.isOver)
        XCTAssertEqual(d.state.table.seats.map(\.isGone), [false, false, true])
        XCTAssertEqual(d.state.phase, .waiting)
    }

    /// Heads-up, a 60-second hiccup must not hand the tournament to the other player: the table waits for the
    /// sat-out player to tap "Sit back in" (or for the host to end the game).
    func testHeadsUpTableWaitsForASatOutPlayerToComeBack() throws {
        var d = Driver(2, seed: 51)
        let (ava, ben) = (d[0], d[1])
        d.tamper = { player, action in
            if player == ben, case .deck(.keyShare) = action { return .holeCardsReady(handID: "withheld") }
            return action
        }
        try d.send(.deal, as: ava)
        XCTAssertEqual(d.state.phase, .dealing)
        try d.input(.tick(elapsed: HoldEm.protocolStallTimeout))
        try d.input(.tick(elapsed: HoldEm.protocolStallTimeout))
        XCTAssertFalse(d.state.isOver)
        XCTAssertEqual(d.state.phase, .waiting)
        XCTAssertNil(d.state.timer, "no automatic deal with one player")
        XCTAssertEqual(d.view.headline, "Waiting for Ben to sit back in")
        XCTAssertEqual(d.view.seat(ben)?.isSittingOut, true)
        XCTAssertEqual(d.view.seats.map(\.chips), [1000, 1000])
        XCTAssertThrowsError(try d.send(.deal, as: ava)) {
            XCTAssertEqual(($0 as? GameError)?.message, "Waiting for Ben to sit back in — or end the game")
        }
        d.tamper = nil
        let before = d.effects.count
        try d.send(.sitIn, as: ben)
        XCTAssertTrue(d.effects[before...].contains(.scheduleTick(after: HoldEm.autoDealDelay)))
        XCTAssertEqual(d.view.timer?.label, "Next hand")
        try d.input(.tick(elapsed: HoldEm.autoDealDelay))
        XCTAssertEqual(d.state.phase, .preflop)
        XCTAssertEqual(d.state.deck?.players, [ava.rawValue, ben.rawValue])
        // If the sat-out player leaves for good instead, the other player wins.
        var e = Driver(2, seed: 52)
        let benAgain = e[1]
        e.tamper = { player, action in
            if player == benAgain, case .deck(.keyShare) = action { return .holeCardsReady(handID: "withheld") }
            return action
        }
        try e.send(.deal, as: e[0])
        try e.input(.tick(elapsed: HoldEm.protocolStallTimeout))
        try e.input(.tick(elapsed: HoldEm.protocolStallTimeout))
        XCTAssertFalse(e.state.isOver)
        try e.leave(e[1])
        XCTAssertEqual(HoldEm.result(e.state)?.winners, [e[0]])
    }

    /// A key share computed just before the hand moved on to publishing keys is dropped quietly (no toast on an
    /// honest phone right after "Hand cancelled — a card didn't decrypt").
    func testLateKeyShareDuringVerificationIsDroppedQuietly() throws {
        var d = Driver(3, seed: 53)
        try d.send(.deal, as: d[0])
        try d.actPassively(times: 12)
        XCTAssertEqual(d.state.phase, .handComplete)
        d.paused = [d[2]]
        try d.input(.tick(elapsed: HoldEm.handCompleteDelay))
        XCTAssertEqual(d.state.phase, .verifying)
        let before = try GameCoding.encode(d.state)
        XCTAssertEqual(try HoldEm.reduce(&d.state, .action(.deck(.keyShare(card: 30, key: BigUInt(5))), from: d[1])), [])
        XCTAssertEqual(try GameCoding.encode(d.state), before)
        // Other out-of-phase steps are still refused with the protocol's message.
        XCTAssertThrowsError(try HoldEm.reduce(&d.state, .action(.deck(.lockedDeck([])), from: d[1]))) {
            XCTAssertEqual(($0 as? GameError)?.message, "That deck step is not expected now")
        }
    }

    // MARK: Action clock

    func testActionClockChecksOrFoldsForAnAbsentPlayer() throws {
        var sim = makeSim(3, seed: 50)
        try sim.deal()
        XCTAssertEqual(sim.phase, .preflop)
        XCTAssertEqual(sim.scheduledTick, HoldEm.actionClock)
        XCTAssertEqual(sim.publicView().timer, HoldEm.TimerView(label: "Time to act", seconds: HoldEm.actionClock))
        try sim.send(.call, as: sim[0])                 // under the gun (the dealer, 3-handed) limps
        XCTAssertEqual(sim.publicView().actor, sim[1])  // small blind, facing 10 more
        // A clock started before someone acted is stale and does nothing.
        var copy = sim.state
        copy.timer = .actionClock(count: copy.actionCount - 1)
        XCTAssertEqual(try HoldEm.reduce(&copy, .tick(elapsed: HoldEm.actionClock)), [])
        XCTAssertEqual(HoldEm.publicView(copy).actor, sim[1])
        XCTAssertEqual(HoldEm.publicView(copy).seats, sim.publicView().seats)
        // The small blind's time runs out: facing a bet, they fold.
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.publicView().seat(sim[1])?.status, .folded)
        XCTAssertEqual(sim.publicView().seat(sim[1])?.lastAction, "Fold (time)")
        XCTAssertEqual(sim.publicView().headline, "Ben ran out of time and folds")
        XCTAssertTrue(sim.effects.contains(.haptic(.warning, players: [sim[1]])))
        // The big blind's time runs out with nothing to call: they check, and the flop comes.
        XCTAssertEqual(sim.publicView().actor, sim[2])
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.phase, .flop)
        XCTAssertEqual(sim.publicView().community.count, 3)
        XCTAssertEqual(sim.publicView().seat(sim[2])?.status, .active)
        XCTAssertEqual(sim.scheduledTick, HoldEm.actionClock, "a fresh clock for the flop")
        XCTAssertEqual(sim.publicView().seats.reduce(0) { $0 + $1.chips } + sim.publicView().pot, 3000)
    }

    // MARK: Showdown stalls and sitting back in

    /// Reaches the showdown of a 3-player hand with Cleo's phone frozen just before it.
    func frozenAtShowdown(seed: UInt64) throws -> Driver {
        var d = Driver(3, seed: seed)
        try d.send(.deal, as: d[0])
        try d.actPassively(times: 9)
        XCTAssertEqual(d.state.phase, .river)
        d.paused = [d[2]]
        try d.actPassively(times: 3)
        XCTAssertEqual(d.state.phase, .showdown)
        return d
    }

    func testRefusingToShowAtShowdownForfeitsInsteadOfCancellingTheHand() throws {
        var d = try frozenAtShowdown(seed: 41)
        let (ava, ben, cleo) = (d[0], d[1], d[2])
        try d.input(.tick(elapsed: HoldEm.protocolStallTimeout))   // the others revealed since: wait again
        XCTAssertEqual(d.state.phase, .showdown)
        try d.input(.tick(elapsed: HoldEm.protocolStallTimeout))
        XCTAssertEqual(d.state.phase, .handComplete, "the pot is decided between the players who showed")
        XCTAssertTrue(d.effects.contains(.announce("Cleo didn't show their cards and forfeits")))
        let view = d.view
        XCTAssertEqual(view.seat(cleo)?.status, .folded)
        XCTAssertEqual(view.seat(cleo)?.lastAction, "Didn't show")
        XCTAssertNil(view.seat(cleo)?.revealedHand)
        XCTAssertEqual(view.seat(cleo)?.isSittingOut, true)
        XCTAssertNotNil(view.seat(ava)?.revealedHand)
        XCTAssertNotNil(view.seat(ben)?.revealedHand)
        XCTAssertEqual(view.seats.reduce(0) { $0 + $1.chips }, 3000)
        XCTAssertEqual(view.seat(cleo)?.chips, 980, "her big blind is lost, nothing is refunded")
        XCTAssertFalse(view.lastHand?.cancelled ?? true)

        // Sitting back in: only a sat-out player may, and they are dealt in again from the next hand.
        XCTAssertThrowsError(try d.send(.sitIn, as: ava)) { XCTAssertEqual(($0 as? GameError)?.message, "You're already at the table") }
        d.paused = []
        try d.send(.sitIn, as: cleo)
        XCTAssertTrue(d.effects.contains(.announce("Cleo is back at the table")))
        XCTAssertEqual(d.view.seat(cleo)?.isSittingOut, false)
        try d.input(.tick(elapsed: HoldEm.handCompleteDelay))
        XCTAssertEqual(d.state.phase, .waiting)
        XCTAssertEqual(d.view.lastHand?.verification, .pending, "Cleo's phone published its keys after all")
        try d.input(.tick(elapsed: HoldEm.autoDealDelay))
        XCTAssertEqual(d.state.deck?.players.count, 3)
        XCTAssertEqual(d.state.phase, .preflop)
    }

    func testSatOutPlayersRankBehindPlayersStillAtTheTable() throws {
        var d = try frozenAtShowdown(seed: 42)
        try d.input(.tick(elapsed: HoldEm.protocolStallTimeout))
        try d.input(.tick(elapsed: HoldEm.protocolStallTimeout))
        XCTAssertEqual(d.view.seat(d[2])?.isSittingOut, true)
        // Give the sat-out player the biggest stack: they still rank behind everyone still playing.
        let fromAva = d.state.table.seats[0].chips - 1
        d.state.table.seats[0].chips -= fromAva
        d.state.table.seats[2].chips += fromAva
        try d.send(.endGame, as: d[0])
        let result = try XCTUnwrap(HoldEm.result(d.state))
        XCTAssertEqual(result.standings.map(\.playerID), [d[1], d[0], d[2]])
        XCTAssertEqual(result.standings.last?.detail, "Sat out")
        XCTAssertEqual(result.standings.last?.score, d.state.table.seats[2].chips)
        XCTAssertEqual(result.headline, "Ben wins with \(d.state.table.seats[1].chips) chips")
    }

    // MARK: Summaries

    func testReturnedUncalledChipsAreNotCountedAsWinnings() throws {
        var d = Driver(3, seed: 43)
        d.state.table.seats[0].chips = 300   // Ava is short
        d.state.table.seats[2].chips = 1700
        try d.send(.deal, as: d[0])
        try d.send(.allIn, as: d[0])          // Ava all-in for 300
        try d.send(.allIn, as: d[1])          // Ben re-shoves 1000
        try d.send(.fold, as: d[2])           // Cleo folds her big blind
        XCTAssertTrue(d.state.runOut)
        XCTAssertTrue(d.view.seat(d[0])?.revealedHand != nil && d.view.seat(d[1])?.revealedHand != nil)
        XCTAssertNil(d.view.seat(d[2])?.revealedHand, "a folded hand is never shown")
        for _ in 0..<4 where d.state.runOut && d.state.phase.isBetting { try d.input(.tick(elapsed: HoldEm.runOutDelay)) }
        XCTAssertEqual(d.state.phase, .handComplete)
        // Main pot: 300 + 300 + Cleo's 20 = 620. Ben's other 700 simply goes back to him.
        let won = d.view.seats.compactMap(\.won)
        XCTAssertEqual(won.reduce(0, +), 620, "\(d.view.seats.map { ($0.playerID, $0.won ?? 0) })")
        XCTAssertFalse(d.view.lastHand!.lines.contains { $0.won == 700 || $0.won == 1320 })
        XCTAssertEqual(d.view.seats.reduce(0) { $0 + $1.chips }, 3000)
        XCTAssertFalse(d.view.headline.hasPrefix(" "), d.view.headline)
    }

    func testHandsAreTabledAndTheBoardRunsOutStreetByStreet() throws {
        var sim = makeSim(3, seed: 44)
        try sim.deal()
        try sim.send(.allIn, as: sim[0])
        try sim.send(.call, as: sim[1])
        try sim.send(.fold, as: sim[2])
        var boards: [Int] = []
        while sim.state.runOut && sim.phase.isBetting {
            boards.append(sim.publicView().community.count)
            let shown = sim.publicView().seats.filter { $0.revealedHand != nil }.map(\.playerID)
            XCTAssertEqual(shown, [sim[0], sim[1]])
            XCTAssertNotNil(sim.publicView().seat(sim[0])?.handName, "best hand so far is named")
            XCTAssertNil(sim.publicView().actor)
            try sim.fireScheduledTick()
        }
        XCTAssertEqual(boards, [3, 4], "flop, pause, turn, pause, river")
        XCTAssertEqual(sim.phase, .handComplete)
        XCTAssertEqual(sim.publicView().community.count, 5)
    }

    // MARK: Payload

    func testTheFullTranscriptIsSentOnceAndCapturedForTheAudit() throws {
        var h = Harness(3, seed: 45)
        _ = h.send(.deal, as: h[0])
        while let actor = h.view.actor, let legal = h.view.legal { _ = h.send(legal.canCheck ? .check : .call, as: actor) }
        XCTAssertEqual(h.state.phase, .handComplete)
        h.fireTick()
        XCTAssertEqual(h.state.phase, .waiting)
        let deck = try XCTUnwrap(h.view.verificationDeck)
        for p in h.players { XCTAssertEqual(h.locals[p.id]!.auditDeck?.handID, deck.handID, "captured by autoActions") }
        XCTAssertEqual(HoldEm.audit(deck), .verified)
        _ = h.send(.verificationReport(handID: deck.handID, ok: true, culprits: []), as: h[1])
        XCTAssertNil(h.view.verificationDeck, "every phone already has it: later views stay small")
        XCTAssertEqual(h.view.lastHand?.verification, .verified)
        XCTAssertEqual(h.transcriptSends[deck.handID], 1)
        XCTAssertLessThan(h.lastPublic!.count, 4000)
        // A later report still counts (a failure overrides), and the captured copy stays for slow phones.
        _ = h.send(.verificationReport(handID: deck.handID, ok: false, culprits: [h[2]]), as: h[0])
        XCTAssertEqual(h.view.lastHand?.verification, .failed(culprits: [h[2]]))
        XCTAssertEqual(h.locals[h[2]]!.auditDeck?.handID, deck.handID)
        XCTAssertEqual(h.unexpected, [])
    }

    /// Before: every key share re-sent the deck to every phone still owing shares (≈ 60 × 5 copies to deal
    /// 6 players). Now a phone gets the deck once per step it has to take.
    func testPrivateViewsCarryTheDeckOncePerStep() throws {
        var h = Harness(6, seed: 46)
        h.recordViews = true
        _ = h.send(.deal, as: h[0])
        XCTAssertEqual(h.state.phase, .preflop)
        for p in h.players {
            let withDeck = h.recorded.filter { $0.to == p.id && $0.json.contains("\"handID\"") }.count
            // commit, shuffle turn, lock turn, owe hole-card shares, read my cards.
            XCTAssertLessThanOrEqual(withDeck, 5, "\(p.name) got the deck \(withDeck) times")
        }
        XCTAssertEqual(h.unexpected, [])
    }

    func testEndingTheGameDuringTheSummaryRecordsWhoWasKnockedOut() throws {
        var d = Driver(3, seed: 47)
        try d.send(.deal, as: d[0])
        try d.actPassively(times: 12)
        XCTAssertEqual(d.state.phase, .handComplete)
        // Pretend Ben lost everything this hand.
        d.state.table.seats[2].chips += d.state.table.seats[1].chips
        d.state.table.seats[1].chips = 0
        try d.send(.endGame, as: d[0])
        let result = try XCTUnwrap(HoldEm.result(d.state))
        XCTAssertEqual(result.standings.last?.playerID, d[1])
        XCTAssertEqual(result.standings.last?.detail, "Knocked out in hand 1")
    }

    func testBetweenHandsTheHeaderShowsTheNextHandsBlinds() throws {
        var sim = makeSim(2, seed: 48)
        XCTAssertEqual(sim.publicView().blinds, BlindLevel(small: 10, big: 20))
        XCTAssertEqual(sim.publicView().handsUntilBlindsRise, 10)
        try sim.deal()
        for hand in 1...10 {
            try sim.playHand(.custom { _, legal in legal.canCheck ? .check : .fold })
            try sim.finishHandAndVerify()
            XCTAssertEqual(sim.phase, .waiting)
            XCTAssertEqual(sim.publicView().handsUntilBlindsRise, hand == 10 ? 10 : 10 - hand)
            if hand < 10 { try sim.fireScheduledTick() }
        }
        XCTAssertEqual(sim.publicView().blinds, BlindLevel(small: 20, big: 40), "the next hand's level")
    }

    // MARK: Information leaks

    /// Over several hands with folds and showdowns: no public view (before the hand is over) contains a card,
    /// key or ciphertext, and no player's private view ever contains another player's secret — their main keys,
    /// their per-card keys for their own hole cards (unless those cards were turned over at showdown), or any
    /// plaintext card.
    func testNoViewEverLeaksAnotherPlayersSecrets() throws {
        var h = Harness(4, seed: 49)
        h.recordViews = true
        var checkedPrivate = 0, checkedPublic = 0
        for handIndex in 0..<3 {
            h.recorded = []
            if handIndex == 0 { _ = h.send(.deal, as: h[0]) } else { h.fireTick() }
            let deck = try XCTUnwrap(h.state.deck)
            let hand = deck.handID
            var folders: Set<PlayerID> = []
            var first = true
            while let actor = h.view.actor, let legal = h.view.legal {
                if first { folders.insert(actor); first = false; _ = h.send(.fold, as: actor) }
                else { _ = h.send(legal.canCheck ? .check : .call, as: actor) }
            }
            XCTAssertEqual(h.state.phase, .handComplete)
            var secrets: [PlayerID: PlayerSecrets] = [:]
            var holes: [PlayerID: [Card]] = [:]
            for p in h.players {
                secrets[p.id] = try XCTUnwrap(h.locals[p.id]!.deckClient.secrets)
                holes[p.id] = try XCTUnwrap(h.locals[p.id]!.holeCards(for: hand))
            }
            let showdownOrder: [HoldEm.Phase] = [.showdown, .handComplete, .verifying]
            for view in h.recorded where view.hand == hand && view.phase != .verifying {
                let beforeShowdown = !showdownOrder.contains(view.phase)
                for (i, owner) in h.players.map(\.id).enumerated() {
                    let s = secrets[owner]!
                    let ownKeys = [s.cardKeys[2 * i], s.cardKeys[2 * i + 1]].map { "\"\($0.description)\"" }
                    let mainKeys = [s.key.e, s.key.d].map { "\"\($0.description)\"" }
                    let cardCodes = holes[owner]!.map { "\"\($0.code)\"" }
                    let cardsMayShow = !beforeShowdown && !folders.contains(owner)
                    if let to = view.to {
                        guard to != owner else { continue }
                        checkedPrivate += 1
                        for k in mainKeys { XCTAssertFalse(view.json.contains(k), "\(owner)'s main key reached \(to)") }
                        if !cardsMayShow {
                            for k in ownKeys { XCTAssertFalse(view.json.contains(k), "\(owner)'s hole-card key reached \(to) in \(view.phase)") }
                        }
                        for c in cardCodes { XCTAssertFalse(view.json.contains(c), "\(owner)'s card in \(to)'s private view") }
                    } else {
                        checkedPublic += 1
                        // Earlier hands' boards and shown cards in the history are public: leave them out.
                        var pub = try GameCoding.decode(HoldEm.PublicView.self, from: Data(view.json.utf8))
                        pub.history = pub.history.filter { $0.handID == hand }
                        let json = String(decoding: try GameCoding.encode(pub), as: UTF8.self)
                        for k in mainKeys + ownKeys { XCTAssertFalse(json.contains(k), "a key in the public view (\(view.phase))") }
                        if !cardsMayShow {
                            for c in cardCodes { XCTAssertFalse(json.contains(c), "\(owner)'s card in the public view (\(view.phase))") }
                        }
                        if beforeShowdown {
                            for key in ["\"keyShares\"", "\"releasedKeys\"", "\"verificationDeck\"", "\"lockRounds\""] {
                                XCTAssertFalse(json.contains(key), "\(key) in the public view (\(view.phase))")
                            }
                        }
                    }
                }
            }
            h.fireTick()   // summary → keys published → waiting
            XCTAssertEqual(h.state.phase, .waiting)
        }
        XCTAssertGreaterThan(checkedPrivate, 100)
        XCTAssertGreaterThan(checkedPublic, 100)
        XCTAssertEqual(h.unexpected, [])
    }

    // MARK: Production group traffic

    func testThreePlayerHandTrafficOnThe1024BitGroup() throws {
        HoldEm.configuration = .standard
        defer { HoldEm.configuration = .fast }
        var h = Harness(3, seed: 70)
        HoldEm.configuration = .standard
        h.state = HoldEm.initialState(players: h.players, seed: 70)
        _ = h.send(.deal, as: h[0])
        XCTAssertEqual(h.state.group, .oakley1024)
        XCTAssertEqual(h.state.phase, .preflop)
        while let actor = h.view.actor, let legal = h.view.legal { _ = h.send(legal.canCheck ? .check : .call, as: actor) }
        XCTAssertEqual(h.state.phase, .handComplete)
        h.fireTick()
        XCTAssertEqual(h.state.phase, .waiting)
        let transcript = try GameCoding.encode(try XCTUnwrap(h.view.verificationDeck)).count
        print("HoldEm traffic (1024-bit, 3 players, one hand): private views \(h.privateBytes / 1000) KB total, largest \(h.maxPrivate / 1000) KB; public views during the hand ≤ \(h.maxPublicInHand / 1000) KB; transcript \(transcript / 1000) KB sent \(h.transcriptSends.values.max() ?? 0)×")
        XCTAssertLessThan(h.maxPublicInHand, 8_000, "the public view does not grow with the group")
        XCTAssertLessThan(h.maxPrivate, 64_000)
        XCTAssertLessThan(h.privateBytes, 1_000_000)
        XCTAssertEqual(h.unexpected, [])
    }
}

/// Regression for the rare fuzz failure "only players still in show cards" (HoldEmFuzzTests, six players with
/// leaves): during an all-in run-out every hand is tabled; if a player who already sent their river key share
/// leaves while another phone is still working on it, the hand goes on without them (they fold) — and their
/// tabled cards used to stay on show next to a folded seat.
final class HoldEmRunOutLeaveTests: XCTestCase {
    func testAPlayerWhoLeavesDuringARunOutStopsShowingTheirHand() throws {
        var h = Harness(3, seed: 5)
        h.fireTick()                                              // first deal
        XCTAssertEqual(h.state.phase, .preflop)
        while let actor = h.view.actor, let legal = h.view.legal {
            XCTAssertTrue(h.send(legal.canRaise ? .allIn : .call, as: actor))
        }
        XCTAssertTrue(h.state.runOut)
        while h.state.board.count < 4 { h.fireTick() }           // flop, turn (hands are tabled)
        let leaver = h[0], slow = h[2]
        XCTAssertNotNil(h.view.seat(leaver)?.revealedHand)
        h.paused.insert(slow)                                     // still working on the river share
        h.fireTick()                                              // river requested
        XCTAssertEqual(h.state.boardPositions.count, 5)
        XCTAssertEqual(h.state.board.count, 4)
        h.leave(leaver)
        h.checkInvariants()
        XCTAssertEqual(h.view.seat(leaver)?.status, .folded)
        XCTAssertNil(h.view.seat(leaver)?.revealedHand)
        h.paused.remove(slow)
        h.runAuto()
        XCTAssertEqual(h.state.board.count, 5)
        h.checkInvariants()
        XCTAssertEqual(h.unexpected, [])
    }
}
