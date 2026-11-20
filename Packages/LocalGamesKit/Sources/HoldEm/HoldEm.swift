import Foundation
import GameCore
import Cards
import MentalPoker

/// Texas Hold'em tournament (no-limit, 2–6 players) with provably fair dealing: the deck is shuffled and dealt by
/// SRA mental poker (see `Dealing.swift`), so no phone — not even the host's — can see or choose anyone's cards.
/// The host only sequences protocol messages and runs the betting engine (`BettingEngine.swift`).
public enum HoldEm: GameDefinition {
    /// Crypto configuration for new games. Tests set `.fast` before building a simulator.
    static var configuration: Configuration = .standard

    /// Pause between the end of one hand and the next deal (the board stays up meanwhile).
    static let autoDealDelay: TimeInterval = 2
    /// The first hand deals itself after this long (time to look at the table); the host can deal sooner.
    static let firstDealDelay: TimeInterval = 8
    /// The first-hand countdown when everyone else at the table is a computer player (nobody to wait for). Long
    /// enough to tap Settings (which stops it) before the cards come out.
    static let firstDealDelayVsBots: TimeInterval = 5
    /// How long a showdown's result (cards face up, winning hand highlighted) stays on the table.
    static let handCompleteDelay: TimeInterval = 4.5
    /// How long the result stays up when everyone else folded (there is nothing to look at but the pot moving).
    static let uncontestedCompleteDelay: TimeInterval = 2.5
    static let protocolStallTimeout: TimeInterval = 60
    static let verificationStallTimeout: TimeInterval = 30
    /// Time the player to act has before they automatically check (or fold, when facing a bet), with the default
    /// settings. The table's own clock is `TableSettings.turnSeconds` (`actionClock(_:)`).
    static let actionClock: TimeInterval = 60
    /// Pause between streets while an all-in board runs out (hands are face up, so this is the sweat).
    static let runOutDelay: TimeInterval = 1.5
    static let historyLimit = 10

    // MARK: State

    /// What the pending scheduled tick is for (only the most recently scheduled tick is delivered).
    enum TimerKind: Codable, Sendable, Hashable {
        case autoDeal
        case handComplete
        /// Fires if the deck protocol made no progress since `progress`.
        case stall(progress: Int)
        /// The actor's time is up (only if no betting action happened since `count`).
        case actionClock(count: Int)
        /// Deal the next street of an all-in run-out.
        case runOut
    }

    public struct State: Codable, Sendable {
        var rng: GameRNG
        /// The SRA group every hand uses (chosen once from `HoldEm.configuration`).
        var group: MentalPokerGroup
        /// Random tag that makes every hand id unique across matches.
        var tableTag: String
        var hostID: PlayerID
        var order: [PlayerID]
        var names: [PlayerID: String]
        var table: BettingTable
        var phase: Phase = .waiting
        var handNumber = 0
        /// The current hand's deck protocol (host side; never contains a secret).
        var deck: DeckProtocolState?
        /// `deck.withoutTranscript()` as of the last host-side step (phase change, card request, all shares in).
        /// Private views carry this snapshot rather than the live deck, so a key share arriving from one phone
        /// does not re-send the whole deck to every other phone that still has work (see Dealing.swift).
        var workDeck: DeckProtocolState?
        /// Players dealt into the current hand, in protocol order (index i holds deck positions 2i and 2i+1).
        var handPlayers: [PlayerID] = []
        var holePositions: [PlayerID: [Int]] = [:]
        /// Community deck positions requested so far; `board` holds those already revealed.
        var boardPositions: [Int] = []
        var board: [Card] = []
        /// Players who confirmed they can read their hole cards.
        var acked: Set<PlayerID> = []
        var departed: Set<PlayerID> = []
        var eliminatedInHand: [PlayerID: Int] = [:]
        var eliminationOrder: [PlayerID] = []
        /// Showdown reveals and hand names for this hand.
        var shown: [PlayerID: [Card]] = [:]
        var handNames: [PlayerID: String] = [:]
        var won: [PlayerID: Int] = [:]
        var headline = "Waiting for the host to deal"
        var history: [HandRecord] = []
        /// The last finished hand's complete deck transcript with every key, for client-side audits.
        var finalDeck: DeckProtocolState?
        /// A phone has reported its audit of `finalDeck`: every phone already has the transcript, so the public
        /// view stops carrying it (it is sent once per hand, not with every later view change).
        var auditReported = false
        /// Every contender is all in (or only one can still bet): hands are face up and the board runs out.
        var runOut = false
        /// Counts betting actions (action-clock staleness).
        var actionCount = 0
        var timer: TimerKind?
        /// Counts accepted deck messages and hole-card confirmations (stall detection).
        var protocolProgress = 0
        var isOver = false
        var endedByHost = false
        /// The host called "Last hand": the tournament ends (ranked by chips) when the current or next hand is done.
        var lastHandCalled = false
        /// Every seat but the host's is a computer player, so the first hand needs only a short countdown.
        var hostOnlyHuman = false
        /// The host's table settings (chosen before the first hand).
        var settings = TableSettings.standard
        /// Rebuys each player has used.
        var rebuysUsed: [PlayerID: Int] = [:]
    }

