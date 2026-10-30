import Foundation
import GameCore

extension Reflex {
    // MARK: - Setup

    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        var rng = GameRNG(seed: seed)
        var ids: [PlayerID] = []
        for p in players where !ids.contains(p.id) { ids.append(p.id) }
        var names: [PlayerID: String] = [:]
        for p in players where names[p.id] == nil { names[p.id] = p.name }
        let plan = makePlan(rng: &rng)
        var state = State(rng: rng, seats: ids, active: ids, names: names, plan: plan)
        state.scores = Dictionary(uniqueKeysWithValues: ids.map { ($0, 0) })
        if ids.count < info.minPlayers {
            state.spec = makeSpec(for: plan[0], rng: &state.rng)
            finish(&state, reason: .notEnoughPlayers)
            return state
        }
        beginIntro(&state, round: 0)
        return state
    }

    // MARK: - Reducer

    public static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(action, from: player):
            return try apply(action, from: player, to: &state, reaction: nil)
        case let .tick(elapsed):
            return tick(&state, elapsed: elapsed)
        case let .playerLeft(player):
            return playerLeft(player, state: &state)
        }
    }

    /// `reaction` is the time the player's device measured (unwrapped from `.timed`); nil uses the host's clock.
    static func apply(_ action: Action, from player: PlayerID, to state: inout State,
                      reaction: TimeInterval?) throws -> [GameEffect] {
        guard state.seats.contains(player) else { throw GameError.unknownPlayer }

        if case let .timed(inner, reported) = action {
            switch inner {
            case .tap, .choose, .sequence:
                return try apply(inner, from: player, to: &state, reaction: reported)
            case .ready, .tapProgress, .timed:
                throw GameError("That move can't be timed")
            }
        }

        if case .ready = action {
            // Every client sends one; only the first starts the clock. Never an error (it is automatic).
            guard !state.clockStarted, state.phase != .finished else { return [] }
            state.clockStarted = true
            return [.scheduleTick(after: max(0, state.phaseLength - state.phaseElapsed))]
        }

        guard state.phase != .finished else { throw GameError.gameOver }
        guard state.active.contains(player) else { throw GameError("You've left this game") }

        // Tap Frenzy counts batched just before the buzzer can land a moment after it: drop them quietly.
        if case .tapProgress = action, state.phase == .results, state.game == .tapFrenzy { return [] }

        switch state.phase {
        case .intro: throw GameError("Get ready — the round hasn't started yet!")
        case .results: throw GameError("Too late — this round is over")
        case .finished: throw GameError.gameOver
        case .play: break
        }

        switch action {
        case .ready, .timed:
            return []

        case .tap:
            guard state.game == .greenLight else { throw wrongGame(state) }
            try requireWaiting(player, state)
            if state.isLive { return recordCorrect(player, &state, reaction: reaction) }
            return recordOut(player, &state)          // tapped on red

        case let .choose(index):
            switch state.spec {
            case let .oddOneOut(grid):
                guard (0..<gridCellCount).contains(index) else { throw GameError("Tap one of the pictures") }
                try requireWaiting(player, state)
                return index == grid.oddIndex ? recordCorrect(player, &state, reaction: reaction) : recordOut(player, &state)
            case let .quickMath(problem):
                guard problem.options.indices.contains(index) else { throw GameError("Tap one of the answers") }
                try requireWaiting(player, state)
                return index == problem.correctIndex ? recordCorrect(player, &state, reaction: reaction) : recordOut(player, &state)
            case let .colourWord(card):
                guard card.options.indices.contains(index) else { throw GameError("Tap one of the colours") }
                try requireWaiting(player, state)
                return index == card.correctIndex ? recordCorrect(player, &state, reaction: reaction) : recordOut(player, &state)
            case .greenLight, .tapFrenzy, .simon:
                throw wrongGame(state)
            }

        case let .tapProgress(count):
            guard state.game == .tapFrenzy else { throw wrongGame(state) }
            guard count >= 0 else { throw GameError("That tap count doesn't add up") }
            guard count <= maxFrenzyTaps else { throw GameError("That's more taps than any human can do!") }
            let best = max(state.taps[player] ?? 0, count)
            if best > 0 { state.taps[player] = best }
            return []

        case let .sequence(entered):
            guard case let .simon(sequence) = state.spec else { throw wrongGame(state) }
            guard state.isLive else { throw GameError("Watch the colours first!") }
            guard !entered.isEmpty, entered.count <= sequence.count else {
                throw GameError("Tap all \(sequence.count) colours, then send")
            }
            guard entered.allSatisfy({ (0..<simonPadCount).contains($0) }) else {
                throw GameError("That's not one of Simon's colours")
            }
            try requireWaiting(player, state)
            if entered == sequence { return recordCorrect(player, &state, reaction: reaction) }
            // Like real Simon, the first wrong colour ends your go: clients send as soon as their entry goes
            // wrong. A correct start that is not finished yet is not an answer.
            guard entered != Array(sequence.prefix(entered.count)) else {
                throw GameError("Tap all \(sequence.count) colours, then send")
            }
            return recordOut(player, &state)
        }
    }

    static func wrongGame(_ state: State) -> GameError {
        GameError("That move doesn't work in \(state.game.title)")
    }

    static func requireWaiting(_ player: PlayerID, _ state: State) throws {
        if state.answerOrder.contains(player) { throw GameError("You already answered this round") }
        if state.outPlayers.contains(player) { throw GameError("You're out this round — get ready for the next one") }
    }

    static func recordCorrect(_ player: PlayerID, _ state: inout State, reaction: TimeInterval?) -> [GameEffect] {
        if let time = reactionTime(reported: reaction, state) { state.answerTimes[player] = time }
        // Fastest first: slot in after everyone at least as quick, so arrival order breaks ties (and anyone
        // without a time goes last).
        let mine = state.answerTimes[player] ?? .infinity
        let slot = state.answerOrder.firstIndex { (state.answerTimes[$0] ?? .infinity) > mine }
        state.answerOrder.insert(player, at: slot ?? state.answerOrder.endIndex)
        var effects: [GameEffect] = [.haptic(.success, players: [player])]
        if allDone(state) { effects += endPlay(&state) }
        return effects
    }

    /// The reaction time to rank and show, to the hundredth: what the device reported, clamped to
    /// `minReaction...hostElapsed` (a client sees the round go live after the host does, so its honest time is
    /// never longer than the host's), or the host's own measurement when nothing usable was reported.
    static func reactionTime(reported: TimeInterval?, _ state: State) -> TimeInterval? {
        guard let since = state.liveSince else { return nil }
        let hostElapsed = clock() - since
        guard hostElapsed.isFinite else { return nil }
        var time = max(0, hostElapsed)
        if let reported, reported.isFinite { time = min(max(reported, minReaction), time) }
        return (time * 100).rounded() / 100
    }

    static func recordOut(_ player: PlayerID, _ state: inout State) -> [GameEffect] {
        state.outPlayers.append(player)
        var effects: [GameEffect] = [.haptic(.error, players: [player])]
        if allDone(state) { effects += endPlay(&state) }
        return effects
    }

    /// Everyone still in the match has answered or is out (never true for Tap Frenzy, which runs its clock).
    static func allDone(_ state: State) -> Bool {
        state.phase == .play && state.game != .tapFrenzy && !state.active.isEmpty
            && state.active.allSatisfy { state.isDone($0) }
    }

    // MARK: - Leaving

    static func playerLeft(_ player: PlayerID, state: inout State) -> [GameEffect] {
        // Once the match is over its result is final: a later departure must not rewrite the standings.
        guard state.phase != .finished, let index = state.active.firstIndex(of: player) else { return [] }
        state.active.remove(at: index)
        state.scores[player] = nil
        state.roundWins[player] = nil
        state.answerOrder.removeAll { $0 == player }
        state.answerTimes[player] = nil
        state.outPlayers.removeAll { $0 == player }
        state.taps[player] = nil
        state.results.removeAll { $0.player == player }
        if state.active.count < info.minPlayers {
            finish(&state, reason: .playersLeft)
            return []
        }
        // The one we were waiting for may have left.
        if allDone(state) { return endPlay(&state) }
        return []
    }
}
