import XCTest
import GameCore
import Cards
@testable import AppUI

final class GameHelpersTests: XCTestCase {
    let a = Card(.ace, .spades), k = Card(.king, .hearts), q = Card(.queen, .clubs)

    func testHandSelectionToggles() {
        var s: Set<Card> = []
        s = HandSelection.toggle(a, in: s)
        s = HandSelection.toggle(k, in: s)
        XCTAssertEqual(s, [a, k])
        s = HandSelection.toggle(a, in: s)
        XCTAssertEqual(s, [k])
    }

    func testHandSelectionLimits() {
        XCTAssertEqual(HandSelection.toggle(k, in: [a], limit: 1), [k], "single-select replaces")
        XCTAssertEqual(HandSelection.toggle(a, in: [a], limit: 1), [], "single-select deselects")
        XCTAssertEqual(HandSelection.toggle(q, in: [a, k], limit: 2), [a, k], "full selection ignores new taps")
        XCTAssertEqual(HandSelection.toggle(k, in: [a, k], limit: 2), [a], "but still deselects")
        XCTAssertEqual(HandSelection.toggle(a, in: [], limit: 0), [])
    }

    func testPendingActionEndsWhenTheTokenMoves() {
        var pending = PendingAction<Int>()
        XCTAssertFalse(pending.isPending(at: 3))
        XCTAssertTrue(pending.begin(at: 3))
        XCTAssertTrue(pending.isPending(at: 3))
        XCTAssertFalse(pending.begin(at: 3), "a double tap before the answer is dropped")
        XCTAssertFalse(pending.isPending(at: 4), "the host's answer moved the token on")
        XCTAssertTrue(pending.begin(at: 4), "the next move can go at once")
        pending.clear()
        XCTAssertFalse(pending.isPending(at: 4), "a refusal or timeout lets the player try again")
        XCTAssertNil(pending.sentAt)
    }

    func testCountdown() {
        let c = Countdown(remaining: 7.2, total: 30)
        XCTAssertEqual(c.displaySeconds, 8)
        XCTAssertEqual(c.fraction, 0.24, accuracy: 1e-9)
        XCTAssertTrue(c.isUrgent)
        XCTAssertFalse(Countdown(remaining: 20, total: 30).isUrgent)
        XCTAssertTrue(Countdown(remaining: 4, total: 100).isUrgent, "last five seconds are urgent")
        let done = Countdown(remaining: -3, total: 10)
        XCTAssertEqual(done.remaining, 0)
        XCTAssertTrue(done.isFinished)
        XCTAssertFalse(done.isUrgent)
        XCTAssertEqual(Countdown(remaining: 50, total: 10).fraction, 1)
        let weird = Countdown(remaining: .nan, total: .infinity)
        XCTAssertEqual(weird.fraction, 0)
        XCTAssertTrue(weird.total > 0)
    }

    func testConfettiIsDeterministicAndFallsOut() {
        let a = ConfettiParticle.burst(count: 50, seed: 3), b = ConfettiParticle.burst(count: 50, seed: 3)
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, ConfettiParticle.burst(count: 50, seed: 4))
        XCTAssertEqual(ConfettiParticle.burst(count: -1, seed: 1), [])
        for p in a {
            XCTAssertTrue((0...1).contains(p.x))
            XCTAssertTrue((0..<PlayerPalette.count).contains(p.colorIndex))
            XCTAssertNil(p.position(at: p.delay - 0.01))
            XCTAssertNotNil(p.position(at: p.delay))
        }
        let end = ConfettiParticle.lifetime(of: a)
        XCTAssertTrue(a.allSatisfy { $0.position(at: end + 0.01) == nil })
        XCTAssertEqual(ConfettiParticle.lifetime(of: []), 0)
    }

    func testGameAccentIsStableAndInRange() {
        let i = BumpGame.info.accentIndex
        XCTAssertEqual(i, BumpGame.info.accentIndex)
        XCTAssertTrue((0..<PlayerPalette.count).contains(i))
    }

    func testStandingRowPlayerInfo() {
        let p = PlayerInfo(id: PlayerID("x"), name: "Xi", avatar: "dog.fill", colorIndex: 5)
        let rows = StandingsFormatter.rows(for: GameResult(standings: [PlayerStanding(playerID: p.id, rank: 1)], headline: ""),
                                           players: [p], me: p.id)
        XCTAssertEqual(rows[0].playerInfo, p)
    }
}
