import Foundation

/// The public half of a player's keys, published at the end of a hand for verification.
public struct PlayerSecretsPublic: Codable, Hashable, Sendable {
    /// Main (round-1) SRA encryption exponent.
    public var encryptionKey: BigUInt
    /// Per-card (round-2) encryption exponents, indexed by deck position.
    public var cardKeys: [BigUInt]
    /// The commitment nonce (32 bytes).
    public var nonce: Data

    /// Creates a publication.
    public init(encryptionKey: BigUInt, cardKeys: [BigUInt], nonce: Data) {
        self.encryptionKey = encryptionKey
        self.cardKeys = cardKeys
        self.nonce = nonce
    }

    /// SHA-256 over a domain tag, the hand id, the player index, the nonce and every key at fixed width.
    public func commitment(handID: String, playerIndex: Int, group: MentalPokerGroup) -> Data {
        var h = SHA256()
        h.update(Array("LocalGames.MentalPoker.commit.v1".utf8))
        let hand = Array(handID.utf8)
        h.update(uint32: UInt32(truncatingIfNeeded: hand.count))
        h.update(hand)
        h.update(uint32: UInt32(truncatingIfNeeded: playerIndex))
        h.update(uint32: UInt32(truncatingIfNeeded: cardKeys.count))
        h.update(nonce)
        let width = group.elementByteCount
        for key in [encryptionKey] + cardKeys {
            guard key < group.p else { h.update(key.toBytes()); continue } // invalid key: still hash, never matches
            h.update(key.toBytes(length: width))
        }
        return Data(h.finalize())
    }
}

/// A player's client-only secrets for one hand. Never send this anywhere; publish `publicPart` at the end.
public struct PlayerSecrets: Codable, Hashable, Sendable {
    /// Commitment nonce size in bytes.
    public static let nonceByteCount = 32

    /// Main SRA key (round 1 encrypt, round 2 decrypt).
    public var key: SRAKey
    /// Per-card encryption exponents for round 2, indexed by deck position.
    public var cardKeys: [BigUInt]
    /// Random commitment nonce.
    public var nonce: Data
    /// This player's secret round-1 permutation: output[k] = encrypt(input[permutation[k]]).
    public var permutation: [Int]

    /// Creates secrets from explicit parts.
    public init(key: SRAKey, cardKeys: [BigUInt], nonce: Data, permutation: [Int]) {
        self.key = key
        self.cardKeys = cardKeys
        self.nonce = nonce
        self.permutation = permutation
    }

    /// Fresh secrets for one hand. In the app pass a `SystemRandomNumberGenerator` (cryptographically secure on
    /// iOS and Linux) — never the host-seeded `GameRNG`, or the host could recompute every key.
    public static func make<R: RandomNumberGenerator>(group: MentalPokerGroup, cardCount: Int = 52,
                                                      using rng: inout R) -> PlayerSecrets {
        let key = SRAKey.generate(group: group, using: &rng)
        let cardKeys = (0..<cardCount).map { _ in group.randomExponent(using: &rng) }
        let nonce = Data((0..<nonceByteCount).map { _ in UInt8.random(in: 0...255, using: &rng) })
        let permutation = Array(0..<cardCount).shuffled(using: &rng)
        return PlayerSecrets(key: key, cardKeys: cardKeys, nonce: nonce, permutation: permutation)
    }

    /// What gets published at the end of the hand.
    public var publicPart: PlayerSecretsPublic {
        PlayerSecretsPublic(encryptionKey: key.e, cardKeys: cardKeys, nonce: nonce)
    }

    /// This player's commitment for `state`'s hand at `playerIndex`.
    public func commitment(playerIndex: Int, state: DeckProtocolState) -> Data {
        publicPart.commitment(handID: state.handID, playerIndex: playerIndex, group: state.group)
    }

    /// Round 1: encrypt every element with the main key, then apply the secret permutation. The exponentiations
    /// are independent, so they run on every core (same result as a plain map).
    public func shuffle(_ deck: [BigUInt]) -> [BigUInt] {
        let key = key, permutation = permutation
        return DeckMath.parallelMap(count: permutation.count) { key.encrypt(deck[permutation[$0]]) }
    }

    /// Round 2: element j ↦ (x^d)^(e_j), computed as one exponentiation by d·e_j mod (p − 1), on every core.
    public func lock(_ deck: [BigUInt], group: MentalPokerGroup) -> [BigUInt] {
        let d = key.d, cardKeys = cardKeys
        return DeckMath.parallelMap(count: deck.count) { j in
            deck[j].modPow(DeckMath.lockExponent(d: d, cardKey: cardKeys[j], group: group), group.p)
        }
    }

