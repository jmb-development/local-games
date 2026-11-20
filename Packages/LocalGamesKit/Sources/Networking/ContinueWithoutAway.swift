import GameCore

/// What the host's "Keep playing without them" does to a running match (`HostSession.continueWithoutAwayOutcome`):
/// play goes on, or, when fewer players than the game needs would be left (a 2-player Chess game with one phone
/// gone), the game ends and the players still in it win. The app then labels the button "End the game", asks the
/// host to confirm and says who wins.
public struct ContinueWithoutAwayOutcome: Equatable, Sendable {
    /// True when the match ends instead of going on.
    public let endsGame: Bool
    /// Who wins when it ends: the players still in the match (empty when it goes on).
    public let winners: [PlayerID]

    /// The outcome for a match left with `remaining` players (in seat order), for a game needing `minPlayers`.
    /// Matches `HostSession.playerLeftMatch`, which never lets a multi-player game go on with one player.
    public init(remaining: [PlayerID], minPlayers: Int) {
        let needed = max(minPlayers, minPlayers > 1 ? 2 : 1)
        endsGame = remaining.count < needed
        winners = endsGame ? remaining : []
    }
}
