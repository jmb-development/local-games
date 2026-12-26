import Foundation
import GameCore

extension WhoSaidIt {
    // MARK: - Reducer

    public static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(action, from: player):
            try validate(action, from: player, in: state)
            return apply(action, from: player, state: &state)
        case let .tick(elapsed):
            return tick(&state, elapsed: elapsed)
        case let .playerLeft(player):
            return playerLeft(player, state: &state)
        }
    }

    /// Throws for anything illegal. Never mutates.
    static func validate(_ action: Action, from player: PlayerID, in state: State) throws {
        guard state.phase != .gameOver else { throw GameError.gameOver }
        guard state.seats.contains(player) else { throw GameError.unknownPlayer }
        guard state.active.contains(player) else { throw GameError("You've left this game") }
        switch action {
        case .votePack:
            guard state.phase == .packVote else { throw GameError("The pack is already chosen") }
        case let .submit(text):
            guard state.phase == .writing else { throw GameError("Answers are closed") }
            guard !AnswerText.sanitize(text).isEmpty else { throw GameError("Write something first") }
        case .pass:
            guard state.phase == .writing else { throw GameError("Answers are closed") }
        case let .guess(answer, target):
            guard state.phase == .guessing else { throw GameError("It's not time to guess") }
            guard let card = state.answers.first(where: { $0.id == answer }) else { throw GameError("That answer is gone") }
            guard !card.authors.contains(player) else { throw GameError("That one's yours") }
            guard target != player else { throw GameError("Pick someone other than yourself") }
            guard state.active.contains(target) else { throw GameError("Pick someone who's still playing") }
        case .ready:
            guard state.phase == .reveal || state.phase == .roundEnd else { throw GameError("Nothing to wait for") }
        }
    }

    private static func apply(_ action: Action, from player: PlayerID, state: inout State) -> [GameEffect] {
        state.actionCounts[player, default: 0] += 1
        switch action {
        case let .votePack(pack):
            state.packVotes[player] = pack
        case let .submit(text):
            state.written[player] = AnswerText.sanitize(text)
            state.passed.remove(player)
        case .pass:
            state.written[player] = nil
            state.passed.insert(player)
        case let .guess(answer, target):
            state.guesses[player, default: [:]][answer] = target
        case .ready:
            state.ready.insert(player)
        }
        return advanceIfEveryoneActed(&state)
    }

    /// Ends the phase once every player still in the game has acted in it.
    private static func advanceIfEveryoneActed(_ state: inout State) -> [GameEffect] {
        guard state.phase != .gameOver else { return [] }
        let done = doneSet(state)
        guard state.active.allSatisfy({ done.contains($0) }) else { return [] }
        return advance(&state)
    }

    // MARK: - Time

    private static func tick(_ state: inout State, elapsed: TimeInterval) -> [GameEffect] {
        guard !state.finished else { return [] }
        // NaN and negative ticks are no time at all; anything longer than what is left (including +infinity) ends
        // the phase. Clamping keeps `phaseRemaining` finite, so the state always encodes.
        let step = elapsed.isNaN ? 0 : min(max(0, elapsed), max(0, state.phaseRemaining))
        state.phaseRemaining -= step
        if state.phaseRemaining > Timing.tolerance {
            // An early or stray tick: keep waiting for the real deadline.
            return [.scheduleTick(after: state.phaseRemaining)]
        }
        return advance(&state)
    }

    // MARK: - Phase changes

    /// Moves on from the current phase, whether everyone acted or time ran out.
    private static func advance(_ state: inout State) -> [GameEffect] {
        switch state.phase {
        case .packVote:
            return choosePack(&state) + startRound(1, state: &state)
        case .writing:
            return finishWriting(&state)
        case .guessing:
            state.answerIndex = 0
            return revealAnswer(&state)
        case .reveal:
            return nextReveal(after: state.answerIndex, state: &state)
        case .roundEnd:
            return startRound(state.round + 1, state: &state)
        case .gameOver:
            state.finished = true
            return []
        }
    }

    private static func enter(_ phase: Phase, state: inout State) -> [GameEffect] {
        state.phase = phase
        state.phaseSerial += 1
        state.ready = []
        let duration = Timing.duration(of: phase)
        state.phaseDuration = duration
        state.phaseRemaining = duration
        return [.scheduleTick(after: duration)]
    }

    /// Packs from mildest to cheekiest: ties go to the milder one.
    static let mildness: [Pack] = [.family, .mix, .catchUp, .spicy]

    /// Most votes wins and ties go to the milder pack. Embarrassing (`.spicy`) needs every player at the table to vote
    /// for it: one other vote, or one player who didn't vote, keeps it off, so three kids can't outvote a parent
    /// into it. Without it the other votes decide; no votes at all means Mix.
    static func choosePack(votes: [Pack], players: Int) -> Pack {
        var counts: [Pack: Int] = [:]
        for pack in votes { counts[pack, default: 0] += 1 }
        if let cheeky = counts[.spicy], cheeky < players || cheeky < votes.count { counts[.spicy] = nil }
        guard let top = counts.values.max() else { return .mix }
        return mildness.first { counts[$0] == top } ?? .mix
    }

    private static func choosePack(_ state: inout State) -> [GameEffect] {
        let pack = choosePack(votes: state.active.compactMap { state.packVotes[$0] }, players: state.active.count)
        state.pack = pack
        state.packVotes = [:]
        state.deck = state.rng.shuffled(Array(WhoSaidItPrompts.pool(for: pack).indices))
        return [.announce("\(pack.title) prompts it is")]
    }

    private static func startRound(_ round: Int, state: inout State) -> [GameEffect] {
        guard round <= state.roundCount else { return finish(&state) }
        state.round = round
        if state.deck.isEmpty, let pack = state.pack {
            state.deck = state.rng.shuffled(Array(WhoSaidItPrompts.pool(for: pack).indices))
        }
        state.promptIndex = state.deck.popLast()
        state.written = [:]
        state.passed = []
        state.answers = []
        state.answerIndex = 0
        state.guesses = [:]
        state.reveal = nil
        return enter(.writing, state: &state) + [.haptic(.light, players: state.active)]
    }

    /// Shuffles the answers into reveal order, or skips the round when there are too few to guess between.
    private static func finishWriting(_ state: inout State) -> [GameEffect] {
        let authors = state.active.filter { state.written[$0] != nil }
        guard authors.count >= minimumAnswers else {
            return [.announce("Not enough answers for that one. Next prompt!")] + startRound(state.round + 1, state: &state)
        }
        // Identical answers become one card with several writers (a jinx).
        var cards: [Answer] = []
        var cardForKey: [String: Int] = [:]
        for author in authors {
            let text = state.written[author] ?? ""
            let key = AnswerText.matchKey(text)
            if let i = cardForKey[key], !key.isEmpty {
                cards[i].coAuthors.append(author)
            } else {
                cardForKey[key] = cards.count
                cards.append(Answer(author: author, text: text))
            }
        }
        guard cards.count >= minimumAnswers || cards.contains(where: { !$0.coAuthors.isEmpty }) else {
            return [.announce("Not enough answers for that one. Next prompt!")] + startRound(state.round + 1, state: &state)
        }
        state.answers = state.rng.shuffled(cards).enumerated().map { i, card in
            var card = card
            card.id = i
            return card
        }
        return startGuessing(&state)
    }

    /// Every answer of the round at once: each player picks a writer for every card they didn't write. Nobody is
    /// revealed until guessing ends, so no reveal narrows down the next answer.
    private static func startGuessing(_ state: inout State) -> [GameEffect] {
        state.answerIndex = 0
        state.guesses = [:]
        state.reveal = nil
        _ = enter(.guessing, state: &state)
        let duration = Timing.guessing(answers: state.answers.count)
        state.phaseDuration = duration
        state.phaseRemaining = duration
        // Every card is shared by everyone still playing (one big jinx): nothing to guess, straight to the reveals.
        if state.active.allSatisfy({ finishedGuessing($0, state) }) { return advance(&state) }
        return [.scheduleTick(after: duration), .haptic(.light, players: state.active)]
    }

    /// Scores the current answer and shows who wrote it.
    private static func revealAnswer(_ state: inout State) -> [GameEffect] {
        guard state.answers.indices.contains(state.answerIndex) else { return endRound(&state) }
        let answer = state.answers[state.answerIndex]
        var lines: [GuessLine] = []
        var missed: [PlayerID] = []
        var authorPoints = 0
        let writers = answer.authors.filter { state.active.contains($0) }
        for player in state.active where !answer.authors.contains(player) {
            guard let pick = state.guesses[player]?[answer.id] else { missed.append(player); continue }
            let correct = answer.authors.contains(pick)
            lines.append(GuessLine(guesser: player, picked: pick, isCorrect: correct))
            if correct {
                state.scores[player, default: 0] += Points.correctGuess
                state.correctGuesses[player, default: 0] += 1
            } else {
                authorPoints += Points.perPlayerFooled
                for writer in writers { state.playersFooled[writer, default: 0] += 1 }
            }
        }
        for writer in writers { state.scores[writer, default: 0] += authorPoints }
        let reveal = Reveal(author: answer.author, text: answer.text, guesses: lines,
                            authorPoints: authorPoints, missed: missed,
                            coAuthors: answer.coAuthors.filter { state.active.contains($0) })
        state.reveal = reveal
        // No haptic from here: it would tell a player whether they were right before the writer is shown. Each phone
        // plays its own when its reveal gets there (`revealHaptic`).
        return enter(.reveal, state: &state)
    }

    /// The next writer to reveal, or the end of the round.
    private static func nextReveal(after index: Int, state: inout State) -> [GameEffect] {
        if index + 1 < state.answers.count {
            state.answerIndex = index + 1
            return revealAnswer(&state)
        }
        return endRound(&state)
    }

    /// The round summary, or the end of the match after the last round.
    private static func endRound(_ state: inout State) -> [GameEffect] {
        guard state.round < state.roundCount else { return finish(&state) }
        state.reveal = nil
        state.guesses = [:]
        return enter(.roundEnd, state: &state)
    }

    private static func finish(_ state: inout State) -> [GameEffect] {
        state.reveal = nil
        state.guesses = [:]
        state.written = [:]
        state.passed = []
        state.answers = []
        state.answerIndex = 0
        state.packVotes = [:]
        return enter(.gameOver, state: &state)
    }

    // MARK: - Departures

    private static func playerLeft(_ player: PlayerID, state: inout State) -> [GameEffect] {
        guard state.seats.contains(player), !state.departed.contains(player) else { return [] }
        state.departed.insert(player)
        state.active.removeAll { $0 == player }
        if state.phase == .gameOver {
            // The match was played to its end, so its scores stand. With too few players to go on, the results come
            // now, before the host ends the match its own way (`HostSession.playerLeftMatch`).
            if state.active.count < minimumActivePlayers { state.finished = true }
            return []
        }
        var effects: [GameEffect] = [.announce("\(name(state, player)) left the game")]

        if state.active.count < minimumActivePlayers {
            state.endedEarly = true
            _ = finish(&state)
            // The players who are left aren't kept waiting over scores they already know.
            state.finished = true
            return effects
        }

        state.packVotes[player] = nil
        state.written[player] = nil
        state.passed.remove(player)
        state.ready.remove(player)
        state.guesses[player] = nil

        if state.phase == .guessing {
            // Picks of someone who is gone are handed back, so those players can pick again.
            state.guesses = state.guesses.mapValues { $0.filter { $0.value != player } }
            // A shared (jinx) answer stays: the other writers can still tell the story.
            for i in state.answers.indices where state.answers[i].authors.contains(player) && state.answers[i].authors.count > 1 {
                if state.answers[i].author == player {
                    state.answers[i].author = state.answers[i].coAuthors.removeFirst()
                } else {
                    state.answers[i].coAuthors.removeAll { $0 == player }
                }
            }
        }
        if state.phase == .guessing || state.phase == .reveal {
            // Answers not revealed yet with no writer left are dropped: nobody could ask about them. During the
            // reveals guessing is over, so picks and writers stay as they were: a pick of the leaver on a card still
            // to come is scored as made (`revealAnswer` credits only writers still playing).
            let current = state.phase == .reveal ? state.answerIndex : -1
            let kept = state.answers.enumerated().filter { entry in
                entry.offset <= current || entry.element.authors.contains(where: state.active.contains)
            }
            state.answers = kept.map(\.element)
            if state.phase == .guessing && state.answers.isEmpty {
                return effects + endRound(&state)
            }
        }
        effects += advanceIfEveryoneActed(&state)
        return effects
    }
}
