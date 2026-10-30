import Foundation
import GameCore
import RealtimeKit

extension MazeChase {
    /// Every number that sets the feel of the game, in one place.
    public enum Tuning {
        /// Fixed simulation steps per second (the host ticks at 30 Hz; each tick runs about two steps).
        public static let simulationRate = 60.0
        public static let firstReadyTime = 3.0
        public static let readyTime = 2.0
        public static let dyingTime = 1.6
        public static let levelClearTime = 2.2
        public static let gameOverTime = 2.5
        public static let popupTime = 1.0
        public static let startingLives = 3
        public static let bonusLifeScore = 10_000
        public static let pelletPoints = 10
        public static let powerPoints = 50
        /// Centre-to-centre distance (in squares) at which the player and a ghost touch.
        public static let catchRadius = 0.55
        /// Frightened ghosts blink for this many final seconds.
        public static let flashWarning = 2.0
        /// Chomps per square travelled.
        public static let chompsPerSquare = 0.5
        public static let eyesSpeed = 14.0
        public static let houseSpeed = 3.0
        /// Orange chases only while further than this many squares away.
        public static let orangeShyDistance = 8.0
        /// Pink aims this many squares ahead of the player.
        public static let pinkLookahead = 4
        /// Percent of Blue's decisions that are random while chasing.
        public static let blueRandomPercent = 30
        /// How far past a square's centre (in squares) a turn still counts as asked for on that square.
        public static let turnGrace = 0.45
        /// The same, for the square the player *saw* the chomper on (`Action.turn(_:at:swipe:)`): the screen trails
        /// the host by 0.4–0.65 squares at level-1 speed before touch latency, more than `turnGrace` covers.
        public static let reportedTurnGrace = 1.0
        /// Squares a swiped turn that could not be taken yet waits for an opening before it is dropped: enough to
        /// swipe a little before a corner, not so much that a missed corner fires somewhere unexpected later.
        public static let swipeQueueReach = 1.5

        /// Player speed in squares per second (about 7, a little faster each level up to level 5).
        public static func pacSpeed(level: Int) -> Double {
            min(7.0 + 0.25 * Double(max(level, 1) - 1), 8.0)
        }

        /// Ghosts are slightly slower than the player, and close the gap each level.
        public static func ghostSpeed(level: Int) -> Double {
            pacSpeed(level: level) * min(0.86 + 0.03 * Double(max(level, 1) - 1), 0.97)
        }

        public static func frightenedSpeed(level: Int) -> Double { ghostSpeed(level: level) * 0.55 }
        public static func tunnelSpeed(level: Int) -> Double { ghostSpeed(level: level) * 0.5 }

        /// Seconds ghosts stay frightened: 7 s on level 1, one second less per level, never under 2 s.
        public static func frightDuration(level: Int) -> Double {
            max(7.0 - Double(max(level, 1) - 1), 2.0)
        }

        /// Alternating scatter/chase durations (scatter first); after the list, ghosts chase for good.
        /// Read every simulation step, so the lists are stored once instead of being rebuilt each call.
        public static func modeSchedule(level: Int) -> [Double] {
            if level <= 1 { return earlySchedule }
            if level <= 4 { return middleSchedule }
            return lateSchedule
        }

        private static let earlySchedule: [Double] = [7, 20, 7, 20, 5, 20, 5]
        private static let middleSchedule: [Double] = [7, 20, 7, 20, 5, 30, 3]
        private static let lateSchedule: [Double] = [5, 20, 5, 20, 5, 40, 2]

        /// Seconds into a round before each ghost leaves the house (sooner on later levels).
        public static func releaseDelay(_ kind: GhostKind, level: Int) -> Double {
            let base: [Double] = [0, 1, 4, 7]
            return base[kind.rawValue] * max(0.3, 1 - 0.15 * Double(max(level, 1) - 1))
        }

        /// 200, 400, 800, 1600 for the 1st…4th ghost eaten on one power pellet.
        public static func ghostPoints(eatenSoFar: Int) -> Int {
            200 << min(max(eatenSoFar, 0), 3)
        }
    }

    // MARK: Round setup

    static func startingPac(_ maze: Maze) -> Pac {
        Pac(x: Double(maze.playerStart.col), y: Double(maze.playerStart.row), dir: .left, facing: .left,
            queued: nil, mouth: 0)
    }

