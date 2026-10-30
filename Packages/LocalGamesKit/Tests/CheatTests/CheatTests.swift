import XCTest
import GameCore
import Cards
@testable import Cheat

final class CheatTests: XCTestCase {

    // MARK: Setup and dealing

    func testInfo() {
        XCTAssertEqual(Cheat.info.id, "cheat")
        XCTAssertEqual(Cheat.info.minPlayers, 2)
        XCTAssertEqual(Cheat.info.maxPlayers, 8)
        XCTAssertEqual(Cheat.info.minimumAge, 7)
        XCTAssertEqual(Cheat.info.estimatedMinutes, 15)
        XCTAssertEqual(Cheat.info.categories, [.cards, .party])
        XCTAssertNil(Cheat.info.tickRate)
        XCTAssertGreaterThanOrEqual(Cheat.info.rules.components(separatedBy: "\n\n").count, 4)
    }

    func testDealsWholeDeckEvenly() {
        for n in 2...8 {
            for seed in [UInt64(1), 2, 99] {
                let sim = GameSimulator<Cheat>(playerCount: n, seed: seed)
                let counts = sim.view.seats.map(\.cards)
                XCTAssertEqual(counts.count, n)
                XCTAssertEqual(counts.reduce(0, +), 52)
                XCTAssertLessThanOrEqual(counts.max()! - counts.min()!, 1, "n=\(n) counts=\(counts)")
                let all = sim.ids.flatMap { sim.hand($0) }
                XCTAssertEqual(Set(all), Set(Card.all), "every card dealt exactly once")
                XCTAssertEqual(all.count, 52)
                for p in sim.ids {
                    XCTAssertEqual(sim.hand(p), sim.hand(p).sortedByRank, "private hand is sorted")
                    XCTAssertEqual(sim.view.seats.first { $0.id == p }?.cards, sim.hand(p).count)
                }
            }
        }
    }

    func testStartsWithAcesInSeatOrder() {
        let sim = GameSimulator<Cheat>(playerCount: 4, seed: 5)
        let view = sim.view
        XCTAssertEqual(view.currentRank, .ace)
        XCTAssertEqual(view.phase, .playing)
        XCTAssertEqual(view.pileCount, 0)
        XCTAssertNil(view.lastPlay)
        XCTAssertNil(view.winner)
        XCTAssertEqual(view.seats.map(\.id), sim.ids, "seats keep lobby order")
        let current = view.currentPlayer!
        XCTAssertTrue(sim.privateView(for: current).isMyPlay)
        for p in sim.ids where p != current {
            XCTAssertFalse(sim.privateView(for: p).isMyPlay)
            XCTAssertFalse(sim.privateView(for: p).canCall)
        }
        XCTAssertNil(sim.result)
    }

    func testStartingPlayerVariesWithSeed() {
        let starters = Set((1...20).map { GameSimulator<Cheat>(playerCount: 4, seed: UInt64($0)).current })
        XCTAssertGreaterThan(starters.count, 1)
    }

    // MARK: Play validation

    func testPlayValidation() throws {
        var t = RiggedTable(hands: ["AS AH 2C 3D 4H 5S", "KC KD", "QH QS"])
        t.assertRejected { try $0.play("", as: 0) }                     // zero cards
        t.assertRejected { try $0.play("AS AH 2C 3D 4H", as: 0) }       // five cards
        t.assertRejected { try $0.play("KC", as: 0) }                   // not my card
        t.assertRejected { try $0.play("AS AS", as: 0) }                // same card twice
        t.assertRejected { try $0.play("KC", as: 1) }                   // not my turn
        t.assertRejected { try $0.apply(.action(.play(Card.list("AS")!), from: PlayerID("stranger"))) }
        try t.play("AS AH 2C 3D", as: 0)                                 // four cards (two of them a bluff) is fine
        XCTAssertEqual(t.view.phase, .challengeWindow(seconds: 6))
        XCTAssertEqual(t.hand(0), Card.list("4H 5S")!)
        XCTAssertEqual(t.view.pileCount, 4)
        XCTAssertEqual(t.view.lastPlay, Cheat.LastPlay(player: t[0], count: 4, rank: .ace, wasCalled: false, number: 1))
        XCTAssertEqual(t.lastEffects, [.scheduleTick(after: 6)])
    }

