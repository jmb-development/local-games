import Foundation
import GameCore
import Cards

// MARK: - Learning how a person plays poker
//
// The usual poker-tracker numbers, kept as decayable counters (`HabitRate`) so they persist across matches and
// smooth toward population defaults when there are few samples. Everything comes from the public view: who acted,
// what they did (`SeatView.lastAction`), what they faced (the previous view's `legal`, which is public for the
// actor) and the hands turned face up at a showdown. Nothing hidden is ever read.

/// What the computer has learned about one person's poker.
public struct HoldEmHabits: PlayerHabits {
    /// Hands where they made a pre-flop decision. Hits: put chips in voluntarily (call or raise; VPIP).
    public var vpip = HabitRate()
    /// Same hands. Hits: raised before the flop (PFR).
    public var pfr = HabitRate()
    /// After the flop, bets and raises (hits) out of bets, raises and calls: the aggression factor as a share.
    public var aggression = HabitRate()
    /// Faced a bet after the flop. Hits: folded.
    public var foldToBet = HabitRate()
    /// Faced a flop bet from the pre-flop raiser (a continuation bet). Hits: folded.
    public var foldToCBet = HabitRate()
    /// Had bet or raised in a betting round and then faced a raise in it. Hits: folded.
    public var foldToRaise = HabitRate()
    /// Showdowns after betting or raising after the flop. Hits: their hand had missed the board (a bluff).
    public var bluffs = HabitRate()
    /// The same, when their biggest bet that hand was at least two thirds of the pot.
    public var bigBetBluffs = HabitRate()
    /// The same, for smaller bets.
    public var smallBetBluffs = HabitRate()
    /// Shown hand strength (0 missed, 0.5 a pair or a draw, 1 strong) after a big bet.
    public var bigBetStrength = HabitMean()
    /// Shown hand strength after a small bet.
    public var smallBetStrength = HabitMean()

    public init() {}

    /// The population defaults the estimates start from, and how many observations each default is worth.
    public enum Prior {
        public static let vpip = 0.4, pfr = 0.2, aggression = 0.45, foldToBet = 0.4, foldToCBet = 0.45
        public static let foldToRaise = 0.5, bluffs = 0.3, strength = 0.6
    }

    public func scaled(by f: Double) -> HoldEmHabits {
        var h = self
        h.vpip = vpip.scaled(by: f); h.pfr = pfr.scaled(by: f); h.aggression = aggression.scaled(by: f)
        h.foldToBet = foldToBet.scaled(by: f); h.foldToCBet = foldToCBet.scaled(by: f)
        h.foldToRaise = foldToRaise.scaled(by: f); h.bluffs = bluffs.scaled(by: f)
        h.bigBetBluffs = bigBetBluffs.scaled(by: f); h.smallBetBluffs = smallBetBluffs.scaled(by: f)
        h.bigBetStrength = bigBetStrength.scaled(by: f); h.smallBetStrength = smallBetStrength.scaled(by: f)
        return h
    }

    public func adding(_ o: HoldEmHabits) -> HoldEmHabits {
        var h = self
        h.vpip = vpip + o.vpip; h.pfr = pfr + o.pfr; h.aggression = aggression + o.aggression
        h.foldToBet = foldToBet + o.foldToBet; h.foldToCBet = foldToCBet + o.foldToCBet
        h.foldToRaise = foldToRaise + o.foldToRaise; h.bluffs = bluffs + o.bluffs
        h.bigBetBluffs = bigBetBluffs + o.bigBetBluffs; h.smallBetBluffs = smallBetBluffs + o.smallBetBluffs
        h.bigBetStrength = bigBetStrength + o.bigBetStrength; h.smallBetStrength = smallBetStrength + o.smallBetStrength
        return h
    }

    public var evidence: Double { vpip.trials + aggression.trials + foldToBet.trials + bluffs.trials }

    // MARK: Smoothed reads

    /// Share of hands played voluntarily.
    public var playsHands: Double { vpip.estimate(prior: Prior.vpip, strength: 6) }
    /// Share of hands raised before the flop.
    public var raisesHands: Double { pfr.estimate(prior: Prior.pfr, strength: 6) }
    /// After the flop, share of their money-in actions that are bets or raises (0.5 = aggression factor 1).
    public var aggressiveShare: Double { aggression.estimate(prior: Prior.aggression, strength: 6) }
    /// Aggression factor: bets and raises per call.
    public var aggressionFactor: Double { aggressiveShare / max(0.05, 1 - aggressiveShare) }
    public var foldsToBets: Double { foldToBet.estimate(prior: Prior.foldToBet, strength: 5) }
    public var foldsToCBets: Double { foldToCBet.estimate(prior: Prior.foldToCBet, strength: 4) }
    public var foldsToRaises: Double { foldToRaise.estimate(prior: Prior.foldToRaise, strength: 4) }
    /// Share of their after-flop aggression that turned out to be a bluff at showdown.
    public var bluffiness: Double { bluffs.estimate(prior: Prior.bluffs, strength: 4) }
    /// Bluff share for a bet of `potFraction` of the pot (big and small bets are learned separately).
    public func bluffiness(forBet potFraction: Double) -> Double {
        let bucket = potFraction >= HoldEmHabitTracker.bigBet ? bigBetBluffs : smallBetBluffs
        // The bucket's own evidence on top of their overall habit.
        return bucket.estimate(prior: bluffiness, strength: 3)
    }
}

