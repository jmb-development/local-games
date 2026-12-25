import XCTest
import AppUI
import GameCore
@testable import MemoryMatch

final class MemoryMatchPresentationTests: XCTestCase {
    private let names = ["p1": "Ava", "p2": "Ben", "p3": "Cleo"]
    private func name(_ id: PlayerID) -> String { names[id.rawValue] ?? "?" }

    func testBannerFollowsTheTurn() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 2, seed: 31)
        let p = try XCTUnwrap(sim.current)
        let q = try XCTUnwrap(sim.ids.first { $0 != p })
        let mine = MemoryMatchPresentation.banner(sim.view, me: p, isSolo: false)
        XCTAssertEqual(mine, .myTurn(firstCardUp: false, solo: false))
        XCTAssertEqual(mine.text(name: name), "Your turn: find a pair")
        XCTAssertTrue(mine.isMyTurn)
        let theirs = MemoryMatchPresentation.banner(sim.view, me: q, isSolo: false)
        XCTAssertEqual(theirs.text(name: name), "\(name(p))'s turn. Watch closely")
        XCTAssertFalse(theirs.isMyTurn)

        try sim.send(.flip(0), as: p)
        XCTAssertEqual(MemoryMatchPresentation.banner(sim.view, me: p, isSolo: false).text(name: name), "Now find its partner")

        let partnerless = (1..<sim.state.tiles.count).first { sim.state.tiles[$0].symbol != sim.state.tiles[0].symbol }!
        try sim.send(.flip(partnerless), as: p)
        XCTAssertEqual(MemoryMatchPresentation.banner(sim.view, me: p, isSolo: false), .flippingBack(mine: true))
        XCTAssertEqual(MemoryMatchPresentation.banner(sim.view, me: q, isSolo: false), .youreNext, "two players: q is up next")
        XCTAssertEqual(MemoryMatchPresentation.eventText(sim.view, me: p, name: name), "No match this time.")
        XCTAssertEqual(MemoryMatchPresentation.eventText(sim.view, me: q, name: name), "No match for \(name(p)).")
    }

    func testBannerSaysGoAgainAfterAPairAndWarnsWhoIsNext() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 3, seed: 36)
        let p = try XCTUnwrap(sim.current)
        let seats = sim.state.seats
        let i = try XCTUnwrap(seats.firstIndex(of: p))
        let next = seats[(i + 1) % 3], last = seats[(i + 2) % 3]

        try sim.matchOne()
        let again = MemoryMatchPresentation.banner(sim.view, me: p, isSolo: false)
        XCTAssertEqual(again, .goAgain(solo: false))
        XCTAssertEqual(again.text(name: name), "A pair. Go again")
        XCTAssertTrue(again.isMyTurn)
        XCTAssertEqual(MemoryMatchPresentation.banner(sim.view, me: next, isSolo: false), .theirTurn(p))

        // Once a card is up the banner goes back to the hunt.
        let (a, b) = try XCTUnwrap(sim.faceDownMismatch())
        try sim.send(.flip(a), as: p)
        XCTAssertEqual(MemoryMatchPresentation.banner(sim.view, me: p, isSolo: false), .myTurn(firstCardUp: true, solo: false))

        // A mismatch: the next player is told to get ready, everyone else just watches.
        try sim.send(.flip(b), as: p)
        XCTAssertEqual(sim.view.nextPlayer, next)
        let ready = MemoryMatchPresentation.banner(sim.view, me: next, isSolo: false)
        XCTAssertEqual(ready, .youreNext)
        XCTAssertEqual(ready.text(name: name), "Not a match. You're next")
        XCTAssertFalse(ready.isMyTurn)
        XCTAssertEqual(MemoryMatchPresentation.banner(sim.view, me: last, isSolo: false), .flippingBack(mine: false))
        XCTAssertEqual(MemoryMatchPresentation.banner(sim.view, me: p, isSolo: false), .flippingBack(mine: true))

        // The next player leaves while it shows: the warning moves on.
        try sim.playerLeft(next)
        XCTAssertEqual(MemoryMatchPresentation.banner(sim.view, me: last, isSolo: false), .youreNext)

        // Solo: a pair says "find another", and a miss is always "mine".
        var solo = GameSimulator<MemoryMatch>(playerCount: 1, seed: 37)
        try solo.matchOne()
        XCTAssertEqual(MemoryMatchPresentation.banner(solo.view, me: solo[0], isSolo: true).text(name: name), "A pair. Find another")
        try solo.missOne(fireTick: false)
        XCTAssertEqual(solo.view.nextPlayer, solo[0])
        XCTAssertEqual(MemoryMatchPresentation.banner(solo.view, me: solo[0], isSolo: true), .flippingBack(mine: true))
        XCTAssertEqual(MemoryMatchPresentation.Banner.youreNext.systemImage, "hand.raised.fill")
        XCTAssertEqual(MemoryMatchPresentation.Banner.goAgain(solo: true).systemImage, "sparkles")
    }

    func testUnconfirmedTapsAreDroppedOnlyWhenAnswered() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 2, seed: 38)
        let p = try XCTUnwrap(sim.current)
        let q = try XCTUnwrap(sim.ids.first { $0 != p })
        let (a, b) = try XCTUnwrap(sim.faceDownMismatch())
        // A quick double tap: both sent, the view for the first one arrives.
        try sim.send(.flip(a), as: p)
        XCTAssertEqual(MemoryMatchPresentation.unconfirmed([a, b], in: sim.view, me: p), [b], "b is still on its way")
        XCTAssertFalse(MemoryMatchPresentation.canFlip(sim.view, index: 0 == a || 0 == b ? 1 : 0, me: p,
                                                       inFlight: MemoryMatchPresentation.unconfirmed([a, b], in: sim.view, me: p)),
                       "no third card while the second is in flight")
        // Duplicates and out-of-range indices never count.
        XCTAssertEqual(MemoryMatchPresentation.unconfirmed([b, b, -1, 99], in: sim.view, me: p), [b])
        // The second view: a mismatch is showing, nothing is pending any more.
        try sim.send(.flip(b), as: p)
        XCTAssertEqual(MemoryMatchPresentation.unconfirmed([b], in: sim.view, me: p), [])
        // Not my turn: nothing is pending.
        try sim.fireScheduledTick()
        XCTAssertEqual(MemoryMatchPresentation.unconfirmed([a], in: sim.view, me: p), [])
        XCTAssertEqual(MemoryMatchPresentation.unconfirmed([a], in: sim.view, me: q), [a])
    }

    func testMovesLabelIsSingularForOne() {
        XCTAssertEqual(MemoryMatchPresentation.movesLabel(1), "Move")
        XCTAssertEqual(MemoryMatchPresentation.movesLabel(0), "Moves")
        XCTAssertEqual(MemoryMatchPresentation.movesLabel(12), "Moves")
    }

    func testSoloBannerAndAllFound() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 1, seed: 32)
        XCTAssertEqual(MemoryMatchPresentation.banner(sim.view, me: sim[0], isSolo: true).text(name: name), "Find a pair")
        XCTAssertNil(MemoryMatchPresentation.eventText(sim.view, me: sim[0], name: name))
        try sim.match(8)
        let banner = MemoryMatchPresentation.banner(sim.view, me: sim[0], isSolo: true)
        XCTAssertEqual(banner, .allFound)
        XCTAssertEqual(banner.text(name: name), "All pairs found")
        XCTAssertEqual(banner.systemImage, "checkmark.seal.fill")
    }

    func testEventTexts() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 3, seed: 33)
        let p = try XCTUnwrap(sim.current)
        let q = try XCTUnwrap(sim.ids.first { $0 != p })
        let (a, _) = try XCTUnwrap(sim.faceDownPair())
        let symbol = sim.state.tiles[a].symbol
        try sim.matchOne()
        XCTAssertEqual(MemoryMatchPresentation.eventText(sim.view, me: p, name: name), "You found the \(MemoryMatch.pictureName(symbol)) pair")
        XCTAssertEqual(MemoryMatchPresentation.eventText(sim.view, me: q, name: name), "\(name(p)) found the \(MemoryMatch.pictureName(symbol)) pair")
        try sim.playerLeft(q)
        XCTAssertEqual(MemoryMatchPresentation.eventText(sim.view, me: p, name: name), "\(name(q)) left. Their pairs still count.")
    }

    func testCardLooksFollowTheTable() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 2, seed: 41)
        let p = try XCTUnwrap(sim.current)
        XCTAssertTrue(sim.view.cells.allSatisfy { MemoryMatchPresentation.cardLook($0, in: sim.view) == .faceDown })
        let (a, b) = try XCTUnwrap(sim.faceDownMismatch())
        try sim.send(.flip(a), as: p)
        XCTAssertEqual(MemoryMatchPresentation.cardLook(sim.view.cells[a], in: sim.view), .faceUp)
        try sim.send(.flip(b), as: p)
        XCTAssertEqual(MemoryMatchPresentation.cardLook(sim.view.cells[a], in: sim.view), .miss)
        XCTAssertEqual(MemoryMatchPresentation.cardLook(sim.view.cells[b], in: sim.view), .miss)
        try sim.fireScheduledTick()
        XCTAssertEqual(MemoryMatchPresentation.cardLook(sim.view.cells[a], in: sim.view), .faceDown)
        try sim.matchOne()
        XCTAssertEqual(sim.view.cells.filter { MemoryMatchPresentation.cardLook($0, in: sim.view) == .matched }.count, 2)
    }

    func testWaveDelayRunsFromTheCornerAndIsCapped() {
        XCTAssertEqual(MemoryMatchPresentation.waveDelay(index: 0, columns: 4), 0)
        XCTAssertEqual(MemoryMatchPresentation.waveDelay(index: 1, columns: 4), 0.04, accuracy: 1e-9)
        XCTAssertEqual(MemoryMatchPresentation.waveDelay(index: 4, columns: 4), 0.04, accuracy: 1e-9)
        XCTAssertEqual(MemoryMatchPresentation.waveDelay(index: 5, columns: 4), 0.08, accuracy: 1e-9)
        // The far corner of a 5 x 6 grid is 9 steps away: capped at 6.
        XCTAssertEqual(MemoryMatchPresentation.waveDelay(index: 29, columns: 5), 0.24, accuracy: 1e-9)
        XCTAssertEqual(MemoryMatchPresentation.waveDelay(index: 3, columns: 0), 0.12, accuracy: 1e-9, "zero columns count as one")
    }

    func testLeaderIsTheSingleTopScorer() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 2, seed: 42)
        XCTAssertNil(MemoryMatchPresentation.leader(sim.view), "nobody has a pair yet")
        let p = try XCTUnwrap(sim.current)
        try sim.matchOne()
        XCTAssertEqual(MemoryMatchPresentation.leader(sim.view), p)
        var tied = sim.view
        tied.scores = tied.scores.map { MemoryMatch.Score(player: $0.player, pairs: 2, hasLeft: $0.hasLeft) }
        XCTAssertNil(MemoryMatchPresentation.leader(tied), "a tie celebrates nobody in particular")
    }

    func testCardLipScalesWithinBounds() {
        XCTAssertEqual(MemoryMatchPresentation.cardLip(side: 20), 2)
        XCTAssertEqual(MemoryMatchPresentation.cardLip(side: 60), 4)
        XCTAssertEqual(MemoryMatchPresentation.cardLip(side: 200), 6)
        XCTAssertEqual(MemoryMatchPresentation.introLine(isSolo: true), "Tap any card to turn it over.")
        XCTAssertFalse(MemoryMatchPresentation.introLine(isSolo: false).contains("!"))
    }

    func testBadges() {
        let p = PlayerID("p1")
        XCTAssertEqual(MemoryMatchPresentation.badge(.init(player: p, pairs: 0, hasLeft: false)), "0 pairs")
        XCTAssertEqual(MemoryMatchPresentation.badge(.init(player: p, pairs: 1, hasLeft: false)), "1 pair")
        XCTAssertEqual(MemoryMatchPresentation.badge(.init(player: p, pairs: 4, hasLeft: false)), "4 pairs")
        XCTAssertEqual(MemoryMatchPresentation.badge(.init(player: p, pairs: 3, hasLeft: true)), "Left · 3")
        let sim = GameSimulator<MemoryMatch>(playerCount: 3, seed: 34)
        XCTAssertEqual(MemoryMatchPresentation.badges(sim.view).count, 3)
    }

    func testCanFlip() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 2, seed: 35)
        let p = try XCTUnwrap(sim.current)
        let q = try XCTUnwrap(sim.ids.first { $0 != p })
        XCTAssertTrue(MemoryMatchPresentation.canFlip(sim.view, index: 0, me: p, inFlight: []))
        XCTAssertFalse(MemoryMatchPresentation.canFlip(sim.view, index: 0, me: q, inFlight: []), "not my turn")
        XCTAssertFalse(MemoryMatchPresentation.canFlip(sim.view, index: -1, me: p, inFlight: []))
        XCTAssertFalse(MemoryMatchPresentation.canFlip(sim.view, index: 16, me: p, inFlight: []))
        XCTAssertFalse(MemoryMatchPresentation.canFlip(sim.view, index: 0, me: p, inFlight: [0]), "already sent")
        XCTAssertFalse(MemoryMatchPresentation.canFlip(sim.view, index: 2, me: p, inFlight: [0, 1]), "two already sent")

        try sim.matchOne()
        let matched = try XCTUnwrap(sim.matchedIndex())
        XCTAssertFalse(MemoryMatchPresentation.canFlip(sim.view, index: matched, me: p, inFlight: []))
        let (a, b) = try XCTUnwrap(sim.faceDownMismatch())
        try sim.send(.flip(a), as: p)
        XCTAssertFalse(MemoryMatchPresentation.canFlip(sim.view, index: a, me: p, inFlight: []), "face up")
        XCTAssertTrue(MemoryMatchPresentation.canFlip(sim.view, index: b, me: p, inFlight: []))
        XCTAssertFalse(MemoryMatchPresentation.canFlip(sim.view, index: b, me: p, inFlight: [b == 0 ? 1 : 0]))
        try sim.send(.flip(b), as: p)
        let free = try XCTUnwrap(sim.faceDownPair()).0
        XCTAssertFalse(MemoryMatchPresentation.canFlip(sim.view, index: free, me: p, inFlight: []), "pending flip-back")
    }

    func testSoloMayTapThroughAMismatch() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 1, seed: 35)
        let p = try XCTUnwrap(sim.current)
        let (a, b) = try XCTUnwrap(sim.faceDownMismatch())
        try sim.send(.flip(a), as: p)
        try sim.send(.flip(b), as: p)
        XCTAssertTrue(sim.view.pendingFlipBack)
        XCTAssertTrue(MemoryMatchPresentation.canFlip(sim.view, index: a, me: p, inFlight: []), "a mismatched card")
        let free = try XCTUnwrap(sim.faceDownPair()).0
        XCTAssertTrue(MemoryMatchPresentation.canFlip(sim.view, index: free, me: p, inFlight: []))
        XCTAssertFalse(MemoryMatchPresentation.canFlip(sim.view, index: free, me: p, inFlight: [a, b]), "two already sent")
        XCTAssertFalse(MemoryMatchPresentation.isWaitingForFlipBack(sim.view, me: p), "nothing to wait for")
        XCTAssertEqual(MemoryMatchPresentation.unconfirmed([free], in: sim.view, me: p), [free])
    }

    func testWaitingForFlipBackOnlyForTheMultiplayerCurrentPlayer() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 2, seed: 35)
        let p = try XCTUnwrap(sim.current)
        let q = try XCTUnwrap(sim.ids.first { $0 != p })
        XCTAssertFalse(MemoryMatchPresentation.isWaitingForFlipBack(sim.view, me: p))
        let (a, b) = try XCTUnwrap(sim.faceDownMismatch())
        try sim.send(.flip(a), as: p)
        try sim.send(.flip(b), as: p)
        XCTAssertTrue(MemoryMatchPresentation.isWaitingForFlipBack(sim.view, me: p))
        XCTAssertFalse(MemoryMatchPresentation.isWaitingForFlipBack(sim.view, me: q))
    }

    func testCardSideFitsTheSpace() {
        XCTAssertEqual(MemoryMatchPresentation.cardSide(width: 358, height: 500, columns: 4, rows: 4, spacing: 8), 83)
        XCTAssertEqual(MemoryMatchPresentation.cardSide(width: 358, height: 300, columns: 4, rows: 4, spacing: 8), 69)
        XCTAssertEqual(MemoryMatchPresentation.cardSide(width: 358, height: 520, columns: 5, rows: 6, spacing: 8), 65)
        XCTAssertEqual(MemoryMatchPresentation.cardSide(width: 100, height: 100, columns: 0, rows: 4, spacing: 8), 0)
        XCTAssertEqual(MemoryMatchPresentation.cardSide(width: 10, height: 10, columns: 4, rows: 4, spacing: 8), 0)
        XCTAssertEqual(MemoryMatchPresentation.cardSide(width: .nan, height: 10, columns: 4, rows: 4, spacing: 8), 0)
        XCTAssertEqual(MemoryMatchPresentation.cardSide(width: .infinity, height: 400, columns: 4, rows: 4, spacing: 8), 0)
    }

    func testCardSideIsCappedOnAnIPad() {
        // 13-inch iPad upright (1032 pt wide column): 4 x 4 would be 245 pt tiles; capped.
        XCTAssertEqual(MemoryMatchPresentation.cardSide(width: 1000, height: 1100, columns: 4, rows: 4, spacing: 8),
                       MemoryMatchPresentation.maxCardSide)
        // 5 x 6 on a mini (744 pt wide): fits by width, under the cap.
        XCTAssertEqual(MemoryMatchPresentation.cardSide(width: 712, height: 900, columns: 5, rows: 6, spacing: 8), 136)
        // The biggest phone never reaches the cap.
        XCTAssertLessThan(MemoryMatchPresentation.cardSide(width: 420, height: 700, columns: 4, rows: 4, spacing: 8),
                          MemoryMatchPresentation.maxCardSide)
    }

    func testCardLabelsAndBest() {
        let p = PlayerID("p2")
        XCTAssertEqual(MemoryMatchPresentation.cardLabel(.init(faceUp: false, matchedBy: nil, symbol: nil), index: 5,
                                                         columns: 4, name: name), "Row 2, card 2, face down")
        XCTAssertEqual(MemoryMatchPresentation.cardLabel(.init(faceUp: true, matchedBy: nil, symbol: "dog.fill"), index: 0,
                                                         columns: 4, name: name), "Row 1, card 1, dog")
        XCTAssertEqual(MemoryMatchPresentation.cardLabel(.init(faceUp: false, matchedBy: p, symbol: "dog.fill"), index: 15,
                                                         columns: 4, name: name), "Row 4, card 4, dog, found by Ben")
        XCTAssertNil(MemoryMatchPresentation.bestText(nil))
        XCTAssertNil(MemoryMatchPresentation.bestText(0))
        XCTAssertEqual(MemoryMatchPresentation.bestText(14), "Best: 14 moves")
        XCTAssertEqual(MemoryMatchPresentation.bestMovesKey(cellCount: 16), "MemoryMatch.bestMoves.16")
        XCTAssertEqual(MemoryMatch.listText(["Ava", "Ben", "Cleo"]), "Ava, Ben and Cleo")
        XCTAssertEqual(MemoryMatch.movesText(1), "1 move")
    }
}

