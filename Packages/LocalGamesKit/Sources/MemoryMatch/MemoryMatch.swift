import Foundation
import GameCore

/// Memory Match: a shared grid of face-down cards. On your turn flip two; a matching pair is yours and you go
/// again, a mismatch stays visible for a moment, flips back and the turn passes. Most pairs wins.
/// Solo: clear the board in as few moves as you can.
///
/// The host keeps the full layout in `State`; `PublicView` only ever carries the symbol of cards that are face up
/// or already matched, so a client can never peek at face-down cards.
public enum MemoryMatch: GameDefinition {

    // MARK: - Model

    /// One card on the table (host only).
    public struct Tile: Codable, Sendable, Hashable {
        /// The picture; the other card of the pair has the same one.
        public var symbol: String
        /// Who found this pair, once found.
        public var matchedBy: PlayerID?
    }

    /// "What just happened", shown under the turn banner.
    public struct Event: Codable, Sendable, Hashable {
        public enum Kind: String, Codable, Sendable, Hashable {
            /// `player` found a pair of `symbol`.
            case match
            /// `player` flipped two different cards.
            case miss
            /// `player` left the game.
            case left
        }
        public var kind: Kind
        public var player: PlayerID
        public var symbol: String?
        /// Increases with every event, so two identical events in a row still differ.
        public var serial: Int
    }

    public struct State: Codable, Sendable, Hashable {
        public var columns: Int
        public var rows: Int
        /// Row-major cards, `columns * rows` of them.
        public var tiles: [Tile]
        /// Indices of cards turned up this turn and not yet matched (0, 1 or 2 of them).
        public var faceUp: [Int]
        /// True while a mismatched pair is showing; the next `.tick` flips them back and passes the turn.
        public var pendingFlipBack: Bool
        /// Players in seat order (lobby order). Departed players keep their seat so their pairs still count.
        public var seats: [PlayerID]
        public var departed: Set<PlayerID>
        /// Index into `seats` of the player whose turn it is.
        public var turn: Int
        /// Pairs found per player.
        public var scores: [PlayerID: Int]
        /// Completed turns (two flips each), across all players.
        public var moves: Int
        public var themeName: String
        public var themeSymbol: String
        /// Display names, so headlines never show raw IDs.
        public var names: [PlayerID: String]
        public var rng: GameRNG
        public var lastEvent: Event?
        public var eventSerial: Int
        /// Set by the tick after the celebration that follows the last pair; the result appears then.
        public var finished: Bool
    }

    public enum Action: Codable, Sendable, Hashable {
        /// Turn over the card at this row-major index.
        case flip(Int)
    }

    /// One card as everyone sees it. `symbol` is non-nil only when the card is face up or matched.
    public struct Cell: Codable, Sendable, Hashable {
        /// Turned up this turn (and not yet matched).
        public var faceUp: Bool
        /// Who found this pair, if it has been found.
        public var matchedBy: PlayerID?
        /// The picture — only for face-up or matched cards.
        public var symbol: String?

        /// True when the picture is showing (face up or matched).
        public var showsFace: Bool { faceUp || matchedBy != nil }
    }

    /// A player's pair count, in seat order.
    public struct Score: Codable, Sendable, Hashable {
        public var player: PlayerID
        public var pairs: Int
        public var hasLeft: Bool
    }

    public struct PublicView: Codable, Sendable, Equatable {
        public var columns: Int
        /// Row-major cells.
        public var cells: [Cell]
        /// Whose turn it is; `nil` once every pair has been found (or nobody is left).
        public var currentPlayer: PlayerID?
        /// Every seated player's pairs, in seat order (departed players included).
        public var scores: [Score]
        /// A mismatch is showing; every flip is rejected until it flips back (solo: see `canSkipFlipBack`).
        public var pendingFlipBack: Bool
        /// Completed turns (two flips each).
        public var moves: Int
        public var themeName: String
        public var themeSymbol: String
        public var lastEvent: Event?
        /// Every pair has been found (the celebration before the results).
        public var isComplete: Bool

        /// Rows in the grid.
        public var rows: Int { columns > 0 ? (cells.count + columns - 1) / columns : 0 }
        /// Pairs not found yet.
        public var pairsLeft: Int { cells.filter { $0.matchedBy == nil }.count / 2 }
        /// Cards turned up this turn.
        public var faceUpCount: Int { cells.filter(\.faceUp).count }
        /// A mismatch is showing with only one player left at the table: their next flip turns it back over at
        /// once instead of waiting out `flipBackDelay` (nobody else needs the time to memorise it).
        public var canSkipFlipBack: Bool { pendingFlipBack && scores.filter { !$0.hasLeft }.count == 1 }
        /// Pairs found by `player`.
        public func pairs(of player: PlayerID) -> Int { scores.first { $0.player == player }?.pairs ?? 0 }
        /// Who plays after the current player (players who left are skipped; solo: the current player again),
        /// or `nil` when nobody has the turn. Derived from `scores`, which is in seat order.
        public var nextPlayer: PlayerID? {
            guard let current = currentPlayer, let i = scores.firstIndex(where: { $0.player == current }) else { return nil }
            for step in 1...scores.count {
                let s = scores[(i + step) % scores.count]
                if !s.hasLeft { return s.player }
            }
            return nil
        }
    }

