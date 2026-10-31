import Foundation
import GameCore

/// Hide-and-seek on a grid, made for a call. Each round one player is the **Planter**: they secretly bury a set
/// number of mines and one treasure. Everyone else is a **Sweeper**: in turn they point at a tile (the Planter sees
/// where they are looking, live) and dig it. A safe tile shows how many mines touch it and sparkles when the
/// treasure is next door. The finder takes the treasure, worth less with every dig; every mine hit pays the
/// Planter. Roles rotate so everyone plants.
///
/// Files: `Minefield.swift` (types, info, views, result), `Minefield+Rules.swift` (the reducer),
/// `MinefieldBoard.swift` (grid geometry and tile codes), `MinefieldSolver.swift` (what the revealed numbers
/// prove, shared by the bot and hint text), `MinefieldBot.swift`, `MinefieldPresentation.swift` (status and
/// VoiceOver text, tested on Linux) and the SwiftUI files.
public enum Minefield: GameDefinition {
    public enum Phase: String, Codable, Sendable, Hashable {
        /// The Planter is burying mines and the treasure.
        case planting
        /// Sweepers take turns digging.
        case sweeping
        /// The whole field is shown; the next round starts when everyone is ready or the timer runs out.
        case roundOver
        /// Every round has been played (or too few players are left).
        case finished
    }

    public enum Role: String, Codable, Sendable, Hashable {
        case planter, sweeper, spectator
    }

    /// Phase lengths in seconds. Generous: this is a game to talk over.
    public enum Timing {
        public static let planting: TimeInterval = 90
        public static let turn: TimeInterval = 60
        /// Long enough to laugh about the round; anyone can skip it with Next round.
        public static let roundOver: TimeInterval = 30
        /// A tick this close to the deadline counts as on time.
        static let tolerance: TimeInterval = 0.25
    }

    /// Points.
    public enum Scoring {
        /// The Planter's reward for each mine a sweeper digs up.
        public static let mineHit = 2
        /// The Planter's reward when no sweeper finds the treasure.
        public static let treasureKept = 5
        /// The treasure's value before anyone digs (the landing tile is free).
        public static let treasureStart = 12
        /// The treasure never drops below this.
        public static let treasureFloor = 3

        /// What the Planter earns when the treasure is finally found: everything it lost while it stayed hidden
        /// (one point per safe dig, up to 9). Good hiding and a good poker face pay.
        public static func planterHoldBonus(afterDigs digs: Int) -> Int {
            treasureStart - treasureValue(afterDigs: digs)
        }

        /// The treasure's value after `digs` safe digs this round.
        public static func treasureValue(afterDigs digs: Int) -> Int {
            max(treasureFloor, treasureStart - max(0, digs))
        }
    }

    /// One played-out tile on the table.
    public struct Hit: Codable, Sendable, Hashable {
        public var tile: Int
        public var player: PlayerID
    }

    /// One sweeper's pencil marks, packed for the wire (one ID per sweeper, not per flag).
    public struct MarkSet: Codable, Sendable, Hashable {
        public var player: PlayerID
        /// Sorted tile indices.
        public var tiles: [Int]
    }

    /// A sweeper's pencil mark ("I think there's a mine here"). Shared with the table, the Planter included.
    public struct Mark: Codable, Sendable, Hashable, Comparable {
        public var tile: Int
        public var player: PlayerID
        public static func < (a: Mark, b: Mark) -> Bool { a.tile == b.tile ? a.player < b.player : a.tile < b.tile }
    }

    /// Where a sweeper is pointing right now (shown live to everyone, so the Planter can keep a straight face).
    public struct Pointer: Codable, Sendable, Hashable, Comparable {
        public var player: PlayerID
        public var tile: Int
        public static func < (a: Pointer, b: Pointer) -> Bool { a.player < b.player }
    }

    /// What just happened, for the "last dig" line and animations. `seq` grows with every event.
    public struct Event: Codable, Sendable, Hashable {
        public enum Kind: String, Codable, Sendable, Hashable { case safe, mine, treasure, timeout, planted }
        public var kind: Kind
        public var player: PlayerID
        public var tile: Int?
        public var points: Int
        public var seq: Int
    }

