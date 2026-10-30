import XCTest
import GameCore
import Cards
import MentalPoker
@testable import HoldEm

/// Step-by-step host + clients, like `GameSimulator`, but it records every view and can pause phones.
struct Driver {
    var state: HoldEm.State
    let players: [PlayerInfo]
    var locals: [PlayerID: HoldEm.LocalState]
    /// Phones whose auto actions are not run (slow, or about to disconnect).
    var paused: Set<PlayerID> = []
    var departed: Set<PlayerID> = []
    /// Rewrites a phone's automatic actions (a cheating phone).
    var tamper: ((PlayerID, HoldEm.Action) -> HoldEm.Action)?
    var effects: [GameEffect] = []
    var publicJSON: [(phase: HoldEm.Phase, json: String)] = []
    var privateJSON: [(player: PlayerID, json: String)] = []

    init(_ count: Int, seed: UInt64 = 42) {
        HoldEm.configuration = .fast
        let players = [PlayerInfo].sample(count)
        self.players = players
        state = HoldEm.initialState(players: players, seed: seed)
        locals = Dictionary(uniqueKeysWithValues: players.map { ($0.id, HoldEm.makeLocalState(me: $0.id, players: players)) })
        record()
    }

    subscript(i: Int) -> PlayerID { players[i].id }
    var view: HoldEm.PublicView { HoldEm.publicView(state) }

    mutating func record() {
        publicJSON.append((state.phase, String(decoding: try! GameCoding.encode(HoldEm.publicView(state)), as: UTF8.self)))
        for p in players {
            privateJSON.append((p.id, String(decoding: try! GameCoding.encode(HoldEm.privateView(state, for: p.id)), as: UTF8.self)))
        }
    }

    mutating func input(_ input: GameInput<HoldEm.Action>) throws {
        effects += try HoldEm.reduce(&state, input)
        record()
        runAuto()
    }

    mutating func send(_ action: HoldEm.Action, as player: PlayerID) throws { try input(.action(action, from: player)) }
    mutating func leave(_ player: PlayerID) throws { departed.insert(player); try input(.playerLeft(player)) }

    mutating func runAuto() {
        for _ in 0..<64 {
            var any = false
            for p in players where !paused.contains(p.id) && !departed.contains(p.id) {
                var local = locals[p.id]!
                let actions = HoldEm.autoActions(local: &local, me: p.id, publicView: HoldEm.publicView(state),
                                                 privateView: HoldEm.privateView(state, for: p.id))
                locals[p.id] = local
                for var a in actions {
                    any = true
                    if let tamper { a = tamper(p.id, a) }
                    if let e = try? HoldEm.reduce(&state, .action(a, from: p.id)) { effects += e }
                    record()
                }
            }
            if !any { return }
        }
    }

    mutating func actPassively(times: Int) throws {
        for _ in 0..<times {
            guard let actor = view.actor, let legal = view.legal else { return }
            try send(legal.canCheck ? .check : .call, as: actor)
        }
    }

    func hole(_ player: PlayerID) -> [Card]? { locals[player]!.holeCards(for: state.deck?.handID) }
}

final class HoldEmProtocolTests: XCTestCase {
    override func setUp() {
        super.setUp()
        HoldEm.configuration = .fast
    }

    override func tearDown() {
        HoldEm.configuration = .standard
        super.tearDown()
    }

    func assertRejects(_ d: inout Driver, _ action: HoldEm.Action, as player: PlayerID, _ message: String,
                       file: StaticString = #filePath, line: UInt = #line) {
        let before = try! GameCoding.encode(d.state)
        XCTAssertThrowsError(try HoldEm.reduce(&d.state, .action(action, from: player)), file: file, line: line) { e in
            XCTAssertEqual((e as? GameError)?.message, message, file: file, line: line)
        }
        XCTAssertEqual(try! GameCoding.encode(d.state), before, "state must be unchanged", file: file, line: line)
    }

