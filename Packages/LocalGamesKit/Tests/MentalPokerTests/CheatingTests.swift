import XCTest
import Foundation
import MentalPoker

final class CheatingTests: XCTestCase {
    func testSwapInLockRoundIsCaught() throws {
        var table = Table(players: 4, seed: 101)
        table.tamper = { player, message in
            guard player == 2, case var .lockedDeck(deck) = message else { return message }
            deck.swapAt(3, 9)
            return .lockedDeck(deck)
        }
        try table.setUp()
        _ = try table.dealHoldEm()
        let report = try table.finish()
        XCTAssertFalse(report.isValid)
        XCTAssertEqual(report.cheaters, [2])
        let violation = try XCTUnwrap(report.violations.first { $0.kind == .lockTampered })
        XCTAssertEqual(violation.player, 2)
        XCTAssertEqual(violation.card, 3)
        XCTAssertTrue(violation.detail.contains("3, 9"), violation.detail)
    }

    func testSubstitutedCardInShuffleRoundIsCaught() throws {
        var table = Table(players: 3, seed: 102)
        let group = table.state.group
        table.tamper = { player, message in
            // Player 0 replaces one card with a fresh element (e.g. an extra ace re-encrypted by themselves).
            guard player == 0, case var .shuffledDeck(deck) = message else { return message }
            deck[0] = CardEncoding.encode(0, in: group).modPow(65537, group.p)
            return .shuffledDeck(deck)
        }
        try table.setUp()
        let report = try table.finish()
        XCTAssertEqual(report.cheaters, [0])
        XCTAssertEqual(report.violations.first?.kind, .shuffleTampered)
    }

    func testLyingKeyShareIsDetectedAndBlamed() throws {
        var table = Table(players: 3, seed: 103)
        table.tamper = { player, message in
            guard player == 1, case let .keyShare(card, key) = message, card == 0 else { return message }
            return .keyShare(card: card, key: key + 2)
        }
        try table.setUp()
        try table.state.requestDeal(card: 0, to: 2)   // player 1 lies about this one
        try table.state.requestDeal(card: 1, to: 2)
        try table.pump()
        XCTAssertTrue(table.state.isCardReadable(0, by: 2))
        XCTAssertNil(decryptCard(card: 0, secrets: table.secrets[2], state: table.state), "bad share must not decode")
        XCTAssertNotNil(decryptCard(card: 1, secrets: table.secrets[2], state: table.state))
        // The victim disputes; the host ends the hand and verifies.
        try table.state.apply(.dispute(card: 0), from: 2)
        XCTAssertEqual(table.state.disputes, [0: 2])
        let report = try table.finish()
        XCTAssertEqual(report.cheaters, [1])
        let v = try XCTUnwrap(report.violations.first)
        XCTAssertEqual(v.kind, .keyShareMismatch)
        XCTAssertEqual(v.card, 0)
        XCTAssertNotNil(report.deckOrder[0], "with the published keys the true card is still known")
    }

    func testLyingShareOnPublicCardMarksItUnreadable() throws {
        var table = Table(players: 3, seed: 104)
        table.tamper = { player, message in
            guard player == 0, case let .keyShare(card, key) = message else { return message }
            return .keyShare(card: card, key: key + 2)
        }
        try table.setUp()
        let flop = try table.state.revealNextCard()
        try table.pump()
        XCTAssertNil(table.state.revealedCard(flop))
        XCTAssertEqual(table.state.unreadableCards, [flop])
        XCTAssertEqual(try table.finish().cheaters, [0])
    }

    func testPublishingDifferentKeysThanCommittedIsCaught() throws {
        var table = Table(players: 3, seed: 105)
        let other = PlayerSecrets.make(group: .testing128, cardCount: 52, using: &RNGBox.shared)
        table.tamper = { player, message in
            guard player == 1, case .publishKeys = message else { return message }
            return .publishKeys(other.publicPart)
        }
        try table.setUp()
        let report = try table.finish()
        XCTAssertEqual(report.cheaters, [1])
        XCTAssertEqual(report.violations.map(\.kind), [.commitmentMismatch])
    }

    func testFalseDisputeIsBlamedOnTheDisputer() throws {
        var table = Table(players: 3, seed: 106)
        try table.setUp()
        try table.state.requestDeal(card: 0, to: 1)
        try table.pump()
        try table.state.apply(.dispute(card: 0), from: 1)
        let report = try table.finish()
        XCTAssertEqual(report.cheaters, [1])
        XCTAssertEqual(report.violations.map(\.kind), [.falseDispute])
    }

    func testHandAbortedBeforeShuffleEndsIsIncomplete() throws {
        var table = Table(players: 3, seed: 107)
        table.silent = [2]
        try table.pump()
        XCTAssertEqual(table.state.phase, .commit)
        let report = verifyHand(table.state)
        XCTAssertTrue(report.violations.contains { $0.kind == .transcriptIncomplete })
        XCTAssertEqual(report.cheaters, [])
    }
}

/// Shared deterministic RNG for one-off draws inside tests.
enum RNGBox {
    static var shared = TestRNG(seed: 0xABCDEF)
}
