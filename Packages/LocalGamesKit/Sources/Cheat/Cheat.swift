import Foundation
import GameCore
import Cards

/// Cheat (a.k.a. BS / I Doubt It): play cards face down claiming they are the current rank, and call
/// "Cheat!" when you think someone is bluffing. First to empty their hand — without being caught — wins.
///
/// Flow: `.playing` (the current player must play 1–4 cards) → `.challengeWindow` (6 s for anyone else to
/// call) → either the window closes with no call (time ran out, or everyone else said "I believe you") and the
/// play stands, or someone calls and we enter `.showdown` (the cards are revealed for 3 s and the pile goes to
/// the liar or the caller) → next player, next rank. A player wins when their last cards survive: at the end of
/// the window, or at the end of the showdown when the challenge proved them honest.
public enum Cheat: GameDefinition {

    // MARK: Tunables

    /// Most cards one play may contain.
    public static let maxCardsPerPlay = 4
    /// How long everyone else has to call Cheat after a play.
    public static let challengeSeconds = 6
    /// How long the revealed cards stay on screen after a call.
    public static let showdownSeconds = 3
    /// The rank the first player has to play.
    public static let startingRank: Rank = .ace

    // MARK: Shared types

    /// Where the round is. Sent to everyone as-is.
    public enum Phase: Codable, Sendable, Hashable {
        /// Waiting for `currentPlayer` to play 1–4 cards.
        case playing
        /// The last play is on the pile; anyone else may call Cheat for `seconds` seconds.
        case challengeWindow(seconds: Int)
        /// Someone called Cheat: the played cards are face up. The pile has already moved to `takesPile`.
        case showdown(revealed: [Card], liar: PlayerID?, caller: PlayerID, takesPile: PlayerID, pileSize: Int)
        /// The game is over.
        case finished
    }

    /// A player still at the table and how many cards they hold.
    public struct Seat: Codable, Sendable, Hashable, Identifiable {
        public var id: PlayerID
        public var cards: Int

        public init(id: PlayerID, cards: Int) {
            self.id = id
            self.cards = cards
        }
    }

    /// The most recent play, as everyone saw it: who, how many cards and what they claimed.
    public struct LastPlay: Codable, Sendable, Hashable {
        public var player: PlayerID
        public var count: Int
        /// The claimed rank.
        public var rank: Rank
        /// True once someone called Cheat on it.
        public var wasCalled: Bool
        /// Increments with every play of the game; handy for keying timers and animations.
        public var number: Int

        public init(player: PlayerID, count: Int, rank: Rank, wasCalled: Bool, number: Int) {
            self.player = player
            self.count = count
            self.rank = rank
            self.wasCalled = wasCalled
            self.number = number
        }
    }

    /// The details of a showdown, unpacked from `Phase.showdown` for convenience.
    public struct Showdown: Hashable, Sendable {
        public var revealed: [Card]
        public var liar: PlayerID?
        public var caller: PlayerID
        public var takesPile: PlayerID
        public var pileSize: Int
    }

    // MARK: State / Action / Views

    public struct State: Codable, Sendable, Hashable {
        /// Lobby seat order. Never changes; departed players stay in it (they just have no hand).
        public var seats: [PlayerID]
        /// Display names, so headlines and announcements never show raw IDs.
        public var names: [PlayerID: String]
        /// Hands of the players still in the game. A player who left has no entry.
        public var hands: [PlayerID: [Card]]
        /// Players who left, in the order they left.
        public var departed: [PlayerID] = []
        /// Every card on the table, face down (the last play's cards are at the end).
        public var pile: [Card] = []
        /// The rank that must be played (or claimed) right now.
        public var rank: Rank = Cheat.startingRank
        /// Whose turn it is; during a challenge window or showdown, whose play is being judged.
        public var turn: PlayerID?
        public var phase: Phase = .playing
        /// The cards of the play currently in its challenge window. Secret until someone calls.
        public var pendingPlay: [Card] = []
        public var lastPlay: LastPlay?
        /// One line describing what just happened, e.g. "Cleo caught Ben bluffing!".
        public var lastOutcome: String?
        public var winner: PlayerID?
        /// Game-over headline, set when the game finishes.
        public var headline: String?
        /// Number of plays so far.
        public var playCount = 0
        /// Players who said "I believe you" during the open window, in the order they did. When everyone who may
        /// call has passed, the window closes early.
        public var passed: [PlayerID] = []
        public var rng: GameRNG
    }