    func testCannotPlayWhileWindowOrShowdownIsOpen() throws {
        var t = RiggedTable(hands: ["AS 2C 3C", "KC KD 4D", "QH QS 5D"])
        try t.play("AS", as: 0)
        t.assertRejected { try $0.play("KC", as: 1) }                   // next player must wait for the window
        t.assertRejected { try $0.play("2C", as: 0) }                   // and so must the player who played
        try t.call(as: 2)
        XCTAssertNotNil(t.view.phase.showdown)
        t.assertRejected { try $0.play("KC", as: 1) }
        try t.tick(3)
        XCTAssertEqual(t.view.currentPlayer, t[1])
        try t.play("KC", as: 1)
    }

    func testSingleCardPlayAndOnlyCurrentPlayerMayPlay() throws {
        var sim = GameSimulator<Cheat>(playerCount: 3, seed: 11)
        let p = sim.current
        let other = sim.ids.first { $0 != p }!
        XCTAssertThrowsError(try sim.send(.play([sim.hand(other)[0]]), as: other))
        let before = sim.hand(p).count
        try sim.send(.play([sim.hand(p)[0]]), as: p)
        XCTAssertEqual(sim.view.lastPlay?.count, 1)
        XCTAssertEqual(sim.view.currentPlayer, p, "the player stays current while their play is judged")
        XCTAssertEqual(sim.view.seats.first { $0.id == p }?.cards, before - 1)
        XCTAssertEqual(sim.hand(p).count, before - 1)
        XCTAssertEqual(sim.view.pileCount, 1)
    }

    // MARK: Calling

    func testCannotCallOwnPlay() throws {
        var t = RiggedTable(hands: ["AS 2C", "KC KD"])
        try t.play("2C", as: 0)
        XCTAssertFalse(t.priv(0).canCall)
        XCTAssertTrue(t.priv(1).canCall)
        t.assertRejected { try $0.call(as: 0) }
    }

    func testCallingOutsideTheWindowIsRejected() throws {
        var t = RiggedTable(hands: ["AS 2C", "KC KD", "QC QD"])
        t.assertRejected { try $0.call(as: 1) }                         // nothing played yet
        try t.play("AS", as: 0)
        try t.call(as: 1)
        t.assertRejected { try $0.call(as: 2) }                         // too late, someone called first
        t.assertRejected { try $0.call(as: 1) }                         // already called
        try t.tick(3)
        XCTAssertEqual(t.view.phase, .playing)
        t.assertRejected { try $0.call(as: 2) }                         // window is over
        t.assertRejected { try $0.apply(.action(.callCheat, from: PlayerID("stranger"))) }
    }

    func testCallAfterWindowTimesOutIsRejected() throws {
        var sim = GameSimulator<Cheat>(playerCount: 3, seed: 4)
        let p = sim.current
        try sim.send(.play([sim.hand(p)[0]]), as: p)
        try sim.fireScheduledTick()
        let caller = sim.ids.first { $0 != p && $0 != sim.current }!
        XCTAssertFalse(sim.privateView(for: caller).canCall)
        XCTAssertThrowsError(try sim.send(.callCheat, as: caller))
    }