/// Follows a Hold'em table through its public views and counts every player's habits (or only `watched`).
/// The persistent learner (one person) and each bot (every opponent) use the same tracker.
public struct HoldEmHabitTracker: Sendable {
    /// A bet or raise of at least this share of the pot counts as big.
    public static let bigBet = 0.66

    /// Players whose habits are counted (`nil`: everyone).
    public let watched: Set<PlayerID>?
    /// This match's counts so far, by player.
    public private(set) var habits: [PlayerID: HoldEmHabits] = [:]

    private var previous: HoldEm.PublicView?
    private var hand = Hand(number: -1)

    /// Per-hand notes.
    private struct Hand: Sendable {
        var number: Int
        var actedPreflop: Set<PlayerID> = []
        var voluntary: Set<PlayerID> = []
        var raisedPreflop: Set<PlayerID> = []
        var preflopRaiser: PlayerID?
        /// Who bet or raised in the current betting round, and who made the last bet or raise in it.
        var aggressedThisStreet: Set<PlayerID> = []
        var streetAggressor: PlayerID?
        var street = 0
        /// The flop's first bet came from the pre-flop raiser and nobody raised it yet.
        var cbetOpen = false
        /// Biggest after-flop bet or raise, as a share of the pot, by player.
        var biggestBet: [PlayerID: Double] = [:]
        var judged: Set<PlayerID> = []
        var finished = false
    }

    public init(watching: Set<PlayerID>? = nil) {
        self.watched = watching
    }

    private func counts(_ id: PlayerID) -> Bool { watched?.contains(id) ?? true }

    /// Feeds the next public view.
    public mutating func observe(_ view: HoldEm.PublicView) {
        defer { previous = view }
        if view.handNumber != hand.number {
            finishHand()
            hand = Hand(number: view.handNumber)
        }
        if let p = previous, p.handNumber == view.handNumber, p.phase.isBetting, let actor = p.actor,
           view.actor != actor || view.phase != p.phase {
            noteAction(by: actor, before: p, after: view)
        }
        judgeShowdown(view)
        if [.handComplete, .verifying, .waiting, .gameOver].contains(view.phase) { finishHand() }
    }

    private mutating func noteAction(by id: PlayerID, before p: HoldEm.PublicView, after v: HoldEm.PublicView) {
        guard let seat = v.seat(id), let legal = p.legal else { return }
        let street = p.community.count
        if street != hand.street {
            hand.street = street
            hand.aggressedThisStreet = []
            hand.streetAggressor = nil
            hand.cbetOpen = false
        }
        var text = seat.lastAction ?? ""
        // Leaving the table is not a poker decision.
        if text.hasPrefix("Left") || seat.isGone { return }
        // The next street already started (its notes are cleared): read the action from the chips they put in.
        if seat.lastAction == nil, seat.status != .folded, let before = p.seat(id) {
            let paid = before.chips - seat.chips
            if paid <= 0 {
                guard legal.canCheck else { return }
                text = "Check"
            } else if paid <= legal.callAmount {
                text = "Call \(paid)"
            } else {
                text = "Raise to \(legal.myBet + paid)"
            }
        }
        let folded = seat.status == .folded || text.hasPrefix("Fold")
        let amount = Int(text.split(separator: " ").last ?? "") ?? 0
        let aggressive = !folded && (text.hasPrefix("Bet") || text.hasPrefix("Raise")
                                     || (text.hasPrefix("All-in") && amount > legal.currentBet))
        let called = !folded && !aggressive && (text.hasPrefix("Call") || text.hasPrefix("All-in"))
        let facing = legal.callAmount > 0
        let raisedEarlier = hand.aggressedThisStreet.contains(id)
        var h = habits[id] ?? HoldEmHabits()
        if street == 0 {
            hand.actedPreflop.insert(id)
            if aggressive || called { hand.voluntary.insert(id) }
            if aggressive { hand.raisedPreflop.insert(id) }
            if facing, raisedEarlier { h.foldToRaise.record(folded) }
        } else {
            if aggressive || called { h.aggression.record(aggressive) }
            if facing {
                h.foldToBet.record(folded)
                if street == 3, hand.cbetOpen, hand.streetAggressor != id, !raisedEarlier { h.foldToCBet.record(folded) }
                if raisedEarlier { h.foldToRaise.record(folded) }
            }
            if aggressive {
                let raiseBy = Double(max(0, amount - legal.currentBet))
                let pot = Double(max(1, p.pot + legal.callAmount))
                hand.biggestBet[id] = max(hand.biggestBet[id] ?? 0, raiseBy / pot)
            }
        }
        if aggressive {
            if street == 0 { hand.preflopRaiser = id }
            // A continuation bet: the flop's opening bet by whoever raised last before the flop.
            hand.cbetOpen = street == 3 && hand.streetAggressor == nil && id == hand.preflopRaiser
            hand.streetAggressor = id
            hand.aggressedThisStreet.insert(id)
        }
        if counts(id) { habits[id] = h }
    }