    public enum Action: Codable, Sendable, Hashable {
        /// Put 1–4 cards from your hand face down on the pile, claiming they are all the current rank.
        case play([Card])
        /// Challenge the last play while its window is open.
        case callCheat
        /// "I believe you": don't challenge the last play. Once everyone who may call has passed, the window
        /// closes at once instead of waiting out the timer. You may still change your mind and call until then.
        case pass
    }

    public struct PublicView: Codable, Sendable, Equatable {
        /// Players still in the game, in seat order, with their card counts.
        public var seats: [Seat]
        /// The rank being played (during a window or showdown: the rank that was claimed).
        public var currentRank: Rank
        /// Whose turn it is, or whose play is being judged; nil once the game is over.
        public var currentPlayer: PlayerID?
        public var phase: Phase
        /// Cards in the face-down pile.
        public var pileCount: Int
        public var lastPlay: LastPlay?
        public var lastOutcome: String?
        public var winner: PlayerID?
        /// During a challenge window: who has said "I believe you" so far (public, like saying it out loud).
        public var passed: [PlayerID]
    }

    public struct PrivateView: Codable, Sendable, Equatable {
        /// My cards, sorted by rank.
        public var hand: [Card]
        /// True while I may call Cheat on the last play.
        public var canCall: Bool
        /// True while I may say "I believe you" (I may call and haven't passed yet).
        public var canPass: Bool
        /// True when I must play now.
        public var isMyPlay: Bool
    }

    // MARK: Info

    public static let info = GameInfo(
        id: "cheat",
        title: "Cheat",
        tagline: "Bluff your cards away — or shout CHEAT!",
        rules: """
        Be the first to get rid of all your cards — by telling the truth, or by bluffing!

        The whole deck is dealt out. Players take turns in order, and the rank goes up by one every turn: \
        Aces, then Twos, Threes … Queens, Kings, then back to Aces. A random player starts with Aces.

        On your turn you must put 1 to 4 cards face down on the pile and claim they are all the current rank. \
        Don't have any? Then you'll have to bluff!

        After every play, everyone else has 6 seconds to tap Call Cheat, under their hand. The first person to tap \
        makes the challenge. Not suspicious? Tap "I believe you" — once everybody has, the game moves straight on.

        On a challenge the cards are flipped over. If even one of them isn't the rank that was claimed, the \
        bluffer picks up the whole pile. If they were all true, the person who called Cheat picks up the whole \
        pile instead.

        Play your last cards and survive — nobody calls, or the challenge shows you told the truth — and you win! \
        If you're caught bluffing on your last cards, you pick up the pile and the game goes on.

        When someone wins, everyone else is ranked by how few cards they have left.
        """,
        symbol: "eye.slash.fill",
        categories: [.cards, .party],
        minPlayers: 2, maxPlayers: 8, minimumAge: 7, estimatedMinutes: 15)

