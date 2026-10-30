import XCTest
import Foundation
import MentalPoker

/// A host + players harness driving the pure protocol functions directly.
struct Table {
    var state: DeckProtocolState
    var secrets: [PlayerSecrets]
    /// Optional interceptor to let a test make a player cheat: (player, honest message) → message to send.
    var tamper: ((Int, DeckMessage) -> DeckMessage)?
    /// Players that stopped responding.
    var silent: Set<Int> = []

    init(players: Int, seed: UInt64, group: MentalPokerGroup = .testing128, handID: String = "hand-1") {
        var rng = TestRNG(seed: seed)
        state = DeckProtocolState(handID: handID, players: (0..<players).map { "p\($0 + 1)" }, group: group)
        secrets = (0..<players).map { _ in PlayerSecrets.make(group: group, cardCount: 52, using: &rng) }
    }

    /// Delivers every due message until nobody has anything to send.
    mutating func pump() throws {
        for _ in 0..<200 {
            var any = false
            for p in secrets.indices where !silent.contains(p) {
                for message in pendingMessages(for: p, state: state, secrets: secrets[p]) {
                    any = true
                    try state.apply(tamper?(p, message) ?? message, from: p)
                }
            }
            if !any { return }
        }
        XCTFail("protocol did not converge")
    }

    /// Commit, shuffle and lock.
    mutating func setUp() throws {
        try pump()
        XCTAssertEqual(state.phase, .ready)
    }

    /// Two hole cards each (round-robin, like a real dealer) and a five-card board.
    mutating func dealHoldEm() throws -> (hole: [[Int]], board: [Int]) {
        var hole = Array(repeating: [Int](), count: secrets.count)
        for _ in 0..<2 {
            for p in secrets.indices { hole[p].append(try state.dealNextCard(to: p)) }
        }
        var board: [Int] = []
        for _ in 0..<5 { board.append(try state.revealNextCard()) }
        try pump()
        return (hole, board)
    }

    mutating func finish() throws -> VerificationReport {
        try state.beginVerification()
        try pump()
        return verifyHand(state)
    }
}

final class DealProtocolTests: XCTestCase {
    func runFullHand(players: Int, seed: UInt64) throws {
        var table = Table(players: players, seed: seed)
        XCTAssertEqual(table.state.phase, .commit)
        XCTAssertEqual(table.state.waitingOn, Array(0..<players))
        try table.setUp()
        XCTAssertEqual(table.state.shuffleRounds.count, players)
        XCTAssertEqual(table.state.lockRounds.count, players)
        let (hole, board) = try table.dealHoldEm()
        XCTAssertEqual(table.state.waitingOn, [])

        var seen: [Int] = []
        for p in 0..<players {
            for position in hole[p] {
                XCTAssertTrue(table.state.isCardReadable(position, by: p))
                let card = try XCTUnwrap(decryptCard(card: position, secrets: table.secrets[p], state: table.state))
                XCTAssertTrue((0..<52).contains(card))
                seen.append(card)
                // Nobody else can read it — not even with their own secrets.
                for other in 0..<players where other != p {
                    XCTAssertFalse(table.state.isCardReadable(position, by: other))
                    XCTAssertNil(decryptCard(card: position, secrets: table.secrets[other], state: table.state))
                }
                XCTAssertNil(table.state.revealedCard(position))
            }
        }
        for position in board {
            let card = try XCTUnwrap(table.state.revealedCard(position))
            for p in 0..<players {
                XCTAssertTrue(table.state.isCardReadable(position, by: p))
                XCTAssertEqual(decryptCard(card: position, secrets: table.secrets[p], state: table.state), card)
            }
            seen.append(card)
        }
        XCTAssertEqual(seen.count, players * 2 + 5)
        XCTAssertEqual(Set(seen).count, seen.count, "duplicate card dealt")
        // Undealt cards are unreadable by anyone.
        let undealt = try XCTUnwrap(table.state.nextUndealtCard)
        for p in 0..<players { XCTAssertNil(decryptCard(card: undealt, secrets: table.secrets[p], state: table.state)) }

        let report = try table.finish()
        XCTAssertEqual(table.state.phase, .finished)
        XCTAssertTrue(report.isValid, report.violations.map(\.description).joined(separator: "\n"))
        XCTAssertEqual(report.cheaters, [])
        XCTAssertEqual(Set(report.deckOrder.compactMap { $0 }), Set(0..<52))
        for p in 0..<players {
            for position in hole[p] {
                XCTAssertEqual(report.deckOrder[position], decryptCard(card: position, secrets: table.secrets[p], state: table.state))
            }
        }
    }