    // MARK: Actions and views

    public enum Action: Codable, Sendable, Hashable {
        /// A mental-poker protocol step (sent automatically by `autoActions`).
        case deck(DeckMessage)
        /// Sent automatically once this player's hole cards decrypt.
        case holeCardsReady(handID: String)
        case fold
        case check
        case call
        case raise(to: Int)
        case allIn
        /// Host: deal the next hand now.
        case deal
        /// Host: end the tournament now (ranked by chips).
        case endGame
        /// Host: make the hand in progress (or, between hands, the next one) the last; `false` takes it back.
        case lastHand(Bool)
        /// A phone's audit of a finished hand (`culprits` empty and `ok` true when fair).
        case verificationReport(handID: String, ok: Bool, culprits: [PlayerID])
        /// A player who was sat out (their phone stopped responding) rejoins from the next hand.
        case sitIn
        /// Host, before the first hand: the table settings (starting chips, blinds, ante, clock, rebuys).
        case configure(TableSettings)
    }

    public struct PublicView: Codable, Sendable, Equatable {
        public var phase: Phase
        public var handNumber: Int
        public var handID: String?
        public var hostID: PlayerID
        public var seats: [SeatView]
        /// Revealed community cards only.
        public var community: [Card]
        /// Everything in the middle, including bets in front of players.
        public var pot: Int
        /// Main and side pots (only when there is more than one and someone is all-in).
        public var pots: [PotView]
        public var actor: PlayerID?
        /// What the actor may do.
        public var legal: LegalActions?
        public var blinds: BlindLevel
        public var handsUntilBlindsRise: Int
        /// e.g. "Shuffling the cards".
        public var progressText: String?
        public var progress: Double?
        /// What just happened.
        public var headline: String
        /// Last hands, oldest first (at most 10).
        public var history: [HandRecord]
        public var timer: TimerView?
        /// The previous hand's full transcript with every key (only between hands), so each phone can audit it.
        public var verificationDeck: DeckProtocolState?
        public var isOver: Bool
        /// The host called "Last hand": the game ends, ranked by chips, once this (or the next) hand is done.
        public var lastHandCalled: Bool = false
        /// The table settings (nil from a host on an older build: the defaults).
        public var settings: TableSettings? = nil
        /// The ante for the hand in `blinds` (nil or 0: none).
        public var ante: Int? = nil

        /// The settings in force (the defaults when the host did not send any).
        public var tableSettings: TableSettings { settings ?? .standard }

        public var lastHand: HandRecord? { history.last }
        public func seat(_ id: PlayerID) -> SeatView? { seats.first { $0.playerID == id } }
    }

    public struct PrivateView: Codable, Sendable, Equatable {
        /// My index in `PublicView.seats`.
        public var seat: Int?
        /// My legal actions when it is my turn.
        public var legal: LegalActions?
        /// The deck protocol state (without transcripts), only while I have protocol work to do.
        public var deck: DeckProtocolState?
        /// I folded: hand my keys over so the hand can go on without me.
        public var releaseKeys: Bool
        /// Tell the host once my hole cards decrypt.
        public var confirmHoleCards: Bool
    }

