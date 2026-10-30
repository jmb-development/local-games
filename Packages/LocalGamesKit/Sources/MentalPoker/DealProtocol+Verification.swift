import Foundation

/// One problem found by `verifyHand`.
public struct VerificationViolation: Codable, Hashable, Sendable, CustomStringConvertible {
    /// What went wrong.
    public enum Kind: String, Codable, Hashable, Sendable {
        /// The player never published keys (left, or verification has not finished). Not proof of cheating.
        case missingKeys
        /// The player never committed (the transcript is incomplete).
        case missingCommitment
        /// Published keys do not hash to the player's commitment.
        case commitmentMismatch
        /// Published keys are malformed (wrong count, not invertible mod p − 1).
        case invalidKeys
        /// Round-1 output is not the previous deck encrypted with the player's key (as a multiset).
        case shuffleTampered
        /// Round-2 output differs from the exact re-encryption of the previous deck.
        case lockTampered
        /// A key share (or released key) differs from the published per-card key.
        case keyShareMismatch
        /// A dispute was raised for a card that does decrypt correctly.
        case falseDispute
        /// The transcript is missing rounds (the hand never finished shuffling).
        case transcriptIncomplete
        /// The final deck does not decode to a permutation of the cards, or a public card was recorded wrongly.
        case deckCorrupted
    }

    /// The culprit's player index (nil when no single player can be blamed).
    public var player: Int?
    /// What went wrong.
    public var kind: Kind
    /// The deck position involved, if any.
    public var card: Int?
    /// Human-readable detail.
    public var detail: String

    /// Creates a violation.
    public init(player: Int?, kind: Kind, card: Int? = nil, detail: String) {
        self.player = player
        self.kind = kind
        self.card = card
        self.detail = detail
    }

    /// e.g. "player 2: lockTampered (card 7) — …".
    public var description: String {
        "\(player.map { "player \($0)" } ?? "deck"): \(kind.rawValue)\(card.map { " (card \($0))" } ?? "") — \(detail)"
    }
}

/// Result of auditing a finished hand.
public struct VerificationReport: Codable, Hashable, Sendable {
    /// Every problem found, in the order checked.
    public var violations: [VerificationViolation]
    /// The card index at every deck position (nil where it could not be determined).
    public var deckOrder: [Int?]

    /// True when nothing is wrong: the deal was fair and every card dealt was what the recipient saw.
    public var isValid: Bool { violations.isEmpty }

    /// Players proven to have cheated (excludes `missingKeys`, which may just be a disconnect), ascending.
    public var cheaters: [Int] {
        Array(Set(violations.filter { $0.kind != .missingKeys }.compactMap(\.player))).sorted()
    }
}