    static func startingGhosts(_ maze: Maze) -> [Ghost] {
        let exit = maze.ghostExit, center = maze.penCenter
        return [
            Ghost(kind: .red, x: Double(exit.col), y: Double(exit.row), dir: .left, mode: .roaming, frightened: false),
            Ghost(kind: .pink, x: Double(center.col), y: Double(center.row), dir: .down, mode: .home, frightened: false),
            Ghost(kind: .blue, x: Double(center.col - 1), y: Double(center.row), dir: .up, mode: .home, frightened: false),
            Ghost(kind: .orange, x: Double(center.col + 1), y: Double(center.row), dir: .up, mode: .home, frightened: false),
        ]
    }

    /// Puts everyone back at the start (after losing a life or clearing a level). Dots are left alone.
    static func resetRound(_ state: inout State) {
        let maze = Maze.classic
        state.pac = startingPac(maze)
        state.ghosts = startingGhosts(maze)
        state.frightTime = 0
        state.ghostsEaten = 0
        state.modeIndex = 0
        state.modeTime = 0
        state.roundTime = 0
        state.popup = nil
        state.popupTime = 0
    }

    static func isScatter(_ state: State) -> Bool {
        let schedule = Tuning.modeSchedule(level: state.level)
        return state.modeIndex < schedule.count && state.modeIndex % 2 == 0
    }

    // MARK: Time

    /// Runs the fixed steps covered by `elapsed` seconds of host time.
    static func advance(_ state: inout State, by elapsed: Double) -> [GameEffect] {
        let steps = state.clock.advance(by: elapsed)
        let dt = state.clock.dt
        var effects: [GameEffect] = []
        for _ in 0..<steps.steps where !state.finished {
            step(&state, dt: dt, effects: &effects)
        }
        return effects
    }

    /// One fixed simulation step.
    static func step(_ state: inout State, dt: Double, effects: inout [GameEffect]) {
        if state.popup != nil {
            state.popupTime -= dt
            if state.popupTime <= 0 {
                state.popup = nil
                state.popupTime = 0
            }
        }
        switch state.phase {
        case .ready:
            state.phaseTime -= dt
            if state.phaseTime <= 0 {
                state.phase = .playing
                state.phaseTime = 0
            }
        case .playing:
            simulate(&state, dt: dt, effects: &effects)
        case .dying:
            state.phaseTime -= dt
            guard state.phaseTime <= 0 else { return }
            if state.lives > 0 {
                resetRound(&state)
                state.phase = .ready
                state.phaseTime = Tuning.readyTime
            } else {
                state.phase = .gameOver
                state.phaseTime = Tuning.gameOverTime
                effects.append(.haptic(.heavy, players: [state.player]))
            }
        case .levelClear:
            state.phaseTime -= dt
            guard state.phaseTime <= 0 else { return }
            state.level += 1
            state.pellets = Array(repeating: true, count: state.pellets.count)
            state.powers = Array(repeating: true, count: state.powers.count)
            resetRound(&state)
            state.phase = .ready
            state.phaseTime = Tuning.readyTime
        case .gameOver:
            state.phaseTime -= dt
            if state.phaseTime <= 0 {
                state.phaseTime = 0
                state.finished = true
            }
        }
    }

    /// The `.playing` step: timers, the player, dots, ghosts and collisions.
    static func simulate(_ state: inout State, dt: Double, effects: inout [GameEffect]) {
        if state.frightTime > 0 {
            state.frightTime -= dt
            if state.frightTime <= 0 {
                state.frightTime = 0
                for i in state.ghosts.indices { state.ghosts[i].frightened = false }
            }
        } else {
            // The scatter/chase clock pauses while the ghosts are frightened.
            let schedule = Tuning.modeSchedule(level: state.level)
            if state.modeIndex < schedule.count {
                state.modeTime += dt
                if state.modeTime >= schedule[state.modeIndex] {
                    state.modeTime = 0
                    state.modeIndex += 1
                    reverseRoamingGhosts(&state)
                }
            }
        }
        state.roundTime += dt

        movePac(&state, dt: dt)
        if eatDot(&state, effects: &effects) { return }      // level cleared
        if resolveCollisions(&state, effects: &effects) { return }
        for i in state.ghosts.indices { moveGhost(&state, i, dt: dt) }
        _ = resolveCollisions(&state, effects: &effects)
    }

    static func reverseRoamingGhosts(_ state: inout State) {
        for i in state.ghosts.indices where state.ghosts[i].mode == .roaming {
            state.ghosts[i].dir = state.ghosts[i].dir.opposite
        }
    }

    // MARK: Grid movement

    static let centreTolerance = 1e-6

