import Foundation
import GameCore

// MARK: - Computer players learning people's habits
//
// In a match with computer players of a game that learns (`AnyGame.habitLearner`), the host watches every person in
// `learnsHabitsOf` through the same public views everyone gets, and the bots start the match knowing what
// `knownHabits` returned for them. At the end (or when the person quits), `learnedHabits(for:)` is the stored
// habits faded a step plus what this match showed; the app saves it for next time.

extension HostSession {
    /// Starts a watcher for every watched person in a match with computer players.
    func startHabitWatchers(_ m: HostMatch) {
        guard let learner = m.game.habitLearner, m.players.contains(where: \.isBot), let pub = m.lastPublic else { return }
        for p in m.players where !p.isBot && learnsHabitsOf.contains(p.id) {
            let watcher = learner.makeWatcher(watching: p.id, players: m.players)
            watcher.observe(publicView: pub)
            m.habitWatchers[p.id] = watcher
        }
    }

    /// What the computer knows about `player` in the current (or just finished) match's game: what it knew at the
    /// start, faded one match, plus what this match showed. `nil` when nothing was watched or nothing new was seen.
    /// Call it once per match (each call merges this match again).
    public func learnedHabits(for player: PlayerID) -> LearnedHabits? {
        guard let m = match, let learner = m.game.habitLearner, let watcher = m.habitWatchers[player],
              watcher.evidence > 0, let payload = watcher.matchPayload else { return nil }
        return learner.merge(m.knownHabits[player], matchPayload: payload)
    }

    /// What the bots were told about `player` when the current match started.
    public func habitsKnownAtStart(for player: PlayerID) -> LearnedHabits? { match?.knownHabits[player] }
}