    /// Nothing is secret per player: everyone sees the same table.
    public struct PrivateView: Codable, Sendable, Equatable {
        public init() {}
    }

    // MARK: - Info

    /// How long a mismatched pair stays visible before it flips back.
    public static let flipBackDelay: TimeInterval = 1.2
    /// How long the finished board (and confetti) shows before the results screen.
    public static let celebrationDelay: TimeInterval = 2.0

    public static let info = GameInfo(
        id: "memory-match",
        title: "Memory Match",
        tagline: "Flip two cards, find the pairs, remember where they hide!",
        rules: """
        All the cards start face down. Every picture is on exactly two cards. Your job: find the pairs!

        On your turn, tap a card to flip it over, then tap a second card.

        If the two pictures match, the pair is yours — it stays face up in your colour — and you go again!

        If they don't match, look closely: both cards stay up for a moment, then flip back over and it's the next player's turn. (Playing solo, you can tap your next card straight away.) Watch every flip, even on other players' turns — remembering where things are is the whole trick.

        When every pair has been found, the player with the most pairs wins. Players with the same number of pairs share the win.

        Playing solo? Clear the board in as few moves as you can. One move is two flips.

        The grid grows with the group: 16 cards for 1–2 players, 20 cards for 3–4 players and 30 cards for 5–6 players. Each game picks a picture theme — nature, weather, sports, things that go, party time, shapes or things at home.

        If someone leaves, their turns are skipped and the pairs they found still count.
        """,
        quickStart: [
            QuickStep(symbol: "square.grid.3x3.fill", text: "Find the pairs of matching pictures"),
            QuickStep(symbol: "hand.tap.fill", text: "Tap two cards to flip them over"),
            QuickStep(symbol: "trophy.fill", text: "Most pairs at the end wins"),
        ],
        symbol: "square.grid.3x3.fill",
        categories: [.kids, .solo, .party],
        minPlayers: 1, maxPlayers: 6, minimumAge: 4, estimatedMinutes: 8)