    static func isAtCentre(_ x: Double, _ y: Double) -> Bool {
        abs(x - x.rounded()) < centreTolerance && abs(y - y.rounded()) < centreTolerance
    }

    /// Distance from (`x`, `y`) to the next square centre in `dir` (a whole square when already on a centre).
    static func distanceToNextCentre(_ x: Double, _ y: Double, _ dir: Direction) -> Double {
        let gap: Double
        switch dir {
        case .right: gap = x.rounded(.up) - x
        case .left: gap = x - x.rounded(.down)
        case .down: gap = y.rounded(.up) - y
        case .up: gap = y - y.rounded(.down)
        }
        return gap < centreTolerance ? 1 : gap
    }

    /// Moves a walker up to `distance` squares along `dir`. Each time it reaches a square centre (including where it
    /// starts) `decide(square, currentDirection)` picks the way on; returning `nil` stops it there. Walkers only ever
    /// change direction on centres, so they stay on the corridor lines. Returns the distance actually moved.
    @discardableResult
    static func travel(x: inout Double, y: inout Double, dir: inout Direction?, distance: Double, maze: Maze,
                       decide: (Cell, Direction?) -> Direction?) -> Double {
        var remaining = distance
        var moved = 0.0
        var guardSteps = 0
        while remaining > 1e-9 && guardSteps < 32 {
            guardSteps += 1
            if isAtCentre(x, y) {
                x = x.rounded()
                y = y.rounded()
                if x == 0 { x = 0 }   // no -0
                guard let next = decide(maze.cell(x: x, y: y), dir) else {
                    dir = nil
                    break
                }
                dir = next
            }
            guard let d = dir else { break }
            let step = min(remaining, distanceToNextCentre(x, y, d))
            x = maze.wrapX(x + Double(d.dx) * step)
            y += Double(d.dy) * step
            remaining -= step
            moved += step
            if abs(x - x.rounded()) < centreTolerance { x = x.rounded() }
            if abs(y - y.rounded()) < centreTolerance { y = y.rounded() }
        }
        return moved
    }

    static func movePac(_ state: inout State, dt: Double) {
        let maze = Maze.classic
        var pac = state.pac
        if let reach = pac.queuedReach, reach <= 0 {
            pac.queued = nil   // a swipe that never found its opening: drop it rather than turn somewhere unexpected
            pac.queuedReach = nil
        }
        var queued = pac.queued
        var dir = pac.dir
        let moved = travel(x: &pac.x, y: &pac.y, dir: &dir, distance: Tuning.pacSpeed(level: state.level) * dt,
                           maze: maze) { cell, current in
            if let q = queued, maze.isCorridor(maze.neighbor(of: cell, q)) {
                queued = nil
                return q
            }
            if let c = current, maze.isCorridor(maze.neighbor(of: cell, c)) { return c }
            return nil
        }
        pac.dir = dir
        pac.queued = queued
        if queued == nil {
            pac.queuedReach = nil
        } else if let reach = pac.queuedReach {
            pac.queuedReach = reach - moved
        }
        if let dir { pac.facing = dir }
        if moved > 0 {
            pac.mouth = (pac.mouth + moved * Tuning.chompsPerSquare).truncatingRemainder(dividingBy: 1)
        }
        state.pac = pac
    }

    // MARK: Ghosts

    /// Where a roaming ghost is heading: its corner while scattering, otherwise its own way of hunting the player.
    static func target(for kind: GhostKind, ghostAt ghostCell: Cell, in state: State) -> Cell {
        let maze = Maze.classic
        let pacCell = maze.cell(x: state.pac.x, y: state.pac.y)
        let corner: Cell
        switch kind {
        case .red: corner = Cell(maze.width - 3, -3)
        case .pink: corner = Cell(2, -3)
        case .blue: corner = Cell(maze.width - 1, maze.height + 1)
        case .orange: corner = Cell(0, maze.height + 1)
        }
        if isScatter(state) { return corner }
        switch kind {
        case .red, .blue:
            return pacCell
        case .pink:
            let f = state.pac.facing
            return Cell(pacCell.col + f.dx * Tuning.pinkLookahead, pacCell.row + f.dy * Tuning.pinkLookahead)
        case .orange:
            let dx = Double(maze.wrappedDX(from: Double(ghostCell.col), to: Double(pacCell.col)))
            let dy = Double(pacCell.row - ghostCell.row)
            return (dx * dx + dy * dy).squareRoot() > Tuning.orangeShyDistance ? pacCell : corner
        }
    }