    func testThreePlayerHand() throws { try runFullHand(players: 3, seed: 11) }
    func testSixPlayerHand() throws { try runFullHand(players: 6, seed: 12) }
    func testHeadsUpAndSolo() throws {
        try runFullHand(players: 2, seed: 13)
        var solo = Table(players: 1, seed: 14)
        try solo.setUp()
        let c = try solo.state.dealNextCard(to: 0)
        XCTAssertNotNil(decryptCard(card: c, secrets: solo.secrets[0], state: solo.state))
    }

    func testShuffleActuallyPermutes() throws {
        var a = Table(players: 3, seed: 21), b = Table(players: 3, seed: 22)
        try a.setUp(); try b.setUp()
        try a.state.beginVerification(); try a.pump()
        try b.state.beginVerification(); try b.pump()
        let orderA = verifyHand(a.state).deckOrder, orderB = verifyHand(b.state).deckOrder
        XCTAssertNotEqual(orderA, orderB)
        XCTAssertNotEqual(orderA, (0..<52).map { Optional($0) })
    }

    func testIdempotenceAndDuplicates() throws {
        var table = Table(players: 3, seed: 31)
        let commit = try XCTUnwrap(nextMessage(for: 0, state: table.state, secrets: table.secrets[0]))
        try table.state.apply(commit, from: 0)
        XCTAssertNil(nextMessage(for: 0, state: table.state, secrets: table.secrets[0]))
        XCTAssertThrowsError(try table.state.apply(commit, from: 0)) { XCTAssertEqual($0 as? DeckProtocolError, .alreadySent) }
        XCTAssertEqual(table.state.waitingOn, [1, 2])
        try table.pump()
        try table.state.requestDeal(card: 0, to: 1)
        XCTAssertEqual(table.state.pendingKeyShares(for: 0), [0])
        XCTAssertEqual(table.state.pendingKeyShares(for: 1), [])
        XCTAssertEqual(table.state.missingShares(for: 0), [0, 2])
        try table.pump()
        XCTAssertEqual(table.state.missingShares(for: 0), [])
        XCTAssertEqual(table.state.dealt, [0: 1])
        XCTAssertEqual(table.state.cards(dealtTo: 1), [0])
        XCTAssertEqual(pendingMessages(for: 0, state: table.state, secrets: table.secrets[0]), [])
    }

    func testRejectsOutOfTurnAndMalformedMessages() throws {
        var table = Table(players: 3, seed: 41)
        let s = table.secrets
        // Shuffle before commit phase is over.
        XCTAssertThrowsError(try table.state.apply(.shuffledDeck(table.state.deck), from: 0)) {
            XCTAssertEqual($0 as? DeckProtocolError, .wrongPhase)
        }
        XCTAssertThrowsError(try table.state.apply(.commit(Data([1, 2, 3])), from: 0))
        XCTAssertThrowsError(try table.state.apply(.commit(Data(count: 32)), from: 7)) {
            XCTAssertEqual($0 as? DeckProtocolError, .unknownPlayer)
        }
        XCTAssertThrowsError(try table.state.requestDeal(card: 0, to: 0)) { XCTAssertEqual($0 as? DeckProtocolError, .wrongPhase) }
        for p in 0..<3 { try table.state.apply(.commit(s[p].commitment(playerIndex: p, state: table.state)), from: p) }
        XCTAssertEqual(table.state.phase, .shuffle(turn: 0))
        let before = table.state
        let honest = s[1].shuffle(table.state.deck)
        XCTAssertThrowsError(try table.state.apply(.shuffledDeck(honest), from: 1)) { XCTAssertEqual($0 as? DeckProtocolError, .notYourTurn) }
        let mine = s[0].shuffle(table.state.deck)
        XCTAssertThrowsError(try table.state.apply(.shuffledDeck(Array(mine.dropLast())), from: 0))
        XCTAssertThrowsError(try table.state.apply(.shuffledDeck([mine[0]] + mine.dropFirst().dropLast() + [mine[0]]), from: 0))
        XCTAssertThrowsError(try table.state.apply(.shuffledDeck([BigUInt(1)] + mine.dropFirst()), from: 0))
        XCTAssertThrowsError(try table.state.apply(.shuffledDeck([table.state.group.p] + mine.dropFirst()), from: 0))
        XCTAssertThrowsError(try table.state.apply(.lockedDeck(mine), from: 0)) { XCTAssertEqual($0 as? DeckProtocolError, .wrongPhase) }
        XCTAssertEqual(table.state, before, "rejected messages must not mutate state")
        try table.pump()

        try table.state.requestDeal(card: 5, to: 2)
        XCTAssertThrowsError(try table.state.requestDeal(card: 5, to: 1)) { XCTAssertEqual($0 as? DeckProtocolError, .alreadyRequested) }
        XCTAssertThrowsError(try table.state.requestDeal(card: 52, to: 1)) { XCTAssertEqual($0 as? DeckProtocolError, .invalidCard) }
        XCTAssertThrowsError(try table.state.requestDeal(card: 6, to: 9)) { XCTAssertEqual($0 as? DeckProtocolError, .unknownPlayer) }
        // The recipient may never publish their own key for a private card.
        XCTAssertThrowsError(try table.state.apply(.keyShare(card: 5, key: s[2].cardKeys[5]), from: 2))
        XCTAssertThrowsError(try table.state.apply(.keyShare(card: 9, key: s[0].cardKeys[9]), from: 0)) {
            XCTAssertEqual($0 as? DeckProtocolError, .notRequested)
        }
        XCTAssertThrowsError(try table.state.apply(.keyShare(card: 5, key: 0), from: 0))
        XCTAssertThrowsError(try table.state.apply(.publishKeys(s[0].publicPart), from: 0)) { XCTAssertEqual($0 as? DeckProtocolError, .wrongPhase) }
        XCTAssertThrowsError(try table.state.apply(.dispute(card: 5), from: 1))
    }

