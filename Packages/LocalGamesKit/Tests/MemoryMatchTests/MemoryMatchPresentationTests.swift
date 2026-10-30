import XCTest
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
        XCTAssertEqual(mine.text(name: name), "Your turn — find a pair!")
        XCTAssertTrue(mine.isMyTurn)
        let theirs = MemoryMatchPresentation.banner(sim.view, me: q, isSolo: false)
        XCTAssertEqual(theirs.text(name: name), "\(name(p))'s turn — watch closely!")
        XCTAssertFalse(theirs.isMyTurn)

        try sim.send(.flip(0), as: p)
        XCTAssertEqual(MemoryMatchPresentation.banner(sim.view, me: p, isSolo: false).text(name: name), "Now find its partner!")

        let partnerless = (1..<sim.state.tiles.count).first { sim.state.tiles[$0].emoji != sim.state.tiles[0].emoji }!
        try sim.send(.flip(partnerless), as: p)
        XCTAssertEqual(MemoryMatchPresentation.banner(sim.view, me: p, isSolo: false), .flippingBack(mine: true))
        XCTAssertEqual(MemoryMatchPresentation.banner(sim.view, me: q, isSolo: false), .flippingBack(mine: false))
        XCTAssertEqual(MemoryMatchPresentation.eventText(sim.view, me: p, name: name), "No match this time.")
        XCTAssertEqual(MemoryMatchPresentation.eventText(sim.view, me: q, name: name), "No match for \(name(p)).")
    }

    func testSoloBannerAndAllFound() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 1, seed: 32)
        XCTAssertEqual(MemoryMatchPresentation.banner(sim.view, me: sim[0], isSolo: true).text(name: name), "Find a pair!")
        XCTAssertNil(MemoryMatchPresentation.eventText(sim.view, me: sim[0], name: name))
        try sim.match(8)
        let banner = MemoryMatchPresentation.banner(sim.view, me: sim[0], isSolo: true)
        XCTAssertEqual(banner, .allFound)
        XCTAssertEqual(banner.text(name: name), "All pairs found! 🎉")
        XCTAssertEqual(banner.systemImage, "party.popper.fill")
    }

    func testEventTexts() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 3, seed: 33)
        let p = try XCTUnwrap(sim.current)
        let q = try XCTUnwrap(sim.ids.first { $0 != p })
        let (a, _) = try XCTUnwrap(sim.faceDownPair())
        let emoji = sim.state.tiles[a].emoji
        try sim.matchOne()
        XCTAssertEqual(MemoryMatchPresentation.eventText(sim.view, me: p, name: name), "You found a pair of \(emoji)!")
        XCTAssertEqual(MemoryMatchPresentation.eventText(sim.view, me: q, name: name), "\(name(p)) found a pair of \(emoji)!")
        try sim.playerLeft(q)
        XCTAssertEqual(MemoryMatchPresentation.eventText(sim.view, me: p, name: name), "\(name(q)) left — their pairs still count.")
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

    func testCardSideFitsTheSpace() {
        XCTAssertEqual(MemoryMatchPresentation.cardSide(width: 358, height: 500, columns: 4, rows: 4, spacing: 8), 83)
        XCTAssertEqual(MemoryMatchPresentation.cardSide(width: 358, height: 300, columns: 4, rows: 4, spacing: 8), 69)
        XCTAssertEqual(MemoryMatchPresentation.cardSide(width: 358, height: 520, columns: 5, rows: 6, spacing: 8), 65)
        XCTAssertEqual(MemoryMatchPresentation.cardSide(width: 100, height: 100, columns: 0, rows: 4, spacing: 8), 0)
        XCTAssertEqual(MemoryMatchPresentation.cardSide(width: 10, height: 10, columns: 4, rows: 4, spacing: 8), 0)
        XCTAssertEqual(MemoryMatchPresentation.cardSide(width: .nan, height: 10, columns: 4, rows: 4, spacing: 8), 0)
        XCTAssertEqual(MemoryMatchPresentation.cardSide(width: .infinity, height: 400, columns: 4, rows: 4, spacing: 8), 0)
    }

    func testCardLabelsAndBest() {
        let p = PlayerID("p2")
        XCTAssertEqual(MemoryMatchPresentation.cardLabel(.init(faceUp: false, matchedBy: nil, emoji: nil), index: 5,
                                                         columns: 4, name: name), "Row 2, card 2, face down")
        XCTAssertEqual(MemoryMatchPresentation.cardLabel(.init(faceUp: true, matchedBy: nil, emoji: "🐶"), index: 0,
                                                         columns: 4, name: name), "Row 1, card 1, 🐶")
        XCTAssertEqual(MemoryMatchPresentation.cardLabel(.init(faceUp: false, matchedBy: p, emoji: "🐶"), index: 15,
                                                         columns: 4, name: name), "Row 4, card 4, 🐶, found by Ben")
        XCTAssertNil(MemoryMatchPresentation.bestText(nil))
        XCTAssertNil(MemoryMatchPresentation.bestText(0))
        XCTAssertEqual(MemoryMatchPresentation.bestText(14), "Best: 14 moves")
        XCTAssertEqual(MemoryMatchPresentation.bestMovesKey(cellCount: 16), "MemoryMatch.bestMoves.16")
        XCTAssertEqual(MemoryMatch.listText(["Ava", "Ben", "Cleo"]), "Ava, Ben and Cleo")
        XCTAssertEqual(MemoryMatch.movesText(1), "1 move")
    }
}