    /// The way a ghost goes on from `cell`. Ghosts never reverse on their own (unless at a dead end); frightened ones
    /// wander at random, eyes take the shortest way home, and the rest pick the open square nearest their target
    /// (ties broken up, left, down, right).
    static func chooseDirection(for ghost: Ghost, at cell: Cell, current: Direction?, state: State,
                                rng: inout GameRNG) -> Direction? {
        let maze = Maze.classic
        let open = Direction.allCases.filter { maze.isCorridor(maze.neighbor(of: cell, $0)) }
        if ghost.mode == .eaten {
            if cell == maze.ghostExit { return nil }
            return open.min { a, b in
                homeDistance(maze, cell, a) < homeDistance(maze, cell, b)
            }
        }
        var options = open.filter { $0 != current?.opposite }
        if options.isEmpty { options = open }
        guard !options.isEmpty else { return nil }
        if ghost.frightened || options.count == 1 {
            return options.count == 1 ? options[0] : options[rng.int(in: 0...(options.count - 1))]
        }
        if ghost.kind == .blue && !isScatter(state) && rng.int(in: 0...99) < Tuning.blueRandomPercent {
            return options[rng.int(in: 0...(options.count - 1))]
        }
        let goal = target(for: ghost.kind, ghostAt: cell, in: state)
        return options.min { a, b in
            distanceSquared(cell, a, goal) < distanceSquared(cell, b, goal)
        }
    }

    private static func homeDistance(_ maze: Maze, _ cell: Cell, _ dir: Direction) -> Int {
        maze.neighbor(of: cell, dir).map { maze.homeDistance(from: $0) } ?? Int.max
    }

    /// Squared distance from the square next to `cell` in `dir` (unwrapped, like the arcade) to `goal`.
    private static func distanceSquared(_ cell: Cell, _ dir: Direction, _ goal: Cell) -> Int {
        let dx = cell.col + dir.dx - goal.col
        let dy = cell.row + dir.dy - goal.row
        return dx * dx + dy * dy
    }

    static func moveGhost(_ state: inout State, _ index: Int, dt: Double) {
        let maze = Maze.classic
        var ghost = state.ghosts[index]
        switch ghost.mode {
        case .home:
            // Bob up and down until it is this ghost's turn to leave.
            let centerY = Double(maze.penCenter.row)
            ghost.y += Double(ghost.dir == .up ? -1 : 1) * 1.5 * dt
            if ghost.y <= centerY - 0.25 { ghost.y = centerY - 0.25; ghost.dir = .down }
            if ghost.y >= centerY + 0.25 { ghost.y = centerY + 0.25; ghost.dir = .up }
            if state.roundTime >= Tuning.releaseDelay(ghost.kind, level: state.level) { ghost.mode = .leaving }
        case .leaving:
            let speed = Tuning.houseSpeed * (ghost.frightened ? 0.6 : 1)
            if moveToward(&ghost, maze.ghostExit, distance: speed * dt) {
                ghost.mode = .roaming
                ghost.dir = .up   // the door is behind it, so its first choice is left or right
            }
        case .entering:
            if moveToward(&ghost, maze.penCenter, distance: Tuning.eyesSpeed * 0.5 * dt) {
                ghost.mode = .leaving   // respawned
                ghost.frightened = false
            }
        case .roaming, .eaten:
            let here = maze.cell(x: ghost.x, y: ghost.y)
            let speed: Double
            if ghost.mode == .eaten {
                speed = Tuning.eyesSpeed
            } else if ghost.frightened {
                speed = Tuning.frightenedSpeed(level: state.level)
            } else if maze.tunnelCells.contains(here) {
                speed = Tuning.tunnelSpeed(level: state.level)
            } else {
                speed = Tuning.ghostSpeed(level: state.level)
            }
            var x = ghost.x, y = ghost.y
            var dir: Direction? = ghost.dir
            var rng = state.rng
            let snapshot = ghost
            // The closure is non-escaping, so it reads `state` in place (no copy that would force the arrays in
            // `state` to be duplicated when the ghost is written back below).
            travel(x: &x, y: &y, dir: &dir, distance: speed * dt, maze: maze) { cell, current in
                chooseDirection(for: snapshot, at: cell, current: current, state: state, rng: &rng)
            }
            state.rng = rng
            ghost.x = x
            ghost.y = y
            if let dir { ghost.dir = dir }
            if ghost.mode == .eaten && isAtCentre(x, y) && maze.cell(x: x, y: y) == maze.ghostExit {
                ghost.mode = .entering
                ghost.dir = .down
            }
        }
        state.ghosts[index] = ghost
    }

