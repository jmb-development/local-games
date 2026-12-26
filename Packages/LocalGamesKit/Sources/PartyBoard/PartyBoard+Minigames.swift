import Foundation
import GameCore

extension PartyBoard {
    // MARK: - Minigame flow
    //
    // intro card → play (the game's `duration`, plus `lateInputGrace` for tapping games; it ends early when
    // `isFinished`) → results, which pay crumbs → the next round.

    static let teamGames: [MinigameKind] = [.noodleTug, .crumbGrab, .icingSplat, .kickOff]

    /// The games a table with no teams draws from: tug only where the sides are worth having, and a kickabout only one against
    /// one, since a goalkeeper short is no match.
    static func openGames(players: Int) -> [MinigameKind] {
        MinigameKind.pool.filter {
            switch $0 {
            case .noodleTug: return players == 2 || players % 2 == 1
            case .kickOff: return players == 2
            default: return true
            }
        }
    }

    /// Red against blue when as many landed on one colour as on the other.
    static func drawTeams(_ state: State) -> [[PlayerID]]? {
        guard state.active.count >= 4 else { return nil }
        let red = state.active.filter { state.racer($0).side == .red }
        let blue = state.active.filter { state.racer($0).side != .red }
        return red.count == blue.count ? [red, blue] : nil
    }

    /// One against everyone, when just one landed on their colour: about every other time, and not two rounds running.
    static func drawSolo(_ state: inout State) -> [[PlayerID]]? {
        guard state.active.count >= 3, state.miniHistory.last != .rollingPin else { return nil }
        let red = state.active.filter { state.racer($0).side == .red }
        let blue = state.active.filter { state.racer($0).side != .red }
        guard let solo = red.count == 1 ? red : blue.count == 1 ? blue : nil, state.rng.int(in: 0...1) == 0 else { return nil }
        return [solo, state.active.filter { !solo.contains($0) }]
    }

    /// Draws from the games played least lately: never the last one again while there is another.
    static func drawMinigame(_ state: inout State) -> MinigameKind {
        let pool = state.teams == nil ? openGames(players: state.active.count) : teamGames
        let plays = pool.map { kind in state.miniHistory.filter { $0 == kind }.count }
        let last = state.miniHistory.last
        let fresh = zip(pool, plays).filter { $0.0 != last }
        let fewest = fresh.map(\.1).min() ?? 0
        let kind = state.rng.element(of: fresh.filter { $0.1 == fewest }.map(\.0)) ?? pool[0]
        state.miniHistory.append(kind)
        return kind
    }

    static func startMinigame(_ state: inout State) -> [GameEffect] {
        state.teams = drawTeams(state)
        let isNew = Set(state.miniHistory), kind: MinigameKind
        if state.teams == nil, let sides = drawSolo(&state) {
            state.teams = sides
            kind = .rollingPin
            state.miniHistory.append(kind)
        } else {
            kind = drawMinigame(&state)
        }
        state.turn = nil
        state.path = []
        begin(kind, &state, intro: isNew.contains(kind) ? miniIntroAgainSeconds : miniIntroSeconds)
        return []
    }

    static func begin(_ kind: MinigameKind, _ state: inout State, intro: TimeInterval) {
        state.miniSeq += 1
        state.miniResults = []
        // Whoever is behind on the board is at the front of the grid.
        let players = kind == .lapDash ? ranking(state).reversed() : state.active
        state.mini = MiniState(kind: kind, players: players, teams: state.teams, rng: &state.rng)
        setPhase(&state, .miniIntro, for: intro)
    }

    /// After the last round: everyone up the cake for one more golden spoon.
    static func startClimb(_ state: inout State) -> [GameEffect] {
        state.teams = nil
        state.turn = nil
        state.path = []
        state.trickIn = nil   // set off on the last turn: there is no next one
        state.miniHistory.append(.cakeClimb)
        begin(.cakeClimb, &state, intro: miniIntroSeconds)
        // The further behind, the higher up they start.
        if case var .cakeClimb(cake)? = state.mini {
            cake.giveHeadStarts(ranking(state))
            state.mini = .cakeClimb(cake)
        }
        return [.haptic(.success, players: [])]
    }

    static func startMinigamePlay(_ state: inout State) {
        guard let mini = state.mini else { return }
        state.miniStart = state.clock
        setPhase(&state, .miniPlay, for: mini.game.duration + (mini.kind.isRealtime ? 0 : lateInputGrace))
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
        state.miniResults = state.teams.map { rank(outcomes, teams: $0, addsUp: mini.kind == .crumbGrab) } ?? rank(outcomes, order: state.active)
        for line in state.miniResults {
            state.racers[line.player]?.crumbs += line.crumbs
            if line.place == 1 { state.racers[line.player]?.minigameWins += 1 }   // a non-score never places 1st
        }
        if mini.kind == .cakeClimb, let first = state.miniResults.firstIndex(where: { $0.place == 1 }) {
            state.miniResults[first].spoon = true
            state.racers[state.miniResults[first].player]?.spoons += 1
        }
        // The results show the game as it ended.
        state.miniFrozen = min(state.clock - state.miniStart, mini.game.duration)
        setPhase(&state, .miniResults, for: miniResultsSeconds)
        let winners = state.miniResults.filter { $0.place == 1 }.map(\.player)
        return winners.isEmpty ? [] : [.haptic(.success, players: winners)]
    }

    /// Places by score (higher is better, equal scores share a place) and the crumbs each place pays. A player
    /// who didn't score at all (`MiniOutcome.failed`) shares last place and its pay, so an all-zero round is
    /// nobody's win rather than everybody's.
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

    /// Two teams: everyone on one is paid the same. Their members' own scores are added up (`addsUp`), or each already has the
    /// whole team's, which doesn't count for less when one of them has left. A team with nobody left loses.
    static func rank(_ outcomes: [PlayerID: MiniOutcome], teams: [[PlayerID]], addsUp: Bool) -> [MiniResultLine] {
        let scores = teams.map { $0.compactMap { outcomes[$0] }.map { $0.failed ? 0 : $0.score } }
        let isAlone = scores.filter { !$0.isEmpty }.count == 1
        let totals = scores.map { isAlone ? ($0.isEmpty ? 0 : 1) : addsUp ? $0.reduce(0, +) : $0.max() ?? 0 }
        let best = totals.max() ?? 0
        let draw = Set(totals).count == 1, pay = teamPayout
        return teams.indices.sorted { totals[$0] > totals[$1] }.flatMap { t in
            teams[t].compactMap { id in
                outcomes[id].map {
                    let won = totals[t] == best && best > 0
                    return MiniResultLine(player: id, place: won ? 1 : 2, crumbs: draw ? pay.draw : won ? pay.win : pay.lose,
                                          detail: $0.detail)
                }
            }
        }
    }
}
