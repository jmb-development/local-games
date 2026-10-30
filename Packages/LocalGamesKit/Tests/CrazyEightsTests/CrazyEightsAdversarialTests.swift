import XCTest
import GameCore
import Cards
@testable import CrazyEights

// MARK: - Invariants checked after every input

/// What a client could legally send right now according to its own private view (the UI only offers these).
func viewSaysLegal(_ action: C8.Action, _ mine: C8.PrivateView) -> Bool {
    switch action {
    case let .play(card, suit):
        return mine.playable.contains(card) && (card.rank == .eight) == (suit != nil)
    case .draw: return mine.canDraw
    case .pass: return mine.canPass
    }
}

/// Every quoted string in a JSON document (keys and values), e.g. `10H` for a card. One pass, no parsing.
private func quotedStrings(in json: String) -> Set<Substring> {
    Set(json.split(separator: "\"", omittingEmptySubsequences: false).enumerated()
        .filter { $0.offset % 2 == 1 }.map(\.element))
}

/// The cards from `cards` whose code appears as a JSON string in `json`.
private func cardsNamed(in json: String, among cards: [Card]) -> [Card] {
    let strings = quotedStrings(in: json)
    return cards.filter { strings.contains(Substring($0.code)) }
}

/// Everything that must hold after any input: cards conserved, turn bookkeeping consistent, views agree with the
/// state, nobody is ever stuck, nothing hidden leaks, and views stay small.
func checkInvariants(_ s: C8.State, players: [PlayerID], _ label: @autoclosure () -> String, fullDeck: Bool = true,
                     encodeViews: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
    func check(_ ok: Bool, _ what: String) {
        if !ok { XCTFail("\(label()): \(what)", file: file, line: line) }
    }
    // Cards: every card exactly once, only seated players hold cards.
    var all = s.drawPile.cards + s.discardPile
    for id in s.seats { all += s.hands[id] ?? [] }
    check(Set(all).count == all.count, "every card at most once (\(all.count) cards, \(Set(all).count) unique)")
    if fullDeck { check(all.count == 52, "all 52 cards in play (got \(all.count))") }
    check(Set(s.hands.keys) == Set(s.seats), "hands only for seated players")
    check(!s.discardPile.isEmpty, "discard pile never empty")
    check(Set(s.seats).union(s.departed) == Set(players), "seats + departed = everyone")
    check(Set(s.seats).isDisjoint(with: s.departed), "nobody both seated and departed")
    check(s.seats.count == Set(s.seats).count, "no duplicate seats")
    if let top = s.discardPile.last, top.rank != .eight { check(s.currentSuit == top.suit, "suit follows a non-8 top") }
    if !s.seats.isEmpty { check(s.seats.indices.contains(s.turn), "turn \(s.turn) in range") }

    // Turn state.
    let over = s.winner != nil || s.isFinished
    let pub = C8.publicView(s)
    check(pub.isOver == over, "isOver")
    check((pub.currentPlayer == nil) == over, "a current player exactly while the game runs")
    check((C8.result(s) != nil) == s.isFinished, "result exactly when finished")
    if s.hasDrawnThisTurn {
        check(!over, "no drawn flag after the end")
        if let drawn = s.drawnCard, let current = pub.currentPlayer {
            check(s.hands[current]?.contains(drawn) == true, "drawn card is in the drawer's hand")
        } else {
            check(false, "hasDrawnThisTurn without a playable drawn card (the turn should have ended)")
        }
    } else {
        check(s.drawnCard == nil, "drawnCard only while hasDrawnThisTurn")
    }
    if s.endReason == .emptiedHand, let w = s.winner, s.seats.contains(w) {
        check(s.hands[w]?.isEmpty == true, "winner by emptied hand has no cards")
    }
    if over { check(s.endReason != nil, "an ended game has a reason") }

    // Public view mirrors the state and only counts hands.
    check(pub.seats == s.seats, "public seats")
    check(pub.cardCounts == s.seats.map { s.hands[$0]?.count ?? 0 }, "card counts")
    check(pub.cardCounts.reduce(0, +) + pub.drawPileCount + pub.discardCount == all.count, "public counts add up")
    check(pub.topCard == s.discardPile.last, "top card")
    check(pub.canDraw == C8.canDraw(s), "public canDraw")

    // Information: the public JSON names only the top card; each private JSON names only the owner's cards.
    let buried = Array(s.discardPile.dropLast())
    var hiddenFromEveryone = s.drawPile.cards + buried
    for id in s.seats { hiddenFromEveryone += s.hands[id] ?? [] }
    if encodeViews {
        guard let pubData = try? GameCoding.encode(pub) else { return check(false, "public view encodes") }
        check(pubData.count < 1_024, "public view is small (\(pubData.count) bytes)")
        let leaked = cardsNamed(in: String(decoding: pubData, as: UTF8.self), among: hiddenFromEveryone)
        check(leaked.isEmpty, "public view leaks \(leaked)")
    }
    for id in s.seats {
        for c in s.hands[id] ?? [] where pub.lastEvent.contains(c.description) && c != s.discardPile.last {
            check(false, "event text names a hidden card \(c)")
        }
    }

    for id in players + [PlayerID("ghost")] {
        let mine = C8.privateView(s, for: id)
        let hand = s.hands[id] ?? []
        check(mine.hand == hand.sortedBySuit, "\(id) hand sorted by suit then rank")
        check(Set(mine.playable).isSubset(of: Set(mine.hand)), "\(id) playable ⊆ hand")
        check(mine.playable == mine.hand.filter { Set(mine.playable).contains($0) }, "\(id) playable in hand order")
        if let missed = mine.missedDraw {
            check(id == s.lastActor && hand.contains(missed) && !over, "\(id) missed-draw card is their own, fresh")
        }
        if id == pub.currentPlayer {
            check(!mine.playable.isEmpty || mine.canDraw || mine.canPass, "\(id) is never stuck on their turn")
            check(mine.canPass == (s.hasDrawnThisTurn || (!C8.canDraw(s) && mine.playable.isEmpty)),
                  "\(id) may pass only after drawing, or when they can neither draw nor play")
            for c in mine.playable {
                check(C8.isPlayable(c, on: s.discardPile.last, currentSuit: s.currentSuit), "\(c) really playable")
            }
            check(mine.hasDrawnThisTurn == s.hasDrawnThisTurn, "\(id) hasDrawn")
            check(!(mine.canDraw && mine.hasDrawnThisTurn), "\(id) can't draw twice")
        } else {
            check(mine.playable.isEmpty && !mine.canDraw && !mine.canPass && !mine.hasDrawnThisTurn
                  && mine.drawnCard == nil, "\(id) can do nothing out of turn")
        }
        guard encodeViews else { continue }
        guard let data = try? GameCoding.encode(mine) else { return check(false, "private view encodes") }
        check(data.count < 1_024, "private view is small (\(data.count) bytes)")
        let leaked = cardsNamed(in: String(decoding: data, as: UTF8.self),
                                among: hiddenFromEveryone.filter { !hand.contains($0) })
        check(leaked.isEmpty, "\(id)'s private view leaks \(leaked)")
    }
}

