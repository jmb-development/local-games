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
    /// What `PlayerStanding.score` counts, so the results read "3 rounds" or "42 crumbs" rather than a bare
    /// "3 pts" that means nothing for a game without points.
    public var scoreUnit: ScoreUnit
    /// Small tables shown under the standings (a box score, say); empty for most games. Only sent when there are
    /// some, and an older phone ignores them.
    public var tables: [ResultTable] = []
    /// One player singled out with a short reason ("Player of the game"); nil for most games.
    public var spotlight: ResultSpotlight?

    public init(standings: [PlayerStanding], headline: String, scoreUnit: ScoreUnit = .points) {
        self.standings = standings.sorted { $0.rank < $1.rank }
        self.headline = headline
        self.scoreUnit = scoreUnit
    }

    private enum CodingKeys: String, CodingKey { case standings, headline, scoreUnit, tables, spotlight }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        standings = try c.decode([PlayerStanding].self, forKey: .standings)
        headline = try c.decode(String.self, forKey: .headline)
        scoreUnit = try c.decodeIfPresent(ScoreUnit.self, forKey: .scoreUnit) ?? .points
        tables = try c.decodeIfPresent([ResultTable].self, forKey: .tables) ?? []
        spotlight = try c.decodeIfPresent(ResultSpotlight.self, forKey: .spotlight)
    }

    /// The extras are left out when empty, so a game without them sends exactly what it always did.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(standings, forKey: .standings)
        try c.encode(headline, forKey: .headline)
        try c.encode(scoreUnit, forKey: .scoreUnit)
        if !tables.isEmpty { try c.encode(tables, forKey: .tables) }
        try c.encodeIfPresent(spotlight, forKey: .spotlight)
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

/// The noun a game's scores are counted in, singular and plural ("round"/"rounds").
public struct ScoreUnit: Hashable, Codable, Sendable {
    public var singular: String
    public var plural: String

    public init(_ singular: String, _ plural: String) {
        self.singular = singular
        self.plural = plural
    }

    public static let points = ScoreUnit("pt", "pts")
    public static let rounds = ScoreUnit("round", "rounds")
    public static let wins = ScoreUnit("win", "wins")

    /// "1 round", "3 rounds", "-1 pt".
    public func format(_ value: Int) -> String {
        "\(value) \(value.magnitude == 1 ? singular : plural)"   // magnitude: abs(Int.min) traps
    }
}
