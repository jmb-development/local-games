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
            return try apply(action, from: player, to: &state)
        case let .tick(elapsed):
            return tick(&state, elapsed: elapsed)
        case let .playerLeft(player):
            return playerLeft(player, state: &state)
        }
    }

    static func apply(_ action: Action, from player: PlayerID, to state: inout State) throws -> [GameEffect] {
        guard state.seats.contains(player) else { throw GameError.unknownPlayer }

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
        case .ready:
            return []

        case .tap:
            guard state.game == .greenLight else { throw wrongGame(state) }
            try requireWaiting(player, state)
            if state.isLive { return recordCorrect(player, &state) }
            return recordOut(player, &state)          // tapped on red

        case let .choose(index):
            switch state.spec {
            case let .oddOneOut(grid):
                guard (0..<gridCellCount).contains(index) else { throw GameError("Tap one of the pictures") }
                try requireWaiting(player, state)
                return index == grid.oddIndex ? recordCorrect(player, &state) : recordOut(player, &state)
            case let .quickMath(problem):
                guard problem.options.indices.contains(index) else { throw GameError("Tap one of the answers") }
                try requireWaiting(player, state)
                return index == problem.correctIndex ? recordCorrect(player, &state) : recordOut(player, &state)
            case let .colourWord(card):
                guard card.options.indices.contains(index) else { throw GameError("Tap one of the colours") }
                try requireWaiting(player, state)
                return index == card.correctIndex ? recordCorrect(player, &state) : recordOut(player, &state)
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
            guard entered.count == sequence.count else {
                throw GameError("Tap all \(sequence.count) colours, then send")
            }
            guard entered.allSatisfy({ (0..<simonPadCount).contains($0) }) else {
                throw GameError("That's not one of Simon's colours")
            }
            try requireWaiting(player, state)
            return entered == sequence ? recordCorrect(player, &state) : recordOut(player, &state)
        }
    }

    static func wrongGame(_ state: State) -> GameError {
        GameError("That move doesn't work in \(state.game.title)")
    }

    static func requireWaiting(_ player: PlayerID, _ state: State) throws {
        if state.answerOrder.contains(player) { throw GameError("You already answered this round") }
        if state.outPlayers.contains(player) { throw GameError("You're out this round — get ready for the next one") }
    }

    static func recordCorrect(_ player: PlayerID, _ state: inout State) -> [GameEffect] {
        state.answerOrder.append(player)
        if let since = state.liveSince {
            let t = clock() - since
            if t.isFinite { state.answerTimes[player] = (max(0, t) * 100).rounded() / 100 }
        }
        var effects: [GameEffect] = [.haptic(.success, players: [player])]
        if allDone(state) { effects += endPlay(&state) }
        return effects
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

    // MARK: - Time

    static func tick(_ state: inout State, elapsed: TimeInterval) -> [GameEffect] {
        guard state.phase != .finished else { return [] }
        state.clockStarted = true
        if elapsed.isFinite, elapsed > 0 { state.phaseElapsed += elapsed }
        let remaining = state.phaseLength - state.phaseElapsed
        // An early or stray tick only re-arms the timer for what is left.
        if remaining > timerTolerance { return [.scheduleTick(after: remaining)] }
        return advance(&state)
    }

    /// Moves to the next phase or play stage when its timer runs out.
    static func advance(_ state: inout State) -> [GameEffect] {
        switch state.phase {
        case .intro:
            return beginPlay(&state)
        case .play:
            return state.isLive ? endPlay(&state) : goLive(&state)
        case .results:
            if state.isLastRound {
                finish(&state, reason: .completed)
                return []
            }
            beginIntro(&state, round: state.roundIndex + 1)
            return [.scheduleTick(after: introSeconds)]
        case .finished:
            return []
        }
    }

    static func startTimer(_ state: inout State, _ seconds: TimeInterval) {
        state.phaseLength = seconds
        state.phaseElapsed = 0
    }

    // MARK: - Phases

    static func beginIntro(_ state: inout State, round: Int) {
        state.roundIndex = round
        state.phase = .intro
        state.isLive = false
        state.stage += 1
        state.spec = makeSpec(for: state.plan[round], rng: &state.rng)
        state.answerOrder = []
        state.answerTimes = [:]
        state.outPlayers = []
        state.taps = [:]
        state.liveSince = nil
        state.results = []
        startTimer(&state, introSeconds)
    }

    static func beginPlay(_ state: inout State) -> [GameEffect] {
        state.phase = .play
        state.isLive = false
        state.stage += 1
        switch state.spec {
        case let .greenLight(wait):
            startTimer(&state, wait)
            return [.scheduleTick(after: wait)]
        case let .simon(sequence):
            let watch = simonWatchSeconds(count: sequence.count)
            startTimer(&state, watch)
            return [.scheduleTick(after: watch)]
        case .oddOneOut, .quickMath, .colourWord, .tapFrenzy:
            return goLive(&state)
        }
    }

    static func goLive(_ state: inout State) -> [GameEffect] {
        state.isLive = true
        state.stage += 1
        state.liveSince = clock()
        let length = state.game.playSeconds + (state.game == .tapFrenzy ? frenzyGrace : 0)
        startTimer(&state, length)
        var effects: [GameEffect] = [.scheduleTick(after: length)]
        if state.game == .greenLight { effects.insert(.haptic(.heavy, players: []), at: 0) }
        return effects
    }

    static func endPlay(_ state: inout State) -> [GameEffect] {
        let lines = roundResults(state)
        for line in lines {
            state.scores[line.player, default: 0] += line.points
            if line.place == 1 { state.roundWins[line.player, default: 0] += 1 }
        }
        state.results = lines
        state.phase = .results
        state.isLive = false
        state.stage += 1
        let length = state.isLastRound ? finalResultsSeconds : resultsSeconds
        startTimer(&state, length)
        var effects: [GameEffect] = []
        let frenzyWinners = lines.filter { $0.place == 1 }.map(\.player)
        if state.game == .tapFrenzy, !frenzyWinners.isEmpty { effects.append(.haptic(.success, players: frenzyWinners)) }
        effects.append(.scheduleTick(after: length))
        return effects
    }

    static func finish(_ state: inout State, reason: EndReason) {
        state.phase = .finished
        state.isLive = false
        state.stage += 1
        state.endReason = reason
        startTimer(&state, 0)
    }

    /// Placings and points for the round that just ended, placed players first.
    static func roundResults(_ state: State) -> [ResultLine] {
        var placed: [ResultLine] = []
        var unplaced: [ResultLine] = []
        if state.game == .tapFrenzy {
            let counts = state.active.map { state.taps[$0] ?? 0 }
            for (player, n) in zip(state.active, counts) {
                if n > 0 {
                    let place = 1 + counts.filter { $0 > n }.count     // ties share a place
                    placed.append(ResultLine(player: player, place: place, points: points(forPlace: place),
                                             detail: "\(n) tap\(n == 1 ? "" : "s")"))
                } else {
                    unplaced.append(ResultLine(player: player, place: nil, points: 0, detail: "No taps"))
                }
            }
            placed = placed.enumerated().sorted { a, b in
                a.element.place == b.element.place ? a.offset < b.offset : (a.element.place ?? 0) < (b.element.place ?? 0)
            }.map(\.element)
        } else {
            let order = state.answerOrder.filter { state.active.contains($0) }
            for (i, player) in order.enumerated() {
                placed.append(ResultLine(player: player, place: i + 1, points: points(forPlace: i + 1),
                                         detail: state.answerTimes[player].map(timeText) ?? "Correct"))
            }
            for player in state.active where !order.contains(player) {
                let detail = state.outPlayers.contains(player) ? outText(state.game) : "Too slow"
                unplaced.append(ResultLine(player: player, place: nil, points: 0, detail: detail))
            }
        }
        return placed + unplaced
    }

    public static func points(forPlace place: Int) -> Int {
        pointsByPlace.indices.contains(place - 1) ? pointsByPlace[place - 1] : 0
    }

    /// "0.42 s".
    public static func timeText(_ seconds: TimeInterval) -> String {
        let hundredths = Int((max(0, min(seconds, 9_999)) * 100).rounded())
        let fraction = hundredths % 100
        return "\(hundredths / 100).\(fraction < 10 ? "0" : "")\(fraction) s"
    }

    static func outText(_ game: MicroGame) -> String {
        switch game {
        case .greenLight: return "Too early!"
        case .simon: return "Wrong order"
        case .oddOneOut: return "Wrong picture"
        case .quickMath, .colourWord, .tapFrenzy: return "Wrong answer"
        }
    }

    // MARK: - Leaving

    static func playerLeft(_ player: PlayerID, state: inout State) -> [GameEffect] {
        guard let index = state.active.firstIndex(of: player) else { return [] }
        state.active.remove(at: index)
        state.scores[player] = nil
        state.roundWins[player] = nil
        state.answerOrder.removeAll { $0 == player }
        state.answerTimes[player] = nil
        state.outPlayers.removeAll { $0 == player }
        state.taps[player] = nil
        state.results.removeAll { $0.player == player }
        guard state.phase != .finished else { return [] }
        if state.active.count < info.minPlayers {
            finish(&state, reason: .playersLeft)
            return []
        }
        // The one we were waiting for may have left.
        if allDone(state) { return endPlay(&state) }
        return []
    }
}
