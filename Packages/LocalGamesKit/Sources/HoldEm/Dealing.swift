import Foundation
import GameCore
import Cards
import MentalPoker

// MARK: - Provably fair dealing: protocol glue between HoldEm and MentalPoker
//
// WHO DOES WHAT
// - Host (`reduce`): keeps a `DeckProtocolState` in `State.deck` for the current hand (unique handID
//   "<tableTag>-hand-<n>", players = the seats dealt in, in seat order). It only *applies* the players'
//   `DeckMessage`s (`Action.deck`) and makes requests: `requestDeal(card: 2i / 2i+1, to: i)` for hole cards,
//   `requestReveal` for community cards (positions after the hole cards) and, at showdown, for the hole cards of
//   players still in. It never holds a key, so it cannot read or choose a single card. It never reveals a folded
//   player's cards.
// - Clients (`autoActions`, i.e. every phone including the host's own loopback client): keep a
//   `MentalPoker.DeckClient` in `LocalState`. It creates fresh secrets (SystemRandomNumberGenerator) when it first
//   sees a new handID in the commit phase, computes each step exactly once (commit, shuffle round, lock round, key
//   shares, publication), decrypts this player's cards into `knownCards`, and raises a dispute if a dealt card
//   does not decrypt. ALL cryptography happens here, on the client.
//
// OFF THE MAIN THREAD
// The shuffle and lock rounds are 52 big exponentiations each (≈ 0.1 s on one core, which froze the buttons and,
// on the host, the whole session pump). `autoActions` hands them to `LocalState.rounds`: once the table view has
// installed its handler, the worker computes the round on a background queue (spread over every core), and
// when it is done the view runs `autoActions` again, which now finds the result and sends it. Without a handler
// (tests, simulations) the worker computes inline, so the protocol is exactly as before. `DeckClient` still owns
// the send-once bookkeeping: `dueRound` only offers a round that was never sent, and `record` sends a result only
// while the current snapshot still asks for that very round.
//
// WHAT TRAVELS IN THE PRIVATE VIEW
// `PrivateView.deck` is a transcript-free snapshot of the deck (`State.workDeck`) ONLY while this player has
// protocol work (judged on the live deck):
//   commit phase: until my commitment is recorded · shuffle/lock: only on my turn · ready: while I owe key shares,
//   while I folded and have not released my keys yet (`releaseKeys`), or while my hole cards are readable in the
//   snapshot and I have not confirmed them yet (`confirmHoleCards`) · verifying: until my keys are published.
// Otherwise it is nil, so the (large) deck is not re-sent to everyone on every bet.
// The snapshot is retaken only when the host creates work (phase change, card requests, verification) or when
// every outstanding share has arrived (so players can read their hole cards) — not when a single share arrives.
// Views are only re-sent when their bytes change, so a phone owing shares gets the deck once per request batch
// instead of once per share any other phone sends (≈ 60 × 5 copies of a ~100 KB deck per 6-player deal before).
// A snapshot is always safe to act on: it shows every request this player has to answer, `DeckClient` never resends
// a step, and a card only counts as readable (or disputable) once every share is in it.
// The full state with transcripts is sent once per hand, in `PublicView.verificationDeck` between hands, after
// every key was published, and only until the first phone reports its audit (every phone has it by then).
// `autoActions` copies it into `LocalState.auditDeck` (cheap, no crypto) so the view can audit it with
// `verifyHand` OFF the main actor even if two view updates were coalesced into one render; each phone shows its
// own result and reports it with `Action.verificationReport` so the host records a badge in the hand history.
//
// ORDERING / IDEMPOTENCE
// Public and private views arrive as separate messages (private first), so `autoActions` may see a new private view
// with an old public view or vice versa. It therefore reads ONLY the private view: every input it uses (the deck
// state, `releaseKeys`, `confirmHoleCards`) comes from the same host snapshot, and every step is idempotent —
// DeckClient never re-sends a step, the release is sent at most once per hand (DeckClient re-sends a corrected one
// only if a deal raced it), and the hole-card confirmation is sent once per handID.
//
// HOLE CARDS
// Once both of my positions decrypt, the cards are stored in `LocalState.holeCards` (tagged with the handID) and
// the client confirms with `Action.holeCardsReady`; the host starts pre-flop betting when everyone has confirmed.
// The view shows my cards from LocalState only — they never appear in any view the host sends.
//
// FAILURES
// - A dispute or an unreadable public card cancels the hand (bets refunded) and still runs verification, so the
//   audit names the cheater.
// - A player who leaves without having released their keys makes the rest of the hand impossible: the hand is
//   cancelled and bets refunded — unless no more of their shares are needed (board complete, or only one player
//   left in the pot). A folded player releases their keys automatically and can leave without stopping the hand.
// - A phone that stops answering for 60 s is sat out and the hand cancelled (bets refunded). Only phones the
//   protocol is actually waiting on are blamed — not players still waiting for someone else's key shares.
//   At the showdown, a phone that never turns its own cards over forfeits instead (everyone else's cards no longer
//   need its keys), so withholding a losing hand never wins a refund. A sat-out player taps "Sit back in"
//   (`Action.sitIn`) to be dealt in again; while fewer than two players are dealt in, the table waits for them.
// - While verifying, a phone that has not published its keys after 30 s is skipped (the badge says "not fully
//   checked").
// - Clients refuse to take part with any group other than the configured one, so a host cannot downgrade the
//   table to the insecure 128-bit test group.