    public static let info = GameInfo(
        id: "hold-em",
        title: "Texas Hold'em",
        tagline: "Poker night: bet, bluff and win everyone's chips.",
        rules: """
        Goal: win all the chips. Each hand, make the best five-card hand — or make everyone else fold.

        Everyone starts with the same stack of chips (1,000 in a standard game). Each hand you get two private cards, and five shared cards are dealt face up in the middle: three (the flop), then one (the turn), then one more (the river). Your hand is the best five cards out of your two plus the five on the table.

        Before the cards come out, the two players after the dealer button post the small and big blinds (with only two players, the dealer posts the small blind and acts first before the flop). Then, in turn, you can fold (give up the hand), check (pass when there is nothing to call), call (match the current bet), raise (a raise must be at least as big as the last raise), or go all-in. There is a round of betting before the flop and after each new card. With the turn timer on (a minute in a standard game), if time runs out you check, or fold if there is a bet to you.

        If everyone else folds, the last player in wins the pot without showing. When everyone left is all-in, the hands are turned face up and the board is dealt out one card at a time. Otherwise the players still in reveal their cards at the showdown and the best hand wins: royal flush, straight flush, four of a kind, full house, flush, straight, three of a kind, two pair, pair, high card. If someone is all-in, side pots make sure they can only win what they put in from each opponent.

        In a standard game the blinds start at 10/20 and go up every 10 hands. Run out of chips and you are out, unless the table allows rebuys: then you buy back in for a fresh stack, up to the number of rebuys allowed. The last player with chips wins the tournament. To finish sooner, the host can call the last hand (or end the game on the spot), and the biggest stack wins.

        Before the first hand, the host can pick a quick, standard or long game, or set each rule: starting chips, blinds, how often they go up, an ante (a small bet everyone puts in every hand), the turn timer and rebuys. Everyone sees the settings on the table, and in the menu during the game.

        The deck is shuffled fairly by every device together, so nobody can cheat — not even the host.
        """,
        symbol: "suit.diamond.fill",
        categories: [.cards, .party],
        minPlayers: 2, maxPlayers: 6, minimumAge: 12, estimatedMinutes: 30)

