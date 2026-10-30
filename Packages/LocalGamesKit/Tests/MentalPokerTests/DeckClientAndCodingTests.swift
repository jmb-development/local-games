import XCTest
import Foundation
import MentalPoker

final class DeckClientTests: XCTestCase {
    /// Drives a hand exactly as Hold'em's autoActions would: each client looks at the host state and sends.
    func testClientsDriveAHandWithoutRepeatingThemselves() throws {
        let ids = ["ava", "ben", "cleo", "dev"]
        var state = DeckProtocolState(handID: "h1", players: ids, group: .testing128)
        var clients = Array(repeating: DeckClient(), count: ids.count)
        var rngs = (0..<ids.count).map { TestRNG(seed: UInt64(200 + $0)) }

        func pump() throws {
            for _ in 0..<100 {
                var any = false
                for i in ids.indices {
                    let out = clients[i].messages(me: ids[i], state: state, using: &rngs[i])
                    // Calling again on the same (stale) state yields nothing: autoActions converges.
                    XCTAssertEqual(clients[i].messages(me: ids[i], state: state, using: &rngs[i]), [])
                    for m in out { any = true; try state.apply(m, from: ids[i]) }
                }
                if !any { return }
            }
            XCTFail("did not converge")
        }

        try pump()
        XCTAssertEqual(state.phase, .ready)
        for i in ids.indices { try state.dealNextCard(to: i); try state.dealNextCard(to: i) }
        let flop = [try state.revealNextCard(), try state.revealNextCard(), try state.revealNextCard()]
        try pump()
        var all: [Int] = []
        for i in ids.indices {
            let mine = state.cards(dealtTo: i)
            XCTAssertEqual(mine.count, 2)
            for position in mine { all.append(try XCTUnwrap(clients[i].card(at: position))) }
            for position in flop { XCTAssertEqual(clients[i].card(at: position), state.revealedCard(position)) }
            XCTAssertEqual(clients[i].knownCards.count, 5)
        }
        XCTAssertEqual(Set(all + flop.compactMap { state.revealedCard($0) }).count, 11)

        // Fold: client 3 releases and goes away; the turn card still comes out.
        let release = try XCTUnwrap(clients[3].releaseMessage(me: "dev", state: state))
        XCTAssertNil(clients[3].releaseMessage(me: "dev", state: state))
        try state.apply(release, from: 3)
        let turn = try state.revealNextCard()
        try pump()
        XCTAssertNotNil(state.revealedCard(turn))

        try state.beginVerification()
        try pump()
        XCTAssertEqual(state.phase, .finished)
        XCTAssertTrue(verifyHand(state).isValid)

        // A new hand id makes fresh secrets.
        let old = clients[0].secrets
        let next = DeckProtocolState(handID: "h2", players: ids, group: .testing128)
        XCTAssertEqual(clients[0].messages(me: "ava", state: next, using: &rngs[0]).count, 1)
        XCTAssertNotEqual(clients[0].secrets, old)
        XCTAssertEqual(clients[0].knownCards, [:])
        // Not in the hand: nothing to do.
        var outsider = DeckClient()
        XCTAssertEqual(outsider.messages(me: "zed", state: next), [])
    }

    func testClientDisputesABadShareAutomatically() throws {
        let ids = ["a", "b", "c"]
        var state = DeckProtocolState(handID: "x", players: ids, group: .testing128)
        var clients = Array(repeating: DeckClient(), count: 3)
        var rng = TestRNG(seed: 300)
        func pump(lie: Bool) throws {
            for _ in 0..<50 {
                var any = false
                for i in 0..<3 {
                    for var m in clients[i].messages(me: ids[i], state: state, using: &rng) {
                        if lie, i == 0, case let .keyShare(card, key) = m { m = .keyShare(card: card, key: key + 2) }
                        any = true
                        try state.apply(m, from: i)
                    }
                }
                if !any { return }
            }
        }
        try pump(lie: false)
        try state.requestDeal(card: 0, to: 1)
        try pump(lie: true)
        XCTAssertEqual(state.disputes, [0: 1])
        XCTAssertNil(clients[1].card(at: 0))
        try state.beginVerification()
        try pump(lie: false)
        XCTAssertEqual(verifyHand(state).cheaters, [0])
    }

