import Foundation

public struct PlayerStanding: Hashable, Codable, Sendable, Identifiable {
    public var playerID: PlayerID
    /// 1-based rank. Tied players share a rank.
    public var rank: Int
    public var score: Int?
    /// Optional short label, e.g. "Werewolf", "3 cards left", "1:42.3".
    public var detail: String?

    public var id: PlayerID { playerID }

    public init(playerID: PlayerID, rank: Int, score: Int? = nil, detail: String? = nil) {
        self.playerID = playerID
        self.rank = rank
        self.score = score
        self.detail = detail
    }
}

/// Returned by `GameDefinition.result` once a game is over.
public struct GameResult: Hashable, Codable, Sendable {
    public var standings: [PlayerStanding]
    /// Headline shown on the game-over screen, e.g. "Ava wins!" or "The werewolves win".
    public var headline: String

    public init(standings: [PlayerStanding], headline: String) {
        self.standings = standings.sorted { $0.rank < $1.rank }
        self.headline = headline
    }

    public var winners: [PlayerID] { standings.filter { $0.rank == 1 }.map(\.playerID) }

    /// Convenience: a single winner, everyone else tied for second.
    public static func winner(_ winner: PlayerID, among players: [PlayerID], headline: String) -> GameResult {
        GameResult(standings: players.map {
            PlayerStanding(playerID: $0, rank: $0 == winner ? 1 : 2)
        }, headline: headline)
    }

    /// Convenience: rank players by descending score (higher is better). Ties share a rank.
    public static func ranked(byScore scores: [PlayerID: Int], headline: String? = nil,
                              names: [PlayerID: String] = [:]) -> GameResult {
        let sorted = scores.sorted { a, b in a.value == b.value ? a.key < b.key : a.value > b.value }
        var standings: [PlayerStanding] = []
        var rank = 0
        var lastScore: Int?
        for (i, entry) in sorted.enumerated() {
            if entry.value != lastScore { rank = i + 1; lastScore = entry.value }
            standings.append(PlayerStanding(playerID: entry.key, rank: rank, score: entry.value))
        }
        let top = standings.filter { $0.rank == 1 }
        let defaultHeadline: String
        if top.count == 1, let w = top.first {
            defaultHeadline = "\(names[w.playerID] ?? w.playerID.rawValue) wins!"
        } else {
            defaultHeadline = "It's a tie!"
        }
        return GameResult(standings: standings, headline: headline ?? defaultHeadline)
    }
}