    // MARK: - Setup

    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        var rng = GameRNG(seed: seed)
        let size = gridSize(forPlayerCount: players.count)
        let pairs = size.columns * size.rows / 2
        let theme = themes[rng.int(in: 0...(themes.count - 1))]
        let faces = Array(rng.shuffled(theme.faces).prefix(pairs))
        let tiles = rng.shuffled(faces + faces).map { Tile(symbol: $0, matchedBy: nil) }
        var seats: [PlayerID] = []
        for p in players where !seats.contains(p.id) { seats.append(p.id) }
        let first = seats.isEmpty ? 0 : rng.int(in: 0...(seats.count - 1))
        return State(columns: size.columns, rows: size.rows, tiles: tiles, faceUp: [], pendingFlipBack: false,
                     seats: seats, departed: [], turn: first,
                     scores: Dictionary(uniqueKeysWithValues: seats.map { ($0, 0) }),
                     moves: 0, themeName: theme.name, themeSymbol: theme.icon,
                     names: Dictionary(players.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }),
                     rng: rng, lastEvent: nil, eventSerial: 0, finished: false)
    }

    // MARK: - Reducer

    public static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(.flip(index), from: player):
            try validateFlip(state, index: index, by: player)
            return applyFlip(&state, index: index, by: player)
        case .tick:
            return applyTick(&state)
        case let .playerLeft(player):
            return applyLeave(&state, player)
        }
    }

    /// Throws the friendly reason a flip is illegal; changes nothing.
    static func validateFlip(_ state: State, index: Int, by player: PlayerID) throws {
        guard !isComplete(state), !everyoneLeft(state) else { throw GameError.gameOver }
        guard state.seats.contains(player) else { throw GameError.unknownPlayer }
        guard !state.departed.contains(player) else { throw GameError("You've left this game") }
        guard !state.pendingFlipBack || canSkipFlipBack(state) else { throw GameError("Wait for the cards to flip back") }
        guard currentPlayer(state) == player else { throw GameError.notYourTurn }
        guard state.tiles.indices.contains(index) else { throw GameError("There's no card there") }
        guard state.tiles[index].matchedBy == nil else { throw GameError("That pair has already been found") }
        // A skipped mismatch turns back over first, so either of its cards may be picked again.
        guard state.pendingFlipBack || !state.faceUp.contains(index) else {
            throw GameError("That card is already face up — pick another one")
        }
    }

    private static func applyFlip(_ state: inout State, index: Int, by player: PlayerID) -> [GameEffect] {
        if state.pendingFlipBack {
            // Solo player skipping the wait (validated above): flip the mismatch back now, then this card. The
            // scheduled flip-back tick may later end a *new* mismatch early; that's fine, the player could skip
            // it just the same.
            state.faceUp = []
            state.pendingFlipBack = false
            if let next = nextActiveSeat(after: state.turn, in: state) { state.turn = next }
        }
        guard let first = state.faceUp.first else {
            state.faceUp = [index]
            return []
        }
        state.moves += 1
        let symbol = state.tiles[index].symbol
        if state.tiles[first].symbol == symbol {
            state.tiles[first].matchedBy = player
            state.tiles[index].matchedBy = player
            state.faceUp = []
            state.scores[player, default: 0] += 1
            record(&state, .match, player, symbol: symbol)
            // No haptic from here: it would say "a pair" before the card has turned over. Each phone plays its own
            // when the card lands (`MemoryOutcomeHold`).
            return isComplete(state) ? [.scheduleTick(after: celebrationDelay)] : []
        }
        state.faceUp = [first, index]
        state.pendingFlipBack = true
        record(&state, .miss, player, symbol: nil)
        return [.scheduleTick(after: flipBackDelay)]
    }

    private static func applyTick(_ state: inout State) -> [GameEffect] {
        // Once the result is out (everyone left, or the celebration already ended) nothing moves any more.
        guard !state.finished, !everyoneLeft(state) else { return [] }
        if state.pendingFlipBack {
            state.faceUp = []
            state.pendingFlipBack = false
            if let next = nextActiveSeat(after: state.turn, in: state) { state.turn = next }
            return []
        }
        if isComplete(state) && !state.finished {
            state.finished = true
        }
        // Any other tick is stale (e.g. a flip-back that already happened because its player left).
        return []
    }

    private static func applyLeave(_ state: inout State, _ player: PlayerID) -> [GameEffect] {
        guard state.seats.contains(player), !state.departed.contains(player), result(state) == nil else { return [] }
        let wasCurrent = currentPlayer(state) == player
        state.departed.insert(player)
        record(&state, .left, player, symbol: nil)
        if wasCurrent {
            // Their face-up cards (a single flip or a pending mismatch) turn back over at once and play moves on.
            // A flip-back tick that is still scheduled arrives later as a harmless stale tick. This also runs when
            // they were the last one here, so the final board never shows a half-finished turn.
            state.faceUp = []
            state.pendingFlipBack = false
            if let next = nextActiveSeat(after: state.turn, in: state) { state.turn = next }
        }
        // The session layer already toasts "<name> left"; the event line says their pairs still count.
        return []
    }

    private static func record(_ state: inout State, _ kind: Event.Kind, _ player: PlayerID, symbol: String?) {
        state.eventSerial += 1
        state.lastEvent = Event(kind: kind, player: player, symbol: symbol, serial: state.eventSerial)
    }

    // MARK: - Queries

    /// Every pair has been found.
    static func isComplete(_ state: State) -> Bool {
        !state.tiles.isEmpty && state.tiles.allSatisfy { $0.matchedBy != nil }
    }

    /// A mismatch is showing and only one player is still here, who may flip on without waiting.
    static func canSkipFlipBack(_ state: State) -> Bool {
        state.pendingFlipBack && state.seats.filter { !state.departed.contains($0) }.count == 1
    }

    /// Nobody is left at the table.
    static func everyoneLeft(_ state: State) -> Bool {
        state.seats.allSatisfy { state.departed.contains($0) }
    }

    /// Whose turn it is, or `nil` when the game is complete or nobody is left.
    static func currentPlayer(_ state: State) -> PlayerID? {
        guard !isComplete(state), state.seats.indices.contains(state.turn) else { return nil }
        let p = state.seats[state.turn]
        return state.departed.contains(p) ? nil : p
    }

    /// The next seat after `seat` (wrapping, possibly `seat` itself) whose player is still here.
    static func nextActiveSeat(after seat: Int, in state: State) -> Int? {
        let n = state.seats.count
        guard n > 0 else { return nil }
        for step in 1...n {
            let i = ((seat + step) % n + n) % n
            if !state.departed.contains(state.seats[i]) { return i }
        }
        return nil
    }

    static func name(_ player: PlayerID, in state: State) -> String {
        state.names[player] ?? "A player"
    }

    // MARK: - Views

    public static func publicView(_ state: State) -> PublicView {
        let cells = state.tiles.enumerated().map { index, tile -> Cell in
            let up = state.faceUp.contains(index) && tile.matchedBy == nil
            let visible = up || tile.matchedBy != nil
            return Cell(faceUp: up, matchedBy: tile.matchedBy, symbol: visible ? tile.symbol : nil)
        }
        let scores = state.seats.map {
            Score(player: $0, pairs: state.scores[$0] ?? 0, hasLeft: state.departed.contains($0))
        }
        return PublicView(columns: state.columns, cells: cells, currentPlayer: currentPlayer(state), scores: scores,
                          pendingFlipBack: state.pendingFlipBack, moves: state.moves,
                          themeName: state.themeName, themeSymbol: state.themeSymbol,
                          lastEvent: state.lastEvent, isComplete: isComplete(state))
    }

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView { PrivateView() }
}