    func testTranscriptFreeViewStillDrivesClients() throws {
        var table = Table(players: 3, seed: 400)
        try table.setUp()
        try table.state.requestDeal(card: 0, to: 0)
        let view = table.state.withoutTranscript()
        XCTAssertEqual(view.shuffleRounds, [])
        XCTAssertEqual(pendingMessages(for: 1, state: view, secrets: table.secrets[1]),
                       pendingMessages(for: 1, state: table.state, secrets: table.secrets[1]))
        XCTAssertTrue(verifyHand(view).violations.contains { $0.kind == .transcriptIncomplete })
    }
}

final class DeckRoundTests: XCTestCase {
    /// Rounds taken through `dueRound` / `compute` / `record` (as the app does off the main thread) produce exactly
    /// the deck the inline path produces with the same secrets, and each is sent once.
    func testDeferredRoundsMatchTheInlinePath() throws {
        let ids = ["ava", "ben", "cleo"]
        func run(deferred: Bool) throws -> DeckProtocolState {
            var state = DeckProtocolState(handID: "h1", players: ids, group: .testing128)
            var clients = Array(repeating: DeckClient(), count: ids.count)
            var rngs = (0..<ids.count).map { TestRNG(seed: UInt64(300 + $0)) }
            for _ in 0..<50 {
                var any = false
                for i in ids.indices {
                    var out: [DeckMessage] = []
                    if deferred, let round = clients[i].dueRound(me: ids[i], state: state) {
                        let message = round.compute()
                        out.append(try XCTUnwrap(clients[i].record(message, for: round, state: state)))
                        XCTAssertNil(clients[i].record(message, for: round, state: state), "sent once")
                        XCTAssertNil(clients[i].dueRound(me: ids[i], state: state))
                    }
                    out += clients[i].messages(me: ids[i], state: state, deferringRounds: deferred, using: &rngs[i])
                    for m in out { any = true; try state.apply(m, from: i) }
                }
                if !any { break }
            }
            return state
        }
        let deferred = try run(deferred: true)
        XCTAssertEqual(deferred.phase, .ready)
        XCTAssertEqual(deferred, try run(deferred: false))
    }

    /// Both players committed; it is ava's (seat 0) turn to shuffle. Returns the state and ava's client.
    private func shuffleTurn(seed: UInt64) throws -> (DeckProtocolState, DeckClient) {
        var state = DeckProtocolState(handID: "h1", players: ["ava", "ben"], group: .testing128)
        var ava = DeckClient(), ben = DeckClient()
        var rng = TestRNG(seed: seed)
        for m in ava.messages(me: "ava", state: state, using: &rng) { try state.apply(m, from: 0) }
        for m in ben.messages(me: "ben", state: state, using: &rng) { try state.apply(m, from: 1) }
        return (state, ava)
    }

    /// A result that arrives after the snapshot moved on (another hand, or the round already applied) is dropped.
    func testStaleResultsAreNotSent() throws {
        var (state, client) = try shuffleTurn(seed: 9)
        var rng = TestRNG(seed: 9)
        XCTAssertEqual(state.phase, .shuffle(turn: 0))
        XCTAssertEqual(client.messages(me: "ava", state: state, deferringRounds: true, using: &rng), [])
        let round = try XCTUnwrap(client.dueRound(me: "ava", state: state))
        XCTAssertNil(client.record(round.compute(), for: round, state: DeckProtocolState(handID: "h1", players: ["ava", "ben"],
                                                                                       group: .testing128)),
                     "not ava's turn in that snapshot")
        let shuffle = try XCTUnwrap(client.dueRound(me: "ava", state: state))
        let next = DeckProtocolState(handID: "h2", players: ["ava", "ben"], group: .testing128)
        XCTAssertNil(client.record(shuffle.compute(), for: shuffle, state: next), "another hand")
        let message = try XCTUnwrap(client.record(shuffle.compute(), for: shuffle, state: state))
        try state.apply(message, from: 0)
        XCTAssertEqual(state.phase, .shuffle(turn: 1))
        XCTAssertNil(client.dueRound(me: "ava", state: state))
        XCTAssertNil(client.record(shuffle.compute(), for: shuffle, state: state), "the shuffle is no longer asked for")
    }

    /// Without a handler the worker computes inline; with one it computes in the background, calls back on the
    /// main actor, and then hands out the same message.
    @MainActor
    func testWorkerRunsInlineOrInTheBackground() async throws {
        let (state, client) = try shuffleTurn(seed: 10)
        let round = try XCTUnwrap(client.dueRound(me: "ava", state: state))
        let expected = round.compute()
        XCTAssertEqual(DeckRoundWorker().result(for: round), expected)

        let worker = DeckRoundWorker()
        let done = expectation(description: "finished")
        worker.computeInBackground { done.fulfill() }
        XCTAssertNil(worker.result(for: round))
        let again = worker.result(for: round)   // still running, or (small test group) already done
        XCTAssertTrue(again == nil || again == expected, "never started twice (the expectation would overfulfill)")
        await fulfillment(of: [done], timeout: 10)
        XCTAssertEqual(worker.result(for: round), expected)
    }
}

