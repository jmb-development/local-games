import Foundation
import GameCore

/// The end of a match: two bonus spoons for how people played, then the winner.
extension PartyBoard {
    /// What a bonus golden spoon can be for.
    public enum Bonus: String, Codable, Sendable, Hashable, CaseIterable {
        case minigames, spent, moved, unlucky, items, duels, stolen

        func score(_ r: Racer) -> Int {
            switch self {
            case .minigames: return r.minigameWins
            case .spent: return r.spent
            case .moved: return r.moved
            case .unlucky: return r.badLandings
            case .items: return r.itemsUsed
            case .duels: return r.duelsWon
            case .stolen: return r.stolen
            }
        }

        /// A `NoteLine` template about whoever has the most.
        var title: String {
            switch self {
            case .minigames: return "{A} won the most minigames"
            case .spent: return "{A} spent the most crumbs"
            case .moved: return "{A} hopped the furthest"
            case .unlucky: return "{A} had the worst luck"
            case .items: return "{A} used the most items"
            case .duels: return "{A} won the most duels"
            case .stolen: return "{A} stole the most crumbs"
            }
        }
    }

    /// Two that somebody has earned.
    static func drawBonuses(_ state: inout State) -> [Bonus] {
        let earned = Bonus.allCases.filter { bonus in state.active.contains { bonus.score(state.racer($0)) > 0 } }
        return Array(state.rng.shuffled(earned).prefix(bonusSpoons))
    }

    /// Who gets it. A tie goes to whoever is further behind. Nil when whoever earned it has left.
    static func winner(of bonus: Bonus, _ state: State) -> PlayerID? {
        let best = state.active.map { bonus.score(state.racer($0)) }.max() ?? 0
        guard best > 0 else { return nil }
        return ranking(state).last { bonus.score(state.racer($0)) == best }
    }

    /// Gives out the next bonus spoon, or shows the winner.
    static func nextBonus(_ state: inout State) -> [GameEffect] {
        while !state.bonuses.isEmpty {
            let bonus = state.bonuses.removeFirst()
            guard let lucky = winner(of: bonus, state) else { continue }
            state.racers[lucky]?.spoons += 1
            post(&state, .bonus, by: lucky, bonus.title, lines: [NoteLine("A bonus golden spoon for {a}")], tone: .spoon)
            show(&state, for: bonusShow, then: .bonus)
            return [.haptic(.success, players: [lucky])]
        }
        setPhase(&state, .finale, for: finaleSeconds)
        return [.haptic(.success, players: ranking(state).first.map { [$0] } ?? [])]
    }
}
