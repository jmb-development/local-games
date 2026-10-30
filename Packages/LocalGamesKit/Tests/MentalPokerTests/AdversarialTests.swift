import XCTest
import Foundation
import MentalPoker

/// Attacks and edge cases found in review. The first four classes failed (or trapped) against the module as
/// first submitted; the rest pin down behaviour that was correct but untested.
final class EncodingAttackTests: XCTestCase {
    /// SRA is multiplicatively homomorphic: E(a)·E(b) = E(a·b). If card encodings satisfy c_a·c_b = c_k (as the
    /// small squares (i+2)² did: 4·9 = 36), anyone holding the round-1 output (it is `deck` during the lock
    /// round, even in a transcript-free view) can find those relations among the ciphertexts and label positions.
    func testShuffledDeckHasNoMultiplicativeRelations() throws {
        var table = Table(players: 3, seed: 900)
        try table.setUp()
        let group = table.state.group
        let shuffled = try XCTUnwrap(table.state.shuffleRounds.last)
        let set = Set(shuffled)
        var relations = 0
        for i in shuffled.indices {
            for j in i..<shuffled.count where set.contains((shuffled[i] * shuffled[j]) % group.p) { relations += 1 }
        }
        XCTAssertEqual(relations, 0, "ciphertext products land back in the deck: card identities leak")

        // Concretely: with (i+2)², card 0 was the unique element whose 2nd..5th powers are in the deck (2,4,8,16,32).
        let candidates = shuffled.indices.filter { j in
            (2...5).allSatisfy { set.contains(shuffled[j].modPow(BigUInt(UInt64($0)), group.p)) }
        }
        try table.state.beginVerification()
        try table.pump()
        let order = verifyHand(table.state).deckOrder
        XCTAssertFalse(candidates.count == 1 && order[candidates[0]] == 0,
                       "an outsider located card 0 at position \(candidates) from public data")
    }

    func testEncodingIsDeterministicDistinctAndGroupBound() {
        for g in [MentalPokerGroup.testing128, .oakley1024] {
            let deck = CardEncoding.deck(cardCount: 60, in: g)
            XCTAssertEqual(deck.count, 60)
            XCTAssertEqual(Set(deck).count, 60)
            XCTAssertEqual(Array(deck.prefix(52)), CardEncoding.deck(cardCount: 52, in: g), "prefix-stable")
            for (i, x) in deck.enumerated() {
                XCTAssertEqual(CardEncoding.encode(i, in: g), x)
                XCTAssertTrue(x > 1 && x < g.p - 1)
                XCTAssertEqual(CardEncoding.decode(x, in: g, cardCount: 60), i)
            }
            // No small products among plaintexts either (the relation the attack exploits).
            let set = Set(deck)
            for a in deck { for b in deck { XCTAssertFalse(set.contains((a * b) % g.p)) } }
        }
        XCTAssertNotEqual(CardEncoding.encode(0, in: .testing128), CardEncoding.encode(0, in: .oakley1024))
        XCTAssertEqual(CardEncoding.deck(cardCount: 0, in: .testing128), [])
    }

    /// The Jacobi-based residuosity test must agree with Euler's criterion x^q ≡ 1 (mod p).
    func testResiduosityMatchesEulersCriterion() {
        var rng = TestRNG(seed: 901)
        for (g, rounds) in [(MentalPokerGroup.testing128, 400), (.oakley1024, 12)] {
            var residues = 0
            for k in 0..<rounds {
                let x = k < 4 ? [BigUInt(0), 1, g.p - 1, g.p][k] : BigUInt.random(below: g.p * 2, using: &rng)
                let r = x % g.p
                let euler = !r.isZero && r.modPow(g.q, g.p) == 1
                XCTAssertEqual(g.isQuadraticResidue(x), euler, "x = \(x)")
                if euler { residues += 1 }
            }
            XCTAssertGreaterThan(residues, rounds / 4)
        }
        // Small primes, every residue class.
        for p: UInt64 in [65_539, 65_543] {   // p ≡ 3 and ≡ 3 (mod 4) primes just above 2^16
            let g = MentalPokerGroup(name: "small", p: BigUInt(p), exponentBits: 16)
            for x in stride(from: UInt64(0), to: 3000, by: 7) {
                let euler = x % p != 0 && BigUInt(x).modPow(g.q, g.p) == 1
                XCTAssertEqual(g.isQuadraticResidue(BigUInt(x)), euler, "x = \(x) mod \(p)")
            }
        }
    }
}