    /// How a finished round went.
    public struct RoundSummary: Codable, Sendable, Hashable {
        public var round: Int
        public var planter: PlayerID
        public var finder: PlayerID?
        public var treasurePoints: Int
        public var planterPoints: Int
        public var hits: Int
        public var digs: Int
    }

    public struct State: Codable, Sendable {
        public var seats: [PlayerID]
        public var names: [PlayerID: String] = [:]
        public var departed: Set<PlayerID> = []
        public var board: Board
        public var rng: GameRNG
        /// One Planter per round, in order. Departed players' future rounds are dropped.
        public var planters: [PlayerID]
        public var round = 0
        public var phase: Phase = .planting
        public var scores: [PlayerID: Int] = [:]

        // The round in play.
        public var mines: Set<Int> = []
        public var treasure: Int?
        public var revealed: Set<Int> = []
        public var hits: [Hit] = []
        public var landing: Int?
        /// This round's sweepers in turn order (seats after the Planter).
        public var sweepers: [PlayerID] = []
        public var turn = 0
        public var lives: [PlayerID: Int] = [:]
        public var pointers: [PlayerID: Int] = [:]
        public var marks: [PlayerID: Set<Int>] = [:]
        /// Safe digs this round (not counting the landing tile).
        public var digs = 0
        public var finder: PlayerID?
        public var planterPoints = 0
        /// Turns in a row each sweeper let run out without pointing at anything.
        public var idleStreak: [PlayerID: Int] = [:]
        /// Turns in a row (any sweeper) that ran out without a dig.
        public var idleTurns = 0
        public var ready: Set<PlayerID> = []

        // Clock.
        public var timeRemaining: TimeInterval = Timing.planting
        public var phaseDuration: TimeInterval = Timing.planting
        /// Bumps whenever the timer restarts, so phones restart their countdown.
        public var clock = 0
        /// Bumps on every move that changes the field (the view's pending-move token).
        public var moves = 0

        public var lastEvent: Event?
        public var eventSeq = 0
        public var history: [RoundSummary] = []
    }

    public enum Action: Codable, Sendable, Hashable {
        // Planter, while planting.
        /// Bury or remove a mine.
        case toggleMine(Int)
        /// Hide the treasure here (moves it if already hidden).
        case hideTreasure(Int)
        /// Fill the rest of the plan at random (mines still to place and the treasure, if not hidden yet).
        case fillRandomly
        /// Clear the whole plan.
        case clearPlan
        /// Done planting: every mine and the treasure must be placed.
        case lockIn
        /// The whole plan in one go (computer players), then lock in.
        case submitPlan(mines: [Int], treasure: Int)

        // Sweepers, while sweeping.
        /// Point at a tile (or stop pointing with `nil`). Any sweeper may point at any time.
        case point(Int?)
        /// Dig a tile: only the sweeper whose turn it is.
        case dig(Int)
        /// Toggle a pencil mark on a hidden tile.
        case mark(Int)

        // Anyone, between rounds.
        case ready
    }

    public struct PublicView: Codable, Sendable, Equatable {
        public var phase: Phase
        /// 0-based.
        public var round: Int
        public var totalRounds: Int
        public var planter: PlayerID?
        public var columns: Int
        public var rows: Int
        public var mineCount: Int
        /// Seat order; `scores[i]` belongs to `seats[i]`.
        public var seats: [PlayerID]
        public var scores: [Int]
        /// This round's sweepers in turn order; `lives[i]` belongs to `sweepers[i]`.
        public var sweepers: [PlayerID]
        public var lives: [Int]
        public var currentSweeper: PlayerID?
        /// Row-major; hidden until dug (or until the round is over).
        public var tiles: [Tile]
        /// Mines dug up, with who dug them.
        public var hits: [Hit]
        public var pointers: [Pointer]
        /// Pencil marks per sweeper (at most `mineCount` each). Read them through `marks`.
        public var markSets: [MarkSet]
        /// Planting progress, shown to the sweepers ("6 of 10 mines buried").
        public var minesPlaced: Int
        public var treasureHidden: Bool
        public var treasureValue: Int
        public var digs: Int
        public var landing: Int?
        public var lastEvent: Event?
        public var moves: Int
        public var clock: Int
        public var phaseDuration: Double
        public var ready: [PlayerID]
        public var departed: [PlayerID]
        /// Rounds played so far (the latest is the one just finished during `roundOver`).
        public var history: [RoundSummary]