/// Every action anyone could send (legal or not): each card in `player`'s hand with and without a suit, plus a
/// card they don't hold, draw and pass.
func candidateActions(_ s: C8.State, for player: PlayerID) -> [C8.Action] {
    var out: [C8.Action] = [.draw, .pass, .play(Card(.ace, .spades), declaredSuit: nil),
                            .play(Card(.eight, .hearts), declaredSuit: .clubs)]
    for c in s.hands[player] ?? [] {
        out.append(.play(c, declaredSuit: nil))
        for suit in Suit.allCases { out.append(.play(c, declaredSuit: suit)) }
    }
    return out
}

/// The moves the UI offers the current player: each playable card (an 8 with a random suit), draw, pass.
func offeredMoves(_ mine: C8.PrivateView, rng: inout GameRNG) -> [C8.Action] {
    var out: [C8.Action] = mine.playable.map { c in
        .play(c, declaredSuit: c.rank == .eight ? rng.element(of: Suit.allCases) : nil)
    }
    if mine.canDraw { out.append(.draw) }
    if mine.canPass { out.append(.pass) }
    return out
}

final class CrazyEightsAdversarialTests: XCTestCase {

    // MARK: Random fuzzing

    /// Random legal moves mixed with random junk from anyone (strangers and departed players included), random
    /// ticks with odd `elapsed` values and the occasional player leaving. Every rejection must be a `GameError`
    /// that leaves the state untouched, every view must agree with the reducer about what is legal, and every game
    /// must end.
    func testRandomFuzzingAlwaysEndsAndNeverBreaksInvariants() throws {
        var longest = 0, games = 0, wentOut = 0
        for players in [2, 3, 4, 5, 6] {
            for seed in UInt64(1)...6 {
                let (steps, reason) = try fuzzOneGame(players: players, seed: seed, leaveChance: seed % 2 == 0 ? 4 : 0)
                longest = max(longest, steps)
                games += 1
                if reason == .emptiedHand { wentOut += 1 }
            }
        }
        XCTAssertLessThan(longest, 6_000, "random games still end in a sensible number of moves")
        XCTAssertGreaterThan(wentOut, games / 2, "most random games end with someone going out (\(wentOut)/\(games))")
    }

