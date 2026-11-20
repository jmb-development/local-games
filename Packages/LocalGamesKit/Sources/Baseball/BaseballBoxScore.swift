import Foundation
import GameCore

// MARK: - Box score and player of the game (on the results screen)

extension Baseball {
    /// Runs in each half-inning, `[team][inning - 1]`, for every inning played (at least `innings`): the closed
    /// halves from `State.line`; the half under way when the game ended (a team left) with the runs it had
    /// scored, 0 included, once the match had started (a pitch was thrown); nil for a half not played (the bottom
    /// of the last inning when the home side was already ahead, or every half of a match left before its first
    /// pitch). Each team's numbers add up to its runs on the scoreboard.
    public static func lineScore(_ state: State) -> [[Int?]] {
        let count = max(innings, state.inning)
        let open = 2 * (state.inning - 1) + state.half
        let started = state.pitchNumber > 0 || !state.line.isEmpty
        return (0..<2).map { team in
            (0..<count).map { inning in
                let index = 2 * inning + team
                if index < state.line.count { return state.line[index] }
                if index == open, index == state.line.count, started { return state.halfRuns }
                return nil
            }
        }
    }

    /// The results screen's box score: the runs by inning with each team's runs and hits, then each team's
    /// batters (at-bats, hits, home runs, runs batted in, strikeouts) in seat order with the team's totals.
    public static func boxScore(_ state: State) -> [ResultTable] {
        let lines = lineScore(state)
        let innings = lines.first?.count ?? 0
        var tables: [ResultTable] = []
        var teamRows: [ResultTable.Row] = []
        for team in 0..<2 where state.teams.indices.contains(team) {
            let hits = state.teams[team].reduce(0) { $0 + (state.stats[$1]?.hits ?? 0) }
            let cells = lines[team].map { $0.map(String.init) ?? "X" } + ["\(state.runs[team])", "\(hits)"]
            let byInning = lines[team].map { $0.map(String.init) ?? "not played" }.joined(separator: ", ")
            let spoken = "\(teamNames[team]), \(plural(state.runs[team], "run")), \(plural(hits, "hit")). "
                + "By inning: \(byInning)"
            teamRows.append(ResultTable.Row(label: teamNames[team], cells: cells, spoken: spoken))
        }
        tables.append(ResultTable(title: "Runs by inning",
                                  columns: (1...max(innings, 1)).map(String.init) + ["R", "H"],
                                  spokenColumns: (1...max(innings, 1)).map { "Inning \($0)" } + ["Runs", "Hits"],
                                  rows: teamRows))
        for team in 0..<2 where state.teams.indices.contains(team) {
            var rows: [ResultTable.Row] = []
            var total = BatterStats()
            for id in state.teams[team] {
                let s = state.stats[id] ?? BatterStats()
                rows.append(ResultTable.Row(label: id.rawValue, playerID: id, cells: battingCells(s)))
                total.atBats += s.atBats
                total.hits += s.hits
                total.homeRuns += s.homeRuns
                total.runsBattedIn += s.runsBattedIn
                total.strikeouts += s.strikeouts
            }
            if state.teams[team].count > 1 {
                rows.append(ResultTable.Row(label: "Total", cells: battingCells(total), isTotal: true))
            }
            tables.append(ResultTable(title: "\(teamNames[team]) batting", columns: ["AB", "H", "HR", "RBI", "K"],
                                      spokenColumns: ["At bats", "Hits", "Home runs", "Runs batted in", "Strikeouts"],
                                      rows: rows))
        }
        return tables
    }

    static func battingCells(_ s: BatterStats) -> [String] {
        ["\(s.atBats)", "\(s.hits)", "\(s.homeRuns)", "\(s.runsBattedIn)", "\(s.strikeouts)"]
    }

    // MARK: Player of the game

    /// Points toward player of the game: each hit, each home run on top of its hit, each run batted in, each
    /// strikeout as the pitcher, and each strikeout at bat (taken off).
    public static let potgHit = 3
    public static let potgHomeRun = 4
    public static let potgRunBattedIn = 2
    public static let potgPitchingStrikeout = 1
    public static let potgStrikeout = -1