        public func score(of player: PlayerID) -> Int {
            seats.firstIndex(of: player).map { scores[$0] } ?? 0
        }

        public func livesLeft(_ player: PlayerID) -> Int? {
            sweepers.firstIndex(of: player).map { lives[$0] }
        }

        /// Every pencil mark on the table, sorted by tile.
        public var marks: [Mark] {
            markSets.flatMap { set in set.tiles.map { Mark(tile: $0, player: set.player) } }.sorted()
        }

        public func pointer(of player: PlayerID) -> Int? {
            pointers.first { $0.player == player }?.tile
        }
    }

    public struct PrivateView: Codable, Sendable, Equatable {
        public var role: Role
        /// The Planter's own mines (sorted), during planting and sweeping. Empty for everyone else.
        public var plannedMines: [Int]
        public var plannedTreasure: Int?
    }

    public static let info = GameInfo(
        id: "minefield",
        title: "Minefield",
        tagline: "Bury mines and treasure, then keep a straight face while your friends dig. Best on a call.",
        rules: """
        Each round one player is the Planter. They have 90 seconds to secretly bury the mines (the count is shown) and one treasure. Tap Surprise me to fill the rest at random, then Lock in. Everyone else is a Sweeper.

        The game digs one safe starting tile for free. Each sweeper has 2 lives (3 in a two-player game). Sweepers take turns: tap a tile to point at it (the Planter sees where you point, live, so watch their face and listen), then tap it again or press Dig. A safe tile shows how many mines touch it, including diagonals, and sparkles if the treasure is right next to it.

        The sweeper who digs up the treasure scores it. It is worth 12, minus one for every safe tile dug this round, never less than 3, and the Planter scores whatever it lost. Digging a mine costs a life and pays the Planter 2. When every sweeper is out of lives the round ends and the Planter scores 5 for keeping the treasure.

        Each turn lasts 60 seconds. If time runs out, the tile you are pointing at is dug; let it run out twice in a row without pointing and the game digs for you.

        Use pencil marks to flag tiles you suspect, and talk it over: bluffing is allowed. Everyone plants once (twice each with two players). Most points wins.
        """,
        symbol: "flag.2.crossed.fill",
        categories: [.party, .board],
        minPlayers: 2, maxPlayers: 6, minimumAge: 7, estimatedMinutes: 15)

    // MARK: - Setup

    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        var rng = GameRNG(seed: seed)
        let seats = players.map(\.id)
        let first = seats.isEmpty ? 0 : rng.int(in: 0...(seats.count - 1))
        var planters: [PlayerID] = []
        let laps = seats.count == 2 ? 2 : 1
        for _ in 0..<laps {
            for i in 0..<seats.count { planters.append(seats[(first + i) % seats.count]) }
        }
        var state = State(seats: seats, board: Board.forPlayers(seats.count), rng: rng, planters: planters)
        state.names = Dictionary(players.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        state.scores = Dictionary(seats.map { ($0, 0) }, uniquingKeysWith: { a, _ in a })
        if seats.count < 2 { state.phase = .finished }
        return state
    }

    public static func initialEffects(_ state: State) -> [GameEffect] {
        state.phase == .planting ? [.scheduleTick(after: state.timeRemaining)] : []
    }

    // MARK: - Views