final class MarkingAttackTests: XCTestCase {
    /// A shuffler who knows a card's ciphertext (the first shuffler knows them all) negates it: −x is a
    /// non-residue, stays one through every later encryption, and so publicly marks where that card ends up.
    func testNonResidueInShuffleIsRejectedAtApply() throws {
        var table = Table(players: 3, seed: 910)
        for p in 0..<3 { try table.state.apply(.commit(table.secrets[p].commitment(playerIndex: p, state: table.state)), from: p) }
        let honest = table.secrets[0].shuffle(table.state.deck)
        var marked = honest
        let ace = try XCTUnwrap(honest.firstIndex(of: table.secrets[0].key.encrypt(CardEncoding.encode(0, in: table.state.group))))
        marked[ace] = table.state.group.p - honest[ace]
        let before = table.state
        XCTAssertThrowsError(try table.state.apply(.shuffledDeck(marked), from: 0)) {
            XCTAssertEqual($0 as? DeckProtocolError, .malformed("element is not a quadratic residue"))
        }
        XCTAssertEqual(table.state, before)
        // p − 1 (order 2, a fixed point of every odd exponent) is out too.
        var minusOne = honest
        minusOne[0] = table.state.group.p - 1
        XCTAssertThrowsError(try table.state.apply(.shuffledDeck(minusOne), from: 0))
        try table.state.apply(.shuffledDeck(honest), from: 0)
    }

    func testNonResidueInLockRoundIsRejected() throws {
        var table = Table(players: 2, seed: 911)
        table.tamper = { _, message in
            guard case var .lockedDeck(deck) = message else { return message }
            deck[5] = BigUInt(5)   // 5 is a non-residue mod the testing prime
            return .lockedDeck(deck)
        }
        XCTAssertThrowsError(try table.pump())
        XCTAssertEqual(table.state.phase, .lock(turn: 0))
    }
}

final class DeckClientRecoveryTests: XCTestCase {
    /// A client that lost its local state (or first sees a hand after committing) must not invent new keys:
    /// they cannot match its commitment, so every round or share it sent would corrupt the deck and get an
    /// honest player blamed as a cheater.
    func testClientWithoutSecretsStaysSilentAfterCommit() throws {
        let ids = ["a", "b", "c"]
        var state = DeckProtocolState(handID: "late", players: ids, group: .testing128)
        var clients = Array(repeating: DeckClient(), count: 3)
        var rng = TestRNG(seed: 920)
        for i in 0..<3 { for m in clients[i].messages(me: ids[i], state: state, using: &rng) { try state.apply(m, from: i) } }
        XCTAssertEqual(state.phase, .shuffle(turn: 0))
        // Player 0's app restarts: a fresh DeckClient sees `.shuffle(turn: 0)` with its commitment on record.
        var restarted = DeckClient()
        XCTAssertEqual(restarted.messages(me: "a", state: state, using: &rng), [])
        XCTAssertNil(restarted.secrets)
        XCTAssertEqual(restarted.handID, "late")
        XCTAssertEqual(restarted.messages(me: "a", state: state, using: &rng), [])
        // The original client still drives the hand to completion.
        for _ in 0..<10 {
            for i in 0..<3 { for m in clients[i].messages(me: ids[i], state: state, using: &rng) { try state.apply(m, from: i) } }
        }
        XCTAssertEqual(state.phase, .ready)
        // And a client that only meets the hand in `.ready` never sends shares or disputes.
        try state.dealNextCard(to: 0)
        var fresh = DeckClient()
        XCTAssertEqual(fresh.messages(me: "b", state: state, using: &rng), [])
        XCTAssertNil(fresh.releaseMessage(me: "b", state: state))
    }

