import Foundation

/// Where a hand's deck protocol is.
public enum DeckPhase: Codable, Hashable, Sendable {
    /// Every player sends `.commit` (any order).
    case commit
    /// Round 1: player `turn` encrypts every card with their main key and permutes the deck.
    case shuffle(turn: Int)
    /// Round 2: player `turn` strips their main key and re-encrypts card j with their per-card key j.
    case lock(turn: Int)
    /// The deck is ready: the host requests deals/reveals and players send key shares.
    case ready
    /// The hand is over: every player sends `.publishKeys`.
    case verifying
    /// All keys are published; `verifyHand(_:)` can audit the whole deal.
    case finished
}

/// A host request for a deck position.
public struct CardRequest: Codable, Hashable, Sendable {
    /// The player the card was dealt to (nil for a card that was only ever public, e.g. a community card).
    public var recipient: Int?
    /// True when every player — including the recipient — must release their key, making the card public.
    public var isPublic: Bool

    /// Creates a request.
    public init(recipient: Int?, isPublic: Bool) {
        self.recipient = recipient
        self.isPublic = isPublic
    }
}

/// A protocol message a player sends to the host (wrap it in your game's `Action`).
public enum DeckMessage: Codable, Hashable, Sendable {
    /// 32-byte SHA-256 commitment to all of the player's keys for this hand.
    case commit(Data)
    /// Round-1 output: the whole deck, encrypted with the player's main key and permuted.
    case shuffledDeck([BigUInt])
    /// Round-2 output: the whole deck with the main key replaced by per-card keys, same order.
    case lockedDeck([BigUInt])
    /// The sender's per-card key for deck position `card`.
    case keyShare(card: Int, key: BigUInt)
    /// A folded player hands over every per-card key except for cards dealt to them, so the hand can continue
    /// without them. Afterwards they receive no more cards.
    case releaseKeys([Int: BigUInt])
    /// End-of-hand publication of every key, checked against the commitment.
    case publishKeys(PlayerSecretsPublic)
    /// The recipient reports that a card dealt to them does not decrypt (someone sent a bad key share).
    case dispute(card: Int)

    /// Stable identity used to avoid sending the same step twice.
    var dedupKey: String {
        switch self {
        case .commit: return "commit"
        case .shuffledDeck: return "shuffle"
        case .lockedDeck: return "lock"
        case let .keyShare(card, _): return "share:\(card)"
        case .releaseKeys: return "release"
        case .publishKeys: return "publish"
        case let .dispute(card): return "dispute:\(card)"
        }
    }
}

/// Why `DeckProtocolState.apply` (or a host request) rejected something. State is unchanged when thrown.
public enum DeckProtocolError: Error, Hashable, Sendable, CustomStringConvertible {
    case unknownPlayer
    case wrongPhase
    case notYourTurn
    case alreadySent
    case invalidCard
    case notRequested
    case alreadyRequested
    case malformed(String)
    case notAllowed(String)

    /// Human-readable message (suitable for a `GameError`).
    public var description: String {
        switch self {
        case .unknownPlayer: return "Unknown player"
        case .wrongPhase: return "That deck step is not expected now"
        case .notYourTurn: return "It's not your turn to shuffle"
        case .alreadySent: return "Already sent"
        case .invalidCard: return "No such card"
        case .notRequested: return "That card was not requested"
        case .alreadyRequested: return "That card was already dealt"
        case let .malformed(why): return "Malformed deck message: \(why)"
        case let .notAllowed(why): return why
        }
    }
}