    /// Hands shown with the whole board out: did the after-flop aggressors have anything?
    private mutating func judgeShowdown(_ view: HoldEm.PublicView) {
        guard view.community.count == 5 else { return }
        let board = view.community.map(\.index)
        let boardHand = HoldEmOdds.Hand(board)
        for seat in view.seats {
            let id = seat.playerID
            guard counts(id), let size = hand.biggestBet[id], let cards = seat.revealedHand, cards.count == 2,
                  hand.judged.insert(id).inserted else { continue }
            let level = HoldEmOdds.madeLevel(cards[0].index, cards[1].index, boardHand: boardHand,
                                             boardRanks: boardHand.ranks, boardScore: HoldEmOdds.score(boardHand),
                                             board: board)
            var h = habits[id] ?? HoldEmHabits()
            h.bluffs.record(level == 0)
            if size >= Self.bigBet {
                h.bigBetBluffs.record(level == 0)
                h.bigBetStrength.record(Double(level) / 2)
            } else {
                h.smallBetBluffs.record(level == 0)
                h.smallBetStrength.record(Double(level) / 2)
            }
            habits[id] = h
        }
    }

    /// Pre-flop counts are made once the hand is over (or the next one starts).
    private mutating func finishHand() {
        guard !hand.finished, hand.number >= 0 else { return }
        hand.finished = true
        for id in hand.actedPreflop.sorted() where counts(id) {
            var h = habits[id] ?? HoldEmHabits()
            h.vpip.record(hand.voluntary.contains(id))
            h.pfr.record(hand.raisedPreflop.contains(id))
            habits[id] = h
        }
    }
}

/// Learns one person's habits for `HabitLearningGame`.
public struct HoldEmHabitWatcher: HabitWatcher {
    public typealias Game = HoldEm
    public let player: PlayerID
    private var tracker: HoldEmHabitTracker

    public init(player: PlayerID) {
        self.player = player
        tracker = HoldEmHabitTracker(watching: [player])
    }

    public mutating func observe(_ view: HoldEm.PublicView) { tracker.observe(view) }
    public var observed: HoldEmHabits { tracker.habits[player] ?? HoldEmHabits() }
}

extension HoldEm: HabitLearningGame {
    public static var habitsVersion: Int { 1 }

    public static func makeHabitWatcher(watching player: PlayerID, players: [PlayerInfo]) -> HoldEmHabitWatcher {
        HoldEmHabitWatcher(player: player)
    }

    public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64,
                               habits: [PlayerID: HoldEmHabits]) -> HoldEmBot {
        HoldEmBot(me: me, skill: skill, seed: seed, known: habits)
    }

    /// One line about the clearest thing the bots now believe, when it is backed by enough hands and either new or
    /// newly true.
    public static func habitInsight(before: HoldEmHabits, after: HoldEmHabits) -> String? {
        func notable(_ h: HoldEmHabits) -> [String] {
            var lines: [String] = []
            if h.bluffs.trials >= 5, h.bluffiness >= 0.45 { lines.append("The computer is starting to suspect your bluffs.") }
            if h.foldToBet.trials >= 6, h.foldsToBets >= 0.6 { lines.append("The computer noticed you often fold to a bet.") }
            if h.foldToBet.trials >= 6, h.foldsToBets <= 0.2 { lines.append("The computer noticed you rarely fold once you're in.") }
            if h.vpip.trials >= 10, h.playsHands >= 0.65 { lines.append("The computer noticed you play a lot of hands.") }
            if h.vpip.trials >= 10, h.playsHands <= 0.22 { lines.append("The computer noticed you only play strong hands.") }
            if h.aggression.trials >= 6, h.aggressionFactor >= 2.5 { lines.append("The computer noticed you bet and raise a lot.") }
            return lines
        }
        let old = Set(notable(before))
        return notable(after).first { !old.contains($0) }
    }
}