extension HoldEm {
    /// Client-only secrets and derived cards. Never sent anywhere.
    public struct LocalState: Sendable {
        /// Drives the mental-poker protocol and holds this hand's secret keys.
        public var deckClient = DeckClient()
        /// The hand `holeCards` belong to.
        public private(set) var handID: String?
        /// My two cards, once they decrypt.
        public private(set) var holeCards: [Card]?
        var confirmedHandID: String?
        /// The last finished hand's full transcript, kept for this phone's own audit (see the top of this file).
        public internal(set) var auditDeck: DeckProtocolState?
        /// Computes the shuffle and lock rounds; the table view moves them off the main actor (see the top).
        public let rounds = DeckRoundWorker()

        public init() {}

        /// My hole cards for `handID` (nil while they are still being dealt, or for another hand).
        public func holeCards(for handID: String?) -> [Card]? {
            guard let handID, handID == self.handID else { return nil }
            return holeCards
        }

        mutating func setHoleCards(_ cards: [Card], handID: String) {
            if self.handID != handID || holeCards != cards {
                self.handID = handID
                holeCards = cards
            }
        }
    }

    public static func makeLocalState(me: PlayerID, players: [PlayerInfo]) -> LocalState { LocalState() }

    /// Tests only: when set (and the table uses a test group), every phone derives its per-hand secrets from this
    /// seed, its id and the hand id instead of the system's secure RNG, so a seeded headless match deals the same
    /// cards every time. Ignored on the production group.
    static var testSecretsSeed: UInt64?

    /// FNV-1a: a hash that is the same on every run (unlike `Hasher`).
    static func stableHash(_ text: String) -> UInt64 {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in text.utf8 { h = (h ^ UInt64(byte)) &* 0x100_0000_01B3 }
        return h
    }

    /// Protocol steps for this phone. Reads only the private view (see the comment at the top of this file).
    public static func autoActions(local: inout LocalState, me: PlayerID,
                                   publicView: PublicView, privateView: PrivateView) -> [Action] {
        if let final = publicView.verificationDeck, final.handID != local.auditDeck?.handID {
            local.auditDeck = final
        }
        guard let deck = privateView.deck else { return [] }
        // Never take part with a group other than the one this build expects (no downgrade to the test group).
        guard deck.group.p == configuration.group.p else { return [] }
        let id = me.rawValue
        var out: [Action] = []
        if let round = local.deckClient.dueRound(me: id, state: deck), let message = local.rounds.result(for: round),
           let ready = local.deckClient.record(message, for: round, state: deck) {
            out.append(.deck(ready))
        }
        if configuration != .standard, let base = testSecretsSeed {
            // Tests only (never on the production group): reproducible secrets, so seeded matches replay exactly.
            var rng = GameRNG(seed: base ^ stableHash(id + "|" + deck.handID))
            out += local.deckClient.messages(me: id, state: deck, deferringRounds: true, using: &rng).map(Action.deck)
        } else {
            out += local.deckClient.messages(me: id, state: deck, deferringRounds: true).map(Action.deck)
        }
        if privateView.releaseKeys, let release = local.deckClient.releaseMessage(me: id, state: deck) {
            out.append(.deck(release))
        }
        if let index = deck.index(of: id) {
            let positions = deck.cards(dealtTo: index)
            let cards = positions.compactMap { local.deckClient.card(at: $0) }.compactMap { Card(index: $0) }
            if positions.count == 2 && cards.count == 2 { local.setHoleCards(cards, handID: deck.handID) }
        }
        if privateView.confirmHoleCards, local.holeCards(for: deck.handID) != nil, local.confirmedHandID != deck.handID {
            local.confirmedHandID = deck.handID
            out.append(.holeCardsReady(handID: deck.handID))
        }
        return out
    }

    /// What `player` must do in the deck protocol now (see the top of this file).
    static func protocolWork(_ state: State, for player: PlayerID) -> (deck: DeckProtocolState?, release: Bool, confirm: Bool) {
        guard let deck = state.deck, let work = state.workDeck, let index = deck.index(of: player.rawValue),
              !state.departed.contains(player) else {
            return (nil, false, false)
        }
        let inHandPhases: Set<Phase> = [.dealing, .preflop, .flop, .turn, .river, .showdown]
        let seat = state.table.index(of: player)
        let folded = seat.map { state.table.seats[$0].status == .folded } ?? false
        let release = folded && deck.phase == .ready && deck.releasedKeys[index] == nil && inHandPhases.contains(state.phase)
        let positions = state.holePositions[player] ?? []
        let confirm = state.phase == .dealing && !state.acked.contains(player)
        let readable = !positions.isEmpty && positions.allSatisfy { work.isCardReadable($0, by: index) }
        let needsDeck: Bool
        switch deck.phase {
        case .commit: needsDeck = deck.commitments[index] == nil
        case let .shuffle(turn), let .lock(turn): needsDeck = turn == index
        case .ready: needsDeck = !deck.pendingKeyShares(for: index).isEmpty || release || (confirm && readable)
        case .verifying: needsDeck = deck.publishedKeys[index] == nil
        case .finished: needsDeck = false
        }
        return (needsDeck ? work : nil, release, confirm)
    }

    /// Audits a finished hand (the `PublicView.verificationDeck`). Pure but slow (about 1.5 s for six players with
    /// the 1024-bit group in a release build): call it off the main actor.
    public static func audit(_ deck: DeckProtocolState) -> VerificationStatus {
        let report = verifyHand(deck)
        if report.isValid { return .verified }
        let culprits = report.cheaters.filter(deck.players.indices.contains).map { PlayerID(deck.players[$0]) }
        if !culprits.isEmpty { return .failed(culprits: culprits) }
        let missing = report.violations.filter { $0.kind == .missingKeys }.compactMap(\.player)
            .filter(deck.players.indices.contains).map { PlayerID(deck.players[$0]) }
        if !missing.isEmpty && report.violations.allSatisfy({ $0.kind == .missingKeys }) {
            return .incomplete(missing: missing)
        }
        return .failed(culprits: [])
    }
}