    /// Folding on a stale view (the host dealt this player another card meanwhile) gets the release rejected;
    /// the client must send a corrected one when the newer view arrives instead of staying stuck in the deal.
    func testStaleReleaseIsCorrectedOnTheNextView() throws {
        let ids = ["a", "b", "c"]
        var state = DeckProtocolState(handID: "fold", players: ids, group: .testing128)
        var clients = Array(repeating: DeckClient(), count: 3)
        var rng = TestRNG(seed: 922)
        func pump() throws {
            for _ in 0..<20 {
                var any = false
                for i in 0..<3 { for m in clients[i].messages(me: ids[i], state: state, using: &rng) { any = true; try state.apply(m, from: i) } }
                if !any { return }
            }
        }
        try pump()
        try state.requestDeal(card: 0, to: 2)
        try pump()
        let stale = state
        try state.requestDeal(card: 1, to: 2)                       // not yet seen by player 2
        let release = try XCTUnwrap(clients[2].releaseMessage(me: "c", state: stale))
        XCTAssertThrowsError(try state.apply(release, from: 2))
        XCTAssertNil(clients[2].releaseMessage(me: "c", state: state), "explicit release is one-shot")
        let retry = clients[2].messages(me: "c", state: state, using: &rng)
        XCTAssertEqual(retry.count, 1)
        try state.apply(XCTUnwrap(retry.first), from: 2)
        XCTAssertNotNil(state.releasedKeys[2])
        XCTAssertEqual(clients[2].messages(me: "c", state: state, using: &rng), [])
        try pump()
        try state.revealNextCard()
        try pump()
        XCTAssertEqual(state.waitingOn, [])
        try state.beginVerification()
        try pump()
        XCTAssertTrue(verifyHand(state).isValid)
    }

    /// `exponentBits` arrives from the host's view; a tampered value must not shrink a client's keys.
    func testTamperedExponentSizeIsIgnoredForBuiltInGroups() throws {
        let weak = MentalPokerGroup(name: "testing-128", p: MentalPokerGroup.testing128.p, exponentBits: 16)
        XCTAssertEqual(weak.exponentBits, 16)
        let state = DeckProtocolState(handID: "w", players: ["a", "b"], group: weak)
        var client = DeckClient()
        var rng = TestRNG(seed: 921)
        XCTAssertEqual(client.messages(me: "a", state: state, using: &rng).count, 1)
        let secrets = try XCTUnwrap(client.secrets)
        XCTAssertTrue(secrets.cardKeys.allSatisfy { $0.bitWidth == MentalPokerGroup.testing128.exponentBits })
        XCTAssertEqual(secrets.key.e.bitWidth, MentalPokerGroup.testing128.exponentBits)
        XCTAssertEqual(MentalPokerGroup.builtIn(p: MentalPokerGroup.oakley1024.p), .oakley1024)
        XCTAssertNil(MentalPokerGroup.builtIn(p: 65_539))
    }
}

final class HostileDecodingTests: XCTestCase {
    /// Encodes a valid state, edits one field of the JSON, and decodes it again.
    func decodeEdited(_ state: DeckProtocolState, _ edit: (inout [String: Any]) -> Void) throws -> DeckProtocolState {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        edit(&object)
        return try JSONDecoder().decode(DeckProtocolState.self, from: JSONSerialization.data(withJSONObject: object))
    }