    public static func publicView(_ state: State) -> PublicView {
        let showAll = state.phase == .roundOver || state.phase == .finished
        let planting = state.phase == .planting
        var tiles = [Tile](repeating: .hidden, count: state.board.count)
        if !planting {
            let hitTiles = Set(state.hits.map(\.tile))
            for i in 0..<state.board.count {
                if hitTiles.contains(i) {
                    tiles[i] = .mine(exposed: false)
                } else if i == state.treasure, state.finder != nil {
                    tiles[i] = .treasure(exposed: false)
                } else if state.revealed.contains(i) {
                    tiles[i] = Tile.safe(count: state.board.neighbours(of: i).filter { state.mines.contains($0) }.count,
                                         sparkle: state.treasure.map { state.board.neighbours(of: i).contains($0) } ?? false)
                } else if showAll, state.mines.contains(i) {
                    tiles[i] = .mine(exposed: true)
                } else if showAll, i == state.treasure {
                    tiles[i] = .treasure(exposed: true)
                }
            }
        }
        let sweeping = state.phase == .sweeping
        return PublicView(
            phase: state.phase,
            round: state.round,
            totalRounds: state.planters.count,
            planter: state.phase == .finished ? nil : currentPlanter(state),
            columns: state.board.columns, rows: state.board.rows, mineCount: state.board.mines,
            seats: state.seats,
            scores: state.seats.map { state.scores[$0] ?? 0 },
            sweepers: state.sweepers,
            lives: state.sweepers.map { state.lives[$0] ?? 0 },
            currentSweeper: sweeping ? currentSweeper(state) : nil,
            tiles: tiles,
            hits: state.hits,
            pointers: sweeping ? state.pointers.map { Pointer(player: $0.key, tile: $0.value) }.sorted() : [],
            markSets: sweeping ? state.marks.map { MarkSet(player: $0.key, tiles: $0.value.sorted()) }
                .sorted { $0.player < $1.player } : [],
            minesPlaced: planting ? state.mines.count : state.board.mines,
            treasureHidden: planting ? state.treasure != nil : true,
            treasureValue: Scoring.treasureValue(afterDigs: state.digs),
            digs: state.digs,
            landing: planting ? nil : state.landing,
            lastEvent: state.lastEvent,
            moves: state.moves,
            clock: state.clock,
            phaseDuration: state.phase == .finished ? 0 : state.phaseDuration,
            ready: state.ready.sorted(),
            departed: state.departed.sorted(),
            history: state.history)
    }

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        guard state.seats.contains(player), state.phase != .finished else {
            return PrivateView(role: .spectator, plannedMines: [], plannedTreasure: nil)
        }
        if currentPlanter(state) == player {
            let showsPlan = state.phase == .planting || state.phase == .sweeping
            return PrivateView(role: .planter, plannedMines: showsPlan ? state.mines.sorted() : [],
                               plannedTreasure: showsPlan ? state.treasure : nil)
        }
        let role: Role = state.departed.contains(player) ? .spectator : .sweeper
        return PrivateView(role: role, plannedMines: [], plannedTreasure: nil)
    }

    // MARK: - Result

    public static func result(_ state: State) -> GameResult? {
        guard state.phase == .finished else { return nil }
        let sorted = state.seats.sorted { a, b in
            let sa = state.scores[a] ?? 0, sb = state.scores[b] ?? 0
            return sa == sb ? (state.seats.firstIndex(of: a)! < state.seats.firstIndex(of: b)!) : sa > sb
        }
        var standings: [PlayerStanding] = []
        var rank = 0
        var last: Int?
        for (i, p) in sorted.enumerated() {
            let s = state.scores[p] ?? 0
            if s != last { rank = i + 1; last = s }
            standings.append(PlayerStanding(playerID: p, rank: rank, score: s,
                                            detail: state.departed.contains(p) ? "Left the game" : nil))
        }
        let top = standings.filter { $0.rank == 1 }
        let headline: String
        if top.count == 1, let w = top.first {
            headline = "\(name(w.playerID, in: state)) wins with \(w.score ?? 0) points!"
        } else {
            headline = "It's a tie!"
        }
        return GameResult(standings: standings, headline: headline)
    }

    // MARK: - Helpers

    static func name(_ id: PlayerID, in state: State) -> String { state.names[id] ?? id.rawValue }

    static func currentPlanter(_ state: State) -> PlayerID? {
        state.planters.indices.contains(state.round) ? state.planters[state.round] : nil
    }

    static func currentSweeper(_ state: State) -> PlayerID? {
        state.sweepers.indices.contains(state.turn) ? state.sweepers[state.turn] : nil
    }

    static func active(_ state: State) -> [PlayerID] {
        state.seats.filter { !state.departed.contains($0) }
    }

    /// Sweepers still digging this round: present and with lives left.
    static func liveSweepers(_ state: State) -> [PlayerID] {
        state.sweepers.filter { !state.departed.contains($0) && (state.lives[$0] ?? 0) > 0 }
    }
}
