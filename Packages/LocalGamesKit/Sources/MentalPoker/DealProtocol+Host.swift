import Foundation

// MARK: - Applying player messages (host side). Validate first, mutate second.

extension DeckProtocolState {
    /// Validates `message` from player index `player` and advances the protocol. Throws `DeckProtocolError`
    /// (leaving the state unchanged) for anything out of phase, out of turn, duplicated or malformed.
    public mutating func apply(_ message: DeckMessage, from player: Int) throws {
        guard players.indices.contains(player) else { throw DeckProtocolError.unknownPlayer }
        switch message {
        case let .commit(commitment):
            guard phase == .commit else { throw DeckProtocolError.wrongPhase }
            guard commitments[player] == nil else { throw DeckProtocolError.alreadySent }
            guard commitment.count == SHA256.byteCount else { throw DeckProtocolError.malformed("commitment size") }
            commitments[player] = commitment
            if commitments.count == players.count { phase = .shuffle(turn: 0) }

        case let .shuffledDeck(newDeck):
            guard case let .shuffle(turn) = phase else { throw DeckProtocolError.wrongPhase }
            guard turn == player else { throw DeckProtocolError.notYourTurn }
            try validateDeck(newDeck)
            shuffleRounds.append(newDeck)
            deck = newDeck
            phase = turn + 1 < players.count ? .shuffle(turn: turn + 1) : .lock(turn: 0)

        case let .lockedDeck(newDeck):
            guard case let .lock(turn) = phase else { throw DeckProtocolError.wrongPhase }
            guard turn == player else { throw DeckProtocolError.notYourTurn }
            try validateDeck(newDeck)
            lockRounds.append(newDeck)
            deck = newDeck
            phase = turn + 1 < players.count ? .lock(turn: turn + 1) : .ready

        case let .keyShare(card, key):
            guard phase == .ready else { throw DeckProtocolError.wrongPhase }
            guard let request = requests[card] else { throw DeckProtocolError.notRequested }
            guard request.isPublic || request.recipient != player else {
                throw DeckProtocolError.notAllowed("Never release your key for your own card")
            }
            guard keyShares[card]?[player] == nil else { throw DeckProtocolError.alreadySent }
            guard isValidKey(key) else { throw DeckProtocolError.malformed("key out of range") }
            keyShares[card, default: [:]][player] = key
            resolvePublicCard(card)

        case let .releaseKeys(keys):
            guard phase == .ready else { throw DeckProtocolError.wrongPhase }
            guard releasedKeys[player] == nil else { throw DeckProtocolError.alreadySent }
            let mine = Set(cards(dealtTo: player))
            let expected = Set((0..<cardCount).filter { !mine.contains($0) })
            guard Set(keys.keys) == expected else { throw DeckProtocolError.malformed("release must cover every card not dealt to you") }
            for (card, key) in keys {
                guard isValidKey(key) else { throw DeckProtocolError.malformed("key out of range") }
                if let sent = keyShares[card]?[player], sent != key {
                    throw DeckProtocolError.malformed("released key differs from the share already sent")
                }
            }
            releasedKeys[player] = keys
            for card in requests.keys.sorted() {
                fillReleasedShares(card)
                resolvePublicCard(card)
            }

        case let .publishKeys(published):
            guard phase == .verifying else { throw DeckProtocolError.wrongPhase }
            guard publishedKeys[player] == nil else { throw DeckProtocolError.alreadySent }
            guard published.cardKeys.count == cardCount, published.nonce.count == PlayerSecrets.nonceByteCount else {
                throw DeckProtocolError.malformed("published key set has the wrong size")
            }
            // Accepted even if it does not match the commitment: `verifyHand` reports that as cheating.
            publishedKeys[player] = published
            if publishedKeys.count == players.count { phase = .finished }

        case let .dispute(card):
            guard phase == .ready || phase == .verifying else { throw DeckProtocolError.wrongPhase }
            guard requests[card]?.recipient == player, isCardReadable(card, by: player) else {
                throw DeckProtocolError.notAllowed("You can only dispute a card dealt to you")
            }
            guard disputes[card] == nil else { throw DeckProtocolError.alreadySent }
            disputes[card] = player
        }
    }

    /// Convenience: `apply` with a player id instead of an index.
    public mutating func apply(_ message: DeckMessage, from player: String) throws {
        guard let index = index(of: player) else { throw DeckProtocolError.unknownPlayer }
        try apply(message, from: index)
    }

    // MARK: Host requests