    /// Returns the number of legal moves made and how the game ended.
    private func fuzzOneGame(players: Int, seed: UInt64, leaveChance: Int) throws -> (Int, C8.EndReason?) {
        var rng = GameRNG(seed: seed &* 1_000_003 &+ UInt64(players))
        var sim = GameSimulator<C8>(playerCount: players, seed: seed)
        let everyone = sim.ids
        let label = "\(players)p seed \(seed)"
        checkInvariants(sim.state, players: everyone, "\(label) start")
        var moves = 0
        var inputs = 0
        while sim.result == nil, inputs < 40_000 {
            inputs += 1
            let roll = rng.int(in: 0...999)
            if roll < 250 {
                // Junk or a random action from anyone. It must be accepted exactly when the sender's view says so.
                let who = rng.element(of: everyone + [PlayerID("ghost")])!
                let action = rng.element(of: candidateActions(sim.state, for: who))!
                let before = sim.state
                let legal = viewSaysLegal(action, sim.privateView(for: who))
                do {
                    try sim.send(action, as: who)
                    XCTAssertTrue(legal, "\(label): \(action) from \(who) was accepted but the view said no")
                    moves += 1
                } catch let error as GameError {
                    XCTAssertFalse(legal, "\(label): \(action) from \(who) rejected (\(error)) but the view said yes")
                    XCTAssertEqual(sim.state, before, "\(label): rejection changed the state")
                    XCTAssertFalse(error.message.contains("p1") || error.message.contains("ghost"),
                                   "messages never show raw IDs: \(error.message)")
                } catch {
                    XCTFail("\(label): non-GameError \(error)")
                }
            } else if roll < 270 {
                // A stray tick: only the celebration pause reacts to it.
                let before = sim.state
                let odd: [TimeInterval] = [0, -1, 0.01, 2.5, 1e9, .infinity, .nan]
                try sim.tick(rng.element(of: odd)!)
                if before.winner == nil { XCTAssertEqual(sim.state, before, "\(label): tick changed a running game") }
            } else if roll < 270 + leaveChance {
                let who = rng.element(of: everyone + [PlayerID("ghost")])!
                try sim.playerLeft(who)
            } else {
                let view = sim.publicView()
                if view.winner != nil {
                    try sim.fireScheduledTick()
                    XCTAssertNotNil(sim.result, "\(label): the celebration tick ends the game")
                    continue
                }
                guard let current = view.currentPlayer else {
                    XCTFail("\(label): running game without a current player"); break
                }
                let options = offeredMoves(sim.privateView(for: current), rng: &rng)
                guard let move = rng.element(of: options) else {
                    XCTFail("\(label): \(current) has no move"); break
                }
                try sim.send(move, as: current)
                moves += 1
            }
            checkInvariants(sim.state, players: everyone, "\(label) input \(inputs)", encodeViews: inputs % 3 == 0)
            if inputs % 97 == 0 { XCTAssertEqual(try sim.codableRoundTrip(), sim.state) }
        }
        let result = try XCTUnwrap(sim.result, "\(label) never ended")
        XCTAssertEqual(Set(result.standings.map(\.playerID)), Set(everyone), "\(label): everyone ranked once")
        XCTAssertEqual(result.standings.count, everyone.count)
        XCTAssertEqual(result.standings.first?.rank, 1)
        XCTAssertEqual(result.standings.map(\.rank), result.standings.map(\.rank).sorted())
        XCTAssertFalse(result.headline.contains("p1") || result.headline.isEmpty, result.headline)
        // Once over, nothing else is accepted and nothing changes.
        let final = sim.state
        for who in everyone {
            for action in candidateActions(final, for: who).prefix(6) {
                XCTAssertThrowsError(try sim.send(action, as: who))
            }
        }
        try sim.tick(1)
        try sim.playerLeft(everyone[0])
        XCTAssertEqual(sim.state, final)
        return (moves, sim.state.endReason)
    }