    func fits(_ state: DeckProtocolState) -> Bool {
        cardKeys.count == state.cardCount && permutation.count == state.cardCount && key.p == state.group.p
            && state.deck.count == state.cardCount
    }
}

// MARK: - Player-side protocol functions

/// Every message `player` should send now given `state` (several key shares may be due at once). Pure and
/// idempotent with respect to the state: anything the state shows as already received is not returned.
/// Returns [] if the secrets do not fit the state (wrong group or card count).
public func pendingMessages(for player: Int, state: DeckProtocolState, secrets: PlayerSecrets) -> [DeckMessage] {
    guard state.players.indices.contains(player), secrets.fits(state) else { return [] }
    switch state.phase {
    case .commit:
        return state.commitments[player] == nil ? [.commit(secrets.commitment(playerIndex: player, state: state))] : []
    case let .shuffle(turn):
        return turn == player ? [.shuffledDeck(secrets.shuffle(state.deck))] : []
    case let .lock(turn):
        return turn == player ? [.lockedDeck(secrets.lock(state.deck, group: state.group))] : []
    case .ready:
        return state.pendingKeyShares(for: player).map { .keyShare(card: $0, key: secrets.cardKeys[$0]) }
    case .verifying:
        return state.publishedKeys[player] == nil ? [.publishKeys(secrets.publicPart)] : []
    case .finished:
        return []
    }
}

/// The first message `player` must send now, or nil when nothing is due (used by `autoActions`).
public func nextMessage(for player: Int, state: DeckProtocolState, secrets: PlayerSecrets) -> DeckMessage? {
    pendingMessages(for: player, state: state, secrets: secrets).first
}

/// The `.releaseKeys` message a folding player sends so the hand can continue without them: every per-card
/// key except those for cards dealt to them. Nil outside `.ready` or if already released.
public func releaseMessage(for player: Int, state: DeckProtocolState, secrets: PlayerSecrets) -> DeckMessage? {
    guard state.phase == .ready, state.players.indices.contains(player), state.releasedKeys[player] == nil,
          secrets.fits(state) else { return nil }
    let mine = Set(state.cards(dealtTo: player))
    var keys: [Int: BigUInt] = [:]
    for card in 0..<state.cardCount where !mine.contains(card) { keys[card] = secrets.cardKeys[card] }
    return .releaseKeys(keys)
}

/// Decrypts deck position `card` for the holder of `secrets`: returns the card index (0..<cardCount) when it is
/// a public card with every share in, or a card dealt to this player with every other share in. Returns nil
/// for anyone else (including a player holding someone else's card), or if a share was bad.
public func decryptCard(card: Int, secrets: PlayerSecrets, state: DeckProtocolState) -> Int? {
    guard let request = state.requests[card], state.deck.indices.contains(card) else { return nil }
    if let known = state.revealedCards[card] { return known }
    switch state.phase {
    case .ready, .verifying, .finished: break
    default: return nil
    }
    let shares = state.keyShares[card] ?? [:]
    var keys = Array(shares.values)
    let missing = state.players.indices.filter { shares[$0] == nil }
    if !missing.isEmpty {
        // Only the recipient may fill the single missing share, and only with their own committed key.
        guard missing.count == 1, let recipient = request.recipient, missing[0] == recipient, secrets.fits(state),
              state.commitments[recipient] == secrets.commitment(playerIndex: recipient, state: state) else { return nil }
        keys.append(secrets.cardKeys[card])
    }
    return DeckMath.decrypt(state.deck[card], keys: keys, group: state.group, cardCount: state.cardCount)
}

extension DeckMath {
    /// `(0..<count).map(transform)`, with the calls spread over every core (DispatchQueue.concurrentPerform).
    /// Each slot is written exactly once, so the result is the same as the sequential map.
    static func parallelMap(count: Int, _ transform: (Int) -> BigUInt) -> [BigUInt] {
        guard count > 1 else { return (0..<max(0, count)).map(transform) }
        return [BigUInt](unsafeUninitializedCapacity: count) { buffer, initialized in
            let base = buffer.baseAddress!
            DispatchQueue.concurrentPerform(iterations: count) { (base + $0).initialize(to: transform($0)) }
            initialized = count
        }
    }
}

// MARK: - Heavy rounds off the main thread

/// A shuffle or lock round this player owes: 52 big exponentiations (~30 ms and ~110 ms on one core), packaged
/// with everything it needs so it can be computed on a background thread. Get one from `DeckClient.dueRound`,
/// compute it, and hand the result back through `DeckClient.record` (which keeps the send-once bookkeeping).
public struct DeckRound: Sendable {
    public enum Kind: String, Sendable { case shuffle, lock }