    func testHonestPlayCalledCallerTakesWholePile() throws {
        var t = RiggedTable(hands: ["AS AH 9C", "KC KD", "QC QD"], pile: "5C 6C 7C")
        try t.play("AS AH", as: 0)
        XCTAssertEqual(t.view.pileCount, 5)
        try t.call(as: 2)
        XCTAssertEqual(t.view.phase, .showdown(revealed: Card.list("AS AH")!, liar: nil, caller: t[2],
                                               takesPile: t[2], pileSize: 5))
        XCTAssertEqual(t.view.pileCount, 0)
        XCTAssertEqual(Set(t.hand(2)), Set(Card.list("QC QD 5C 6C 7C AS AH")!))
        XCTAssertEqual(t.hand(0), Card.list("9C")!)
        XCTAssertEqual(t.view.lastPlay?.wasCalled, true)
        XCTAssertEqual(t.view.lastOutcome, "Ava told the truth! Cleo takes 5 cards.")
        XCTAssertNil(t.result)
        // Effects: medium haptic for everyone, the verdict, and a 3 s showdown.
        XCTAssertEqual(t.lastEffects, [.haptic(.medium, players: []), .announce("Ava told the truth! Cleo takes 5 cards."),
                                       .scheduleTick(after: 3)])
        // After the showdown the next player (after the one who played) goes with the next rank.
        try t.tick(3)
        XCTAssertEqual(t.view.phase, .playing)
        XCTAssertEqual(t.view.currentPlayer, t[1])
        XCTAssertEqual(t.view.currentRank, .two)
    }

    func testLyingPlayCalledLiarTakesWholePile() throws {
        var t = RiggedTable(hands: ["AS 9H 9C", "KC KD", "QC QD"], rank: .seven, pile: "5C 6C")
        try t.play("AS 9H", as: 0)                                       // claims two Sevens, one is a lie… both are
        try t.call(as: 1)
        let showdown = t.view.phase.showdown!
        XCTAssertEqual(showdown.revealed, Card.list("AS 9H")!)
        XCTAssertEqual(showdown.liar, t[0])
        XCTAssertEqual(showdown.caller, t[1])
        XCTAssertEqual(showdown.takesPile, t[0])
        XCTAssertEqual(showdown.pileSize, 4)
        XCTAssertEqual(Set(t.hand(0)), Set(Card.list("9C 5C 6C AS 9H")!))
        XCTAssertEqual(t.hand(1), Card.list("KC KD")!)
        XCTAssertEqual(t.view.lastOutcome, "Ben caught Ava bluffing! Ava takes 4 cards.")
        XCTAssertTrue(t.lastEffects.contains(.haptic(.medium, players: [])))
        XCTAssertTrue(t.lastEffects.contains(.announce("Ben caught Ava bluffing! Ava takes 4 cards.")))
        try t.tick(3)
        XCTAssertEqual(t.view.currentPlayer, t[1])
        XCTAssertEqual(t.view.currentRank, .eight)
    }

    func testOneWrongCardAmongHonestOnesIsALie() throws {
        var t = RiggedTable(hands: ["7S 7H 2C 3C", "KC KD"], rank: .seven)
        try t.play("7S 7H 2C", as: 0)
        try t.call(as: 1)
        XCTAssertEqual(t.view.phase.showdown?.liar, t[0])
        XCTAssertEqual(t.view.phase.showdown?.takesPile, t[0])
    }

    func testPileBuildsUpOverUncalledPlays() throws {
        var t = RiggedTable(hands: ["AS 3C 4C", "2C 2D 5C", "9C 9D 6C"])
        try t.play("AS", as: 0); try t.tick()
        try t.play("2C 2D", as: 1); try t.tick()
        try t.play("9C 9D", as: 2)                                       // Threes? Not really.
        XCTAssertEqual(t.view.pileCount, 5)
        try t.call(as: 0)
        XCTAssertEqual(t.view.phase.showdown?.pileSize, 5)
        XCTAssertEqual(t.hand(2).count, 6)
        XCTAssertEqual(t.view.seats.map(\.cards).reduce(0, +), 9, "every card is back in a hand")
    }

    // MARK: I believe you