    // MARK: Leaving at every phase

    /// Plays bot games and, at every single point (start, mid-turn after a draw, between turns, during the
    /// celebration, after the end), forks the game and has the current player and one other player leave. The
    /// fork must stay consistent and still finish.
    func testPlayerLeavingAtEveryPointOfTheGame() throws {
        var sawDrawnState = false, sawCelebration = false, sawFinished = false
        for players in [2, 3, 4, 6] {
            for seed in [UInt64(3), 8] {
                var sim = GameSimulator<C8>(playerCount: players, seed: seed)
                let everyone = sim.ids
                var step = 0
                while true {
                    step += 1
                    let s = sim.state
                    if s.hasDrawnThisTurn { sawDrawnState = true }
                    if s.winner != nil && !s.isFinished { sawCelebration = true }
                    if s.isFinished { sawFinished = true }
                    let current = sim.publicView().currentPlayer
                    var leavers = [s.seats.isEmpty ? everyone[0] : s.seats[step % s.seats.count]]
                    if let current, current != leavers[0] { leavers.append(current) }
                    if let w = s.winner { leavers.append(w) }
                    for who in leavers {
                        var fork = sim
                        let label = "\(players)p seed \(seed) step \(step): \(who) leaves"
                        try fork.playerLeft(who)
                        checkInvariants(fork.state, players: everyone, label)
                        if s.isFinished {
                            XCTAssertEqual(fork.state, s, "\(label): leaving after the end changes nothing")
                        } else if s.seats.contains(who) {
                            XCTAssertFalse(fork.publicView().seats.contains(who), label)
                            XCTAssertThrowsError(try fork.send(.draw, as: who), label)
                        }
                        if s.winner != nil { XCTAssertNotNil(fork.result, "\(label): ends during celebration") }
                        if let w = s.winner {
                            XCTAssertEqual(fork.result?.winners, [w], "\(label): the winner keeps the win")
                        }
                        // The rest of the table can always finish.
                        var guardSteps = 0
                        while try botStep(&fork), guardSteps < 5_000 { guardSteps += 1 }
                        XCTAssertNotNil(fork.result, "\(label): game never finished")
                        if let result = fork.result {
                            XCTAssertEqual(Set(result.standings.map(\.playerID)), Set(everyone), label)
                            if s.seats.contains(who), s.winner == nil, !s.isFinished {
                                XCTAssertEqual(result.standings.first { $0.playerID == who }?.detail, "Left the game",
                                               label)
                            }
                        }
                    }
                    if sim.isOver { break }
                    _ = try botStep(&sim)
                    if step > 5_000 { XCTFail("bot game too long"); break }
                }
                XCTAssertNotNil(sim.result)
            }
        }
        XCTAssertTrue(sawDrawnState, "covered a player leaving right after a draw")
        XCTAssertTrue(sawCelebration, "covered a player leaving during the celebration")
        XCTAssertTrue(sawFinished, "covered a player leaving after the end")
    }

