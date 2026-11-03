import Foundation
import GameCore

extension PartyBoard {
    // MARK: - Minigame flow
    //
    // intro card (`miniIntroSeconds`) → play (the game's `duration`, plus `lateInputGrace` for games measured on
    // the phones; it ends early when `isFinished`) → results (`miniResultsSeconds`, placement pays crumbs) →
    // a bake-off on bake-off rounds, else the next round.

    /// How many of the latest minigames a refilled bag keeps for last.
    static let recentMinigames = 5

    /// Draws the next minigame: the bag is a shuffled pool used up without repeats, then refilled with the
    /// games played lately moved to the back. From the bag it takes the first game whose style differs from
    /// the last one's (no two timing games in a row), when there is one.
    static func drawMinigame(_ state: inout State) -> MinigameKind {
        var history = state.miniHistory
        if history.isEmpty, let last = state.mini?.kind { history = [last] }
        let recent = Set(history.suffix(recentMinigames))
        if state.miniBag.isEmpty {
            let bag = state.rng.shuffled(MinigameKind.allCases)
            state.miniBag = bag.filter { !recent.contains($0) } + bag.filter { recent.contains($0) }
        }
        let lastStyle = history.last?.style
        let index = state.miniBag.firstIndex { $0.style != lastStyle && !recent.contains($0) }
            ?? state.miniBag.firstIndex { !recent.contains($0) }
            ?? 0
        let kind = state.miniBag.remove(at: index)
        state.miniHistory.append(kind)
        return kind
    }

    static func startMinigame(_ state: inout State) -> [GameEffect] {
        let kind = drawMinigame(&state)
        state.turn = nil
        state.path = []
        state.miniSeq += 1
        state.miniResults = []
        state.mini = MiniState(kind: kind, players: state.active, rng: &state.rng)
        setPhase(&state, .miniIntro, for: miniIntroSeconds)
        return []
    }

    static func startMinigamePlay(_ state: inout State) {
        guard let mini = state.mini else { return }
        state.miniStart = state.clock
        let grace = mini.kind.isRealtime ? 0 : lateInputGrace
        setPhase(&state, .miniPlay, for: mini.game.duration + grace)
    }

    static func tickMinigame(_ state: inout State, dt: TimeInterval) -> [GameEffect] {
        guard state.mini != nil else { return endMinigame(&state) }
        let elapsed = state.clock - state.miniStart
        if state.mini?.kind.isRealtime == true {
            // Sub-step long ticks so fast bodies don't tunnel through each other.
            let steps = max(1, Int((dt / 0.05).rounded(.up)))
            let h = dt / Double(steps)
            for i in 0..<steps {
                let t = elapsed - dt + h * Double(i + 1)
                state.mini?.update { $0.tick(dt: h, elapsed: t, rng: &state.rng) }
            }
        }
        let finished = state.mini?.game.isFinished(elapsed: elapsed) ?? true
        if finished || state.clock >= state.deadline { return endMinigame(&state) }
        return []
    }

    static func miniInput(_ state: inout State, _ input: MiniInput, from player: PlayerID) throws -> [GameEffect] {
        guard state.mini != nil else { return [] }
        let elapsed = state.clock - state.miniStart
        try state.mini?.update { try $0.apply(input, from: player, elapsed: elapsed) }
        if case .stick = input { return [] }
        if state.mini?.game.isFinished(elapsed: elapsed) == true { return endMinigame(&state) }
        return []
    }

    static func endMinigame(_ state: inout State) -> [GameEffect] {
        guard let mini = state.mini else {
            setPhase(&state, .miniResults, for: miniResultsSeconds)
            return []
        }
        let outcomes = mini.game.outcomes()
        state.miniResults = rank(outcomes, order: state.active)
        for line in state.miniResults {
            state.racers[line.player]?.crumbs += line.crumbs
            if line.place == 1 { state.racers[line.player]?.minigameWins += 1 }   // a non-score never places 1st
        }
        // The results show the game as it ended.
        state.miniFrozen = min(state.clock - state.miniStart, mini.game.duration)
        setPhase(&state, .miniResults, for: miniResultsSeconds)
        let winners = state.miniResults.filter { $0.place == 1 }.map(\.player)
        return winners.isEmpty ? [] : [.haptic(.success, players: winners)]
    }

    /// Places by score (higher is better, equal scores share a place) and the crumbs each place pays. A player
    /// who didn't score at all (`MiniOutcome.failed`: no answer, a wrong one, a popped bubble…) shares last place
    /// and its pay, so an all-zero round is nobody's win rather than everybody's.
    static func rank(_ outcomes: [PlayerID: MiniOutcome], order: [PlayerID]) -> [MiniResultLine] {
        let players = order.filter { outcomes[$0] != nil }
        let sorted = players.enumerated().sorted { a, b in
            let oa = outcomes[a.element]!, ob = outcomes[b.element]!
            if oa.failed != ob.failed { return ob.failed }
            return oa.score == ob.score ? a.offset < b.offset : oa.score > ob.score
        }.map(\.element)
        let lastPlace = max(1, players.count)
        var lines: [MiniResultLine] = []
        var place = 0
        var last: Double?
        for (i, id) in sorted.enumerated() {
            let o = outcomes[id]!
            if o.failed {
                place = lastPlace
            } else if o.score != last {
                place = i + 1
                last = o.score
            }
            let pay = minigamePayout[min(place - 1, minigamePayout.count - 1)]
            lines.append(MiniResultLine(player: id, place: place, crumbs: pay, detail: o.detail))
        }
        return lines
    }

    static func afterMinigame(_ state: inout State) -> [GameEffect] {
        if state.isBakeOffRound {
            state.bids = [:]
            state.bakeResult = nil
            setPhase(&state, .bakeOff, for: bidTimeout)
            return []
        }
        return nextRound(&state)
    }
}
