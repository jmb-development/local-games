import Foundation
import GameCore

extension Sketch {
    public static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(action, from: player):
            return try act(action, from: player, state: &state)
        case let .tick(elapsed):
            return tick(&state, elapsed: elapsed)
        case let .playerLeft(player):
            return playerLeft(player, state: &state)
        }
    }

    // MARK: - Actions (validate first, mutate second)

    private static func act(_ action: Action, from player: PlayerID, state: inout State) throws -> [GameEffect] {
        guard !state.isOver else { throw GameError.gameOver }
        guard state.seats.contains(player), !state.departed.contains(player) else { throw GameError.unknownPlayer }
        let isDrawer = currentDrawer(state) == player

        switch action {
        case let .choose(index):
            guard state.phase == .choosing else { throw GameError("The word is already chosen") }
            guard isDrawer else { throw GameError("Only the drawer picks the word") }
            guard state.options.indices.contains(index) else { throw GameError("No such word") }
            return startDrawing(&state, with: state.options[index])

        case let .ink(chunk):
            try requireDrawing(state, isDrawer: isDrawer)
            if let why = state.page.rejection(for: chunk) { throw GameError(why) }
            state.page.apply(chunk)
            return []

        case let .undo(strokeID):
            try requireDrawing(state, isDrawer: isDrawer)
            guard state.page.strokes.contains(where: { $0.id == strokeID }) else { throw GameError("Nothing to undo") }
            state.page.undo(strokeID)
            return []

        case .clear:
            try requireDrawing(state, isDrawer: isDrawer)
            guard !state.page.strokes.isEmpty else { throw GameError("The page is already blank") }
            state.page.clear()
            return []

        case let .award(target):
            try requireDrawing(state, isDrawer: isDrawer)
            guard guessers(state).contains(target) else { throw GameError("They aren't guessing this round") }
            guard !state.solves.contains(where: { $0.player == target }) else { throw GameError("\(name(state, target)) already got it") }
            return solve(target, saidOutLoud: true, state: &state)

        case let .revoke(target):
            try requireDrawing(state, isDrawer: isDrawer)
            guard let i = state.solves.firstIndex(where: { $0.player == target }) else {
                throw GameError("\(name(state, target)) hasn't got it yet")
            }
            state.solves.remove(at: i)
            addFeed(.revoke, player: target, text: nil, state: &state)
            return [.haptic(.warning, players: [target])]

        case .giveUp:
            try requireDrawing(state, isDrawer: isDrawer)
            return endRound(&state, note: "\(name(state, player)) gave up")

        case .next:
            guard state.phase == .reveal else { throw GameError("The round isn't over yet") }
            guard !state.ready.contains(player) else { return [] }
            state.ready.insert(player)
            return active(state).allSatisfy(state.ready.contains) ? nextRound(&state) : []

        case let .guess(text):
            guard state.phase == .drawing else { throw GameError("No one is drawing right now") }
            guard !isDrawer else { throw GameError("No guessing your own word!") }
            guard !state.solves.contains(where: { $0.player == player }) else { throw GameError("You've already got it") }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count <= Rules.guessLength else { throw GameError("That guess is too long") }
            guard !GuessMatcher.normalise(trimmed).isEmpty else { throw GameError("Type a guess first") }
            guard state.guessCounts[player, default: 0] < Rules.guessesPerRound else { throw GameError("That's a lot of guesses. Try saying it out loud!") }
            guard let word = state.word else { throw GameError("No one is drawing right now") }

            state.guessCounts[player, default: 0] += 1
            let match = GuessMatcher.match(trimmed, word: word.word)
            state.feedSerial += 1
            state.feedback[player] = GuessFeedback(serial: state.feedSerial, match: match)
            switch match {
            case .correct:
                return solve(player, saidOutLoud: false, state: &state)
            case .close:
                addFeed(.close, player: player, text: nil, state: &state)
                return [.haptic(.warning, players: [player])]
            case .wrong:
                addFeed(.guess, player: player, text: String(trimmed.prefix(Rules.feedTextLength)), state: &state)
                return []
            }
        }
    }

    private static func requireDrawing(_ state: State, isDrawer: Bool) throws {
        guard state.phase == .drawing else { throw GameError("No one is drawing right now") }
        guard isDrawer else { throw GameError("Only the drawer can do that") }
    }

    /// Records a correct guess and ends the round once every guesser has it.
    private static func solve(_ player: PlayerID, saidOutLoud: Bool, state: inout State) -> [GameEffect] {
        let tier = state.word?.tier ?? .easy
        let points = Rules.guessPoints(remaining: state.remaining, duration: state.phaseDuration, tier: tier)
        state.solves.append(Solve(player: player, points: points, saidOutLoud: saidOutLoud))
        addFeed(saidOutLoud ? .award : .correct, player: player, text: nil, state: &state)
        var effects: [GameEffect] = [.haptic(.success, players: [player])]
        if let drawer = currentDrawer(state) { effects.append(.haptic(.light, players: [drawer])) }
        if allGuessersSolved(state) {
            effects += endRound(&state, note: guessers(state).count > 1 ? "Everyone got it!" : nil)
        }
        return effects
    }

    static func allGuessersSolved(_ state: State) -> Bool {
        let solved = Set(state.solves.map(\.player))
        let remaining = guessers(state)
        return !remaining.isEmpty && remaining.allSatisfy { solved.contains($0) }
    }

    static func addFeed(_ kind: FeedKind, player: PlayerID, text: String?, state: inout State) {
        state.feedSerial += 1
        state.feed.append(FeedEntry(serial: state.feedSerial, player: player, kind: kind, text: text))
        if state.feed.count > Rules.feedLength { state.feed.removeFirst(state.feed.count - Rules.feedLength) }
    }

    // MARK: - Time

    private static func tick(_ state: inout State, elapsed: TimeInterval) -> [GameEffect] {
        guard !state.isOver else { return [] }
        // NaN and negative ticks are no time; anything longer than what is left ends the phase.
        let step = elapsed.isNaN ? 0 : min(max(0, elapsed), max(0, state.remaining))
        state.remaining -= step
        if state.phase == .drawing { updateHints(&state) }
        if state.remaining > Timing.tolerance {
            return [.scheduleTick(after: min(Timing.tickInterval, state.remaining))]
        }
        switch state.phase {
        case .choosing:
            // Time's up: pick one of the words for the drawer.
            let pick = state.rng.element(of: state.options) ?? state.options.first
            guard let pick else { return nextRound(&state) }
            return startDrawing(&state, with: pick)
        case .drawing:
            return endRound(&state, note: state.solves.isEmpty ? "Time's up" : nil)
        case .reveal:
            return nextRound(&state)
        case .gameOver:
            return []
        }
    }

    /// One hint letter at half time and a second at three quarters (for words long enough to spare them).
    static func updateHints(_ state: inout State) {
        guard state.phaseDuration > 0 else { return }
        let elapsedFraction = 1 - state.remaining / state.phaseDuration
        let due = (elapsedFraction >= 0.5 ? 1 : 0) + (elapsedFraction >= 0.75 ? 1 : 0)
        state.hintsShown = min(max(state.hintsShown, due), state.hintPlan.count)
    }

    static func hintCount(letters: Int) -> Int { letters >= 7 ? 2 : (letters >= 4 ? 1 : 0) }

    // MARK: - Phase machine

    @discardableResult
    static func enter(_ phase: Phase, duration: TimeInterval, state: inout State) -> [GameEffect] {
        state.phase = phase
        state.phaseSerial += 1
        state.phaseDuration = duration
        state.remaining = duration
        return phase == .gameOver ? [] : [.scheduleTick(after: min(Timing.tickInterval, duration))]
    }

    /// Starts the round at `roundIndex` (skipping drawers who left), or ends the game.
    @discardableResult
    static func startRound(_ state: inout State) -> [GameEffect] {
        while state.order.indices.contains(state.roundIndex), state.departed.contains(state.order[state.roundIndex]) {
            state.roundIndex += 1
        }
        guard state.order.indices.contains(state.roundIndex), active(state).count >= 2 else {
            return endGame(&state, note: active(state).count < 2 ? "Not enough players left" : nil)
        }
        state.options = SketchTier.allCases.map { drawWord($0, state: &state) }
        state.word = nil
        state.page = SketchPage(lastStrokeID: state.page.lastStrokeID)
        state.solves = []
        state.feed = []
        state.guessCounts = [:]
        state.feedback = [:]
        state.hintPlan = []
        state.hintsShown = 0
        var effects = enter(.choosing, duration: Timing.choosing, state: &state)
        if let drawer = currentDrawer(state) { effects.append(.haptic(.heavy, players: [drawer])) }
        return effects
    }

    private static func drawWord(_ tier: SketchTier, state: inout State) -> WordOption {
        let list = SketchWords.words(tier)
        if state.decks[tier.rawValue].isEmpty { state.decks[tier.rawValue] = state.rng.shuffled(Array(list.indices)) }
        let index = state.decks[tier.rawValue].removeLast()
        return WordOption(word: list[index], tier: tier)
    }

    private static func startDrawing(_ state: inout State, with option: WordOption) -> [GameEffect] {
        state.word = option
        state.options = []
        let letters = GuessMatcher.letterIndices(option.word)
        state.hintPlan = Array(state.rng.shuffled(letters).prefix(hintCount(letters: letters.count)))
        state.hintsShown = 0
        var effects = enter(.drawing, duration: Timing.drawing, state: &state)
        effects.append(.haptic(.light, players: guessers(state)))
        return effects
    }

    /// Banks this round's points and shows the word.
    static func endRound(_ state: inout State, note: String?) -> [GameEffect] {
        guard let drawer = currentDrawer(state), let word = state.word else { return nextRound(&state) }
        state.page.finishLive()
        for solve in state.solves { state.scores[solve.player, default: 0] += solve.points }
        // A drawer who left mid-round doesn't score for it.
        let drawerPoints = state.departed.contains(drawer) ? 0 : Rules.drawerPoints(solvers: state.solves.count)
        state.scores[drawer, default: 0] += drawerPoints
        state.lastSummary = RoundSummary(round: state.roundIndex + 1, drawer: drawer, word: word.word, tier: word.tier,
                                         drawerPoints: drawerPoints, solves: state.solves, note: note)
        state.ready = []
        var effects = enter(.reveal, duration: Timing.reveal, state: &state)
        effects.append(.haptic(state.solves.isEmpty ? .warning : .medium, players: []))
        return effects
    }

    private static func nextRound(_ state: inout State) -> [GameEffect] {
        state.roundIndex += 1
        return startRound(&state)
    }

    @discardableResult
    static func endGame(_ state: inout State, note: String?) -> [GameEffect] {
        state.page.finishLive()
        state.isOver = true
        state.endNote = note
        state.options = []
        enter(.gameOver, duration: 0, state: &state)
        return note.map { [.announce($0)] } ?? []
    }

    // MARK: - Departures

    private static func playerLeft(_ player: PlayerID, state: inout State) -> [GameEffect] {
        guard state.seats.contains(player), !state.departed.contains(player), !state.isOver else { return [] }
        let wasDrawer = currentDrawer(state) == player
        state.departed.insert(player)
        state.feedback[player] = nil
        let who = name(state, player)
        if active(state).count < 2 {
            return endGame(&state, note: "\(who) left. Not enough players to keep going.")
        }
        switch state.phase {
        case .choosing where wasDrawer:
            return [.announce("\(who) left, so the next player draws.")] + nextRound(&state)
        case .drawing where wasDrawer:
            let word = state.word?.word ?? ""
            return [.announce("\(who) left. The word was \"\(word)\".")] + endRound(&state, note: "\(who) left")
        case .drawing:
            var effects: [GameEffect] = [.announce("\(who) left the game.")]
            if allGuessersSolved(state) { effects += endRound(&state, note: "Everyone got it!") }
            return effects
        case .reveal:
            state.ready.remove(player)
            var effects: [GameEffect] = [.announce("\(who) left the game.")]
            if active(state).allSatisfy(state.ready.contains) { effects += nextRound(&state) }
            return effects
        case .choosing, .gameOver:
            return [.announce("\(who) left the game.")]
        }
    }
}