    func assertIgnored(_ d: inout Driver, _ action: HoldEm.Action, as player: PlayerID,
                       file: StaticString = #filePath, line: UInt = #line) {
        let before = try! GameCoding.encode(d.state)
        XCTAssertEqual(try HoldEm.reduce(&d.state, .action(action, from: player)), [], file: file, line: line)
        XCTAssertEqual(try! GameCoding.encode(d.state), before, "state must be unchanged", file: file, line: line)
    }

    // MARK: Off the main thread

    /// Once the view installs its handler, a phone's shuffle and lock rounds are computed in the background:
    /// `autoActions` sends nothing for them at first, then sends the result when asked again, and the hand deals.
    @MainActor
    func testRoundsComputedInTheBackgroundAreSentWhenReady() async throws {
        var d = Driver(2, seed: 21)
        let worker = d.locals[d[0]]!.rounds
        var finished = expectation(description: "shuffle computed")
        worker.computeInBackground { finished.fulfill() }
        try d.send(.deal, as: d[0])
        XCTAssertEqual(d.state.deck?.phase, .shuffle(turn: 0), "nothing sent while the shuffle is computing")
        await fulfillment(of: [finished], timeout: 10)
        finished = expectation(description: "lock computed")
        d.runAuto()
        XCTAssertEqual(d.state.deck?.phase, .lock(turn: 0))
        await fulfillment(of: [finished], timeout: 10)
        d.runAuto()
        XCTAssertEqual(d.state.phase, .preflop)
        XCTAssertNotNil(d.hole(d[0]))
        XCTAssertNotNil(d.hole(d[1]))
    }

    // MARK: Information leaks

    func testPublicViewNeverLeaksHiddenInformation() throws {
        var d = Driver(3, seed: 17)
        try d.send(.deal, as: d[0])
        XCTAssertEqual(d.state.phase, .preflop)
        let deck = try XCTUnwrap(d.state.deck)
        var secretsHex: [String] = []
        for p in d.players {
            let secrets = try XCTUnwrap(d.locals[p.id]!.deckClient.secrets)
            secretsHex += ([secrets.key.e, secrets.key.d] + secrets.cardKeys).map(hex)
        }
        let hole = Dictionary(uniqueKeysWithValues: d.players.map { ($0.id, d.hole($0.id)!) })
        let deckHex = (deck.deck + deck.shuffleRounds.flatMap { $0 } + deck.lockRounds.flatMap { $0 }).map(hex)
        try d.actPassively(times: 3)   // pre-flop, then into the flop
        try d.actPassively(times: 6)   // flop and turn
        try d.actPassively(times: 3)   // river: the last check triggers the showdown
        XCTAssertEqual(d.state.phase, .handComplete)

        var checked = 0
        for (phase, json) in d.publicJSON where phase != .showdown && phase != .handComplete && phase != .verifying {
            checked += 1
            for k in ["\"keyShares\"", "\"cardKeys\"", "\"shuffleRounds\"", "\"lockRounds\"", "\"verificationDeck\"", "\"deck\""] {
                XCTAssertFalse(json.contains(k), "public view in \(phase) contains \(k)")
            }
            for (player, cards) in hole {
                for card in cards {
                    XCTAssertFalse(json.contains("\"\(card.code)\""), "\(player)'s \(card) leaked in \(phase)")
                }
            }
            for h in deckHex + secretsHex { XCTAssertFalse(json.contains(h), "ciphertext or key leaked in \(phase)") }
        }
        XCTAssertGreaterThan(checked, 20)
        // Private views carry only the encrypted deck: never another player's (or even my own) plaintext cards.
        for (player, json) in d.privateJSON {
            for (owner, cards) in hole where owner != player {
                for card in cards where !d.view.community.contains(card) {
                    XCTAssertFalse(json.contains("\"\(card.code)\""))
                }
            }
            for h in secretsHex.prefix(2) { XCTAssertFalse(json.contains(h), "a main key leaked") }
        }
    }

