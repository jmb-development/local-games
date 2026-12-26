import Foundation
import GameCore

/// Noodle Tug: a team tug-of-war with one long spaghetti noodle. The table splits into two teams as evenly as it
/// can (1v1, 2v1, 2v2, 3v2, 3v3) and everyone taps to pull. A team's pull is its members' *average* tap count,
/// so a lone player can hold off a pair. The knot slides by the difference: pull it `winMargin` taps your way to
/// win on the spot, or be ahead when the clock runs out. Everyone on the winning team shares first place.
/// Phones send their running total in batches; the host caps it at a humanly possible rate.
public struct NoodleTug: Minigame {
    static let kind = MinigameKind.noodleTug
    public static let seconds: TimeInterval = 10
    /// Average-tap lead that drags the knot over a line.
    public static let winMargin = 20.0
    public static let maxRate = 16.0
    public static let hardCap = 400
    public static let batchInterval = 0.25
    public static let teamNames = ["Tomato", "Blueberry"]
    /// `PlayerPalette` index of each team.
    public static let teamColors = [0, 1]

    /// The two teams (views draw team 0 on the left, team 1 on the right).
    public var teams: [[PlayerID]]
    public var taps: [PlayerID: Int] = [:]

    init(players: [PlayerID], rng: inout GameRNG) {
        let mixed = rng.shuffled(players)
        teams = [mixed.enumerated().filter { $0.offset % 2 == 0 }.map(\.element),
                 mixed.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)]
    }

    /// The teams the board set.
    init(teams: [[PlayerID]]) { self.teams = teams }

    var duration: TimeInterval { Self.seconds }
    var everyone: [PlayerID] { teams.flatMap { $0 } }

    func team(of player: PlayerID) -> Int? { teams.firstIndex { $0.contains(player) } }

    /// A team's pull: its members' average taps (0 for an empty team).
    public static func pull(_ members: [PlayerID], taps: (PlayerID) -> Int) -> Double {
        guard !members.isEmpty else { return 0 }
        return Double(members.map(taps).reduce(0, +)) / Double(members.count)
    }

    func pull(_ team: Int) -> Double { Self.pull(teams[team]) { taps[$0] ?? 0 } }

    /// Team 0's lead in average taps (negative: team 1 leads).
    var margin: Double { pull(0) - pull(1) }

    mutating func apply(_ input: MiniInput, from player: PlayerID, elapsed: TimeInterval) throws {
        guard team(of: player) != nil else { throw GameError("You're not in this minigame") }
        guard case let .taps(n) = input else { throw GameError("Tap to pull the noodle") }
        guard n >= 0, n <= Self.hardCap else { throw GameError("That tap count doesn't add up") }
        let allowed = Int(Self.maxRate * (min(elapsed, duration) + 0.5))
        taps[player] = max(taps[player] ?? 0, min(n, allowed))
    }

    mutating func remove(_ player: PlayerID) {
        for i in teams.indices { teams[i].removeAll { $0 == player } }
        taps[player] = nil
    }

    /// Over when the knot crosses a line, or a whole team has left.
    func isFinished(elapsed: TimeInterval) -> Bool {
        guard !everyone.isEmpty else { return false }
        return abs(margin) >= Self.winMargin || teams.contains { $0.isEmpty }
    }

    func outcomes() -> [PlayerID: MiniOutcome] {
        var out: [PlayerID: MiniOutcome] = [:]
        let pulls = [pull(0), pull(1)]
        for (t, members) in teams.enumerated() {
            let mine = pulls[t], theirs = pulls[1 - t]
            let verdict = mine > theirs ? "Won the tug" : (mine < theirs ? "Lost the tug" : "Tied the tug")
            for id in members {
                let n = taps[id] ?? 0
                // Everyone on a team shares its score (its pull), so the team shares its place.
                out[id] = MiniOutcome(score: MiniMath.hundredths(mine),
                                      detail: "\(verdict), \(n == 1 ? "1 tap" : "\(n) taps")",
                                      failed: mine <= 0)
            }
        }
        return out
    }

    public struct View: Codable, Sendable, Equatable {
        public var teams: [[PlayerID]]
        /// Taps of each player in `teams`, flattened in the same order.
        public var taps: [Int]
        enum CodingKeys: String, CodingKey { case teams = "tm", taps = "t" }

        public func taps(of player: PlayerID) -> Int {
            let all = teams.flatMap { $0 }
            guard let i = all.firstIndex(of: player), i < taps.count else { return 0 }
            return taps[i]
        }

        public func team(of player: PlayerID) -> Int? { teams.firstIndex { $0.contains(player) } }

        /// Where the knot sits: −1 (over team 1's line) … 1 (over team 0's line). `mine` overrides one player's
        /// count (the phone's own taps run ahead of the host's).
        public func knot(me: PlayerID? = nil, mine: Int = 0) -> Double {
            let count: (PlayerID) -> Int = { id in id == me ? max(mine, taps(of: id)) : taps(of: id) }
            let pulls = teams.map { NoodleTug.pull($0, taps: count) }
            guard pulls.count == 2 else { return 0 }
            return min(1, max(-1, (pulls[0] - pulls[1]) / NoodleTug.winMargin))
        }
    }

    func view(elapsed: TimeInterval, final: Bool) -> MiniView {
        .noodleTug(View(teams: teams, taps: everyone.map { taps[$0] ?? 0 }))
    }

    func privateView(for player: PlayerID) -> MiniPrivate? {
        MiniPrivate(value: Double(taps[player] ?? 0), done: false)
    }
}