    /// Before review these decoded fine and then trapped (index out of range / negative shift) inside
    /// `pendingMessages`, `decryptCard`, `verifyHand` or key generation on the receiving phone.
    func testMalformedViewsThrowInsteadOfTrapping() throws {
        var table = Table(players: 3, seed: 930)
        try table.setUp()
        try table.state.requestDeal(card: 0, to: 1)
        try table.pump()
        let good = table.state
        XCTAssertEqual(try decodeEdited(good) { _ in }, good)

        let edits: [(String, (inout [String: Any]) -> Void)] = [
            ("short deck", { $0["deck"] = Array((($0["deck"] as? [Any]) ?? []).dropLast()) }),
            ("short lock round", { o in
                var rounds = o["lockRounds"] as? [[Any]] ?? []
                rounds[rounds.count - 1] = Array(rounds[rounds.count - 1].dropLast())
                o["lockRounds"] = rounds
            }),
            ("huge card count", { $0["cardCount"] = 1_000_000_000 }),
            ("no players", { $0["players"] = [String]() }),
            ("duplicate players", { $0["players"] = ["p1", "p1", "p2"] }),
            ("turn out of range", { $0["phase"] = ["lock": ["turn": 9]] }),
            ("request out of range", { $0["requests"] = [99, ["isPublic": false, "recipient": 0]] }),
            ("recipient out of range", { $0["requests"] = [3, ["isPublic": false, "recipient": 7]] }),
            ("share from unknown seat", { $0["keyShares"] = [0, [8, "5"]] }),
            ("revealed value out of range", { $0["revealedCards"] = [0, 77] }),
            ("dispute out of range", { $0["disputes"] = [60, 1] }),
            ("even modulus", { o in
                var g = o["group"] as? [String: Any] ?? [:]
                g["p"] = "100000000000000000000000000000000"
                o["group"] = g
            }),
        ]
        for (name, edit) in edits {
            XCTAssertThrowsError(try decodeEdited(good, edit), name)
        }
        // A hostile exponent size is clamped on decode (it used to reach `1 << (exponentBits - 1)` and trap).
        let clamped = try decodeEdited(good) { o in
            var g = o["group"] as? [String: Any] ?? [:]
            g["exponentBits"] = -5
            o["group"] = g
        }
        XCTAssertEqual(clamped.group.exponentBits, 16)
        var rng = TestRNG(seed: 931)
        XCTAssertEqual(clamped.group.randomExponent(using: &rng).bitWidth, 16)
    }
}