    func testEveryoneBelievingClosesTheWindowEarly() throws {
        var t = RiggedTable(hands: ["AS 2C", "KC KD", "QC QD"])
        try t.play("AS", as: 0)
        XCTAssertTrue(t.priv(1).canPass)
        XCTAssertFalse(t.priv(0).canPass, "nobody passes on their own play")
        try t.pass(as: 1)
        XCTAssertEqual(t.lastEffects, [])
        XCTAssertEqual(t.view.passed, [t[1]])
        XCTAssertFalse(t.priv(1).canPass)
        XCTAssertTrue(t.priv(1).canCall, "you may still change your mind")
        XCTAssertEqual(t.view.phase, .challengeWindow(seconds: 6))
        try t.pass(as: 1)                                                // a double tap is harmless
        XCTAssertEqual(t.view.passed, [t[1]])
        try t.pass(as: 2)
        XCTAssertEqual(t.view.phase, .playing)
        XCTAssertEqual(t.view.currentPlayer, t[1])
        XCTAssertEqual(t.view.currentRank, .two)
        XCTAssertEqual(t.view.passed, [])
        XCTAssertEqual(t.view.lastOutcome, "Everyone believed Ava.")
        XCTAssertEqual(t.view.lastPlay?.wasCalled, false)
        XCTAssertEqual(t.view.pileCount, 1)
        t.assertRejected { try $0.call(as: 2) }                          // the window is gone
    }

    func testBelieverCanStillCall() throws {
        var t = RiggedTable(hands: ["AS 2C 3C", "KC KD", "QC QD"])
        try t.play("2C", as: 0)
        try t.pass(as: 1)
        try t.call(as: 1)
        XCTAssertEqual(t.view.phase.showdown?.liar, t[0])
        XCTAssertEqual(t.view.passed, [])
        try t.pass(as: 2)
        XCTAssertNotNil(t.view.phase.showdown, "a pass during the showdown changes nothing")
    }

    func testCannotPassOnOwnPlay() throws {
        var t = RiggedTable(hands: ["AS 2C", "KC KD"])
        try t.play("AS", as: 0)
        t.assertRejected { try $0.pass(as: 0) }
    }

    func testBelievedLastCardsWin() throws {
        var t = RiggedTable(hands: ["9C", "KC KD"])
        try t.play("9C", as: 0)                                          // a bluff nobody questions
        try t.pass(as: 1)
        let result = try XCTUnwrap(t.result)
        XCTAssertEqual(result.winners, [t[0]])
        XCTAssertEqual(t.lastEffects, [.haptic(.success, players: [t[0]])])
        XCTAssertEqual(t.view.lastOutcome, "Everyone believed Ava — and that was the last card!")
        try t.tick()                                                     // the stale window timer is harmless
        XCTAssertEqual(t.result, result)
    }

    func testLastDoubterLeavingClosesTheWindow() throws {
        var t = RiggedTable(hands: ["AS 2C", "KC KD", "QC QD", "JC JD"])
        try t.play("AS", as: 0)
        try t.pass(as: 1)
        try t.pass(as: 3)
        try t.leave(2)
        XCTAssertEqual(t.view.phase, .playing)
        XCTAssertEqual(t.view.currentPlayer, t[1])
        XCTAssertEqual(t.view.currentRank, .two)
    }

    func testBelieverLeavingIsForgotten() throws {
        var t = RiggedTable(hands: ["AS 2C", "KC KD", "QC QD", "JC JD"])
        try t.play("AS", as: 0)
        try t.pass(as: 1)
        try t.leave(1)
        XCTAssertEqual(t.view.passed, [])
        XCTAssertEqual(t.view.phase, .challengeWindow(seconds: 6))
        try t.pass(as: 2)
        try t.pass(as: 3)
        XCTAssertEqual(t.view.phase, .playing)
        XCTAssertEqual(t.view.currentPlayer, t[2])
    }

    func testPassesResetForEveryPlay() throws {
        var t = RiggedTable(hands: ["AS 3C", "2C 2D", "QC QD"])
        try t.play("AS", as: 0)
        try t.pass(as: 1)
        try t.tick()
        XCTAssertEqual(t.view.passed, [])
        try t.play("2C", as: 1)
        XCTAssertTrue(t.priv(0).canPass)
        XCTAssertTrue(t.priv(2).canPass)
    }