    func testShowdownRevealOfADealtCard() throws {
        var table = Table(players: 4, seed: 51)
        try table.setUp()
        let (hole, _) = try table.dealHoldEm()
        let position = hole[2][1]
        let privately = try XCTUnwrap(decryptCard(card: position, secrets: table.secrets[2], state: table.state))
        try table.state.requestReveal(card: position)
        XCTAssertEqual(table.state.waitingOn, [2])
        XCTAssertNil(decryptCard(card: position, secrets: table.secrets[0], state: table.state))
        try table.pump()
        XCTAssertEqual(table.state.revealedCard(position), privately)
        XCTAssertEqual(decryptCard(card: position, secrets: table.secrets[0], state: table.state), privately)
        try table.state.requestReveal(card: position) // idempotent
        XCTAssertTrue(try table.finish().isValid)
    }

    func testFoldedPlayerReleasesKeysAndGoesSilent() throws {
        var table = Table(players: 4, seed: 61)
        try table.setUp()
        for p in 0..<4 { try table.state.dealNextCard(to: p) }
        try table.pump()
        let release = try XCTUnwrap(releaseMessage(for: 3, state: table.state, secrets: table.secrets[3]))
        try table.state.apply(release, from: 3)
        XCTAssertNil(releaseMessage(for: 3, state: table.state, secrets: table.secrets[3]))
        table.silent.insert(3)
        XCTAssertThrowsError(try table.state.requestDeal(card: 40, to: 3))
        let more = try table.state.dealNextCard(to: 0)
        let flop = try table.state.revealNextCard()
        XCTAssertEqual(table.state.pendingKeyShares(for: 3), [])
        try table.pump()
        XCTAssertNotNil(decryptCard(card: more, secrets: table.secrets[0], state: table.state))
        XCTAssertNotNil(table.state.revealedCard(flop))
        // The folded player's own card stays private.
        XCTAssertNil(decryptCard(card: 3, secrets: table.secrets[0], state: table.state))
        table.silent = []
        XCTAssertTrue(try table.finish().isValid)
    }

    func testMissingPlayerAtVerificationIsReportedButNotACheater() throws {
        var table = Table(players: 3, seed: 71)
        try table.setUp()
        try table.state.beginVerification()
        table.silent = [1]
        try table.pump()
        XCTAssertEqual(table.state.phase, .verifying)
        XCTAssertEqual(table.state.waitingOn, [1])
        let report = verifyHand(table.state)
        XCTAssertFalse(report.isValid)
        XCTAssertEqual(report.violations.map(\.kind), [.missingKeys])
        XCTAssertEqual(report.cheaters, [])
    }
}