    /// Deals deck position `card` privately to `player`: every *other* player must send `.keyShare` for it;
    /// the recipient never publishes theirs, so only they can read it.
    public mutating func requestDeal(card: Int, to player: Int) throws {
        guard phase == .ready else { throw DeckProtocolError.wrongPhase }
        guard (0..<cardCount).contains(card) else { throw DeckProtocolError.invalidCard }
        guard players.indices.contains(player) else { throw DeckProtocolError.unknownPlayer }
        guard requests[card] == nil else { throw DeckProtocolError.alreadyRequested }
        guard releasedKeys[player] == nil else {
            throw DeckProtocolError.notAllowed("That player has left the deal")
        }
        requests[card] = CardRequest(recipient: player, isPublic: false)
        fillReleasedShares(card)
    }

    /// Makes deck position `card` public: everyone sends `.keyShare`. Works for a fresh card (community card)
    /// or a card already dealt (showdown — its recipient now releases their key too). Idempotent.
    public mutating func requestReveal(card: Int) throws {
        guard phase == .ready else { throw DeckProtocolError.wrongPhase }
        guard (0..<cardCount).contains(card) else { throw DeckProtocolError.invalidCard }
        if let existing = requests[card] {
            if existing.isPublic { return }
            if let r = existing.recipient, releasedKeys[r] != nil {
                throw DeckProtocolError.notAllowed("That player has left the deal")
            }
            requests[card]?.isPublic = true
        } else {
            requests[card] = CardRequest(recipient: nil, isPublic: true)
        }
        fillReleasedShares(card)
        resolvePublicCard(card)
    }

    /// Deals the lowest unrequested position to `player` and returns it.
    @discardableResult
    public mutating func dealNextCard(to player: Int) throws -> Int {
        guard let card = nextUndealtCard else { throw DeckProtocolError.notAllowed("The deck is empty") }
        try requestDeal(card: card, to: player)
        return card
    }

    /// Reveals the lowest unrequested position publicly (community card) and returns it.
    @discardableResult
    public mutating func revealNextCard() throws -> Int {
        guard let card = nextUndealtCard else { throw DeckProtocolError.notAllowed("The deck is empty") }
        try requestReveal(card: card)
        return card
    }

    /// Ends the hand: every player now publishes all their keys (`.publishKeys`) so the deal can be audited.
    public mutating func beginVerification() throws {
        guard phase == .ready else { throw DeckProtocolError.wrongPhase }
        phase = .verifying
    }

    // MARK: Helpers

    func validateDeck(_ newDeck: [BigUInt]) throws {
        guard newDeck.count == cardCount else { throw DeckProtocolError.malformed("deck has \(newDeck.count) cards") }
        guard newDeck.allSatisfy({ group.isElement($0) }) else { throw DeckProtocolError.malformed("element out of range") }
        guard Set(newDeck).count == cardCount else { throw DeckProtocolError.malformed("duplicate elements") }
        // Every honest deck element encrypts a residue and so is one. A non-residue survives every later
        // encryption, so a shuffler could use it to mark a card they know (e.g. negate the aces) and watch where
        // it lands. Reject it now instead of only catching it at verification.
        guard newDeck.allSatisfy({ group.isQuadraticResidue($0) }) else {
            throw DeckProtocolError.malformed("element is not a quadratic residue")
        }
    }

    func isValidKey(_ key: BigUInt) -> Bool { key > 1 && key < group.pMinusOne }

    mutating func fillReleasedShares(_ card: Int) {
        guard let request = requests[card] else { return }
        for (player, keys) in releasedKeys where request.isPublic || request.recipient != player {
            if keyShares[card]?[player] == nil, let key = keys[card] {
                keyShares[card, default: [:]][player] = key
            }
        }
    }

    mutating func resolvePublicCard(_ card: Int) {
        guard let request = requests[card], request.isPublic, revealedCards[card] == nil,
              !unreadableCards.contains(card), let shares = keyShares[card], shares.count == players.count else { return }
        if let value = DeckMath.decrypt(deck[card], keys: Array(shares.values), group: group, cardCount: cardCount) {
            revealedCards[card] = value
        } else {
            unreadableCards.append(card)
            unreadableCards.sort()
        }
    }
}

/// Shared arithmetic for the protocol.
enum DeckMath {
    /// Removes every per-card layer at once: c^(∏ e_i)^-1 mod (p − 1), then decodes the card.
    static func decrypt(_ ciphertext: BigUInt, keys: [BigUInt], group: MentalPokerGroup, cardCount: Int) -> Int? {
        let pm1 = group.pMinusOne
        var product = BigUInt(1)
        for k in keys { product = (product * k) % pm1 }
        guard let inverse = product.modInverse(pm1) else { return nil }
        return CardEncoding.decode(ciphertext.modPow(inverse, group.p), in: group, cardCount: cardCount)
    }

    /// The single exponent d · e_j mod (p − 1) used in the lock round (strip main key, add per-card key).
    static func lockExponent(d: BigUInt, cardKey: BigUInt, group: MentalPokerGroup) -> BigUInt {
        (d * cardKey) % group.pMinusOne
    }
}