    public let kind: Kind
    public let handID: String
    /// The deck the round was computed from (the host's snapshot when it became this player's turn).
    public let input: [BigUInt]
    let secrets: PlayerSecrets
    let group: MentalPokerGroup

    /// Unique per hand and round.
    public var id: String { "\(handID)#\(kind.rawValue)" }

    /// The message to send. Pure and slow: call it off the main thread.
    public func compute() -> DeckMessage {
        switch kind {
        case .shuffle: return .shuffledDeck(secrets.shuffle(input))
        case .lock: return .lockedDeck(secrets.lock(input, group: group))
        }
    }
}

/// Computes `DeckRound`s for a client. Without a completion handler (tests, tools) `result(for:)` computes inline,
/// exactly like before; once `computeInBackground` installs one, it starts the round on a background queue, returns
/// nil, and calls the handler on the main actor when the result is ready (the client then asks again).
/// A reference type so a game's `LocalState` can share it with the view that installs the handler.
public final class DeckRoundWorker: @unchecked Sendable {
    private let lock = NSLock()
    private var onFinish: (@MainActor @Sendable () -> Void)?
    private var running: Set<String> = []
    private var finished: [String: DeckMessage] = [:]

    public init() {}

    /// From now on compute rounds on a background queue and call `onFinish` on the main actor after each one.
    public func computeInBackground(onFinish: @escaping @MainActor @Sendable () -> Void) {
        lock.withLock { self.onFinish = onFinish }
    }

    /// The round's message if it is ready (computing it inline when there is no handler); otherwise starts it
    /// once in the background and returns nil.
    public func result(for round: DeckRound) -> DeckMessage? {
        let (ready, handler, start) = lock.withLock { () -> (DeckMessage?, (@MainActor @Sendable () -> Void)?, Bool) in
            if let done = finished[round.id] { return (done, nil, false) }
            guard let onFinish else { return (nil, nil, false) }
            return (nil, onFinish, running.insert(round.id).inserted)
        }
        if let ready { return ready }
        guard let handler else { return round.compute() }
        guard start else { return nil }   // already on its way
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let message = round.compute()
            lock.withLock {
                running.remove(round.id)
                finished = finished.filter { $0.key.hasPrefix(round.handID + "#") }   // drop earlier hands
                finished[round.id] = message
            }
            Task { @MainActor in handler() }
        }
        return nil
    }
}

// MARK: - DeckClient

/// Ready-made client-side driver to keep in a game's `LocalState`. It creates fresh secrets for each hand
/// (keyed by `handID`), never sends the same step twice (so `autoActions` converges while the host's view is
/// stale), decrypts this player's cards once into `knownCards`, and raises a `.dispute` if a dealt card does not
/// decrypt.
public struct DeckClient: Codable, Hashable, Sendable {
    /// The hand the current secrets belong to.
    public private(set) var handID: String?
    /// This player's index in that hand.
    public private(set) var playerIndex: Int?
    /// This hand's secrets.
    public private(set) var secrets: PlayerSecrets?
    /// Cards this player can read: deck position → card index (own private cards and public cards).
    public private(set) var knownCards: [Int: Int] = [:]
    private var sent: Set<String> = []
    /// The cards that were dealt to this player when `.releaseKeys` was last sent (nil: never released).
    private var releasedFor: [Int]?

    /// An empty client; secrets are created on the first `messages` call for a hand.
    public init() {}

    /// Messages to send for `state`, using the system's secure RNG for new secrets. With `deferringRounds`, a
    /// shuffle or lock round is left out: the caller computes it via `dueRound` / `record` (off the main thread).
    public mutating func messages(me: String, state: DeckProtocolState, deferringRounds: Bool = false) -> [DeckMessage] {
        var rng = SystemRandomNumberGenerator()
        return messages(me: me, state: state, deferringRounds: deferringRounds, using: &rng)
    }