final class ProtocolEdgeCaseTests: XCTestCase {
    func testOutOfOrderAndDuplicateMessagesAreRejectedWithoutMutation() throws {
        var table = Table(players: 3, seed: 940)
        let s = table.secrets
        func rejects(_ message: DeckMessage, from p: Int, _ expected: DeckProtocolError,
                     file: StaticString = #filePath, line: UInt = #line) {
            let before = table.state
            XCTAssertThrowsError(try table.state.apply(message, from: p), file: file, line: line) {
                XCTAssertEqual($0 as? DeckProtocolError, expected, file: file, line: line)
            }
            XCTAssertEqual(table.state, before, "rejected message mutated state", file: file, line: line)
        }
        rejects(.keyShare(card: 0, key: 7), from: 0, .wrongPhase)
        rejects(.releaseKeys([:]), from: 0, .wrongPhase)
        rejects(.dispute(card: 0), from: 0, .wrongPhase)
        rejects(.lockedDeck(table.state.deck), from: 0, .wrongPhase)
        XCTAssertThrowsError(try table.state.requestReveal(card: 0)) { XCTAssertEqual($0 as? DeckProtocolError, .wrongPhase) }
        XCTAssertThrowsError(try table.state.beginVerification()) { XCTAssertEqual($0 as? DeckProtocolError, .wrongPhase) }
        XCTAssertThrowsError(try table.state.apply(.commit(Data(count: 32)), from: "nobody")) {
            XCTAssertEqual($0 as? DeckProtocolError, .unknownPlayer)
        }
        rejects(.commit(Data(count: 32)), from: -1, .unknownPlayer)

        try table.pump()
        XCTAssertEqual(table.state.phase, .ready)
        rejects(.commit(s[0].commitment(playerIndex: 0, state: table.state)), from: 0, .wrongPhase)
        rejects(.shuffledDeck(table.state.deck), from: 0, .wrongPhase)
        rejects(.keyShare(card: -1, key: 7), from: 0, .notRequested)
        rejects(.keyShare(card: 52, key: 7), from: 0, .notRequested)

        try table.state.requestDeal(card: 0, to: 2)
        try table.state.apply(.keyShare(card: 0, key: s[0].cardKeys[0]), from: 0)
        rejects(.keyShare(card: 0, key: s[0].cardKeys[0]), from: 0, .alreadySent)
        rejects(.keyShare(card: 0, key: table.state.group.pMinusOne), from: 1, .malformed("key out of range"))
        rejects(.dispute(card: 0), from: 2, .notAllowed("You can only dispute a card dealt to you"))   // shares incomplete
        rejects(.dispute(card: 0), from: 0, .notAllowed("You can only dispute a card dealt to you"))   // not theirs
        XCTAssertThrowsError(try table.state.requestDeal(card: 0, to: 1)) { XCTAssertEqual($0 as? DeckProtocolError, .alreadyRequested) }
        XCTAssertThrowsError(try table.state.requestReveal(card: -1)) { XCTAssertEqual($0 as? DeckProtocolError, .invalidCard) }

        // Release: must cover exactly the cards not dealt to the sender, and agree with shares already sent.
        var release = try XCTUnwrap(releaseMessage(for: 0, state: table.state, secrets: s[0]))
        guard case var .releaseKeys(keys) = release else { return XCTFail() }
        keys[0] = s[0].cardKeys[0] + 2
        rejects(.releaseKeys(keys), from: 0, .malformed("released key differs from the share already sent"))
        keys[0] = s[0].cardKeys[0]
        keys.removeValue(forKey: 51)
        rejects(.releaseKeys(keys), from: 0, .malformed("release must cover every card not dealt to you"))
        var withOwn = try XCTUnwrap(releaseMessage(for: 2, state: table.state, secrets: s[2]))
        if case var .releaseKeys(k2) = withOwn { k2[0] = s[2].cardKeys[0]; withOwn = .releaseKeys(k2) }
        rejects(withOwn, from: 2, .malformed("release must cover every card not dealt to you"))
        release = try XCTUnwrap(releaseMessage(for: 0, state: table.state, secrets: s[0]))
        try table.state.apply(release, from: 0)
        rejects(release, from: 0, .alreadySent)
        rejects(.keyShare(card: 0, key: s[0].cardKeys[0]), from: 0, .alreadySent)

        try table.pump()
        try table.state.beginVerification()
        XCTAssertThrowsError(try table.state.beginVerification()) { XCTAssertEqual($0 as? DeckProtocolError, .wrongPhase) }
        XCTAssertThrowsError(try table.state.requestDeal(card: 1, to: 0)) { XCTAssertEqual($0 as? DeckProtocolError, .wrongPhase) }
        try table.state.apply(.publishKeys(s[1].publicPart), from: 1)
        rejects(.publishKeys(s[1].publicPart), from: 1, .alreadySent)
        var short = s[0].publicPart
        short.cardKeys.removeLast()
        rejects(.publishKeys(short), from: 0, .malformed("published key set has the wrong size"))
        try table.pump()
        XCTAssertEqual(table.state.phase, .finished)
        XCTAssertTrue(verifyHand(table.state).isValid)
    }

    func testWholeDeckCanBeDealtAndEveryCardIsDistinct() throws {
        var table = Table(players: 4, seed: 941)
        try table.setUp()
        for k in 0..<52 {
            if k % 5 == 4 { try table.state.revealNextCard() } else { try table.state.dealNextCard(to: k % 4) }
        }
        XCTAssertNil(table.state.nextUndealtCard)
        XCTAssertThrowsError(try table.state.dealNextCard(to: 0))
        XCTAssertThrowsError(try table.state.revealNextCard())
        try table.pump()
        var seen = Set<Int>()
        for position in 0..<52 {
            if let card = table.state.revealedCard(position) {
                seen.insert(card)
            } else {
                let owner = try XCTUnwrap(table.state.dealt[position])
                seen.insert(try XCTUnwrap(decryptCard(card: position, secrets: table.secrets[owner], state: table.state)))
            }
        }
        XCTAssertEqual(seen, Set(0..<52))
        XCTAssertTrue(try table.finish().isValid)
    }

