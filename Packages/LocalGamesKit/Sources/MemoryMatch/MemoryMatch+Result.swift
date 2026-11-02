import Foundation
import GameCore

extension MemoryMatch {
    /// Non-nil after the celebration that follows the last pair, or as soon as nobody is left at the table.
    public static func result(_ state: State) -> GameResult? {
        guard state.finished || everyoneLeft(state) else { return nil }
        let complete = isComplete(state)
        if state.seats.count == 1, let solo = state.seats.first {
            return soloResult(state, player: solo, complete: complete)
        }

        // Most pairs first; equal pairs share a rank (1, 1, 3…). Ties keep seat order.
        let order = state.seats.enumerated().sorted { a, b in
            let pa = state.scores[a.element] ?? 0, pb = state.scores[b.element] ?? 0
            return pa == pb ? a.offset < b.offset : pa > pb
        }.map(\.element)
        var standings: [PlayerStanding] = []
        var rank = 0
        var lastPairs: Int?
        for (i, player) in order.enumerated() {
            let pairs = state.scores[player] ?? 0
            if pairs != lastPairs { rank = i + 1; lastPairs = pairs }
            // The pair count is the score ("3 pairs"), so the detail only notes an early exit.
            let detail: String? = state.departed.contains(player) ? "Left early" : nil
            standings.append(PlayerStanding(playerID: player, rank: rank, score: pairs, detail: detail))
        }
        return GameResult(standings: standings, headline: headline(state, standings: standings, complete: complete),
                          scoreUnit: ScoreUnit("pair", "pairs"))
    }

    private static func soloResult(_ state: State, player: PlayerID, complete: Bool) -> GameResult {
        let found = state.scores[player] ?? 0
        let total = state.tiles.count / 2
        let headline = complete ? "Done in \(movesText(state.moves))" : "Stopped after \(movesText(state.moves))"
        let detail = complete ? "All \(total) pairs found" : "\(found) of \(total) pairs found"
        return GameResult(standings: [PlayerStanding(playerID: player, rank: 1, score: state.moves, detail: detail)],
                          headline: headline, scoreUnit: ScoreUnit("move", "moves"))
    }

    private static func headline(_ state: State, standings: [PlayerStanding], complete: Bool) -> String {
        guard complete else { return "Everyone left the game" }
        let winners = standings.filter { $0.rank == 1 }
        let pairs = winners.first?.score ?? 0
        if winners.count == 1, let w = winners.first {
            return "\(name(w.playerID, in: state)) wins with \(pairsText(pairs))!"
        }
        return "\(listText(winners.map { name($0.playerID, in: state) })) tie with \(pairsText(pairs)) each!"
    }

    /// "1 pair", "4 pairs".
    static func pairsText(_ n: Int) -> String { n == 1 ? "1 pair" : "\(n) pairs" }

    /// "1 move", "23 moves".
    static func movesText(_ n: Int) -> String { n == 1 ? "1 move" : "\(n) moves" }

    /// "Ava", "Ava and Ben", "Ava, Ben and Cleo".
    static func listText(_ names: [String]) -> String {
        switch names.count {
        case 0: return "Nobody"
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
    }
}
