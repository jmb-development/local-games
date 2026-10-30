import Foundation
import GameCore

extension Reflex {
    // MARK: - Public view

    public static func publicView(_ state: State) -> PublicView {
        PublicView(round: min(state.roundIndex + 1, max(1, state.plan.count)),
                   totalRounds: state.plan.count,
                   phase: state.phase,
                   game: state.game,
                   isLive: state.isLive,
                   stage: state.stage,
                   phaseDuration: phaseDuration(state),
                   challenge: challenge(state),
                   scoreboard: state.active.map { player in
                       ScoreLine(player: player, points: state.scores[player] ?? 0,
                                 mark: state.phase == .play ? mark(player, state) : nil)
                   },
                   results: state.phase == .results || state.phase == .finished ? state.results : [])
    }

    /// What clients count down from. Never reveals the red-light wait.
    static func phaseDuration(_ state: State) -> TimeInterval? {
        switch state.phase {
        case .intro:
            return introSeconds
        case .play:
            if state.isLive { return state.game.playSeconds }
            if case let .simon(sequence) = state.spec { return simonWatchSeconds(count: sequence.count) }
            return nil
        case .results:
            return state.phaseLength
        case .finished:
            return nil
        }
    }

    static func challenge(_ state: State) -> Challenge? {
        switch state.phase {
        case .intro:
            return nil
        case .finished where state.endReason != .completed && state.results.isEmpty:
            return nil
        case .play, .results, .finished:
            let reveal = state.phase != .play
            switch state.spec {
            case .greenLight: return .greenLight
            case let .oddOneOut(grid): return .oddOneOut(grid)
            case let .quickMath(problem):
                return .quickMath(question: problem.question, options: problem.options,
                                  answerIndex: reveal ? problem.correctIndex : nil)
            case let .colourWord(card): return .colourWord(card)
            case .tapFrenzy: return .tapFrenzy
            case let .simon(sequence): return .simon(sequence: sequence)
            }
        }
    }

    static func mark(_ player: PlayerID, _ state: State) -> Mark? {
        if state.answerOrder.contains(player) { return .answered }
        if state.outPlayers.contains(player) { return .out }
        return nil
    }

    // MARK: - Private view

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        guard state.active.contains(player) else { return PrivateView(status: .waiting, taps: 0) }
        return PrivateView(status: status(of: player, in: state), taps: state.taps[player] ?? 0)
    }

    static func status(of player: PlayerID, in state: State) -> RoundStatus {
        let order = state.answerOrder.filter { state.active.contains($0) }
        if let i = order.firstIndex(of: player) { return .answered(place: i + 1) }
        if state.outPlayers.contains(player) { return .out }
        return .waiting
    }

    // MARK: - Result

    public static func result(_ state: State) -> GameResult? {
        guard state.phase == .finished else { return nil }
        let players = state.active
        let points: [Int] = players.map { state.scores[$0] ?? 0 }
        var standings: [PlayerStanding] = []
        for (player, score) in zip(players, points) {
            let rank = 1 + points.filter { $0 > score }.count
            let wins = state.roundWins[player] ?? 0
            let detail: String? = wins > 0 ? "\(wins) round win\(wins == 1 ? "" : "s")" : nil
            standings.append(PlayerStanding(playerID: player, rank: rank, score: score, detail: detail))
        }
        // Stable: seat order within a shared rank.
        standings = standings.enumerated()
            .sorted { a, b in a.element.rank == b.element.rank ? a.offset < b.offset : a.element.rank < b.element.rank }
            .map { $0.element }
        return GameResult(standings: standings, headline: headline(state, standings: standings))
    }

    static func headline(_ state: State, standings: [PlayerStanding]) -> String {
        func name(_ id: PlayerID) -> String { state.names[id] ?? "A player" }
        let winners = standings.filter { $0.rank == 1 }.map(\.playerID)
        switch state.endReason {
        case .notEnoughPlayers:
            return "Reflex needs at least \(info.minPlayers) players"
        case .playersLeft:
            if let only = winners.first, standings.count == 1 { return "\(name(only)) wins — everyone else left!" }
            if standings.isEmpty { return "Everyone left" }
        case .completed, nil:
            break
        }
        if winners.count == 1, let w = winners.first { return "\(name(w)) has the fastest reflexes! ⚡️" }
        if winners.isEmpty { return "Game over" }
        return "It's a tie between \(listText(winners.map(name)))!"
    }

    /// "Ava", "Ava and Ben", "Ava, Ben and Cleo".
    static func listText(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }

    // MARK: - Automatic actions

    public static func makeLocalState(me: PlayerID, players: [PlayerInfo]) -> LocalState { LocalState() }

    /// Each client sends `.ready` exactly once, so the host's clock starts as soon as the match begins.
    public static func autoActions(local: inout LocalState, me: PlayerID,
                                   publicView: PublicView, privateView: PrivateView) -> [Action] {
        guard !local.sentReady, publicView.phase != .finished else { return [] }
        local.sentReady = true
        return [.ready]
    }
}