    // MARK: Setup

    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        var rng = GameRNG(seed: seed)
        let tag = String(rng.next(), radix: 36)
        let ids = players.map(\.id)
        var state = State(rng: rng, group: configuration.group, tableTag: tag, hostID: ids.first ?? PlayerID("host"),
                          order: ids,
                          names: Dictionary(players.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }),
                          table: BettingTable(players: ids))
        state.timer = .autoDeal
        state.headline = "The first hand is dealt in a moment"
        state.hostOnlyHuman = players.count > 1 && players.dropFirst().allSatisfy(\.isBot)
        return state
    }

    /// Starts the first hand's countdown (the session runs this right after `initialState`).
    public static func initialEffects(_ state: State) -> [GameEffect] {
        state.phase == .waiting && state.handNumber == 0 && state.timer == .autoDeal
            ? [.scheduleTick(after: firstDealDelay(state))] : []
    }

    /// How long the first hand waits before dealing itself.
    static func firstDealDelay(_ state: State) -> TimeInterval {
        state.hostOnlyHuman ? firstDealDelayVsBots : firstDealDelay
    }

    // MARK: Reducer

    public static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(action, from):
            guard !state.isOver else { throw GameError.gameOver }
            guard state.order.contains(from) else { throw GameError.unknownPlayer }
            guard !state.departed.contains(from) else { throw GameError("You have left this table") }
            switch action {
            case let .deck(message):
                return try applyDeckMessage(&state, message, from: from)
            case let .holeCardsReady(handID):
                return try confirmHoleCards(&state, handID: handID, from: from)
            case .fold: return try bet(&state, .fold, from: from)
            case .check: return try bet(&state, .check, from: from)
            case .call: return try bet(&state, .call, from: from)
            case let .raise(to): return try bet(&state, .raise(to: to), from: from)
            case .allIn: return try bet(&state, .allIn, from: from)
            case .deal:
                guard from == state.hostID else { throw GameError("Only the host can deal") }
                guard state.phase == .waiting else { throw GameError("A hand is already being played") }
                let satOut = sittingOut(state)
                if state.table.playable.count < 2 && !satOut.isEmpty {
                    throw GameError("Waiting for \(joinNames(satOut.map { name(state, $0) })) to sit back in — or end the game")
                }
                return startHand(&state)
            case .endGame:
                guard from == state.hostID else { throw GameError("Only the host can end the game") }
                return endGame(&state)
            case let .lastHand(on):
                guard from == state.hostID else { throw GameError("Only the host can call the last hand") }
                guard state.lastHandCalled != on else { return [] }
                state.lastHandCalled = on
                return [.announce(on ? "\(name(state, state.hostID)) called the last hand" : "The game goes on")]
            case let .verificationReport(handID, ok, culprits):
                try recordVerification(&state, handID: handID, ok: ok, culprits: culprits, from: from)
                return []
            case .sitIn:
                return try sitIn(&state, from)
            case let .configure(settings):
                return try configure(&state, settings, from: from)
            }
        case .tick:
            return handleTick(&state)
        case let .playerLeft(player):
            return playerLeft(&state, player)
        }
    }

    static func name(_ state: State, _ id: PlayerID) -> String { state.names[id] ?? "A player" }

    // MARK: Views

    public static func publicView(_ state: State) -> PublicView {
        let table = state.table
        let boardPending = state.boardPositions.count > state.board.count
        let bettingOpen = state.phase.isBetting && !boardPending
        let actorSeat = bettingOpen ? table.actor : nil
        let inHandPhase: Set<Phase> = [.shuffling, .dealing, .preflop, .flop, .turn, .river, .showdown, .handComplete]
        // Hands are face up at showdown, afterwards, and during an all-in run-out (once their cards decrypt).
        let showsHandInfo = state.phase == .handComplete || state.phase == .verifying || state.phase == .showdown
            || (state.runOut && state.phase.isBetting)
        let seats: [SeatView] = table.seats.enumerated().map { i, s in
            SeatView(playerID: s.id, chips: s.chips, betThisRound: s.bet, status: s.status,
                            isDealer: table.dealer == i,
                            isSmallBlind: table.smallBlindSeat == i && state.phase == .preflop,
                            isBigBlind: table.bigBlindSeat == i && state.phase == .preflop,
                            isActor: actorSeat == i,
                            hasCards: s.isContender && inHandPhase.contains(state.phase) && state.phase != .shuffling,
                            isGone: s.isGone, lastAction: s.lastAction,
                            revealedHand: showsHandInfo ? state.shown[s.id] : nil,
                            handName: showsHandInfo ? state.handNames[s.id] : nil,
                            won: showsHandInfo ? state.won[s.id] : nil,
                            eliminatedInHand: state.eliminatedInHand[s.id],
                            isSittingOut: s.isGone && !state.departed.contains(s.id),
                            rebuysLeft: state.settings.rebuys > 0
                                ? max(0, state.settings.rebuys - state.rebuysUsed[s.id, default: 0]) : nil)
        }
        let pots = table.pots()
        let timer: TimerView?
        switch (state.phase, state.timer) {
        case (.waiting, .autoDeal?):
            timer = state.handNumber == 0 ? TimerView(label: "First hand", seconds: firstDealDelay(state))
                : TimerView(label: "Next hand", seconds: autoDealDelay)
        case (.handComplete, .handComplete?): timer = TimerView(label: "Checking the deal", seconds: resultDelay(state))
        case (_, .actionClock?) where actorSeat != nil:
            timer = TimerView(label: "Time to act", seconds: actionClock(state))
        default: timer = nil
        }
        // Between hands the header shows the level the next hand will be played at.
        let upcoming = state.phase == .waiting || state.phase == .gameOver ? state.handNumber + 1 : max(1, state.handNumber)
        let (text, fraction) = progress(state)
        return PublicView(
            phase: state.phase, handNumber: state.handNumber, handID: state.deck?.handID, hostID: state.hostID,
            seats: seats, community: state.board, pot: table.potTotal,
            // Side pots only matter (and are only shown) once someone is really all-in; before that the split is
            // just folded players' dead money, which the payout code handles on its own.
            pots: pots.count > 1 && table.seats.contains(where: { $0.status == .allIn }) ? pots.map { PotView(amount: $0.amount, eligible: $0.eligible.map { table.seats[$0].id }) } : [],
            actor: actorSeat.map { table.seats[$0].id },
            legal: actorSeat.flatMap { table.legalActions(for: $0) },
            blinds: upcoming == state.handNumber ? table.blinds : state.settings.blinds(forHand: upcoming),
            handsUntilBlindsRise: state.settings.handsLeft(atHand: upcoming),
            progressText: text, progress: fraction, headline: state.headline, history: state.history,
            timer: timer,
            verificationDeck: (state.phase == .waiting || state.phase == .gameOver) && !state.auditReported
                ? state.finalDeck : nil,
            isOver: state.isOver,
            lastHandCalled: state.lastHandCalled && !state.isOver,
            settings: state.settings,
            ante: state.settings.ante(forHand: upcoming))
    }

    /// The table's turn clock in seconds (0: no clock).
    static func actionClock(_ state: State) -> TimeInterval { TimeInterval(state.settings.turnSeconds) }

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        let seat = state.table.index(of: player)
        let bettingOpen = state.phase.isBetting && state.boardPositions.count == state.board.count
        let legal = bettingOpen ? seat.flatMap { state.table.legalActions(for: $0) } : nil
        let work = protocolWork(state, for: player)
        return PrivateView(seat: seat, legal: legal, deck: work.deck, releaseKeys: work.release,
                           confirmHoleCards: work.confirm)
    }

    // MARK: Result

    public static func result(_ state: State) -> GameResult? {
        guard state.isOver else { return nil }
        let seats = state.table.seats
        // Players still at the table by chips, then the eliminated (latest out ranks higher), then players who
        // were sat out (by chips), then those who left.
        var groups: [[PlayerID]] = []
        func addByChips(_ list: [BettingSeat]) {
            let sorted = list.sorted { $0.chips > $1.chips }
            var i = 0
            while i < sorted.count {
                let tied = sorted[i...].prefix { $0.chips == sorted[i].chips }.map(\.id)
                groups.append(tied)
                i += tied.count
            }
        }
        addByChips(seats.filter { !$0.isGone && !state.departed.contains($0.id) && $0.chips > 0 })
        var placed = Set(groups.flatMap { $0 })
        for id in state.eliminationOrder.reversed() where !state.departed.contains(id) && !placed.contains(id) {
            groups.append([id])
            placed.insert(id)
        }
        addByChips(seats.filter { $0.isGone && !state.departed.contains($0.id) && $0.chips > 0 && !placed.contains($0.id) })
        placed = Set(groups.flatMap { $0 })
        let rest = state.order.filter { !placed.contains($0) }
        if !rest.isEmpty { groups.append(rest) }
        var standings: [PlayerStanding] = []
        var rank = 1
        for group in groups {
            for id in group {
                let seat = seats.first { $0.id == id }
                // The chip count is the score ("1,200 chips"); the detail only says how the player finished.
                let detail: String?
                if state.departed.contains(id) {
                    detail = "Left the table"
                } else if seat?.isGone == true && (seat?.chips ?? 0) > 0 {
                    detail = "Sat out"
                } else if let hand = state.eliminatedInHand[id], (seat?.chips ?? 0) == 0 {
                    detail = "Knocked out in hand \(hand)"
                } else {
                    detail = nil
                }
                standings.append(PlayerStanding(playerID: id, rank: rank, score: seat?.chips ?? 0, detail: detail))
            }
            rank += group.count
        }
        let headline: String
        if let first = groups.first, first.count == 1 {
            let chips = seats.first { $0.id == first[0] }?.chips ?? 0
            if state.endedByHost {
                headline = "\(name(state, first[0])) wins with \(chips) chips"
            } else if !state.departed.isEmpty && state.eliminationOrder.allSatisfy(state.departed.contains) {
                headline = "\(name(state, first[0])) wins — everyone else left"
            } else {
                headline = "\(name(state, first[0])) wins the tournament"
            }
        } else {
            headline = "It's a tie"
        }
        return GameResult(standings: standings, headline: headline, scoreUnit: ScoreUnit("chip", "chips"))
    }
}