    func testPrivateViewCarriesTheDeckOnlyWhenNeeded() throws {
        var sim = makeSim(4, seed: 31)
        XCTAssertTrue(sim.ids.allSatisfy { sim.privateView(for: $0).deck == nil })
        try sim.deal()
        XCTAssertEqual(sim.phase, .preflop)
        XCTAssertTrue(sim.ids.allSatisfy { sim.privateView(for: $0).deck == nil }, "no protocol work while betting")
        let actor = sim.publicView().actor!
        XCTAssertNotNil(sim.privateView(for: actor).legal)
        XCTAssertTrue(sim.ids.filter { $0 != actor }.allSatisfy { sim.privateView(for: $0).legal == nil })
        XCTAssertEqual(sim.privateView(for: sim[2]).seat, 2)
        // Mid-protocol: on a fresh state each phone gets the deck only while it owes a commitment.
        let players = [PlayerInfo].sample(3)
        var state = HoldEm.initialState(players: players, seed: 2)
        _ = try HoldEm.reduce(&state, .action(.deal, from: players[0].id))
        XCTAssertNotNil(HoldEm.privateView(state, for: players[1].id).deck)
        XCTAssertEqual(HoldEm.privateView(state, for: players[1].id).deck?.shuffleRounds, [], "transcripts stripped")
        var client = DeckClient()
        for m in client.messages(me: players[1].id.rawValue, state: state.deck!) {
            _ = try HoldEm.reduce(&state, .action(.deck(m), from: players[1].id))
        }
        XCTAssertNil(HoldEm.privateView(state, for: players[1].id).deck, "committed: nothing to do until my turn")
    }

    func testClientRefusesAForeignGroup() throws {
        // A table on the test group: a phone configured for production refuses to take part.
        var sim = makeSim(2, seed: 1)
        HoldEm.configuration = .standard
        try sim.deal()
        XCTAssertEqual(sim.phase, .shuffling)
        XCTAssertEqual(sim.state.deck?.commitments.count, 0)
        HoldEm.configuration = .fast
    }

    // MARK: Players leaving

    func testLeaveMidShuffleCancelsHandAndNextHandGoesOnWithoutThem() throws {
        var d = Driver(3, seed: 5)
        d.paused = [d[2]]
        try d.send(.deal, as: d[0])
        XCTAssertEqual(d.state.phase, .shuffling)
        XCTAssertEqual(d.view.progressText, "Shuffling… collecting key commitments (2/3)")
        XCTAssertEqual(d.view.pot, 30, "blinds are posted")
        try d.leave(d[2])
        XCTAssertTrue(d.effects.contains(.announce("Hand cancelled — Cleo left")))
        XCTAssertEqual(d.state.phase, .waiting)
        XCTAssertEqual(d.view.seats.map(\.chips), [1000, 1000, 1000], "everyone's bets are returned")
        XCTAssertEqual(d.view.lastHand?.cancelled, true)
        XCTAssertEqual(d.view.lastHand?.verification, .skipped)
        XCTAssertNil(d.state.deck)
        // The next hand is dealt without them.
        try d.input(.tick(elapsed: HoldEm.autoDealDelay))
        XCTAssertEqual(d.state.phase, .preflop)
        XCTAssertEqual(d.state.deck?.players, [d[0].rawValue, d[1].rawValue])
        XCTAssertEqual(d.view.seat(d[2])?.status, .out)
        XCTAssertTrue(d.view.seat(d[2])?.isGone == true)
    }

    func testSlowPhoneLeavesDuringALaterShuffle() throws {
        var d = Driver(4, seed: 6)
        try d.send(.deal, as: d[0])
        XCTAssertEqual(d.state.phase, .preflop)
        try d.actPassively(times: 4)
        XCTAssertEqual(d.state.phase, .flop)
        // Next hand: Dev's phone is slow during the shuffle and then disconnects.
        try d.actPassively(times: 20)
        try d.input(.tick(elapsed: 6))
        XCTAssertEqual(d.state.phase, .waiting)
        d.paused = [d[3]]
        try d.input(.tick(elapsed: 4))
        XCTAssertEqual(d.state.phase, .shuffling)
        try d.leave(d[3])
        XCTAssertEqual(d.state.phase, .waiting)
        XCTAssertEqual(d.view.seats.reduce(0) { $0 + $1.chips }, 4000)
    }