/// Learn's Memory Match lesson: the steps that wait are the ones the game reports, and each report fires at its
/// moment (the second card of a turn, a pair of my own).
final class MemoryMatchLessonTests: XCTestCase {
    private typealias Step = LessonCatalog.MemoryMatchStep

    func testEveryStepThatWaitsIsOneTheGameReports() {
        let waiting = Set(LessonCatalog.memoryMatch.filter { $0.advance == .whenDone }.map(\.id))
        XCTAssertEqual(waiting, [Step.flipTwo, Step.pair])
    }

    func testTheSecondCardOfATurnIsTheSecondFlip() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 2, seed: 12)
        let p = try XCTUnwrap(sim.current)
        XCTAssertFalse(MemoryMatchPresentation.isSecondFlip(sim.view, inFlight: []))
        XCTAssertTrue(MemoryMatchPresentation.isSecondFlip(sim.view, inFlight: [0]), "first card still on its way")
        try sim.send(.flip(0), as: p)
        XCTAssertTrue(MemoryMatchPresentation.isSecondFlip(sim.view, inFlight: []))
        let other = (1..<sim.state.tiles.count).first { sim.state.tiles[$0].symbol != sim.state.tiles[0].symbol }!
        try sim.send(.flip(other), as: p)
        XCTAssertFalse(MemoryMatchPresentation.isSecondFlip(sim.view, inFlight: []), "a mismatch is showing")
    }

    func testAPairIsReportedOnlyForItsFinder() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 2, seed: 12)
        let p = try XCTUnwrap(sim.current)
        let q = try XCTUnwrap(sim.ids.first { $0 != p })
        let partner = (1..<sim.state.tiles.count).first { sim.state.tiles[$0].symbol == sim.state.tiles[0].symbol }!
        XCTAssertFalse(MemoryMatchPresentation.isPair(sim.view.lastEvent, by: p))
        try sim.send(.flip(0), as: p)
        try sim.send(.flip(partner), as: p)
        XCTAssertTrue(MemoryMatchPresentation.isPair(sim.view.lastEvent, by: p))
        XCTAssertFalse(MemoryMatchPresentation.isPair(sim.view.lastEvent, by: q))
    }
}