    // MARK: Timers

    func testWindowTimeoutAdvancesRankAndPlayer() throws {
        var sim = GameSimulator<Cheat>(playerCount: 4, seed: 21)
        let order = sim.ids
        var expectedRank = Rank.ace
        for _ in 0..<6 {
            let p = sim.current
            XCTAssertEqual(sim.view.currentRank, expectedRank)
            try sim.send(.play([sim.hand(p)[0]]), as: p)
            XCTAssertEqual(sim.scheduledTick, 6)
            XCTAssertEqual(sim.view.phase, .challengeWindow(seconds: 6))
            try sim.fireScheduledTick()
            XCTAssertEqual(sim.view.phase, .playing)
            XCTAssertEqual(sim.view.lastPlay?.wasCalled, false)
            XCTAssertEqual(sim.view.lastOutcome, "Nobody called Cheat on \(sim.players.first { $0.id == p }!.name).")
            let i = order.firstIndex(of: p)!
            XCTAssertEqual(sim.current, order[(i + 1) % order.count])
            expectedRank = expectedRank.next
        }
        XCTAssertEqual(sim.view.currentRank, .seven)
    }

    func testRankWrapsKingToAceToTwo() throws {
        var t = RiggedTable(hands: ["KS 5C 6C", "AH 7D 8D"], rank: .king)
        try t.play("KS", as: 0); try t.tick()
        XCTAssertEqual(t.view.currentRank, .ace)
        try t.play("AH", as: 1); try t.tick()
        XCTAssertEqual(t.view.currentRank, .two)
        XCTAssertEqual(t.view.currentPlayer, t[0])
    }

    func testStaleTickIsIgnored() throws {
        var t = RiggedTable(hands: ["AS 2C", "KC KD"])
        let before = t.state
        try t.tick()
        XCTAssertEqual(t.state, before)
        XCTAssertEqual(t.lastEffects, [])
    }

    // MARK: Winning

    func testWinWhenLastCardsSurviveWithoutACall() throws {
        var t = RiggedTable(hands: ["9C", "KC KD", "QC"])
        try t.play("9C", as: 0)                                          // a bluff, but nobody calls
        XCTAssertNil(t.result, "no win until the window closes")
        try t.tick()
        let result = try XCTUnwrap(t.result)
        XCTAssertEqual(result.winners, [t[0]])
        XCTAssertEqual(t.view.phase, .finished)
        XCTAssertEqual(t.view.winner, t[0])
        XCTAssertNil(t.view.currentPlayer)
        // Others ranked by fewer cards: Cleo (1) then Ben (2).
        XCTAssertEqual(result.standings.map(\.playerID), [t[0], t[2], t[1]])
        XCTAssertEqual(result.standings.map(\.rank), [1, 2, 3])
        XCTAssertEqual(result.standings.map(\.detail), ["Out of cards!", "1 card left", "2 cards left"])
        XCTAssertEqual(result.headline, "Ava wins — nobody called Cheat on the last cards!")
        XCTAssertTrue(t.lastEffects.contains(.haptic(.success, players: [t[0]])))
        t.assertRejected { try $0.play("KC", as: 1) }
        t.assertRejected { try $0.call(as: 1) }
    }

