import Foundation

/// The words for a table waiting for someone whose phone dropped. Pure, so they're tested on Linux.
enum AwayCopy {
    /// "Dad", "Dad and Ava", "Dad, Ava and Ben".
    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }

    /// The host's button: "Keep playing without them", or "End the game" when too few players would be left.
    static func keepPlayingTitle(endsGame: Bool) -> String {
        endsGame ? "End the game" : "Keep playing without them"
    }

    /// The confirmation's title when the button ends the game.
    static let endGameTitle = "End the game?"

    /// The confirmation's message: who isn't back, and who wins. `winners` are names, with "You" for the host.
    static func endGameMessage(away: [String], winners: [String]) -> String {
        let who = away.isEmpty ? "They" : list(away)
        let verb = away.count > 1 ? "aren't" : "isn't"
        let result: String
        switch winners.count {
        case 0: result = "Nobody wins."
        case 1: result = "\(winners[0]) \(winners[0] == "You" ? "win" : "wins")."
        default: result = "\(list(winners)) win."
        }
        return "\(who) \(verb) back, and there aren't enough players to go on. \(result)"
    }
}
