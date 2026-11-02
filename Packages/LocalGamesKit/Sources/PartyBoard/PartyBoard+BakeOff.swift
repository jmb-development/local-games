import Foundation
import GameCore

/// End-of-game awards; three are drawn per match and revealed at the end (+1 Golden Spoon each).
public enum AwardKind: String, Codable, Sendable, Hashable, CaseIterable {
    case minigameMaestro, crumbBaron, globetrotter, fortuneHunter, bigSpender, duelist

    public var title: String {
        switch self {
        case .minigameMaestro: return "Minigame Maestro"
        case .crumbBaron: return "Crumb Baron"
        case .globetrotter: return "Globetrotter"
        case .fortuneHunter: return "Fortune Hunter"
        case .bigSpender: return "Big Spender"
        case .duelist: return "Duelist"
        }
    }

    public var blurb: String {
        switch self {
        case .minigameMaestro: return "Most minigame wins"
        case .crumbBaron: return "Most crumbs at the end"
        case .globetrotter: return "Hopped the most spaces"
        case .fortuneHunter: return "Opened the most Fortune Cookies"
        case .bigSpender: return "Spent the most crumbs"
        case .duelist: return "Won the most standoffs"
        }
    }

    public var symbol: String {
        switch self {
        case .minigameMaestro: return "trophy.fill"
        case .crumbBaron: return "crown.fill"
        case .globetrotter: return "figure.walk"
        case .fortuneHunter: return "questionmark.circle.fill"
        case .bigSpender: return "cart.fill"
        case .duelist: return "figure.fencing"
        }
    }

    func value(_ r: PartyBoard.Racer) -> Int {
        switch self {
        case .minigameMaestro: return r.minigameWins
        case .crumbBaron: return r.crumbs
        case .globetrotter: return r.moved
        case .fortuneHunter: return r.fortunes
        case .bigSpender: return r.spent
        case .duelist: return r.duelsWon
        }
    }
}

extension PartyBoard {
    // MARK: - Bake-off

    /// Sealed bids: the highest bid (at least 1) wins `stake` spoons and pays it into the Tip Jar; nobody else
    /// pays. Ties go to the tied bidder with fewer spoons, then by lot.
    static func resolveBakeOff(_ state: inout State) -> [GameEffect] {
        let stake = state.stake
        let lines = state.active.map { BidLine(player: $0, bid: state.bids[$0] ?? 0) }
        let top = lines.map(\.bid).max() ?? 0
        var winner: PlayerID?
        if top > 0 {
            let tied = lines.filter { $0.bid == top }.map(\.player)
            let fewest = tied.map { state.racer($0).spoons }.min() ?? 0
            let shortlist = tied.filter { state.racer($0).spoons == fewest }
            winner = shortlist.count == 1 ? shortlist[0] : state.rng.element(of: shortlist)
        }
        if let w = winner {
            let pay = min(top, state.racer(w).crumbs)
            state.racers[w]?.crumbs -= pay
            state.racers[w]?.spent += pay
            state.racers[w]?.spoons += stake
            state.jar += pay
        }
        state.bakeResult = BakeResult(bids: lines, winner: winner, stake: stake)
        setPhase(&state, .bakeResults, for: bakeResultsSeconds)
        if let w = winner { return [.haptic(.success, players: [w])] }
        return []
    }

    // MARK: - Awards and the end

    static func awardPrizes(_ state: inout State) {
        state.turn = nil
        state.mini = nil
        state.awards = state.awardPicks.map { kind in
            let values = state.active.map { ($0, kind.value(state.racer($0))) }
            let best = values.map(\.1).max() ?? 0
            let winners = best > 0 ? values.filter { $0.1 == best }.map(\.0) : []
            return AwardLine(kind: kind, winners: winners, value: best)
        }
        for line in state.awards {
            for w in line.winners { state.racers[w]?.spoons += 1 }
        }
        setPhase(&state, .awards, for: awardsSeconds)
    }

    static func finish(_ state: inout State, reason: EndReason) {
        state.phase = .finished
        state.endReason = reason
        state.turn = nil
        state.deadline = state.clock
    }

    /// Final places: spoons, then crumbs. Players who left are not ranked.
    public static func standings(_ state: State) -> [PlayerStanding] {
        let ids = state.active
        let sorted = ids.enumerated().sorted { a, b in
            let ra = state.racer(a.element), rb = state.racer(b.element)
            if ra.spoons != rb.spoons { return ra.spoons > rb.spoons }
            if ra.crumbs != rb.crumbs { return ra.crumbs > rb.crumbs }
            return a.offset < b.offset
        }.map(\.element)
        var out: [PlayerStanding] = []
        var rank = 0
        var last: (Int, Int)?
        for (i, id) in sorted.enumerated() {
            let r = state.racer(id)
            if last == nil || last! != (r.spoons, r.crumbs) { rank = i + 1; last = (r.spoons, r.crumbs) }
            out.append(PlayerStanding(playerID: id, rank: rank, score: r.spoons, detail: detail(r)))
        }
        return out
    }

    /// What a Golden Spoon total is made of: "18 crumbs, 2 recipes, 3 minigames won" (crumbs break ties).
    static func detail(_ r: Racer) -> String {
        func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
        return [count(r.crumbs, "crumb", "crumbs"), count(r.recipesDone, "recipe", "recipes"),
                count(r.minigameWins, "minigame", "minigames") + " won"].joined(separator: ", ")
    }

    /// Golden Spoons are what the score counts.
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
            headline = top.count == 1 ? "\(name(state, top[0].playerID)) wins Placemat Party!" : "It's a tie at the table!"
        }
        return GameResult(standings: standings, headline: headline, scoreUnit: spoonUnit)
    }
}
