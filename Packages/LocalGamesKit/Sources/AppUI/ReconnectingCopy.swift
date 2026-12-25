import Foundation

/// The words over the game while this phone finds its host again (`ClientSession.isReconnecting`). Usually it is
/// this phone that dropped (it was locked, or carried off), so the card says what to do and what the game does
/// meanwhile, which depends on the game: a real-time game waits, a turn-based one waits only on this player's
/// turn. Pure, so it is tested on Linux.
enum ReconnectingCopy {
    /// What this phone was doing when the link dropped.
    enum Match: Equatable {
        /// In the lobby, or looking at results.
        case none
        /// A real-time game: the whole table pauses until this phone is back.
        case realtime
        /// A turn-based game: it goes on, and this player's turn waits.
        case turnBased
    }

    /// Who goes on hosting if the host is really gone (`LobbyState.standIn`).
    enum StandIn: Equatable {
        case me
        case other(String)
    }

    /// "Getting back to Ava's game…": the game's own name (which defaults to "<host>'s game"), else the host's.
    static func title(sessionName: String?, hostName: String?) -> String {
        if let sessionName, !sessionName.isEmpty { return "Getting back to \(sessionName)\u{2026}" }
        guard let hostName, !hostName.isEmpty else { return "Getting back to the game\u{2026}" }
        return "Getting back to \(hostName)'s game\u{2026}"
    }

    /// "Stay close to Ava. The game waits for you. If Ava is gone, Ben hosts instead."
    static func message(hostName: String?, isOnSharePlay: Bool, match: Match, standIn: StandIn? = nil) -> String {
        let text = message(hostName: hostName, isOnSharePlay: isOnSharePlay, match: match)
        let host = hostName.flatMap { $0.isEmpty ? nil : $0 } ?? "the host"
        switch standIn {
        case nil: return text
        case .me: return "\(text) If \(host) is gone, you'll host instead."
        case let .other(name): return "\(text) If \(host) is gone, \(name) hosts instead."
        }
    }

    private static func message(hostName: String?, isOnSharePlay: Bool, match: Match) -> String {
        let stay: String
        if isOnSharePlay {
            stay = "Keep KTG open and stay on the call."
        } else if let hostName, !hostName.isEmpty {
            stay = "Stay close to \(hostName)."
        } else {
            stay = "Stay close to the device that's hosting."
        }
        switch match {
        case .none: return stay
        case .realtime: return "\(stay) The game waits for you."
        // Not "the others keep playing": when it was the host's phone that went, nobody can.
        case .turnBased: return "\(stay) Your turn waits for you."
        }
    }
}