    /// Messages to send for `state` (each step at most once per hand). `rng` is only used for new secrets.
    public mutating func messages<R: RandomNumberGenerator>(me: String, state: DeckProtocolState,
                                                            deferringRounds: Bool = false,
                                                            using rng: inout R) -> [DeckMessage] {
        guard let index = prepare(me: me, state: state, using: &rng), let secrets else { return [] }
        // Skip recomputing a whole round (52 exponentiations) that was already sent while the view is stale.
        let skipRound: Bool
        switch state.phase {
        case .shuffle: skipRound = deferringRounds || sent.contains("shuffle")
        case .lock: skipRound = deferringRounds || sent.contains("lock")
        default: skipRound = false
        }
        var out = skipRound ? []
            : pendingMessages(for: index, state: state, secrets: secrets).filter { !sent.contains($0.dedupKey) }
        for card in state.requests.keys.sorted() where knownCards[card] == nil && state.disputes[card] == nil
            && !sent.contains("dispute:\(card)") && !state.unreadableCards.contains(card)
            && state.isCardReadable(card, by: index) {
            if let value = decryptCard(card: card, secrets: secrets, state: state) {
                knownCards[card] = value
            } else if state.requests[card]?.recipient == index, state.disputes[card] == nil {
                out.append(.dispute(card: card))
            }
        }
        out = out.filter { !sent.contains($0.dedupKey) }
        for m in out { sent.insert(m.dedupKey) }
        // A release computed from a stale view (before the host dealt this player another card) is rejected by
        // the host; once the view shows the new deal and the release is still not recorded, send a corrected one.
        if let releasedFor, state.phase == .ready, state.releasedKeys[index] == nil,
           state.cards(dealtTo: index) != releasedFor,
           let release = MentalPoker.releaseMessage(for: index, state: state, secrets: secrets) {
            self.releasedFor = state.cards(dealtTo: index)
            out.append(release)
        }
        return out
    }

    /// The shuffle or lock round this player must send now for `state` and has not sent yet, ready to compute
    /// elsewhere. Nil when none is due, or before `messages` has set this hand up (secrets are made at commit).
    public func dueRound(me: String, state: DeckProtocolState) -> DeckRound? {
        guard let index = state.index(of: me), handID == state.handID, playerIndex == index, let secrets,
              secrets.fits(state) else { return nil }
        let kind: DeckRound.Kind
        switch state.phase {
        case let .shuffle(turn) where turn == index: kind = .shuffle
        case let .lock(turn) where turn == index: kind = .lock
        default: return nil
        }
        guard !sent.contains(kind.rawValue) else { return nil }
        return DeckRound(kind: kind, handID: state.handID, input: state.deck, secrets: secrets, group: state.group)
    }

    /// Takes the computed `message` for `round` and returns it to send — once, and only while `state` still asks
    /// for exactly that round (same hand, same turn, same input deck); otherwise nil.
    public mutating func record(_ message: DeckMessage, for round: DeckRound, state: DeckProtocolState) -> DeckMessage? {
        guard let me = playerIndex.flatMap({ state.players.indices.contains($0) ? state.players[$0] : nil }),
              let due = dueRound(me: me, state: state), due.id == round.id, due.input == round.input,
              message.dedupKey == round.kind.rawValue else { return nil }
        sent.insert(message.dedupKey)
        return message
    }

    /// The `.releaseKeys` message for folding out of the deal (at most once per hand).
    public mutating func releaseMessage(me: String, state: DeckProtocolState) -> DeckMessage? {
        var rng = SystemRandomNumberGenerator()
        guard let index = prepare(me: me, state: state, using: &rng), let secrets,
              let message = MentalPoker.releaseMessage(for: index, state: state, secrets: secrets),
              !sent.contains(message.dedupKey) else { return nil }
        sent.insert(message.dedupKey)
        releasedFor = state.cards(dealtTo: index)
        return message
    }

    /// The card at deck position `card`, if this player can read it.
    public func card(at card: Int) -> Int? { knownCards[card] }

    private mutating func prepare<R: RandomNumberGenerator>(me: String, state: DeckProtocolState,
                                                           using rng: inout R) -> Int? {
        guard let index = state.index(of: me) else { return nil }
        if handID != state.handID || playerIndex != index {
            handID = state.handID
            playerIndex = index
            secrets = nil
            knownCards = [:]
            sent = []
            releasedFor = nil
        }
        if let secrets { return secrets.fits(state) ? index : nil }   // a view that does not fit is ignored
        // Secrets can only be created before this seat commits. Keys made later (a client that lost its local
        // state, or joined mid-hand) could never match the commitment on record: sending rounds or shares with
        // them would corrupt the deck and get this player blamed as a cheater, so the client stays silent and the
        // game must void the hand instead.
        guard state.phase == .commit, state.commitments[index] == nil, !sent.contains("commit") else { return nil }
        // Key sizes come from the built-in group when the modulus is one of ours, so a tampered `exponentBits`
        // in the host's view cannot shrink this player's keys to brute-forceable sizes.
        let group = MentalPokerGroup.builtIn(p: state.group.p) ?? state.group
        secrets = PlayerSecrets.make(group: group, cardCount: state.cardCount, using: &rng)
        return index
    }
}
