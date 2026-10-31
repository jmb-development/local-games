import Foundation
import GameCore

extension Minefield {
    public static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(action, from: player):
            guard state.phase != .finished else { throw GameError.gameOver }
            guard state.seats.contains(player) else { throw GameError.unknownPlayer }
            guard !state.departed.contains(player) else { throw GameError("You have left this game") }
            switch action {
            case let .toggleMine(tile): return try toggleMine(tile, by: player, &state)
            case let .hideTreasure(tile): return try hideTreasure(tile, by: player, &state)
            case .fillRandomly: return try fillRandomly(by: player, &state)
            case .clearPlan: return try clearPlan(by: player, &state)
            case .lockIn: return try lockIn(by: player, &state)
            case let .submitPlan(mines, treasure): return try submitPlan(mines, treasure, by: player, &state)
            case let .point(tile): return try point(tile, by: player, &state)
            case let .dig(tile): return try dig(tile, by: player, &state)
            case let .mark(tile): return try mark(tile, by: player, &state)
            case .ready: return try ready(player, &state)
            }
        case let .tick(elapsed):
            return tick(&state, elapsed: elapsed)
        case let .playerLeft(player):
            return playerLeft(player, &state)
        }
    }

    // MARK: - Planting

    private static func requirePlanter(_ player: PlayerID, _ state: State) throws {
        guard state.phase == .planting else { throw GameError("Planting is over for this round") }
        guard currentPlanter(state) == player else {
            throw GameError("Only \(currentPlanter(state).map { name($0, in: state) } ?? "the Planter") can bury things this round")
        }
    }

    private static func toggleMine(_ tile: Int, by player: PlayerID, _ state: inout State) throws -> [GameEffect] {
        try requirePlanter(player, state)
        guard state.board.contains(tile) else { throw GameError("No such tile") }
        guard state.treasure != tile else { throw GameError("The treasure is hidden there") }
        if state.mines.contains(tile) {
            state.mines.remove(tile)
        } else {
            guard state.mines.count < state.board.mines else {
                throw GameError("All \(state.board.mines) mines are buried. Remove one to move it")
            }
            state.mines.insert(tile)
        }
        return []
    }

    private static func hideTreasure(_ tile: Int, by player: PlayerID, _ state: inout State) throws -> [GameEffect] {
        try requirePlanter(player, state)
        guard state.board.contains(tile) else { throw GameError("No such tile") }
        guard !state.mines.contains(tile) else { throw GameError("There's a mine there") }
        state.treasure = tile
        return []
    }

    private static func fillRandomly(by player: PlayerID, _ state: inout State) throws -> [GameEffect] {
        try requirePlanter(player, state)
        guard !planIsComplete(state) else { throw GameError("Everything is buried already") }
        randomFill(&state)
        return []
    }

    private static func clearPlan(by player: PlayerID, _ state: inout State) throws -> [GameEffect] {
        try requirePlanter(player, state)
        state.mines = []
        state.treasure = nil
        return []
    }

    private static func lockIn(by player: PlayerID, _ state: inout State) throws -> [GameEffect] {
        try requirePlanter(player, state)
        guard planIsComplete(state) else {
            throw GameError("Bury all \(state.board.mines) mines and the treasure first")
        }
        return startSweeping(&state, note: nil)
    }

    private static func submitPlan(_ mines: [Int], _ treasure: Int, by player: PlayerID,
                                   _ state: inout State) throws -> [GameEffect] {
        try requirePlanter(player, state)
        let set = Set(mines)
        guard set.count == mines.count, set.count == state.board.mines else {
            throw GameError("Bury exactly \(state.board.mines) different mines")
        }
        guard set.allSatisfy(state.board.contains), state.board.contains(treasure) else {
            throw GameError("No such tile")
        }
        guard !set.contains(treasure) else { throw GameError("The treasure can't share a tile with a mine") }
        state.mines = set
        state.treasure = treasure
        return startSweeping(&state, note: nil)
    }

    static func planIsComplete(_ state: State) -> Bool {
        state.mines.count == state.board.mines && state.treasure != nil
    }

    /// Hides the treasure (if not hidden yet) and buries the mines still to place, at random.
    static func randomFill(_ state: inout State) {
        let all = Array(0..<state.board.count)
        if state.treasure == nil {
            state.treasure = state.rng.element(of: all.filter { !state.mines.contains($0) })
        }
        let free = state.rng.shuffled(all.filter { !state.mines.contains($0) && $0 != state.treasure })
        let missing = max(0, state.board.mines - state.mines.count)
        for tile in free.prefix(missing) { state.mines.insert(tile) }
    }

    /// The tile dug for free when sweeping starts: safe, not next to the treasure (so it never sparkles), and
    /// touching as few mines as possible.
    static func chooseLanding(_ state: inout State) -> Int? {
        let board = state.board
        let safe = (0..<board.count).filter { !state.mines.contains($0) && $0 != state.treasure }
        let away = safe.filter { t in state.treasure.map { !board.neighbours(of: t).contains($0) } ?? true }
        let pool = away.isEmpty ? safe : away
        func danger(_ t: Int) -> Int { board.neighbours(of: t).filter { state.mines.contains($0) }.count }
        guard let least = pool.map(danger).min() else { return nil }
        return state.rng.element(of: pool.filter { danger($0) == least })
    }

    private static func startSweeping(_ state: inout State, note: String?) -> [GameEffect] {
        guard let planter = currentPlanter(state) else { return finish(&state) }
        if !planIsComplete(state) { randomFill(&state) }
        state.landing = chooseLanding(&state)
        state.revealed = state.landing.map { [$0] } ?? []
        if let seat = state.seats.firstIndex(of: planter) {
            let n = state.seats.count
            state.sweepers = (1..<n).map { state.seats[(seat + $0) % n] }.filter { !state.departed.contains($0) }
        } else {
            state.sweepers = active(state).filter { $0 != planter }
        }
        state.lives = Dictionary(state.sweepers.map { ($0, state.board.lives) }, uniquingKeysWith: { a, _ in a })
        state.turn = 0
        state.phase = .sweeping
        state.moves += 1
        state.eventSeq += 1
        state.lastEvent = Event(kind: .planted, player: planter, tile: state.landing, points: 0, seq: state.eventSeq)
        guard let first = currentSweeper(state) else { return endRound(&state) }
        var effects: [GameEffect] = []
        if let note { effects.append(.announce(note)) }
        effects.append(.announce("\(name(planter, in: state))'s field is ready. \(name(first, in: state)) digs first"))
        effects.append(.haptic(.medium, players: state.sweepers))
        return effects + restartClock(&state, Timing.turn)
    }

    // MARK: - Sweeping

    /// Pointing and pencil marks: any sweeper this round, even one who is out of lives (they still get to talk
    /// it over with the table).
    private static func requireSweeper(_ player: PlayerID, _ state: State) throws {
        guard state.phase == .sweeping else { throw GameError("Nobody is digging right now") }
        guard currentPlanter(state) != player else { throw GameError("You're the Planter this round") }
        guard state.sweepers.contains(player) else { throw GameError("You're not sweeping this round") }
    }

    /// Digging also needs a life left.
    private static func requireDigger(_ player: PlayerID, _ state: State) throws {
        try requireSweeper(player, state)
        guard (state.lives[player] ?? 0) > 0 else { throw GameError("You're out of lives this round") }
    }

    static func isHidden(_ tile: Int, _ state: State) -> Bool {
        state.board.contains(tile) && !state.revealed.contains(tile) && !state.hits.contains { $0.tile == tile }
            && !(tile == state.treasure && state.finder != nil)
    }

    private static func point(_ tile: Int?, by player: PlayerID, _ state: inout State) throws -> [GameEffect] {
        try requireSweeper(player, state)
        if let tile {
            guard state.board.contains(tile) else { throw GameError("No such tile") }
            guard isHidden(tile, state) else { throw GameError("That tile is already dug") }
        }
        state.pointers[player] = tile
        return []
    }

    private static func mark(_ tile: Int, by player: PlayerID, _ state: inout State) throws -> [GameEffect] {
        try requireSweeper(player, state)
        guard state.board.contains(tile) else { throw GameError("No such tile") }
        guard isHidden(tile, state) else { throw GameError("That tile is already dug") }
        var mine = state.marks[player] ?? []
        if mine.contains(tile) {
            mine.remove(tile)
        } else {
            guard mine.count < state.board.mines else {
                throw GameError("You can flag up to \(state.board.mines) tiles. Remove one first")
            }
            mine.insert(tile)
        }
        state.marks[player] = mine.isEmpty ? nil : mine
        return []
    }

    private static func dig(_ tile: Int, by player: PlayerID, _ state: inout State) throws -> [GameEffect] {
        try requireDigger(player, state)
        guard currentSweeper(state) == player else { throw GameError.notYourTurn }
        guard state.board.contains(tile) else { throw GameError("No such tile") }
        guard isHidden(tile, state) else { throw GameError("That tile is already dug") }
        guard currentPlanter(state) != nil else { throw GameError.gameOver }
        state.idleStreak[player] = nil
        state.idleTurns = 0
        return performDig(tile, by: player, &state, note: nil)
    }

    /// Digs `tile` for `player` (already checked: their turn, tile hidden). `note` is announced first (timeouts).
    private static func performDig(_ tile: Int, by player: PlayerID, _ state: inout State,
                                   note: String?) -> [GameEffect] {
        guard let planter = currentPlanter(state) else { return finish(&state) }
        let lead: [GameEffect] = note.map { [.announce($0)] } ?? []

        state.pointers[player] = nil
        for p in Array(state.marks.keys) {
            state.marks[p]?.remove(tile)
            if state.marks[p]?.isEmpty == true { state.marks[p] = nil }
        }
        state.moves += 1
        state.eventSeq += 1
        let who = name(player, in: state)

        if state.mines.contains(tile) {
            state.hits.append(Hit(tile: tile, player: player))
            let left = max(0, (state.lives[player] ?? 0) - 1)
            state.lives[player] = left
            state.scores[planter, default: 0] += Scoring.mineHit
            state.planterPoints += Scoring.mineHit
            state.lastEvent = Event(kind: .mine, player: player, tile: tile, points: Scoring.mineHit, seq: state.eventSeq)
            let text = left == 0 ? "Boom! \(who) hit a mine and is out" : "Boom! \(who) hit a mine"
            return lead + [.announce(text), .haptic(.error, players: [player]), .haptic(.success, players: [planter]),
                    .haptic(.heavy, players: state.sweepers.filter { $0 != player })]
                + advanceTurn(&state)
        }
        if tile == state.treasure {
            let value = Scoring.treasureValue(afterDigs: state.digs)
            state.scores[player, default: 0] += value
            state.finder = player
            // The Planter earns what the treasure lost while it stayed hidden.
            let held = Scoring.planterHoldBonus(afterDigs: state.digs)
            state.scores[planter, default: 0] += held
            state.planterPoints += held
            state.lastEvent = Event(kind: .treasure, player: player, tile: tile, points: value, seq: state.eventSeq)
            let heldText = held > 0 ? ". \(name(planter, in: state)) held out for +\(held)" : ""
            return lead + [.announce("\(who) found the treasure! +\(value)\(heldText)"), .haptic(.success, players: [player]),
                    .haptic(.warning, players: [planter])]
                + endRound(&state)
        }
        state.revealed.insert(tile)
        state.digs += 1
        state.lastEvent = Event(kind: .safe, player: player, tile: tile, points: 0, seq: state.eventSeq)
        return lead + [.haptic(.light, players: [player])] + advanceTurn(&state)
    }

    /// Passes the turn to the next sweeper with lives left (the same one when they are alone), or ends the round
    /// when nobody can dig.
    private static func advanceTurn(_ state: inout State) -> [GameEffect] {
        let n = state.sweepers.count
        guard n > 0 else { return endRound(&state) }
        for step in 1...n {
            let i = (state.turn + step) % n
            let p = state.sweepers[i]
            if !state.departed.contains(p), (state.lives[p] ?? 0) > 0 {
                state.turn = i
                return restartClock(&state, Timing.turn)
            }
        }
        return endRound(&state)
    }

    private static func endRound(_ state: inout State) -> [GameEffect] {
        guard let planter = currentPlanter(state) else { return finish(&state) }
        var effects: [GameEffect] = []
        if state.finder == nil {
            state.scores[planter, default: 0] += Scoring.treasureKept
            state.planterPoints += Scoring.treasureKept
            effects.append(.announce("Nobody found the treasure. \(name(planter, in: state)) keeps it: +\(Scoring.treasureKept)"))
            effects.append(.haptic(.success, players: [planter]))
        }
        state.history.append(RoundSummary(round: state.round, planter: planter, finder: state.finder,
                                          treasurePoints: state.finder == nil ? 0 : Scoring.treasureValue(afterDigs: state.digs),
                                          planterPoints: state.planterPoints, hits: state.hits.count, digs: state.digs))
        state.phase = .roundOver
        state.pointers = [:]
        state.ready = []
        state.moves += 1
        return effects + restartClock(&state, Timing.roundOver)
    }

    // MARK: - Between rounds

    private static func ready(_ player: PlayerID, _ state: inout State) throws -> [GameEffect] {
        guard state.phase == .roundOver else { throw GameError("The round isn't over yet") }
        guard !state.ready.contains(player) else { return [] }
        state.ready.insert(player)
        return everyoneReady(state) ? nextRound(&state) : []
    }

    private static func everyoneReady(_ state: State) -> Bool {
        active(state).allSatisfy { state.ready.contains($0) }
    }

    private static func nextRound(_ state: inout State) -> [GameEffect] {
        state.round += 1
        guard state.round < state.planters.count, active(state).count >= 2,
              let planter = currentPlanter(state) else { return finish(&state) }
        state.mines = []
        state.treasure = nil
        state.revealed = []
        state.hits = []
        state.landing = nil
        state.sweepers = []
        state.turn = 0
        state.lives = [:]
        state.pointers = [:]
        state.marks = [:]
        state.digs = 0
        state.finder = nil
        state.planterPoints = 0
        state.idleStreak = [:]
        state.idleTurns = 0
        state.ready = []
        state.lastEvent = nil
        state.phase = .planting
        state.moves += 1
        return [.announce("Round \(state.round + 1): \(name(planter, in: state)) is planting"),
                .haptic(.medium, players: [planter])]
            + restartClock(&state, Timing.planting)
    }

    private static func finish(_ state: inout State) -> [GameEffect] {
        state.phase = .finished
        state.pointers = [:]
        state.moves += 1
        state.phaseDuration = 0
        state.timeRemaining = 0
        return []
    }

    // MARK: - Time

    private static func restartClock(_ state: inout State, _ duration: TimeInterval) -> [GameEffect] {
        state.phaseDuration = duration
        state.timeRemaining = duration
        state.clock += 1
        return [.scheduleTick(after: duration)]
    }

    private static func tick(_ state: inout State, elapsed: TimeInterval) -> [GameEffect] {
        guard state.phase != .finished else { return [] }
        // NaN and negative ticks are no time at all; anything longer than what is left ends the phase.
        let step = elapsed.isNaN ? 0 : min(max(0, elapsed), max(0, state.timeRemaining))
        state.timeRemaining -= step
        if state.timeRemaining > Timing.tolerance {
            return [.scheduleTick(after: state.timeRemaining)]
        }
        switch state.phase {
        case .planting:
            let note = planIsComplete(state) ? nil : "Time's up: the rest of the field was filled at random"
            return startSweeping(&state, note: note)
        case .sweeping:
            return sweepingTimeout(&state)
        case .roundOver:
            return nextRound(&state)
        case .finished:
            return []
        }
    }

    /// A sweeper's turn ran out. The round must always move forward, so:
    /// - pointing at a tile: that tile is dug;
    /// - not pointing, first time in a row: the turn passes (thinking out loud is fine);
    /// - not pointing, second time in a row: the game digs a random hidden tile for them;
    /// - every sweeper still in has let the clock run out twice in a row: the round ends and the Planter
    ///   keeps the treasure (nobody is playing, for example the kids wandered off the call).
    private static func sweepingTimeout(_ state: inout State) -> [GameEffect] {
        guard let p = currentSweeper(state) else { return endRound(&state) }
        let who = name(p, in: state)
        if let tile = state.pointers[p], isHidden(tile, state) {
            state.idleStreak[p] = nil
            state.idleTurns = 0
            return performDig(tile, by: p, &state, note: "Time's up: \(who) digs where they were pointing")
        }
        state.pointers[p] = nil
        state.idleStreak[p, default: 0] += 1
        state.idleTurns += 1
        if state.idleTurns >= 2 * max(1, liveSweepers(state).count) {
            state.eventSeq += 1
            state.moves += 1
            state.lastEvent = Event(kind: .timeout, player: p, tile: nil, points: 0, seq: state.eventSeq)
            return [.announce("Nobody is digging, so the round ends")] + endRound(&state)
        }
        if (state.idleStreak[p] ?? 0) >= 2 {
            let hidden = (0..<state.board.count).filter { isHidden($0, state) }
            if let tile = state.rng.element(of: hidden) {
                state.idleStreak[p] = nil
                return performDig(tile, by: p, &state, note: "Out of time again: the game digs for \(who)")
            }
        }
        state.eventSeq += 1
        state.moves += 1
        state.lastEvent = Event(kind: .timeout, player: p, tile: nil, points: 0, seq: state.eventSeq)
        return [.announce("\(who) ran out of time")] + advanceTurn(&state)
    }

    // MARK: - Departures

    private static func playerLeft(_ player: PlayerID, _ state: inout State) -> [GameEffect] {
        guard state.seats.contains(player), !state.departed.contains(player), state.phase != .finished else { return [] }
        state.departed.insert(player)
        state.ready.remove(player)
        state.pointers[player] = nil
        state.marks[player] = nil
        // Drop the rounds they would have planted later.
        state.planters = state.planters.enumerated()
            .filter { $0.offset <= state.round || $0.element != player }
            .map(\.element)
        let who = name(player, in: state)
        guard active(state).count >= 2 else {
            return [.announce("\(who) left. Not enough players to go on")] + finish(&state)
        }
        var effects: [GameEffect] = [.announce("\(who) left the game")]
        switch state.phase {
        case .planting:
            if currentPlanter(state) == player {
                effects += startSweeping(&state, note: "Their field was finished at random")
            }
        case .sweeping:
            if currentSweeper(state) == player {
                effects += advanceTurn(&state)
            } else if liveSweepers(state).isEmpty {
                effects += endRound(&state)
            }
        case .roundOver:
            if everyoneReady(state) { effects += nextRound(&state) }
        case .finished:
            break
        }
        return effects
    }
}