/// Audits a hand after every player published their keys (`state.phase == .finished`; partial states are
/// audited as far as possible). Replays both rounds from the public transcript: round 1 as a multiset check of
/// `x ↦ x^e`, round 2 exactly position by position, checks every key against its commitment and every released
/// share against the published key, then decodes the whole deck.
///
/// Cost: about players × cardCount × (1 short + 1 full) exponentiations, plus cardCount full ones.
public func verifyHand(_ state: DeckProtocolState) -> VerificationReport {
    var violations: [VerificationViolation] = []
    let group = state.group, pm1 = group.pMinusOne, n = state.players.count, cardCount = state.cardCount
    var keys: [Int: (key: SRAKey, cardKeys: [BigUInt])] = [:]

    // 1. Keys and commitments.
    for player in 0..<n {
        guard let published = state.publishedKeys[player] else {
            violations.append(.init(player: player, kind: .missingKeys, detail: "No keys were published"))
            continue
        }
        guard let commitment = state.commitments[player] else {
            violations.append(.init(player: player, kind: .missingCommitment, detail: "No commitment on record"))
            continue
        }
        guard published.commitment(handID: state.handID, playerIndex: player, group: group) == commitment else {
            violations.append(.init(player: player, kind: .commitmentMismatch,
                                    detail: "Published keys do not match the commitment made before the shuffle"))
            continue
        }
        guard published.cardKeys.count == cardCount, let key = SRAKey(e: published.encryptionKey, group: group),
              published.cardKeys.allSatisfy({ $0 > 1 && BigUInt.gcd($0, pm1) == 1 }) else {
            violations.append(.init(player: player, kind: .invalidKeys, detail: "Keys are not valid SRA exponents"))
            continue
        }
        keys[player] = (key, published.cardKeys)
    }

    // 2. Round 1: each output must be exactly the previous deck encrypted with that player's key, permuted.
    guard state.shuffleRounds.count == n, state.lockRounds.count == n else {
        violations.append(.init(player: nil, kind: .transcriptIncomplete, detail: "The shuffle never completed"))
        return VerificationReport(violations: violations, deckOrder: Array(repeating: nil, count: cardCount))
    }
    var input = CardEncoding.deck(cardCount: cardCount, in: group)
    for player in 0..<n {
        let output = state.shuffleRounds[player]
        if let k = keys[player] {
            let expected = input.map { k.key.encrypt($0) }.sorted()
            if expected != output.sorted() {
                let expectedSet = Set(expected)
                let foreign = output.filter { !expectedSet.contains($0) }.count
                violations.append(.init(player: player, kind: .shuffleTampered,
                                        detail: "\(foreign) shuffled card(s) are not encryptions of the input deck"))
            }
        }
        input = output
    }

    // 3. Round 2: exact, position by position.
    for player in 0..<n {
        let output = state.lockRounds[player]
        if let k = keys[player] {
            var bad: [Int] = []
            for j in 0..<cardCount {
                let exponent = DeckMath.lockExponent(d: k.key.d, cardKey: k.cardKeys[j], group: group)
                if output.count != cardCount || input[j].modPow(exponent, group.p) != output[j] { bad.append(j) }
            }
            if let first = bad.first {
                violations.append(.init(player: player, kind: .lockTampered, card: first,
                                        detail: "Lock-round output wrong at position(s) \(bad.map(String.init).joined(separator: ", "))"))
            }
        }
        input = output
    }

    // 4. Released key shares must equal the published per-card keys.
    var shareSources: [(card: Int, player: Int, key: BigUInt)] = []
    for (card, shares) in state.keyShares { for (player, key) in shares { shareSources.append((card, player, key)) } }
    for (player, released) in state.releasedKeys { for (card, key) in released { shareSources.append((card, player, key)) } }
    var reported = Set<String>()
    for share in shareSources.sorted(by: { ($0.player, $0.card) < ($1.player, $1.card) }) {
        guard let k = keys[share.player], share.card < k.cardKeys.count, k.cardKeys[share.card] != share.key,
              reported.insert("\(share.player):\(share.card)").inserted else { continue }
        violations.append(.init(player: share.player, kind: .keyShareMismatch, card: share.card,
                                detail: "Released a key for card \(share.card) that differs from their committed key"))
    }

    // 5. Decode the final deck with the published keys.
    var deckOrder: [Int?] = Array(repeating: nil, count: cardCount)
    if keys.count == n, let final = state.lockRounds.last {
        for j in 0..<cardCount {
            deckOrder[j] = DeckMath.decrypt(final[j], keys: (0..<n).map { keys[$0]!.cardKeys[j] },
                                            group: group, cardCount: cardCount)
        }
        let decoded = deckOrder.compactMap { $0 }
        if decoded.count != cardCount || Set(decoded).count != cardCount {
            violations.append(.init(player: nil, kind: .deckCorrupted, detail: "The final deck is not a permutation of the cards"))
        }
        for (card, value) in state.revealedCards.sorted(by: { $0.key < $1.key }) where deckOrder[card] != value {
            violations.append(.init(player: nil, kind: .deckCorrupted, card: card, detail: "Public card was recorded wrongly"))
        }
        // 6. A dispute is only legitimate if some other player's share for that card was wrong.
        for (card, disputer) in state.disputes.sorted(by: { $0.key < $1.key }) {
            let blamed = violations.contains { $0.kind == .keyShareMismatch && $0.card == card }
            if !blamed && deckOrder[card] != nil {
                violations.append(.init(player: disputer, kind: .falseDispute, card: card,
                                        detail: "Disputed a card whose key shares were all correct"))
            }
        }
    }
    return VerificationReport(violations: violations, deckOrder: deckOrder)
}