/// The public, host-held state of one hand's provably fair deck (SRA mental poker, no trusted dealer).
///
/// The host keeps this inside its game `State`, feeds every player's `DeckMessage` to `apply(_:from:)`,
/// and calls `requestDeal`/`requestReveal` as the game needs cards. It never contains a secret: card *j*
/// ("deck position") is encrypted under every player's per-card key, and only becomes readable when the
/// other players release their key shares. Players compute their messages with `pendingMessages(for:state:secrets:)`
/// (or `DeckClient`) from secrets that never leave their phone.
public struct DeckProtocolState: Codable, Hashable, Sendable {
    /// Unique per hand. Bound into commitments; `DeckClient` makes fresh keys whenever it changes.
    public let handID: String
    /// Player ids in protocol order (shuffle/lock turn order). Messages refer to players by index here.
    public let players: [String]
    /// The SRA group.
    public let group: MentalPokerGroup
    /// Number of cards (52 for poker).
    public let cardCount: Int
    /// Current phase.
    public internal(set) var phase: DeckPhase = .commit
    /// Commitments by player index.
    public internal(set) var commitments: [Int: Data] = [:]
    /// The current (latest) encrypted deck.
    public internal(set) var deck: [BigUInt]
    /// Transcript: each player's round-1 output, in turn order (needed by `verifyHand`).
    public internal(set) var shuffleRounds: [[BigUInt]] = []
    /// Transcript: each player's round-2 output, in turn order (needed by `verifyHand`).
    public internal(set) var lockRounds: [[BigUInt]] = []
    /// Host requests by deck position.
    public internal(set) var requests: [Int: CardRequest] = [:]
    /// Released per-card keys: deck position → player index → key.
    public internal(set) var keyShares: [Int: [Int: BigUInt]] = [:]
    /// Keys handed over by players who left the deal (`.releaseKeys`): player → position → key.
    public internal(set) var releasedKeys: [Int: [Int: BigUInt]] = [:]
    /// Public cards that have been decoded: deck position → card index (0..<cardCount).
    public internal(set) var revealedCards: [Int: Int] = [:]
    /// Public positions whose shares are complete but which decode to no card (someone lied; verify the hand).
    public internal(set) var unreadableCards: [Int] = []
    /// Disputes raised by recipients: deck position → player index.
    public internal(set) var disputes: [Int: Int] = [:]
    /// End-of-hand key publications by player index.
    public internal(set) var publishedKeys: [Int: PlayerSecretsPublic] = [:]

    /// Starts a hand. `players` must be non-empty and unique; the group must satisfy `(cardCount + 1)^2 < p`.
    public init(handID: String, players: [String], group: MentalPokerGroup = .oakley1024, cardCount: Int = 52) {
        precondition(!players.isEmpty && Set(players).count == players.count, "players must be unique and non-empty")
        precondition(cardCount > 0 && BigUInt(UInt64(cardCount + 1) * UInt64(cardCount + 1)) < group.p,
                     "group too small for \(cardCount) cards")
        self.handID = handID
        self.players = players
        self.group = group
        self.cardCount = cardCount
        self.deck = CardEncoding.deck(cardCount: cardCount, in: group)
    }

    // MARK: Queries

    /// Index of a player id in `players`.
    public func index(of player: String) -> Int? { players.firstIndex(of: player) }

    /// True once both rounds are done and cards can be dealt.
    public var isReady: Bool { phase == .ready }

    /// Deck positions dealt privately (or publicly after a showdown) to each recipient: position → player.
    public var dealt: [Int: Int] {
        var out: [Int: Int] = [:]
        for (card, request) in requests { if let r = request.recipient { out[card] = r } }
        return out
    }

    /// Positions dealt to `player`, ascending.
    public func cards(dealtTo player: Int) -> [Int] {
        requests.filter { $0.value.recipient == player }.map(\.key).sorted()
    }

    /// The lowest deck position not yet requested, or nil when the deck is exhausted.
    public var nextUndealtCard: Int? { (0..<cardCount).first { requests[$0] == nil } }

    /// The public card at `card` once every share is in, else nil.
    public func revealedCard(_ card: Int) -> Int? { revealedCards[card] }

    /// Players whose share for `card` is still missing (the private recipient is never "missing").
    public func missingShares(for card: Int) -> [Int] {
        guard let request = requests[card] else { return [] }
        let have = keyShares[card] ?? [:]
        return players.indices.filter { p in have[p] == nil && (request.isPublic || request.recipient != p) }
    }

    /// Deck positions for which `player` currently owes a key share (empty outside `.ready`).
    public func pendingKeyShares(for player: Int) -> [Int] {
        guard phase == .ready, releasedKeys[player] == nil else { return [] }
        return requests.keys.sorted().filter { missingShares(for: $0).contains(player) }
    }

    /// Whether `player` can decrypt `card` now: a public card with every share in, or a card dealt to
    /// `player` with every other player's share in.
    public func isCardReadable(_ card: Int, by player: Int) -> Bool {
        guard let request = requests[card], players.indices.contains(player) else { return false }
        let missing = missingShares(for: card)
        if missing.isEmpty { return request.isPublic || request.recipient == player }
        return missing == [player] && request.recipient == player
    }