    func testWinWhenCalledButHonestOnLastCards() throws {
        var t = RiggedTable(hands: ["AS AD", "KC KD", "QC QD QH"], pile: "2C")
        try t.play("AS AD", as: 0)
        try t.call(as: 2)
        // Everyone gets to see the honest cards flip over (the 3 s showdown) before the game-over screen.
        XCTAssertNil(t.result)
        XCTAssertEqual(t.view.phase.showdown?.liar, nil)
        XCTAssertEqual(t.hand(2).count, 6, "the caller still picks up the pile")
        XCTAssertEqual(t.lastEffects, [.haptic(.medium, players: []),
                                       .announce("Ava told the truth with the last cards! Cleo takes 3 cards."),
                                       .scheduleTick(after: 3)])
        t.assertRejected { try $0.call(as: 1) }
        // The game ends as soon as the showdown does — no further turns.
        try t.tick(3)
        let result = try XCTUnwrap(t.result)
        XCTAssertEqual(result.winners, [t[0]])
        XCTAssertEqual(result.standings.map(\.playerID), [t[0], t[1], t[2]])
        XCTAssertEqual(result.headline, "Ava wins — Cleo called Cheat, but it was the truth!")
        XCTAssertEqual(t.lastEffects, [.haptic(.success, players: [t[0]])])
        XCTAssertEqual(t.view.phase, .finished)
        XCTAssertEqual(t.view.winner, t[0])
    }

    func testHonestLastCardsWinnerLeavingDuringShowdownDoesNotWin() throws {
        var t = RiggedTable(hands: ["AS", "KC KD", "QC QD"])
        try t.play("AS", as: 0)
        try t.call(as: 1)
        try t.leave(0)
        try t.tick(3)
        XCTAssertNil(t.result, "they left before the win was declared; the others play on")
        XCTAssertEqual(t.view.currentPlayer, t[1])
        XCTAssertEqual(t.view.currentRank, .two)
    }

    func testHonestLastCardsWinnerLastOneStanding() throws {
        var t = RiggedTable(hands: ["AS", "KC KD", "QC QD"])
        try t.play("AS", as: 0)
        try t.call(as: 1)
        try t.leave(1)
        XCTAssertNil(t.result)
        try t.leave(2)
        XCTAssertEqual(t.result?.winners, [t[0]])
        try t.tick(3)
        XCTAssertEqual(t.result?.winners, [t[0]])
    }

    func testNoWinWhenCaughtLyingOnLastCards() throws {
        var t = RiggedTable(hands: ["9C", "KC KD", "QC"], pile: "2C 3C")
        try t.play("9C", as: 0)
        try t.call(as: 1)
        XCTAssertNil(t.result)
        XCTAssertEqual(Set(t.hand(0)), Set(Card.list("9C 2C 3C")!))
        try t.tick(3)
        XCTAssertNil(t.result)
        XCTAssertEqual(t.view.currentPlayer, t[1])
        XCTAssertEqual(t.view.currentRank, .two)
    }

    func testTiedLosersShareARank() throws {
        var t = RiggedTable(hands: ["AS", "KC KD", "QC QD", "JC"])
        try t.play("AS", as: 0); try t.tick()
        let result = try XCTUnwrap(t.result)
        XCTAssertEqual(result.standings.map(\.rank), [1, 2, 3, 3])
        XCTAssertEqual(result.standings[1].playerID, t[3])
    }

    // MARK: Players leaving

    func testPlayerLeavesOnTheirTurn() throws {
        var sim = GameSimulator<Cheat>(playerCount: 4, seed: 8)
        let p = sim.current
        let order = sim.ids
        let lost = sim.hand(p).count
        try sim.playerLeft(p)
        XCTAssertFalse(sim.view.seats.contains { $0.id == p })
        XCTAssertEqual(sim.totalCards, 52 - lost, "their cards leave the game")
        XCTAssertEqual(sim.current, order[(order.firstIndex(of: p)! + 1) % 4])
        XCTAssertEqual(sim.view.currentRank, .ace, "the next player plays the same rank")
        XCTAssertTrue(sim.privateView(for: sim.current).isMyPlay)
        XCTAssertEqual(sim.privateView(for: p).hand, [])
        XCTAssertNil(sim.result)
        // Leaving twice is harmless.
        try sim.playerLeft(p)
        XCTAssertEqual(sim.view.seats.count, 3)
    }