final class CodingTests: XCTestCase {
    func roundTrip<T: Codable & Equatable>(_ value: T, file: StaticString = #filePath, line: UInt = #line) throws {
        let data = try JSONEncoder().encode(value)
        XCTAssertEqual(try JSONDecoder().decode(T.self, from: data), value, file: file, line: line)
    }

    func testStateSecretsAndReportsRoundTrip() throws {
        var table = Table(players: 3, seed: 500)
        try roundTrip(table.state)
        try table.setUp()
        let (hole, _) = try table.dealHoldEm()
        try roundTrip(table.state)
        try roundTrip(table.secrets[0])
        try roundTrip(table.secrets[0].publicPart)
        let decoded = try JSONDecoder().decode(DeckProtocolState.self, from: JSONEncoder().encode(table.state))
        XCTAssertNotNil(decryptCard(card: hole[1][0], secrets: table.secrets[1], state: decoded))
        let report = try table.finish()
        try roundTrip(table.state)
        try roundTrip(report)
        try roundTrip(DeckMessage.keyShare(card: 3, key: 12345))
        try roundTrip(DeckMessage.releaseKeys([1: 7, 2: 9]))
        try roundTrip(DeckPhase.lock(turn: 2))
        var client = DeckClient()
        _ = client.messages(me: "p1", state: table.state, using: &RNGBox.shared)
        try roundTrip(client)
        XCTAssertEqual(DeckProtocolError.notYourTurn.description, "It's not your turn to shuffle")
    }
}

final class PerformanceTests: XCTestCase {
    /// One player's shuffle round over 52 cards in the production 1024-bit group.
    func testShuffleRoundOn1024BitGroup() {
        var rng = TestRNG(seed: 600)
        let group = MentalPokerGroup.oakley1024
        let secrets = PlayerSecrets.make(group: group, cardCount: 52, using: &rng)
        let deck = CardEncoding.deck(cardCount: 52, in: group)
        var start = Date()
        let shuffled = secrets.shuffle(deck)
        let shuffleTime = Date().timeIntervalSince(start)
        start = Date()
        let locked = secrets.lock(shuffled, group: group)
        let lockTime = Date().timeIntervalSince(start)
        print("MentalPoker perf (1024-bit, 52 cards): shuffle round \(String(format: "%.3f", shuffleTime))s, lock round \(String(format: "%.3f", lockTime))s")
        XCTAssertEqual(Set(shuffled).count, 52)
        XCTAssertEqual(locked.count, 52)
        XCTAssertLessThan(shuffleTime, 20)
        XCTAssertLessThan(lockTime, 60)
        // The lock round is reversible with the per-card keys: strip card 0 back to the shuffled value.
        let inverse = secrets.cardKeys[0].modInverse(group.pMinusOne)!
        XCTAssertEqual(secrets.key.encrypt(locked[0].modPow(inverse, group.p)), shuffled[0])
    }

    /// A complete heads-up hand on the production group (commitments at 128-byte width, full verification).
    func testHeadsUpHandOn1024BitGroup() throws {
        let start = Date()
        var table = Table(players: 2, seed: 700, group: .oakley1024)
        try table.setUp()
        let a = try table.state.dealNextCard(to: 0), b = try table.state.dealNextCard(to: 1)
        let flop = try table.state.revealNextCard()
        try table.pump()
        let cardA = try XCTUnwrap(decryptCard(card: a, secrets: table.secrets[0], state: table.state))
        let cardB = try XCTUnwrap(decryptCard(card: b, secrets: table.secrets[1], state: table.state))
        XCTAssertNil(decryptCard(card: a, secrets: table.secrets[1], state: table.state))
        let board = try XCTUnwrap(table.state.revealedCard(flop))
        XCTAssertEqual(Set([cardA, cardB, board]).count, 3)
        let report = try table.finish()
        XCTAssertTrue(report.isValid, report.violations.map(\.description).joined(separator: "\n"))
        XCTAssertEqual(report.deckOrder[a], cardA)
        print("MentalPoker perf (1024-bit): full heads-up hand incl. verification \(String(format: "%.2f", Date().timeIntervalSince(start)))s")
    }
}