    /// Players the protocol is waiting on right now (for "Waiting for …" UI).
    public var waitingOn: [Int] {
        switch phase {
        case .commit: return players.indices.filter { commitments[$0] == nil }
        case let .shuffle(turn), let .lock(turn): return [turn]
        case .ready: return players.indices.filter { !pendingKeyShares(for: $0).isEmpty }
        case .verifying: return players.indices.filter { publishedKeys[$0] == nil }
        case .finished: return []
        }
    }

    /// Why a decoded state cannot be used (indices out of range, wrong deck size…), or nil when it is well formed.
    /// Every state built by `init` and mutated by `apply`/host requests is well formed.
    func structuralProblem() -> String? {
        let seats = players.indices, cards = 0..<cardCount
        if players.isEmpty || Set(players).count != players.count { return "players must be unique and non-empty" }
        if !(1...4096).contains(cardCount) || BigUInt(UInt64(cardCount + 1) * UInt64(cardCount + 1)) >= group.p {
            return "card count \(cardCount) does not fit the group"
        }
        if deck.count != cardCount { return "deck size" }
        switch phase {
        case let .shuffle(turn), let .lock(turn): if !seats.contains(turn) { return "turn out of range" }
        default: break
        }
        if shuffleRounds.count > players.count || lockRounds.count > players.count
            || (shuffleRounds + lockRounds).contains(where: { $0.count != cardCount }) { return "transcript shape" }
        if !commitments.keys.allSatisfy(seats.contains) || !publishedKeys.keys.allSatisfy(seats.contains) {
            return "player index out of range"
        }
        if !requests.allSatisfy({ cards.contains($0.key) && ($0.value.recipient.map(seats.contains) ?? true) })
            || !keyShares.allSatisfy({ cards.contains($0.key) && $0.value.keys.allSatisfy(seats.contains) })
            || !releasedKeys.allSatisfy({ seats.contains($0.key) && $0.value.keys.allSatisfy(cards.contains) })
            || !revealedCards.allSatisfy({ cards.contains($0.key) && cards.contains($0.value) })
            || !unreadableCards.allSatisfy(cards.contains)
            || !disputes.allSatisfy({ cards.contains($0.key) && seats.contains($0.value) }) {
            return "card or player index out of range"
        }
        return nil
    }

    /// A copy without the round transcripts (≈ 2 × players × cardCount elements), for frequent public views.
    /// Players can still compute every message and decrypt their cards from it; send the full state once at
    /// the end of the hand so clients can run `verifyHand`.
    public func withoutTranscript() -> DeckProtocolState {
        var copy = self
        copy.shuffleRounds = []
        copy.lockRounds = []
        return copy
    }
}

extension DeckProtocolState {
    /// Decodes and validates the structure, so a malformed or hostile view throws here instead of trapping later
    /// in `pendingMessages`, `decryptCard` or `verifyHand`.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        handID = try c.decode(String.self, forKey: .handID)
        players = try c.decode([String].self, forKey: .players)
        group = try c.decode(MentalPokerGroup.self, forKey: .group)
        cardCount = try c.decode(Int.self, forKey: .cardCount)
        phase = try c.decode(DeckPhase.self, forKey: .phase)
        commitments = try c.decode([Int: Data].self, forKey: .commitments)
        deck = try c.decode([BigUInt].self, forKey: .deck)
        shuffleRounds = try c.decode([[BigUInt]].self, forKey: .shuffleRounds)
        lockRounds = try c.decode([[BigUInt]].self, forKey: .lockRounds)
        requests = try c.decode([Int: CardRequest].self, forKey: .requests)
        keyShares = try c.decode([Int: [Int: BigUInt]].self, forKey: .keyShares)
        releasedKeys = try c.decode([Int: [Int: BigUInt]].self, forKey: .releasedKeys)
        revealedCards = try c.decode([Int: Int].self, forKey: .revealedCards)
        unreadableCards = try c.decode([Int].self, forKey: .unreadableCards)
        disputes = try c.decode([Int: Int].self, forKey: .disputes)
        publishedKeys = try c.decode([Int: PlayerSecretsPublic].self, forKey: .publishedKeys)
        if let problem = structuralProblem() {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "Invalid DeckProtocolState: \(problem)"))
        }
    }
}