    func testLeaveMidBettingFoldsThemAndLastPlayerWinsThePot() throws {
        var d = Driver(3, seed: 9)
        try d.send(.deal, as: d[0])
        // p1 (dealer, first to act) raises; p2 folds; p3 (big blind) disconnects while facing the raise.
        try d.send(.raise(to: 60), as: d[0])
        try d.send(.fold, as: d[1])
        XCTAssertEqual(d.view.actor, d[2])
        try d.leave(d[2])
        XCTAssertEqual(d.state.phase, .handComplete)
        XCTAssertEqual(d.view.seat(d[2])?.status, .folded)
        XCTAssertEqual(d.view.seat(d[2])?.lastAction, "Left")
        XCTAssertEqual(d.view.seat(d[0])?.won, 90)
        XCTAssertEqual(d.view.seat(d[0])?.chips, 1030)
        // Verification still runs; it is incomplete because Cleo never published her keys.
        try d.input(.tick(elapsed: HoldEm.handCompleteDelay))
        XCTAssertEqual(d.state.phase, .waiting)
        XCTAssertEqual(d.view.lastHand?.verification, .incomplete(missing: [d[2]]))
        let finalDeck = try XCTUnwrap(d.view.verificationDeck)
        XCTAssertEqual(HoldEm.audit(finalDeck), .incomplete(missing: [d[2]]))
    }

    func testFoldedPlayerCanLeaveWithoutStoppingTheHand() throws {
        var d = Driver(3, seed: 10)
        try d.send(.deal, as: d[0])
        try d.send(.fold, as: d[0])
        XCTAssertNotNil(d.state.deck?.releasedKeys[0], "the folder released their keys")
        try d.leave(d[0])
        XCTAssertEqual(d.state.phase, .preflop, "the hand goes on")
        try d.actPassively(times: 12)
        XCTAssertEqual(d.state.phase, .handComplete)
        XCTAssertEqual(d.view.community.count, 5, "community cards decrypt with the released keys")
        XCTAssertEqual(d.view.seats.reduce(0) { $0 + $1.chips }, 3000)
    }

    func testLeaveMidBettingMultiwayCancelsTheHand() throws {
        var d = Driver(4, seed: 12)
        try d.send(.deal, as: d[0])
        try d.send(.call, as: d[3])
        XCTAssertEqual(d.view.actor, d[0])
        try d.leave(d[1])   // small blind, still in, never released keys
        XCTAssertTrue(d.effects.contains(.announce("Hand cancelled — Ben left")))
        XCTAssertEqual(d.state.phase, .waiting)
        XCTAssertEqual(d.view.seats.map(\.chips), [1000, 1000, 1000, 1000])
        try d.input(.tick(elapsed: HoldEm.autoDealDelay))
        XCTAssertEqual(d.state.deck?.players.count, 3)
    }

    func testLeaveOnTheRiverWithTheBoardOutContinuesToShowdown() throws {
        var d = Driver(3, seed: 13)
        try d.send(.deal, as: d[0])
        try d.actPassively(times: 3 + 3 + 3)
        XCTAssertEqual(d.state.phase, .river)
        XCTAssertEqual(d.view.community.count, 5)
        try d.leave(d[d.players.firstIndex { $0.id != d.view.actor! }!])
        XCTAssertNotEqual(d.state.phase, .waiting, "no more of their keys are needed")
        try d.actPassively(times: 3)
        XCTAssertEqual(d.state.phase, .handComplete)
        XCTAssertEqual(d.view.seats.filter { $0.revealedHand != nil }.count, 2)
    }

