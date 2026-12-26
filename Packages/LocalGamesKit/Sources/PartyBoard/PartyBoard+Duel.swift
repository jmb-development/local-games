import Foundation
import GameCore

/// Salt and pepper: a quick draw between two players, in the middle of the board with everyone watching. They wait, the word
/// comes, and the faster tap takes up to `duelStake` of the other's crumbs. A tap before the word loses.
extension PartyBoard {
    /// The word comes this long after they face up, somewhere in between, and then there is this long to tap.
    static let duelWait = 1.8...3.8
    static let duelWindow: TimeInterval = 2.2
    /// Touches don't count at first: a finger may still be down from picking the rival, or about something else.
    static let duelSettle: TimeInterval = 0.8
    /// Once one has tapped, the other's tap may still be on its way.
    static let duelGrace: TimeInterval = 0.7
    /// Nobody reacts faster than this: an earlier tap was a guess.
    static let quickest = 90

    /// A duel being fought (host).
    public struct Duel: Codable, Sendable, Hashable {
        public var challenger: PlayerID
        public var rival: PlayerID
        /// When taps begin to count and when the word comes, on the host's clock.
        public var openAt: TimeInterval
        public var goAt: TimeInterval
        /// Each one's time in thousandths of a second; −1 for a tap before the word.
        public var times: [PlayerID: Int] = [:]
    }

    /// What everyone sees of it.
    public struct DuelView: Codable, Sendable, Equatable {
        public var challenger: PlayerID
        public var rival: PlayerID
        /// The word has come: tap!
        public var isLive: Bool
        /// Who has tapped.
        public var done: [PlayerID]
        enum CodingKeys: String, CodingKey { case challenger = "a", rival = "b", isLive = "l", done = "d" }

        public func has(_ player: PlayerID) -> Bool { player == challenger || player == rival }
    }

    static func duel(_ state: inout State, _ me: PlayerID, _ rival: PlayerID) -> [GameEffect] {
        let wait = Double.random(in: duelWait, using: &state.rng)
        state.duel = Duel(challenger: me, rival: rival, openAt: state.clock + duelSettle, goAt: state.clock + wait)
        setPhase(&state, .duel, for: wait + duelWindow)
        return [.haptic(.light, players: [me, rival])]
    }

    /// A tap, `after` that many thousandths by the player's own phone; nil when the word hadn't come there.
    static func draw(_ state: inout State, _ player: PlayerID, after: Int?) -> [GameEffect] {
        guard state.phase == .duel, var duel = state.duel, player == duel.challenger || player == duel.rival, duel.times[player] == nil,
              state.clock >= duel.openAt else { return [] }
        let since = Int((state.clock - duel.goAt) * 1000)
        // Their phone knows best how fast they were, within what can be true here.
        duel.times[player] = after.map { since < 0 || $0 < quickest ? -1 : min($0, since + 50) } ?? -1
        state.duel = duel
        if duel.times.count == 2 || duel.times[player] == -1 { return settleDuel(&state) }
        state.deadline = min(state.deadline, state.clock + duelGrace)
        return []
    }

    static func settleDuel(_ state: inout State) -> [GameEffect] {
        guard let duel = state.duel else { return endTurn(&state) }
        state.duel = nil
        let me = duel.challenger, rival = duel.rival, mine = duel.times[me], theirs = duel.times[rival]
        func seconds(_ time: Int) -> String { String(format: "%.2f", Double(time) / 1000) }
        let won: Bool, title: String
        switch (mine, theirs) {
        case (nil, nil):
            post(&state, .duel, by: me, other: rival, "Nobody tapped", lines: [NoteLine("{A} and {b} keep their crumbs", other: rival)])
            show(&state, for: eventShow, then: .endTurn)
            return []
        case (.some(-1), _): (won, title) = (false, "{A} tapped too soon")
        case (_, .some(-1)): (won, title) = (true, "{B} tapped too soon")
        case let (a?, b?): (won, title) = (a <= b, "{A} tapped in \(seconds(a)) s, {b} in \(seconds(b)) s")
        case let (a?, nil): (won, title) = (true, "{A} tapped in \(seconds(a)) s")
        case let (nil, b?): (won, title) = (false, "{B} tapped in \(seconds(b)) s")
        }
        let (winner, loser) = won ? (me, rival) : (rival, me)
        let taken = take(duelStake, from: loser, to: winner, &state)
        state.racers[winner]?.duelsWon += 1
        post(&state, .duel, by: me, other: rival, title,
             lines: [taken == 0 ? NoteLine(won ? "{B} had no crumbs to lose" : "{A} had no crumbs to lose", other: rival)
                        : NoteLine("\(won ? "{A}" : "{B}") won \(taken) \(taken == 1 ? "crumb" : "crumbs")", other: rival)],
             tone: won ? .good : .bad, crumbs: won ? taken : -taken)
        show(&state, for: momentShow + 0.4, then: .endTurn)
        return [.haptic(.heavy, players: [me, rival])]
    }
}