    func testPlayerLeavesWhileTheirPlayIsPendingPlayStands() throws {
        var t = RiggedTable(hands: ["AS 9C 9D", "KC KD", "QC QD"], pile: "2C")
        try t.play("9C", as: 0)
        try t.leave(0)
        XCTAssertEqual(t.view.phase, .playing)
        XCTAssertEqual(t.view.pileCount, 2, "the pending play stays on the pile")
        XCTAssertEqual(t.view.currentPlayer, t[1])
        XCTAssertEqual(t.view.currentRank, .two)
        XCTAssertEqual(t.view.lastOutcome, "Ava left — their play stands.")
        t.assertRejected { try $0.call(as: 1) }
        // The window's timer still fires later: it must not skip Ben's turn.
        try t.tick()
        XCTAssertEqual(t.view.currentPlayer, t[1])
        XCTAssertEqual(t.view.phase, .playing)
    }

    func testOtherPlayerLeavesDuringWindow() throws {
        var t = RiggedTable(hands: ["AS 9C", "KC KD", "QC QD"])
        try t.play("AS", as: 0)
        try t.leave(2)
        XCTAssertEqual(t.view.phase, .challengeWindow(seconds: 6))
        XCTAssertTrue(t.priv(1).canCall)
        XCTAssertFalse(t.priv(2).canCall)
        t.assertRejected { try $0.call(as: 2) }
        try t.tick()
        XCTAssertEqual(t.view.currentPlayer, t[1])
        try t.play("KC", as: 1); try t.tick()
        XCTAssertEqual(t.view.currentPlayer, t[0], "the departed seat is skipped")
    }

    func testPlayerLeavesDuringShowdown() throws {
        var t = RiggedTable(hands: ["AS 9C", "KC KD", "QC QD", "JC JD"])
        try t.play("9C", as: 0)
        try t.call(as: 2)
        try t.leave(0)                                                   // the liar (holding the pile) leaves
        XCTAssertNotNil(t.view.phase.showdown)
        XCTAssertEqual(t.view.seats.map(\.cards).reduce(0, +), 6)
        try t.tick(3)
        XCTAssertEqual(t.view.phase, .playing)
        XCTAssertEqual(t.view.currentPlayer, t[1])
        XCTAssertEqual(t.view.currentRank, .two)
    }

