import Foundation
import GameCore
import RealtimeKit

/// Maze Chase: a single-player, Pac-Man-style arcade game. Eat every dot in the maze while four ghosts hunt you;
/// a power pellet turns the tables for a few seconds.
///
/// Real time: the host ticks at 30 Hz and the reducer simulates in fixed 60 Hz steps (`FixedStep`), so the same
/// seed and inputs always replay identically. Positions are continuous, in grid units, with integers at square
/// centres; everything moves along square centres and turns only at squares (see `MazeChase+Simulation.swift`).
public enum MazeChase: GameDefinition {
    // MARK: Types

    public enum Phase: String, Codable, Sendable, Hashable {
        /// "READY!" — nothing moves yet; a swipe queues your first turn.
        case ready
        case playing
        /// You were caught: the death animation plays, then the round restarts (or the game ends).
        case dying
        /// Every dot is gone: the maze flashes, then the next level starts.
        case levelClear
        /// "GAME OVER" banner; the result arrives when it times out.
        case gameOver
    }

    /// The four ghosts, in their classic order. Each hunts differently (see `MazeChase.target(for:in:)`).
    public enum GhostKind: Int, Codable, Sendable, Hashable, CaseIterable {
        case red = 0, pink, blue, orange

        public var name: String {
            switch self {
            case .red: return "Red"
            case .pink: return "Pink"
            case .blue: return "Blue"
            case .orange: return "Orange"
            }
        }
    }

    /// Where a ghost is in its life cycle.
    public enum GhostMode: String, Codable, Sendable, Hashable {
        /// Waiting in the ghost house.
        case home
        /// Walking out through the door.
        case leaving
        /// In the maze, scattering or chasing (or running away while frightened).
        case roaming
        /// Eaten: just eyes, racing back to the house.
        case eaten
        /// Eyes going back through the door; the ghost respawns at the bottom.
        case entering
    }

    public struct Pac: Codable, Sendable, Hashable {
        public var x: Double
        public var y: Double
        /// Current travel direction; `nil` while stopped against a wall.
        public var dir: Direction?
        /// Which way the mouth points (the last travel direction).
        public var facing: Direction
        /// A turn the player asked for that happens at the next square where it is possible.
        public var queued: Direction?
        /// Squares the player may still travel before a swiped `queued` turn is dropped; `nil` = it waits for good
        /// (the arrow pad, whose key stays down while the player waits for the opening).
        public var queuedReach: Double? = nil
        /// Chomp animation phase in `[0, 1)`; advances with distance travelled.
        public var mouth: Double
    }

    public struct Ghost: Codable, Sendable, Hashable {
        public var kind: GhostKind
        public var x: Double
        public var y: Double
        public var dir: Direction
        public var mode: GhostMode
        /// Blue and edible (only while a power pellet is active).
        public var frightened: Bool
    }

    /// Points shown where a ghost was eaten.
    public struct Popup: Codable, Sendable, Hashable {
        public var x: Double
        public var y: Double
        public var points: Int

        public init(x: Double, y: Double, points: Int) {
            self.x = x
            self.y = y
            self.points = points
        }

