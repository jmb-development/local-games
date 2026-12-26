import Foundation
import GameCore

extension PartyBoard {
    static func finish(_ state: inout State, reason: EndReason) {
        state.phase = .finished
        state.endReason = reason
        state.turn = nil
        state.ask = nil
        state.deadline = state.clock
    }

    /// Final places: spoons, then crumbs. Players who left are not ranked.
    public static func standings(_ state: State) -> [PlayerStanding] {
        var out: [PlayerStanding] = []
        var last: (rank: Int, standing: Int)?
        for (i, id) in ranking(state).enumerated() {
            let r = state.racer(id), standing = standing(state, id)
            let rank = last?.standing == standing ? last!.rank : i + 1
            last = (rank, standing)
            out.append(PlayerStanding(playerID: id, rank: rank, score: r.spoons, detail: detail(r)))
        }
        return out
    }

    /// "18 crumbs, 3 minigames won" (crumbs break ties).
    static func detail(_ r: Racer) -> String {
        func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
        return count(r.crumbs, "crumb", "crumbs") + ", " + count(r.minigameWins, "minigame", "minigames") + " won"
    }

    /// Golden spoons are what the score counts.
    public static let spoonUnit = ScoreUnit("Golden Spoon", "Golden Spoons")

    public static func result(_ state: State) -> GameResult? {
        guard state.phase == .finished else { return nil }
        let standings = standings(state)
        let top = standings.filter { $0.rank == 1 }
        let headline: String
        switch state.endReason {
        case .notEnoughPlayers?: headline = "Not enough players"
        case .playersLeft?:
            headline = top.count == 1 ? "\(name(state, top[0].playerID)) wins: everyone else left" : "Everyone else left"
        default:
            headline = top.count == 1 ? "\(name(state, top[0].playerID)) wins Placemat Party" : "It's a tie"
        }
        return GameResult(standings: standings, headline: headline, scoreUnit: spoonUnit)
    }
}