    // MARK: Setup

    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        var rng = GameRNG(seed: seed)
        var seats: [PlayerID] = []
        for p in players where !seats.contains(p.id) { seats.append(p.id) }
        let names = Dictionary(players.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })

        var hands: [PlayerID: [Card]] = [:]
        var turn: PlayerID?
        if !seats.isEmpty {
            // A random player starts with Aces and is dealt to first (so gets any extra card).
            let start = rng.int(in: 0...(seats.count - 1))
            var deck = Deck.shuffled52(using: &rng)
            for (k, cards) in deck.dealAll(hands: seats.count).enumerated() {
                hands[seats[(start + k) % seats.count]] = cards
            }
            turn = seats[start]
        }

        var state = State(seats: seats, names: names, hands: hands, turn: turn, rng: rng)
        // Defensive: the lobby never starts Cheat with fewer than two players, but never leave a stuck table.
        if seats.count == 1 {
            finish(&state, winner: seats[0], headline: "\(name(seats[0], in: state)) wins — nobody else is here")
        } else if seats.isEmpty {
            finish(&state, winner: nil, headline: "Nobody is playing")
        }
        return state
    }

    // MARK: Views

    public static func publicView(_ state: State) -> PublicView {
        PublicView(seats: activePlayers(state).map { Seat(id: $0, cards: state.hands[$0]?.count ?? 0) },
                   currentRank: state.rank,
                   currentPlayer: state.phase == .finished ? nil : state.turn,
                   phase: state.phase,
                   pileCount: state.pile.count,
                   lastPlay: state.lastPlay,
                   lastOutcome: state.lastOutcome,
                   winner: state.winner,
                   passed: state.passed)
    }

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        let hand = state.hands[player] ?? []
        let canCall = mayCall(player, in: state)
        return PrivateView(hand: hand.sortedByRank,
                           canCall: canCall,
                           canPass: canCall && !state.passed.contains(player),
                           isMyPlay: state.phase == .playing && state.turn == player && state.hands[player] != nil)
    }

    // MARK: Result

    public static func result(_ state: State) -> GameResult? {
        guard state.phase == .finished else { return nil }
        var standings: [PlayerStanding] = []
        if let w = state.winner {
            let left = state.hands[w]?.count ?? 0
            standings.append(PlayerStanding(playerID: w, rank: 1,
                                            detail: left == 0 ? "Out of cards!" : cardsLeftText(left)))
        }
        // Everyone else still at the table: fewer cards is better; ties share a rank.
        let others = activePlayers(state).filter { $0 != state.winner }
        let seatIndex = Dictionary(state.seats.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let sorted = others.sorted { a, b in
            let ca = state.hands[a]?.count ?? 0, cb = state.hands[b]?.count ?? 0
            return ca != cb ? ca < cb : (seatIndex[a] ?? 0) < (seatIndex[b] ?? 0)
        }
        let base = standings.count
        var rank = base
        var lastCount: Int?
        for (i, p) in sorted.enumerated() {
            let count = state.hands[p]?.count ?? 0
            if count != lastCount {
                rank = base + i + 1
                lastCount = count
            }
            standings.append(PlayerStanding(playerID: p, rank: rank, detail: cardsLeftText(count)))
        }
        // Players who left share the last place.
        let departedRank = standings.count + 1
        for p in state.departed where !standings.contains(where: { $0.playerID == p }) {
            standings.append(PlayerStanding(playerID: p, rank: departedRank, detail: "Left the game"))
        }
        let headline = state.headline ?? state.winner.map { "\(name($0, in: state)) wins!" } ?? "Game over"
        return GameResult(standings: standings, headline: headline)
    }

    // MARK: Helpers

    /// Players still in the game, in seat order.
    static func activePlayers(_ state: State) -> [PlayerID] {
        state.seats.filter { state.hands[$0] != nil }
    }

    /// The display name for a player (never the raw ID).
    static func name(_ id: PlayerID, in state: State) -> String {
        state.names[id] ?? "A player"
    }

    /// The next player still in the game after `player`'s seat (wrapping). Works for departed players too.
    static func nextPlayer(after player: PlayerID, in state: State) -> PlayerID? {
        let active = activePlayers(state)
        guard !active.isEmpty else { return nil }
        guard let start = state.seats.firstIndex(of: player) else { return active.first }
        let n = state.seats.count
        for step in 1...n {
            let candidate = state.seats[(start + step) % n]
            if state.hands[candidate] != nil { return candidate }
        }
        return active.first
    }

    /// True while `player` may call Cheat on the pending play.
    static func mayCall(_ player: PlayerID, in state: State) -> Bool {
        guard case .challengeWindow = state.phase, let last = state.lastPlay else { return false }
        return state.hands[player] != nil && last.player != player
    }

    /// True when everyone still seated who may call the open window's play has said "I believe you".
    static func everyonePassed(_ state: State) -> Bool {
        guard case .challengeWindow = state.phase, let last = state.lastPlay else { return false }
        let callers = activePlayers(state).filter { $0 != last.player }
        return !callers.isEmpty && callers.allSatisfy { state.passed.contains($0) }
    }

    static func cardsLeftText(_ n: Int) -> String {
        n == 1 ? "1 card left" : "\(n) cards left"
    }

    static func finish(_ state: inout State, winner: PlayerID?, headline: String) {
        state.winner = winner
        state.headline = headline
        state.phase = .finished
        state.pendingPlay = []
        state.passed = []
    }
}

public extension Cheat.Phase {
    /// Seconds of the open challenge window, or nil when no window is open.
    var challengeSeconds: Int? {
        if case let .challengeWindow(seconds) = self { return seconds }
        return nil
    }

    /// The showdown details, or nil outside a showdown.
    var showdown: Cheat.Showdown? {
        if case let .showdown(revealed, liar, caller, takesPile, pileSize) = self {
            return Cheat.Showdown(revealed: revealed, liar: liar, caller: caller, takesPile: takesPile, pileSize: pileSize)
        }
        return nil
    }

    /// True once the game is over.
    var isFinished: Bool { self == .finished }
}