    /// A player can vanish at any phase. The hand may stall (the game voids it), but an honest absentee is
    /// never reported as a cheater and nobody else is blamed.
    func testPlayerLeavingAtEveryPhaseIsNeverCalledACheater() throws {
        let stops: [(String, (inout Table) throws -> Void)] = [
            ("commit", { _ in }),
            ("shuffle", { t in
                for p in 0..<3 { try t.state.apply(.commit(t.secrets[p].commitment(playerIndex: p, state: t.state)), from: p) }
            }),
            ("lock", { t in
                t.silent = [2]
                for p in 0..<3 { try t.state.apply(.commit(t.secrets[p].commitment(playerIndex: p, state: t.state)), from: p) }
                try t.pump()
                t.silent = []
                try t.state.apply(nextMessage(for: 2, state: t.state, secrets: t.secrets[2])!, from: 2)
            }),
            ("ready", { t in try t.setUp(); try t.state.dealNextCard(to: 0) }),
        ]
        for (name, advance) in stops {
            var table = Table(players: 3, seed: 950)
            try advance(&table)
            table.silent = [1]
            try table.pump()
            if name == "ready" {
                XCTAssertEqual(table.state.waitingOn, [1], name)
                XCTAssertEqual(table.state.pendingKeyShares(for: 1), [0], name)
                try table.state.beginVerification()
                try table.pump()
            } else {
                XCTAssertEqual(table.state.waitingOn, [1], name)
            }
            let report = verifyHand(table.state)
            XCTAssertFalse(report.isValid, name)
            XCTAssertEqual(report.cheaters, [], "\(name): \(report.violations)")
        }
    }

    func testFoldedPlayersLieInTheirReleaseIsBlamed() throws {
        var table = Table(players: 3, seed: 960)
        try table.setUp()
        for p in 0..<3 { try table.state.dealNextCard(to: p) }
        try table.pump()
        guard case var .releaseKeys(keys) = try XCTUnwrap(releaseMessage(for: 0, state: table.state, secrets: table.secrets[0])) else {
            return XCTFail()
        }
        keys[10] = keys[10]! + 2   // an undealt card: the lie only shows when it is used
        try table.state.apply(.releaseKeys(keys), from: 0)
        table.silent = [0]
        let card = try table.state.dealNextCard(to: 1)
        XCTAssertEqual(card, 3)
        // Deal positions 3..9 elsewhere so position 10 goes to player 2.
        for _ in 4...9 { try table.state.revealNextCard() }
        let victim = try table.state.dealNextCard(to: 2)
        XCTAssertEqual(victim, 10)
        try table.pump()
        XCTAssertTrue(table.state.isCardReadable(victim, by: 2))
        XCTAssertNil(decryptCard(card: victim, secrets: table.secrets[2], state: table.state))
        try table.state.apply(.dispute(card: victim), from: 2)
        XCTAssertThrowsError(try table.state.requestReveal(card: 0)) {   // the folder's own card stays private
            XCTAssertEqual($0 as? DeckProtocolError, .notAllowed("That player has left the deal"))
        }
        table.silent = []
        let report = try table.finish()
        XCTAssertEqual(report.cheaters, [0])
        XCTAssertEqual(report.violations.map(\.kind), [.keyShareMismatch])
        XCTAssertEqual(report.violations.first?.card, 10)
    }

    func testHostValidationCostOn1024BitGroup() throws {
        var rng = TestRNG(seed: 970)
        let group = MentalPokerGroup.oakley1024
        var state = DeckProtocolState(handID: "perf", players: ["a", "b"], group: group)
        let secrets = (0..<2).map { _ in PlayerSecrets.make(group: group, cardCount: 52, using: &rng) }
        for p in 0..<2 { try state.apply(.commit(secrets[p].commitment(playerIndex: p, state: state)), from: p) }
        let round = secrets[0].shuffle(state.deck)
        let start = Date()
        try state.apply(.shuffledDeck(round), from: 0)
        let elapsed = Date().timeIntervalSince(start)
        print("MentalPoker perf (1024-bit): host validation of one 52-card round \(String(format: "%.4f", elapsed))s")
        XCTAssertLessThan(elapsed, 2)
    }
}