    func testLeaveDuringShowdownAndVerification() throws {
        var d = Driver(3, seed: 14)
        try d.send(.deal, as: d[0])
        try d.actPassively(times: 9)
        XCTAssertEqual(d.state.phase, .river)
        d.paused = [d[2]]   // Cleo's phone hangs while revealing
        try d.actPassively(times: 3)
        XCTAssertEqual(d.state.phase, .showdown)
        try d.leave(d[2])
        XCTAssertEqual(d.state.phase, .handComplete, "the others' hands are compared without her")
        XCTAssertNil(d.view.seat(d[2])?.revealedHand)
        XCTAssertEqual(d.view.seats.reduce(0) { $0 + $1.chips }, 3000)
        // A player leaving during verification does not block it either.
        d.paused = [d[1]]
        try d.input(.tick(elapsed: HoldEm.handCompleteDelay))
        XCTAssertEqual(d.state.phase, .verifying)
        try d.leave(d[1])
        XCTAssertTrue(d.state.isOver, "only Ava is left")
        let result = try XCTUnwrap(HoldEm.result(d.state))
        XCTAssertEqual(result.winners, [d[0]])
        XCTAssertEqual(result.headline, "Ava wins — everyone else left")
        XCTAssertEqual(result.standings.last?.detail, "Left the table")
    }

    func testLeaveWhileTheSummaryIsShowing() throws {
        var d = Driver(4, seed: 16)
        try d.send(.deal, as: d[0])
        try d.actPassively(times: 16)
        XCTAssertEqual(d.state.phase, .handComplete)
        let chips = d.view.seats.map(\.chips)
        try d.leave(d[3])
        XCTAssertEqual(d.state.phase, .handComplete, "the pot is already awarded")
        XCTAssertEqual(d.view.seats.map(\.chips), chips)
        try d.input(.tick(elapsed: HoldEm.handCompleteDelay))
        XCTAssertEqual(d.state.phase, .waiting)
        XCTAssertEqual(d.view.lastHand?.verification, .incomplete(missing: [d[3]]))
        try d.input(.tick(elapsed: HoldEm.autoDealDelay))
        XCTAssertFalse(d.state.deck?.players.contains(d[3].rawValue) ?? true)
    }