    func testLastPlayerStandingWins() throws {
        var sim = GameSimulator<Cheat>(playerCount: 3, seed: 2)
        let order = sim.ids
        try sim.playerLeft(order[0])
        XCTAssertNil(sim.result)
        try sim.playerLeft(order[2])
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.winners, [order[1]])
        XCTAssertEqual(result.headline, "Ben wins — everyone else left!")
        XCTAssertEqual(result.standings.count, 3)
        XCTAssertEqual(result.standings.last?.detail, "Left the game")
        XCTAssertEqual(Set(result.standings.dropFirst().map(\.rank)), [2])
        // Nothing more happens after the end.
        try sim.playerLeft(order[1])
        XCTAssertEqual(sim.result?.winners, [order[1]])
    }

    func testTwoPlayerGameEndsWhenOneLeavesMidWindow() throws {
        var t = RiggedTable(hands: ["AS 9C", "KC KD"])
        try t.play("AS", as: 0)
        try t.leave(1)
        XCTAssertEqual(t.result?.winners, [t[0]])
        try t.tick()                                                     // the stale window timer is harmless
        XCTAssertEqual(t.result?.winners, [t[0]])
    }

    func testEveryoneLeaving() throws {
        var t = RiggedTable(hands: ["AS", "KC"])
        try t.leave(0)
        try t.leave(1)
        let result = try XCTUnwrap(t.result)
        XCTAssertEqual(result.winners, [t[1]])
        XCTAssertNoThrow(try t.leave(1))
    }

    func testTinyLobbiesNeverGetStuck() throws {
        let solo = GameSimulator<Cheat>(playerCount: 1, seed: 1)
        XCTAssertEqual(solo.result?.winners, [solo[0]])
        let empty = Cheat.initialState(players: [], seed: 1)
        XCTAssertNotNil(Cheat.result(empty))
        XCTAssertEqual(Cheat.publicView(empty).seats, [])
    }

    // MARK: Hidden information

    func testPublicViewNeverLeaksHiddenCards() throws {
        var sim = GameSimulator<Cheat>(playerCount: 3, seed: 3)
        try assertNoHiddenCards(sim.view)
        let p = sim.current
        let played = Array(sim.hand(p).prefix(2))
        try sim.send(.play(played), as: p)
        try assertNoHiddenCards(sim.view)                                 // face down during the window
        let json = try publicJSON(sim.view)
        XCTAssertFalse(json.contains("pendingPlay"))
        XCTAssertFalse(json.contains("hand"))
        let caller = sim.ids.first { $0 != p }!
        try sim.send(.callCheat, as: caller)
        XCTAssertEqual(sim.view.phase.showdown?.revealed, played)        // only the challenged cards turn over
        try assertNoHiddenCards(sim.view)
        try sim.fireScheduledTick()
        try assertNoHiddenCards(sim.view)                                 // and they go back into a hidden hand
        // Private views only ever show your own cards.
        for a in sim.ids {
            for b in sim.ids where b != a {
                XCTAssertTrue(Set(sim.hand(a)).isDisjoint(with: Set(sim.hand(b))))
            }
        }
    }

    func testPrivateViewForStranger() {
        let sim = GameSimulator<Cheat>(playerCount: 3, seed: 3)
        let stranger = sim.privateView(for: PlayerID("nobody"))
        XCTAssertEqual(stranger.hand, [])
        XCTAssertFalse(stranger.canCall)
        XCTAssertFalse(stranger.isMyPlay)
    }

    // MARK: Codable

    func testCodableRoundTripInEveryPhase() throws {
        var sim = GameSimulator<Cheat>(playerCount: 3, seed: 9)
        func check() throws {
            let decoded = try sim.codableRoundTrip()
            XCTAssertEqual(decoded, sim.state)
            let pub = try GameCoding.decode(Cheat.PublicView.self, from: GameCoding.encode(sim.view))
            XCTAssertEqual(pub, sim.view)
            for p in sim.ids {
                let priv = sim.privateView(for: p)
                XCTAssertEqual(try GameCoding.decode(Cheat.PrivateView.self, from: GameCoding.encode(priv)), priv)
            }
        }
        try check()
        let p = sim.current
        try sim.send(.play([sim.hand(p)[0]]), as: p)
        try check()
        try sim.send(.pass, as: sim.ids.last { $0 != p }!)
        XCTAssertEqual(sim.view.passed.count, 1)
        try check()
        try sim.send(.callCheat, as: sim.ids.first { $0 != p }!)
        try check()
        try sim.fireScheduledTick()
        try sim.playerLeft(sim.ids[0])
        try sim.playerLeft(sim.ids[1])
        XCTAssertNotNil(sim.result)
        try check()
        for action in [Cheat.Action.play(Card.list("AS 10H")!), .callCheat, .pass] {
            XCTAssertEqual(try GameCoding.decode(Cheat.Action.self, from: GameCoding.encode(action)), action)
        }
    }

    // MARK: Full games

    func testFullGamesReachAResult() throws {
        for players in [2, 3, 5, 8] {
            for seed in [UInt64(1), 7, 42] {
                let sim = try playFullGame(players: players, seed: seed)
                let result = try XCTUnwrap(sim.result, "players=\(players) seed=\(seed) never finished")
                XCTAssertEqual(result.winners.count, 1)
                let winner = result.winners[0]
                XCTAssertEqual(sim.hand(winner), [], "the winner emptied their hand")
                XCTAssertEqual(sim.view.winner, winner)
                XCTAssertEqual(result.standings.count, players)
                XCTAssertEqual(result.standings.map(\.rank), result.standings.map(\.rank).sorted())
                // Ranked by fewer cards.
                let counts = result.standings.dropFirst().map { s in sim.hand(s.playerID).count }
                XCTAssertEqual(counts, counts.sorted())
                XCTAssertFalse(result.headline.contains("p1"), "headline must use names")
            }
        }
    }
}