        public init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            x = try c.decode(Double.self)
            y = try c.decode(Double.self)
            points = try c.decode(Int.self)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.unkeyedContainer()
            try c.encode(x)
            try c.encode(y)
            try c.encode(points)
        }
    }

    public struct State: Codable, Sendable, Equatable {
        /// The one player steering.
        public var player: PlayerID
        /// Display names, so headlines never show raw IDs.
        public var names: [PlayerID: String]
        public var rng: GameRNG
        /// Fixed 60 Hz simulation clock; its `tick` is the snapshot number in `PublicView`.
        public var clock: FixedStep
        public var phase: Phase
        /// Seconds left in a timed phase (ready, dying, levelClear, gameOver).
        public var phaseTime: Double
        public var level: Int
        public var score: Int
        /// Lives left, including the one being played.
        public var lives: Int
        public var bonusLifeAwarded: Bool
        public var pac: Pac
        public var ghosts: [Ghost]
        /// One flag per `Maze.pellets` entry: true = still there.
        public var pellets: [Bool]
        /// One flag per `Maze.powerPellets` entry.
        public var powers: [Bool]
        /// Seconds of power-pellet fright left (0 = none).
        public var frightTime: Double
        /// Ghosts eaten during the current fright (sets the 200/400/800/1600 value).
        public var ghostsEaten: Int
        /// Index into `Tuning.modeSchedule(level:)`: even = scatter, odd = chase, past the end = chase forever.
        public var modeIndex: Int
        public var modeTime: Double
        /// Seconds since the round (life) started; releases ghosts from the house.
        public var roundTime: Double
        public var popup: Popup?
        public var popupTime: Double
        public var paused: Bool
        /// The result is ready.
        public var finished: Bool
        /// The player left before the game was over.
        public var quit: Bool

        public var name: String { names[player] ?? "You" }
    }

    public enum Action: Codable, Sendable, Hashable {
        /// Steer: turn now if possible, otherwise at the next square where that way is open.
        /// `at` is the square the chomper was *drawn* on when the player steered (the screen trails the host), so a
        /// turn meant for that corner is still taken there. `swipe` marks a one-off flick: if it has to wait, it
        /// only waits `Tuning.swipeQueueReach` squares instead of firing at some unrelated corner later on.
        /// Both are optional so older senders (and tests) can keep sending `.turn(dir)`.
        case turn(Direction, at: Cell? = nil, swipe: Bool? = nil)
        case pause
        case resume
    }

    /// Everything the screen needs, re-sent 30 times a second, so keys and numbers are kept short
    /// (well under 600 bytes of JSON). Positions are in grid units rounded to 0.01.
    public struct PublicView: Codable, Sendable, Equatable {
        /// Simulation step (60 per second); keeps increasing for the whole game.
        public var tick: Int
        public var phase: Phase
        /// Seconds left in a timed phase (0 while playing).
        public var phaseTime: Double
        public var pac: PacView
        public var ghosts: [GhostView]
        /// Remaining small pellets as hex bits (see `PelletBits`).
        public var pellets: String
        /// Indices of the power pellets still in the maze.
        public var powers: [Int]
        public var score: Int
        public var lives: Int
        public var level: Int
        /// Seconds of ghost fright left.
        public var fright: Double
        public var paused: Bool
        public var popup: Popup?

        enum CodingKeys: String, CodingKey {
            case tick = "t", phase = "ph", phaseTime = "pt", pac = "p", ghosts = "g", pellets = "d", powers = "o"
            case score = "s", lives = "l", level = "lv", fright = "f", paused = "z", popup = "pp"
        }
    }

    /// Nothing is secret in a solo arcade game.
    public struct PrivateView: Codable, Sendable, Equatable {
        public init() {}
    }

    // MARK: Info

    public static let info = GameInfo(
        id: "maze-chase",
        title: "Maze Chase",
        tagline: "Gobble every dot — and dodge the ghosts!",
        rules: """
        Steer your chomper through the maze and eat every dot. Swipe anywhere on the screen, or use the arrow pad \
        (slide your thumb around it like a joystick), to pick a direction. Swipe just before a corner and you'll \
        turn there; hold an arrow down and you'll turn at the next opening that way.

        Small dots are worth 10 points. The four big flashing dots are power pellets (50 points): for a few seconds \
        the ghosts turn blue, slow down and run away. Catch them for 200, 400, 800 and then 1,600 points! When they \
        start flashing white they're about to turn back — get away! Eaten ghosts fly home as eyes and come back out.

        Every ghost hunts its own way: Red chases you straight on, Pink tries to cut you off, Blue is unpredictable, \
        and Orange chases you from afar but gets shy up close. Now and then they all scatter to their corners.

        The tunnel on the sides wraps around to the other side — and ghosts slow down inside it.

        You have 3 lives, plus a bonus life at 10,000 points. Clear every dot to reach the next level, where the \
        ghosts are faster and stay scared for less time. The game ends when you run out of lives — then try to beat \
        your best score! Tap pause any time you need a break.
        """,
        symbol: "gamecontroller.fill",
        categories: [.solo, .realtime],
        minPlayers: 1, maxPlayers: 1, minimumAge: 5, estimatedMinutes: 5,
        tickRate: 30, sendsViewsUnreliably: true)

    // MARK: Setup

    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        let maze = Maze.classic
        var names: [PlayerID: String] = [:]
        for p in players where names[p.id] == nil { names[p.id] = p.name }
        var state = State(
            player: players.first?.id ?? PlayerID("solo"),
            names: names,
            rng: GameRNG(seed: seed),
            clock: FixedStep(rate: Tuning.simulationRate, maxSteps: 8),
            phase: .ready,
            phaseTime: Tuning.firstReadyTime,
            level: 1,
            score: 0,
            lives: Tuning.startingLives,
            bonusLifeAwarded: false,
            pac: startingPac(maze),
            ghosts: startingGhosts(maze),
            pellets: Array(repeating: true, count: maze.pellets.count),
            powers: Array(repeating: true, count: maze.powerPellets.count),
            frightTime: 0, ghostsEaten: 0, modeIndex: 0, modeTime: 0, roundTime: 0,
            popup: nil, popupTime: 0, paused: false, finished: false, quit: false)
        resetRound(&state)
        return state
    }

    // MARK: Reducer

    public static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(action, from: player):
            // Validate first…
            guard player == state.player else {
                if state.names[player] != nil { throw GameError("Only \(state.name) is playing this game") }
                throw GameError.unknownPlayer
            }
            guard !state.finished, state.phase != .gameOver else { throw GameError.gameOver }
            switch action {
            case let .turn(dir, cell, swipe):
                guard !state.paused else { throw GameError("The game is paused — tap Resume to keep playing") }
                // A swipe during the death or level-clear animation is accepted (no error toast) but changes
                // nothing: the round is about to reset anyway.
                guard state.phase == .ready || state.phase == .playing else { return [] }
                // …mutate second.
                steer(&state.pac, dir, at: cell, expires: swipe ?? false)
                return []
            case .pause:
                guard !state.paused else { throw GameError("The game is already paused") }
                state.paused = true
                return []
            case .resume:
                guard state.paused else { throw GameError("The game isn't paused") }
                state.paused = false
                return []
            }

        case let .tick(elapsed):
            guard !state.finished, !state.paused else { return [] }
            return advance(&state, by: elapsed)

        case let .playerLeft(player):
            // The only player leaving ends the game straight away with the score so far.
            guard player == state.player, !state.finished else { return [] }
            state.quit = true
            state.finished = true
            state.paused = false
            return []
        }
    }

    /// Applies a steering request: reversing is instant (as in the arcade). Any other turn happens on a square
    /// centre: right away when the player is on (or has only just passed, see `takeLateTurn`) the centre of a
    /// square where that way is open, otherwise it is queued until the next square where it is open. A queued turn
    /// that `expires` (a swipe) is dropped after `Tuning.swipeQueueReach` squares.
    static func steer(_ pac: inout Pac, _ dir: Direction, at drawn: Cell? = nil, expires: Bool = false) {
        if let current = pac.dir, dir == current.opposite {
            pac.dir = dir
            pac.facing = dir
            pac.queued = nil
            pac.queuedReach = nil
        } else if pac.dir == dir {
            pac.queued = nil
            pac.queuedReach = nil
        } else if let current = pac.dir, takeLateTurn(&pac, moving: current, to: dir, at: drawn) {
            return
        } else {
            pac.queued = dir
            pac.queuedReach = expires ? Tuning.swipeQueueReach : nil
        }
    }

    /// Forgives a turn asked for a moment too late. What the player sees trails the host (snapshot age, the render
    /// delay, touch latency and the swipe's travel add up to most of a square at full speed), so a swipe that looks
    /// right on screen can arrive after the chomper passed the opening; without this it would be queued for the
    /// *next* opening. Tried in order:
    /// - `drawn`, the square the player saw the chomper on: if `dir` is open there and the chomper is less than
    ///   `Tuning.reportedTurnGrace` squares past its centre, straight along its current way;
    /// - its own square, if it is at most `Tuning.turnGrace` squares past the centre.
    /// It then steps back onto that centre and turns. It only goes back along the straight stretch it just
    /// travelled (whose dots are already eaten), so no dot is skipped or eaten twice. Maze Chase is solo, so
    /// trusting the reported square gives nobody an unfair edge.
    static func takeLateTurn(_ pac: inout Pac, moving current: Direction, to dir: Direction,
                             at drawn: Cell? = nil) -> Bool {
        let maze = Maze.classic
        var candidates: [(cell: Cell, grace: Double)] = []
        if let drawn, maze.isCorridor(drawn) { candidates.append((drawn, Tuning.reportedTurnGrace)) }
        candidates.append((maze.cell(x: pac.x, y: pac.y), Tuning.turnGrace))
        for (cell, grace) in candidates {
            let dx = maze.wrappedDX(from: Double(cell.col), to: pac.x)
            let dy = pac.y - Double(cell.row)
            // On the square's line along the current way (not on a crossing corridor)…
            let off = current.isHorizontal ? dy : dx
            guard abs(off) < MazeChase.centreTolerance else { continue }
            // …on or just past its centre (the reported square's window stops short of the next centre, where the
            // chomper could already have turned off this line)…
            let past = Double(current.dx) * dx + Double(current.dy) * dy
            let inWindow = cell == drawn ? past < grace : past <= grace
            guard past > -MazeChase.centreTolerance, inWindow,
                  maze.isCorridor(maze.neighbor(of: cell, dir)) else { continue }
            // …and `dir` is open there: step back and turn.
            pac.x = Double(cell.col)
            pac.y = Double(cell.row)
            pac.dir = dir
            pac.facing = dir
            pac.queued = nil
            pac.queuedReach = nil
            return true
        }
        return false
    }

    // MARK: Views

    public static func publicView(_ state: State) -> PublicView {
        PublicView(
            tick: state.clock.tick,
            phase: state.phase,
            phaseTime: round2(state.phaseTime),
            pac: PacView(x: round2(state.pac.x), y: round2(state.pac.y), dir: state.pac.facing,
                         mouth: round2(state.pac.mouth)),
            ghosts: state.ghosts.map { g in
                let look: GhostLook
                switch g.mode {
                case .eaten, .entering: look = .eyes
                case .home, .leaving, .roaming: look = g.frightened ? .frightened : .normal
                }
                return GhostView(x: round2(g.x), y: round2(g.y), look: look, kind: g.kind, dir: g.dir)
            },
            pellets: PelletBits.hex(state.pellets),
            powers: state.powers.indices.filter { state.powers[$0] },
            score: state.score,
            lives: state.lives,
            level: state.level,
            fright: round2(state.frightTime),
            paused: state.paused,
            popup: state.popup.map { Popup(x: round2($0.x), y: round2($0.y), points: $0.points) })
    }

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView { PrivateView() }

    public static func result(_ state: State) -> GameResult? {
        guard state.finished else { return nil }
        let points = formatted(state.score)
        let headline = state.quit
            ? "\(state.name) left the maze with \(points) points"
            : "Game over — \(state.name) scored \(points) points!"
        return GameResult(standings: [PlayerStanding(playerID: state.player, rank: 1, score: state.score,
                                                     detail: "Level \(state.level)")],
                          headline: headline)
    }

    // MARK: Helpers

    /// Rounds to two decimals for compact JSON (and turns -0 into 0 so equal views encode identically).
    static func round2(_ v: Double) -> Double {
        guard v.isFinite else { return 0 }
        let r = (v * 100).rounded() / 100
        return r == 0 ? 0 : r
    }

    /// "12,340".
    public static func formatted(_ n: Int) -> String {
        let digits = Array(String(n.magnitude))
        var out = ""
        for (i, ch) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { out.append(",") }
            out.append(ch)
        }
        return n < 0 ? "-" + out : out
    }
}