    func testLeaveWhileWaitingAndDownToOnePlayer() throws {
        var sim = makeSim(3, seed: 15)
        try sim.playerLeft(sim[1])
        XCTAssertEqual(sim.phase, .waiting)
        XCTAssertFalse(sim.isOver)
        try sim.deal()
        XCTAssertEqual(sim.state.deck?.players, [sim[0].rawValue, sim[2].rawValue])
        try sim.playerLeft(sim[2])
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.winners, [sim[0]])
        XCTAssertEqual(sim.publicView().seat(sim[0])?.chips, 1000, "the abandoned hand's blinds were returned")
        // Leaving twice, or after the end, is ignored.
        try sim.playerLeft(sim[2])
    }

    // MARK: Illegal actions

    func testIllegalActions() throws {
        var d = Driver(3, seed: 20)
        let (ava, ben, cleo) = (d[0], d[1], d[2])
        assertRejects(&d, .check, as: ava, "Wait for the next hand")
        assertIgnored(&d, .deck(.commit(Data(count: 32))), as: ava)   // a stale automatic step: no toast
        assertRejects(&d, .check, as: PlayerID("stranger"), "Unknown player")
        d.paused = [cleo]
        try d.send(.deal, as: ava)
        assertRejects(&d, .call, as: ava, "Wait for the cards")
        assertRejects(&d, .deck(.shuffledDeck([])), as: ava, "That deck step is not expected now")
        assertRejects(&d, .deck(.commit(Data(count: 3))), as: cleo, "Malformed deck message: commitment size")
        assertRejects(&d, .holeCardsReady(handID: d.state.deck!.handID), as: ava, "Your cards haven't arrived yet")
        d.paused = []
        d.runAuto()
        XCTAssertEqual(d.state.phase, .preflop)
        let handID = d.state.deck!.handID
        assertIgnored(&d, .holeCardsReady(handID: "old"), as: ava)
        assertRejects(&d, .call, as: ben, "It's not your turn")
        assertRejects(&d, .check, as: ava, "You can't check — it's 20 to call")
        assertRejects(&d, .raise(to: 30), as: ava, "The minimum raise is to 40")
        assertRejects(&d, .raise(to: 5000), as: ava, "You only have 1000 chips")
        assertRejects(&d, .deck(.commit(Data(count: 32))), as: ava, "That deck step is not expected now")
        let release = d.locals[ava]!.deckClient.secrets.map { s in
            MentalPoker.releaseMessage(for: 0, state: d.state.deck!, secrets: s)!
        }!
        assertRejects(&d, .deck(release), as: ava, "Only a player who folded can hand over their keys")
        assertRejects(&d, .deal, as: ava, "A hand is already being played")
        assertRejects(&d, .deal, as: ben, "Only the host can deal")
        assertRejects(&d, .endGame, as: cleo, "Only the host can end the game")
        assertRejects(&d, .verificationReport(handID: "nope", ok: true, culprits: []), as: ben, "Unknown hand")
        XCTAssertEqual(d.state.deck?.handID, handID)
        try d.send(.call, as: ava)
        try d.leave(ben)
        assertRejects(&d, .fold, as: ben, "You have left this table")
        try d.send(.endGame, as: ava)
        assertRejects(&d, .check, as: cleo, "The game is over")
        XCTAssertNoThrow(try HoldEm.reduce(&d.state, .tick(elapsed: 4)))
    }

    func testDisputedCardCancelsTheHandAndVerificationNamesTheCheater() throws {
        var d = Driver(3, seed: 22)
        let ben = d[1]
        // Ben's phone lies about its key share for Ava's first hole card (deck position 0).
        d.tamper = { player, action in
            if player == ben, case .deck(.keyShare(card: 0, _)) = action { return .deck(.keyShare(card: 0, key: BigUInt(12345))) }
            return action
        }
        try d.send(.deal, as: d[0])
        // Ava's phone cannot decrypt the card and disputes it; the hand is cancelled and audited.
        XCTAssertNotNil(d.effects.firstIndex(of: .announce("Hand cancelled — a card didn't decrypt. Checking the deal…")))
        XCTAssertEqual(d.state.phase, .waiting, "verification ran and finished")
        XCTAssertEqual(d.view.seats.map(\.chips), [1000, 1000, 1000], "bets refunded")
        let finalDeck = try XCTUnwrap(d.view.verificationDeck)
        XCTAssertEqual(finalDeck.disputes[0], 0)
        XCTAssertEqual(HoldEm.audit(finalDeck), .failed(culprits: [ben]))
        XCTAssertEqual(d.view.lastHand?.verification, .pending)
        try d.send(.verificationReport(handID: finalDeck.handID, ok: false, culprits: [ben]), as: d[0])
        XCTAssertEqual(d.view.lastHand?.verification, .failed(culprits: [ben]))
        XCTAssertEqual(d.view.lastHand?.cancelled, true)
    }

    // MARK: Performance (production group)

    func testOneThreePlayerHandWithThe1024BitGroup() throws {
        HoldEm.configuration = .standard
        var sim = Sim(playerCount: 3, seed: 77)
        let start = Date()
        try sim.deal()
        XCTAssertEqual(sim.state.group, .oakley1024)
        let dealt = Date().timeIntervalSince(start)
        try sim.playHand(.passive)
        XCTAssertEqual(sim.phase, .handComplete)
        let played = Date().timeIntervalSince(start)
        try sim.finishHandAndVerify()
        XCTAssertEqual(sim.phase, .waiting)
        let published = Date().timeIntervalSince(start)
        let deck = try XCTUnwrap(sim.publicView().verificationDeck)
        let auditStart = Date()
        XCTAssertEqual(HoldEm.audit(deck), .verified)
        let audit = Date().timeIntervalSince(auditStart)
        let size = try GameCoding.encode(deck).count
        print(String(format: "HoldEm perf (1024-bit, 3 players, debug): shuffle+deal %.2fs, through showdown %.2fs, keys published %.2fs, audit %.2fs, final transcript %d bytes",
                     dealt, played, published, audit, size))
        XCTAssertLessThan(published + audit, 120, "generous ceiling for a debug build")
        HoldEm.configuration = .fast
    }
}

private func hex(_ value: BigUInt) -> String {
    let json = String(decoding: try! GameCoding.encode(value), as: UTF8.self)
    return json.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
}
