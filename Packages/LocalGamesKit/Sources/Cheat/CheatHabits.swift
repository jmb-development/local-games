import Foundation
import GameCore
import Cards

// MARK: - Learning how a person bluffs and calls
//
// From the public view only: a called play's revealed cards say whether the claim was a lie, the "I believe you"
// list and the caller say who believed and who called. Plays nobody called stay secret, so bluff rates are "when
// called", which is what matters for deciding whether to call.

/// What the computer has learned about one person's Cheat.
public struct CheatHabits: PlayerHabits {
    /// Their one-card claims that someone called. Hits: it was a lie.
    public var liesOne = HabitRate()
    /// Their two-card claims that were called.
    public var liesTwo = HabitRate()
    /// Their claims of three or four cards that were called.
    public var liesMore = HabitRate()
    /// Called claims that were their last cards.
    public var liesLastCards = HabitRate()
    /// Challenge windows where they made up their mind (called, said "I believe you" or let the time run out
    /// before anyone called). Hits: they called.
    public var calls = HabitRate()
    /// Their calls. Hits: the claim was a lie (they were right).
    public var rightCalls = HabitRate()

    public init() {}

    /// Population defaults for "a called claim of this size was a lie", and the call rate.
    public enum Prior {
        public static let lieBySize: [Double] = [0.35, 0.5, 0.65]
        public static let lastCards = 0.5
        public static let calls = 0.3
    }

    public func scaled(by f: Double) -> CheatHabits {
        var h = self
        h.liesOne = liesOne.scaled(by: f); h.liesTwo = liesTwo.scaled(by: f); h.liesMore = liesMore.scaled(by: f)
        h.liesLastCards = liesLastCards.scaled(by: f); h.calls = calls.scaled(by: f); h.rightCalls = rightCalls.scaled(by: f)
        return h
    }

    public func adding(_ o: CheatHabits) -> CheatHabits {
        var h = self
        h.liesOne = liesOne + o.liesOne; h.liesTwo = liesTwo + o.liesTwo; h.liesMore = liesMore + o.liesMore
        h.liesLastCards = liesLastCards + o.liesLastCards; h.calls = calls + o.calls; h.rightCalls = rightCalls + o.rightCalls
        return h
    }

    public var evidence: Double { liesOne.trials + liesTwo.trials + liesMore.trials + calls.trials }

    /// The counter for a claim of `count` cards.
    public func lies(claiming count: Int) -> HabitRate {
        count <= 1 ? liesOne : count == 2 ? liesTwo : liesMore
    }

    /// All called claims together.
    public var liesAll: HabitRate { liesOne + liesTwo + liesMore }

    /// Smoothed chance a called claim of `count` cards is a lie: the size's own record, leaning on their overall
    /// record when the size has few samples.
    public func lieRate(claiming count: Int) -> Double {
        let i = min(max(count, 1), 3) - 1
        let overall = liesAll.estimate(prior: Prior.lieBySize[i], strength: 4)
        return lies(claiming: count).estimate(prior: overall, strength: 3)
    }

    /// Smoothed share of plays they call.
    public var callRate: Double { calls.estimate(prior: Prior.calls, strength: 6) }
}

/// Follows a Cheat table through its public views and counts the habits of `watched` players (all by default).
public struct CheatHabitTracker: Sendable {
    public let watched: Set<PlayerID>?
    public private(set) var habits: [PlayerID: CheatHabits] = [:]
    /// The play whose window is open (or was last open), and who already made up their mind about it.
    private var window: Int?
    private var decided: Set<PlayerID> = []
    private var mayDecide: Set<PlayerID> = []
    private var showdownSeen = 0

    public init(watching: Set<PlayerID>? = nil) { watched = watching }

    private func counts(_ id: PlayerID) -> Bool { watched?.contains(id) ?? true }

