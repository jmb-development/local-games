import Foundation

/// The words on the host's Leave confirmation when somebody else can host (`HostSession.standIn`): the host may go
/// and let the game go on, or end it for everyone. Without a stand-in each screen keeps its own "End the game for
/// everyone?". Pure, so it is tested on Linux.
enum LeaveCopy {
    static let title = "Leave the game?"
    static let endForEveryone = "End for everyone"

    /// "Leave, Ben hosts"
    static func leaveButton(standIn: String) -> String { "Leave, \(standIn) hosts" }

    /// "Ben hosts instead, and the others play on."
    /// - Parameters:
    ///   - isPlaying: a match is running.
    ///   - playersLeft: how many of its players are left without the host.
    static func message(standIn: String, isPlaying: Bool, playersLeft: Int) -> String {
        guard isPlaying else { return "\(standIn) hosts instead. Everyone else stays." }
        // A match needs two players.
        if playersLeft < 2 { return "\(standIn) hosts instead. This round ends without you." }
        return "\(standIn) hosts instead, and the others play on."
    }
}