    /// A player's points toward player of the game (`potgHit` and the rest).
    public static func playerOfTheGamePoints(_ s: BatterStats) -> Int {
        s.hits * potgHit + s.homeRuns * potgHomeRun + s.runsBattedIn * potgRunBattedIn
            + s.pitchingStrikeouts * potgPitchingStrikeout + s.strikeouts * potgStrikeout
    }

    /// Player of the game and a short reason, by a fixed formula so every replay of the same game picks the same
    /// player: the most points (`playerOfTheGamePoints`) among players still in the game; ties go to the winning
    /// team, then more runs batted in, more hits, fewer strikeouts at bat, and the earlier seat. Nobody when no one
    /// has a point above zero.
    public static func playerOfTheGame(_ state: State) -> (player: PlayerID, reason: String)? {
        let remaining = state.teams.map { present($0, state) }
        let winner: Int?
        if remaining.count == 2, remaining[0].isEmpty != remaining[1].isEmpty {
            winner = remaining[0].isEmpty ? 1 : 0
        } else if state.runs[0] != state.runs[1] {
            winner = state.runs[0] > state.runs[1] ? 0 : 1
        } else {
            winner = nil
        }
        typealias Entry = (id: PlayerID, seat: Int, points: Int, won: Bool, stats: BatterStats)
        var best: Entry?
        for (seat, id) in state.players.enumerated() where !state.left.contains(id) {
            let s = state.stats[id] ?? BatterStats()
            let team = state.teams.firstIndex { $0.contains(id) }
            let entry: Entry = (id, seat, playerOfTheGamePoints(s), team != nil && team == winner, s)
            guard let current = best else {
                best = entry
                continue
            }
            if ranksAbove(entry, current) { best = entry }
        }
        guard let best, best.points > 0 else { return nil }
        return (best.id, playerOfTheGameReason(best.stats))
    }

    /// Whether `a` beats `b` for player of the game (see `playerOfTheGame`).
    private static func ranksAbove(_ a: (id: PlayerID, seat: Int, points: Int, won: Bool, stats: BatterStats),
                                   _ b: (id: PlayerID, seat: Int, points: Int, won: Bool, stats: BatterStats)) -> Bool {
        if a.points != b.points { return a.points > b.points }
        if a.won != b.won { return a.won }
        if a.stats.runsBattedIn != b.stats.runsBattedIn { return a.stats.runsBattedIn > b.stats.runsBattedIn }
        if a.stats.hits != b.stats.hits { return a.stats.hits > b.stats.hits }
        if a.stats.strikeouts != b.stats.strikeouts { return a.stats.strikeouts < b.stats.strikeouts }
        return a.seat < b.seat
    }

    /// Up to three of the player's best numbers in plain words: "2 hits, a home run and 3 RBIs", "5 strikeouts
    /// pitching".
    public static func playerOfTheGameReason(_ s: BatterStats) -> String {
        var parts: [String] = []
        if s.hits > 0 { parts.append(plural(s.hits, "hit")) }
        if s.homeRuns > 0 { parts.append(s.homeRuns == 1 ? "a home run" : "\(s.homeRuns) home runs") }
        if s.runsBattedIn > 0 { parts.append(s.runsBattedIn == 1 ? "1 RBI" : "\(s.runsBattedIn) RBIs") }
        if s.pitchingStrikeouts > 0 {
            parts.append((s.pitchingStrikeouts == 1 ? "1 strikeout" : "\(s.pitchingStrikeouts) strikeouts") + " pitching")
        }
        let shown = Array(parts.prefix(3))
        switch shown.count {
        case 0: return ""
        case 1: return shown[0]
        default: return shown.dropLast().joined(separator: ", ") + " and " + shown[shown.count - 1]
        }
    }

    /// "1 run", "3 runs".
    static func plural(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }
}