    public mutating func observe(_ view: Cheat.PublicView) {
        guard let last = view.lastPlay else { return }
        if window != last.number {
            closeWindow()
            window = last.number
            decided = []
            // Anyone still holding cards other than the claimant may call.
            mayDecide = Set(view.seats.filter { $0.id != last.player }.map(\.id))
        }
        switch view.phase {
        case .challengeWindow:
            for id in view.passed where mayDecide.contains(id) && counts(id) && decided.insert(id).inserted {
                habits[id, default: CheatHabits()].calls.record(false)
            }
        case let .showdown(_, liar, caller, _, _):
            guard last.number > showdownSeen else { return }
            showdownSeen = last.number
            let lie = liar != nil
            if counts(last.player) {
                var h = habits[last.player] ?? CheatHabits()
                switch last.count {
                case ...1: h.liesOne.record(lie)
                case 2: h.liesTwo.record(lie)
                default: h.liesMore.record(lie)
                }
                if isLastCards(view, last: last) {
                    h.liesLastCards.record(lie)
                }
                habits[last.player] = h
            }
            if counts(caller), decided.insert(caller).inserted {
                habits[caller, default: CheatHabits()].calls.record(true)
                habits[caller, default: CheatHabits()].rightCalls.record(lie)
            }
            // Whoever had not decided yet never got the chance.
            decided = decided.union(mayDecide)
        case .playing, .finished:
            closeWindow()
        }
    }

    /// The claimant played their last cards: after the call they hold none (honest) or exactly the pile (a lie).
    private func isLastCards(_ view: Cheat.PublicView, last: Cheat.LastPlay) -> Bool {
        guard let seat = view.seats.first(where: { $0.id == last.player }), let sd = view.phase.showdown else { return false }
        return sd.liar == nil ? seat.cards == 0 : seat.cards == sd.pileSize
    }

    /// The window closed with nobody calling: everyone who could have called and stayed quiet believed it.
    private mutating func closeWindow() {
        guard window != nil else { return }
        for id in mayDecide.sorted() where counts(id) && !decided.contains(id) {
            habits[id, default: CheatHabits()].calls.record(false)
        }
        decided = decided.union(mayDecide)
    }
}

/// Learns one person's habits for `HabitLearningGame`.
public struct CheatHabitWatcher: HabitWatcher {
    public typealias Game = Cheat
    public let player: PlayerID
    private var tracker: CheatHabitTracker

    public init(player: PlayerID) {
        self.player = player
        tracker = CheatHabitTracker(watching: [player])
    }

    public mutating func observe(_ view: Cheat.PublicView) { tracker.observe(view) }
    public var observed: CheatHabits { tracker.habits[player] ?? CheatHabits() }
}

extension Cheat: HabitLearningGame {
    public static var habitsVersion: Int { 1 }

    public static func makeHabitWatcher(watching player: PlayerID, players: [PlayerInfo]) -> CheatHabitWatcher {
        CheatHabitWatcher(player: player)
    }

    public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64,
                               habits: [PlayerID: CheatHabits]) -> CheatBot {
        CheatBot(me: me, skill: skill, seed: seed, known: habits)
    }

    public static func habitInsight(before: CheatHabits, after: CheatHabits) -> String? {
        func notable(_ h: CheatHabits) -> [String] {
            var lines: [String] = []
            if h.liesAll.trials >= 5, h.liesAll.estimate(prior: 0.45, strength: 4) >= 0.65 {
                lines.append("The computer is starting to suspect your bluffs.")
            }
            if h.liesAll.trials >= 4, h.liesAll.estimate(prior: 0.45, strength: 4) <= 0.25 {
                lines.append("The computer noticed you mostly tell the truth.")
            }
            if h.calls.trials >= 8, h.callRate >= 0.5 { lines.append("The computer noticed you call Cheat a lot.") }
            if h.calls.trials >= 10, h.callRate <= 0.12 { lines.append("The computer noticed you rarely call Cheat.") }
            return lines
        }
        let old = Set(notable(before))
        return notable(after).first { !old.contains($0) }
    }
}
