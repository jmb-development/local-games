import GameCore

/// What the host's "Keep playing without them" does to a running match (`HostSession.continueWithoutAwayOutcome`).
/// It does exactly what the seat hold running out would do (`HostSession.playerLeftMatch`): the game hears each
/// away player leave, and it ends if the game ends itself then (Chess gives the one left a forfeit win, Who Said
/// It? stops below three players with its scores), or if too few are left to play at all (one player in a
/// multi-player game), the players still in it winning. Otherwise play goes on. When it ends, the app labels the
/// button "End the game", asks the host to confirm and says who wins.
public struct ContinueWithoutAwayOutcome: Equatable, Sendable {
    /// True when the match ends instead of going on.
    public let endsGame: Bool
    /// Who wins when it ends (empty when it goes on).
    public let winners: [PlayerID]
    /// The result it ends with: the game's own, or the host's when only the game's absolute minimum is missing.
    public let result: GameResult?

    /// The outcome for a match seated `seats` (in seat order) left with `remaining` players, for a game needing
    /// `minPlayers`, where `gameResult` is what the game itself says once it has heard the away players leave.
    public init(seats: [PlayerID], remaining: [PlayerID], minPlayers: Int, gameResult: GameResult?) {
        if let gameResult {
            result = gameResult
        } else if remaining.count < Self.fewestToPlayOn(minPlayers: minPlayers) {
            result = Self.everyoneElseLeft(seats: seats, remaining: remaining)
        } else {
            result = nil
        }
        endsGame = result != nil
        winners = result?.winners ?? []
    }

    /// Fewer players than this and the host ends a match the game didn't end itself: a multi-player game never
    /// goes on with one player, a solo-able one with none.
    public static func fewestToPlayOn(minPlayers: Int) -> Int { minPlayers > 1 ? 2 : 1 }

    /// The host's ending when too few are left to play at all: the players still in it share the win.
    public static func everyoneElseLeft(seats: [PlayerID], remaining: [PlayerID]) -> GameResult {
        let still = Set(remaining)
        let standings = seats.map { PlayerStanding(playerID: $0, rank: still.contains($0) ? 1 : 2) }
        let headline = remaining.count == 1 ? "Everyone else left" : "Not enough players to go on"
        return GameResult(standings: standings, headline: headline)
    }
}