    func testEveryoneLeavingOneByOneInEveryOrder() throws {
        // 3 players, every leaving order, at the start and after a draw.
        let orders: [[Int]] = [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]]
        for afterDraw in [false, true] {
            for order in orders {
                var s = craftedState(hands: ["2C 3C", "4D 5D", "6S 7S"], top: "9H", drawPile: "KH QC JD 4S")
                let ids = s.seats
                if afterDraw { try act(&s, .draw, as: ids[0]) }
                var effects: [GameEffect] = []
                for (n, i) in order.enumerated() {
                    effects += try C8.reduce(&s, .playerLeft(ids[i]))
                    checkInvariants(s, players: ids, "order \(order) after \(n + 1) left", fullDeck: false)
                }
                let result = try XCTUnwrap(C8.result(s), "order \(order)")
                // Once two have left, the third is the last player standing; the final departure changes nothing.
                let survivor = ids[order[2]]
                XCTAssertEqual(result.winners, [survivor])
                XCTAssertEqual(result.standings.first { $0.playerID == survivor }?.detail,
                               C8.cardsLeftText(s.hands[survivor]?.count ?? -1))
                XCTAssertEqual(result.standings.count, 3)
                XCTAssertTrue(effects.contains(.haptic(.success, players: result.winners)),
                              "the last player standing gets the win haptic")
            }
        }
    }

    // MARK: Duplicate, stale and out-of-order actions

    func testDuplicateAndStaleActionsAreRejectedWithoutSideEffects() throws {
        var s = craftedState(hands: ["2H 3C 4C", "4H 5D 6D", "7H 8S 9S"], top: "9H", drawPile: "KS QC JD 2S 3S")
        let ava = s.seats[0], ben = s.seats[1], cleo = s.seats[2]

        func rejected(_ action: C8.Action, as player: PlayerID, file: StaticString = #filePath, line: UInt = #line) {
            let before = s
            XCTAssertThrowsError(try act(&s, action, as: player), file: file, line: line) { error in
                XCTAssertTrue(error is GameError, "\(error)", file: file, line: line)
            }
            XCTAssertEqual(s, before, file: file, line: line)
        }

        // A double-tapped card: the second copy arrives after the turn moved on.
        try act(&s, .play(card("2H"), declaredSuit: nil), as: ava)
        rejected(.play(card("2H"), declaredSuit: nil), as: ava)
        rejected(.pass, as: ava)
        rejected(.draw, as: ava)
        // Ben double-taps the draw pile: K♠ doesn't match 2♥, his turn ends; the second draw is stale.
        try act(&s, .draw, as: ben)
        XCTAssertEqual(C8.publicView(s).currentPlayer, cleo)
        rejected(.draw, as: ben)
        rejected(.pass, as: ben)
        // Cleo chooses to draw: Q♣ doesn't match either, so the turn wraps to Ava.
        try act(&s, .draw, as: cleo)
        XCTAssertEqual(C8.publicView(s).currentPlayer, ava)
        // Ava draws J♦ (no match), so Ben is up again with a fresh turn.
        try act(&s, .draw, as: ava)
        XCTAssertEqual(C8.publicView(s).currentPlayer, ben)
        XCTAssertTrue(C8.privateView(s, for: ben).canDraw, "a new turn allows a new draw")
        // Ben plays 4♥; a replay of an older action from Ava (her very first play) is rejected.
        try act(&s, .play(card("4H"), declaredSuit: nil), as: ben)
        rejected(.play(card("2H"), declaredSuit: nil), as: cleo)
        rejected(.play(card("4H"), declaredSuit: nil), as: cleo)
        // Cleo's 8 arrives twice with different suits: the first wins, the second is stale.
        try act(&s, .play(card("8S"), declaredSuit: .clubs), as: cleo)
        rejected(.play(card("8S"), declaredSuit: .hearts), as: cleo)
        XCTAssertEqual(s.currentSuit, .clubs)
        checkInvariants(s, players: [ava, ben, cleo], "after stale actions", fullDeck: false)
    }

    func testReplayingAGameIsDeterministicAndShiftedReplaysNeverTrap() throws {
        var sim = GameSimulator<C8>(playerCount: 4, seed: 61)
        var log: [(C8.Action, PlayerID)] = []
        var rng = GameRNG(seed: 5)
        while sim.result == nil, log.count < 3_000 {
            if sim.publicView().winner != nil { try sim.fireScheduledTick(); continue }
            let current = try XCTUnwrap(sim.publicView().currentPlayer)
            let move = try XCTUnwrap(rng.element(of: offeredMoves(sim.privateView(for: current), rng: &rng)))
            try sim.send(move, as: current)
            log.append((move, current))
        }
        XCTAssertNotNil(sim.result)

        // Same seed, same actions: same game, byte for byte.
        var replay = GameSimulator<C8>(playerCount: 4, seed: 61)
        for (action, player) in log { try replay.send(action, as: player) }
        try replay.fireScheduledTick()
        XCTAssertEqual(replay.state, sim.state)

        // Out of order (shifted by one, reversed, every other): each action either applies or is a GameError.
        let everyOther = log.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
        for variant in [Array(log.dropFirst()), Array(log.reversed()), everyOther] {
            var other = GameSimulator<C8>(playerCount: 4, seed: 61)
            for (action, player) in variant {
                let before = other.state
                do { try other.send(action, as: player) } catch is GameError {
                    XCTAssertEqual(other.state, before)
                }
                checkInvariants(other.state, players: other.ids, "out-of-order replay")
            }
        }
    }

    // MARK: Strangers

    func testUnknownAndDepartedPlayersCanDoNothing() throws {
        var sim = GameSimulator<C8>(playerCount: 3, seed: 17)
        let ghosts = [PlayerID("ghost"), PlayerID(""), PlayerID("P1"), PlayerID("p1 ")]
        let start = sim.state
        for ghost in ghosts {
            for action in candidateActions(sim.state, for: sim[0]) {
                XCTAssertThrowsError(try sim.send(action, as: ghost)) { error in
                    XCTAssertEqual((error as? GameError)?.message, "You're not playing in this game")
                }
            }
            XCTAssertEqual(C8.privateView(sim.state, for: ghost), C8.PrivateView.empty)
            try sim.playerLeft(ghost)
        }
        XCTAssertEqual(sim.state, start, "strangers leaving changes nothing")

        // A departed player's late actions bounce too, and leaving twice is harmless.
        let leaver = try XCTUnwrap(sim.publicView().currentPlayer)
        try sim.playerLeft(leaver)
        let afterLeave = sim.state
        for action in candidateActions(start, for: leaver) {
            XCTAssertThrowsError(try sim.send(action, as: leaver))
        }
        try sim.playerLeft(leaver)
        XCTAssertEqual(sim.state, afterLeave)
        checkInvariants(sim.state, players: sim.ids, "after a departed player's late actions")
    }

    // MARK: Timers

    func testEveryTimerPath() throws {
        let odd: [TimeInterval] = [0, -5, 0.001, C8.celebrationDelay, 1e12, .infinity, .nan]

        // 1. Ticks while nobody has won: ignored, no effects.
        var s = craftedState(hands: ["2H", "4D 5D", "6S 7S"], top: "9H", drawPile: "KH QC")
        let ids = s.seats
        let running = s
        for e in odd { XCTAssertEqual(try C8.reduce(&s, .tick(elapsed: e)), []) }
        XCTAssertEqual(s, running)

        // 2. The winning card schedules exactly one celebration tick; nothing else is accepted meanwhile.
        let effects = try act(&s, .play(card("2H"), declaredSuit: nil), as: ids[0])
        XCTAssertEqual(effects.filter { if case .scheduleTick = $0 { return true } else { return false } },
                       [.scheduleTick(after: C8.celebrationDelay)])
        let celebrating = s
        for who in ids {
            for action in candidateActions(celebrating, for: who) {
                XCTAssertThrowsError(try act(&s, action, as: who)) { XCTAssertEqual($0 as? GameError, .gameOver) }
            }
        }
        XCTAssertEqual(s, celebrating)
        checkInvariants(s, players: ids, "celebrating", fullDeck: false)

        // 3a. Any tick (even an odd elapsed value) ends the celebration, once.
        for e in odd {
            var t = celebrating
            XCTAssertEqual(try C8.reduce(&t, .tick(elapsed: e)), [])
            XCTAssertEqual(C8.result(t)?.winners, [ids[0]])
            let done = t
            XCTAssertEqual(try C8.reduce(&t, .tick(elapsed: e)), [])
            XCTAssertEqual(t, done, "late ticks are harmless")
        }
        // 3b. A loser leaving during the celebration ends it at once; the pending tick is then harmless.
        var l = celebrating
        XCTAssertEqual(try C8.reduce(&l, .playerLeft(ids[1])), [])
        XCTAssertEqual(C8.result(l)?.winners, [ids[0]])
        let left = l
        _ = try C8.reduce(&l, .tick(elapsed: C8.celebrationDelay))
        XCTAssertEqual(l, left)
        checkInvariants(l, players: ids, "loser left during celebration", fullDeck: false)
        // 3c. The winner leaving during the celebration keeps the win.
        var w = celebrating
        _ = try C8.reduce(&w, .playerLeft(ids[0]))
        XCTAssertEqual(C8.result(w)?.winners, [ids[0]])
        XCTAssertEqual(C8.result(w)?.standings.first?.detail, "No cards left")
        checkInvariants(w, players: ids, "winner left during celebration", fullDeck: false)

        // 4. Through the simulator, the way the host does it.
        var sim = GameSimulator<C8>(playerCount: 2, seed: 5)
        while sim.publicView().winner == nil, !sim.isOver { try botStep(&sim) }
        if sim.state.endReason == .emptiedHand {
            XCTAssertEqual(sim.scheduledTick, C8.celebrationDelay)
            try sim.fireScheduledTick()
            XCTAssertNil(sim.scheduledTick)
        }
        XCTAssertNotNil(sim.result)
        try sim.fireScheduledTick()   // nothing pending: no-op

        // 5. A blocked table ends at once: no pause, no tick.
        var b = craftedState(hands: ["2C 3C", "KS"], top: "9H", drawPile: "")
        let blockedEffects = try act(&b, .pass, as: b.seats[0])
        XCTAssertFalse(blockedEffects.contains { if case .scheduleTick = $0 { return true } else { return false } })
        XCTAssertNotNil(C8.result(b))
        XCTAssertTrue(blockedEffects.contains(.haptic(.success, players: [b.seats[1]])), "the winner feels it")
    }

    // MARK: Secrecy

    /// For every pair of players A ≠ B at every point of several games, A's private view never contains any of B's
    /// cards (or any draw-pile card), and the public view contains no card but the face-up top card.
    func testNoViewEverRevealsSomeoneElsesCards() throws {
        for players in [2, 4, 6] {
            var sim = GameSimulator<C8>(playerCount: players, seed: 404)
            var steps = 0
            repeat {
                let s = sim.state
                let pubJSON = String(decoding: try GameCoding.encode(sim.publicView()), as: UTF8.self)
                let codesInPublic = cardsNamed(in: pubJSON, among: Card.all)
                XCTAssertTrue(codesInPublic.allSatisfy { $0 == s.discardPile.last }, "public names \(codesInPublic)")
                for a in sim.ids {
                    let json = String(decoding: try GameCoding.encode(sim.privateView(for: a)), as: UTF8.self)
                    let named = Set(cardsNamed(in: json, among: Card.all))
                    XCTAssertTrue(named.isSubset(of: Set(s.hands[a] ?? [])), "\(a)'s view names cards outside their hand")
                    for b in sim.ids where b != a {
                        XCTAssertTrue(named.isDisjoint(with: Set(s.hands[b] ?? [])), "\(a) sees \(b)'s cards")
                    }
                    XCTAssertTrue(named.isDisjoint(with: Set(s.drawPile.cards)), "\(a) sees the draw pile")
                }
                steps += 1
            } while try botStep(&sim) && steps < 3_000
        }
    }

    // MARK: Payload size and cost

    func testViewsStaySmallEvenWithAHugeHand() throws {
        // Worst case: one player hoards almost the whole deck.
        let all = Card.all.filter { $0 != card("9H") && $0 != card("2S") }
        var s = craftedState(hands: ["2S", "4D"], top: "9H")
        s.hands[s.seats[0]] = all.filter { $0 != card("4D") }
        s.hands[s.seats[1]] = cards("4D")
        s.drawPile = Deck(cards: [card("2S")])
        checkInvariants(s, players: s.seats, "huge hand")
        let priv = try GameCoding.encode(C8.privateView(s, for: s.seats[0]))
        XCTAssertLessThan(priv.count, 1_024, "a 49-card private view is \(priv.count) bytes")
        let pub = try GameCoding.encode(C8.publicView(GameSimulator<C8>(playerCount: 6, seed: 1).state))
        XCTAssertLessThan(pub.count, 600, "a 6-player public view is \(pub.count) bytes")
    }

    func testStrayTicksDoNotTouchTheState() throws {
        // Event-driven game: a tick outside the celebration must be a cheap no-op (no copies, no effects).
        var sim = GameSimulator<C8>(playerCount: 6, seed: 2)
        let before = sim.state
        for _ in 0..<2_000 { try sim.tick(1.0 / 60) }
        XCTAssertEqual(sim.state, before)
        XCTAssertTrue(sim.effects.isEmpty)
    }
}