    /// Moves a ghost inside the house: first sideways to the target column, then straight up or down.
    /// Returns true on arrival.
    static func moveToward(_ ghost: inout Ghost, _ target: Cell, distance: Double) -> Bool {
        var remaining = distance
        let tx = Double(target.col), ty = Double(target.row)
        if ghost.x != tx {
            let gap = abs(tx - ghost.x)
            ghost.dir = tx > ghost.x ? .right : .left
            if remaining >= gap {
                ghost.x = tx
                remaining -= gap
            } else {
                ghost.x += tx > ghost.x ? remaining : -remaining
                remaining = 0
            }
        }
        if ghost.x == tx && ghost.y != ty && remaining > 0 {
            let gap = abs(ty - ghost.y)
            ghost.dir = ty > ghost.y ? .down : .up
            if remaining >= gap {
                ghost.y = ty
            } else {
                ghost.y += ty > ghost.y ? remaining : -remaining
            }
        }
        return ghost.x == tx && ghost.y == ty
    }

    // MARK: Eating and collisions

    /// Eats whatever is on the player's square. Returns true when that was the last dot (level clear).
    static func eatDot(_ state: inout State, effects: inout [GameEffect]) -> Bool {
        let maze = Maze.classic
        let cell = maze.cell(x: state.pac.x, y: state.pac.y)
        if let i = maze.pelletIndex(at: cell), state.pellets.indices.contains(i), state.pellets[i] {
            state.pellets[i] = false
            addScore(&state, Tuning.pelletPoints, effects: &effects)
        } else if let i = maze.powerIndex(at: cell), state.powers.indices.contains(i), state.powers[i] {
            state.powers[i] = false
            addScore(&state, Tuning.powerPoints, effects: &effects)
            state.frightTime = Tuning.frightDuration(level: state.level)
            state.ghostsEaten = 0
            for g in state.ghosts.indices {
                switch state.ghosts[g].mode {
                case .home, .leaving, .roaming: state.ghosts[g].frightened = true
                case .eaten, .entering: break
                }
            }
            reverseRoamingGhosts(&state)
            effects.append(.haptic(.medium, players: [state.player]))
        } else {
            return false
        }
        guard !state.pellets.contains(true), !state.powers.contains(true) else { return false }
        state.phase = .levelClear
        state.phaseTime = Tuning.levelClearTime
        state.frightTime = 0
        for g in state.ghosts.indices { state.ghosts[g].frightened = false }
        effects.append(.haptic(.success, players: [state.player]))
        effects.append(.announce("Level \(state.level) cleared! The ghosts get faster…"))
        return true
    }

    static func addScore(_ state: inout State, _ points: Int, effects: inout [GameEffect]) {
        state.score += points
        if !state.bonusLifeAwarded && state.score >= Tuning.bonusLifeScore {
            state.bonusLifeAwarded = true
            state.lives += 1
            effects.append(.announce("Bonus life!"))
            effects.append(.haptic(.success, players: [state.player]))
        }
    }

    /// Checks the player against every ghost in the maze: frightened ones get eaten, any other one catches the
    /// player. Returns true if the player was caught.
    static func resolveCollisions(_ state: inout State, effects: inout [GameEffect]) -> Bool {
        let maze = Maze.classic
        for i in state.ghosts.indices {
            let g = state.ghosts[i]
            guard g.mode == .roaming || g.mode == .leaving else { continue }
            let dx = maze.wrappedDX(from: state.pac.x, to: g.x)
            let dy = g.y - state.pac.y
            guard dx * dx + dy * dy < Tuning.catchRadius * Tuning.catchRadius else { continue }
            if g.frightened {
                let points = Tuning.ghostPoints(eatenSoFar: state.ghostsEaten)
                state.ghostsEaten += 1
                state.ghosts[i].mode = .eaten
                state.ghosts[i].frightened = false
                state.popup = Popup(x: g.x, y: g.y, points: points)
                state.popupTime = Tuning.popupTime
                addScore(&state, points, effects: &effects)
                effects.append(.haptic(.success, players: [state.player]))
            } else {
                state.phase = .dying
                state.phaseTime = Tuning.dyingTime
                state.lives -= 1
                state.frightTime = 0
                state.pac.queued = nil
                state.pac.queuedReach = nil
                for g in state.ghosts.indices { state.ghosts[g].frightened = false }
                effects.append(.haptic(.error, players: [state.player]))
                return true
            }
        }
        return false
    }
}
