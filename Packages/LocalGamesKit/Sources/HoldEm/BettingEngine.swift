import Foundation
import GameCore

// MARK: - No-limit Hold'em betting engine
//
// Pure chip logic with no cryptography and no knowledge of cards: seats, dealer button, blinds, action order,
// legal actions, betting-round completion, side pots and exact pot distribution. `HoldEm` drives it.
//
// Conventions:
// - `bet` is what a seat has put in during the current betting round; `committed` is its total for the hand
//   (including `bet`). Chips in front of a seat leave `chips` the moment they are bet.
// - Heads-up, the dealer posts the small blind and acts first preflop, last after the flop.
// - Minimum raise = the size of the last full raise in this round (the big blind to start). An all-in for less
//   than a full raise does not reopen the betting for players who have already acted: they may only call or fold.

/// Where a seat stands in the current hand.
public enum SeatStatus: String, Codable, Sendable, Hashable {
    /// In the hand and able to act.
    case active
    /// Folded this hand.
    case folded
    /// In the hand with no chips behind.
    case allIn
    /// Not dealt in (eliminated, or left the table).
    case out
}

/// One player's chips and per-hand betting state.
public struct BettingSeat: Codable, Hashable, Sendable {
    public var id: PlayerID
    /// Chips behind (not yet bet).
    public var chips: Int
    /// Chips bet in the current betting round.
    public var bet: Int = 0
    /// Chips put into the pot this hand, including `bet`.
    public var committed: Int = 0
    public var status: SeatStatus = .active
    /// Has acted since the last full raise (or since the round began).
    public var hasActed: Bool = false
    /// Left the table: never dealt in again.
    public var isGone: Bool = false
    /// Short text of the last thing this seat did this hand ("Raise to 80").
    public var lastAction: String?

    public init(id: PlayerID, chips: Int) {
        self.id = id
        self.chips = chips
    }

    /// Still contesting the pot.
    public var isContender: Bool { status == .active || status == .allIn }
}

/// A player's move in a betting round.
public enum BettingAction: Codable, Sendable, Hashable {
    case fold
    case check
    case call
    /// Make the total bet for this round `to` (a bet when nobody has bet yet).
    case raise(to: Int)
    case allIn
}

/// What the player to act may do, with the amounts the UI needs.
public struct LegalActions: Codable, Sendable, Hashable {
    /// Checking is allowed (nothing to call).
    public var canCheck: Bool
    /// Chips needed to call (0 when checking); capped at the stack, in which case calling is all-in.
    public var callAmount: Int
    /// May bet/raise (including all-in for more than a call).
    public var canRaise: Bool
    /// Smallest legal total for `raise(to:)` (equals `maxRaiseTo` when only an all-in raise is possible).
    public var minRaiseTo: Int
    /// Largest total for `raise(to:)`: everything (all-in).
    public var maxRaiseTo: Int
    /// The bet to match this round.
    public var currentBet: Int
    /// What this seat already has in front of it this round.
    public var myBet: Int
    /// Chips behind.
    public var stack: Int

    /// Calling puts this seat all-in.
    public var callIsAllIn: Bool { callAmount > 0 && callAmount >= stack }
    /// Nobody has bet yet this round, so a raise is a "bet".
    public var isOpening: Bool { currentBet == 0 }
}

/// A pot (main or side) and the seats that can win it.
public struct Pot: Codable, Sendable, Hashable {
    public var amount: Int
    /// Seat indices eligible to win, ascending.
    public var eligible: [Int]
}

/// Small/big blind for a hand.
public struct BlindLevel: Codable, Sendable, Hashable {
    public var small: Int
    public var big: Int

    public init(small: Int, big: Int) {
        self.small = small
        self.big = big
    }

    /// Hands played at each level.
    public static let handsPerLevel = 10
    static let schedule: [BlindLevel] = [.init(small: 10, big: 20), .init(small: 20, big: 40), .init(small: 30, big: 60),
                                         .init(small: 50, big: 100), .init(small: 100, big: 200), .init(small: 200, big: 400)]

    /// The level for a 1-based hand number: 10/20 for hands 1–10, 20/40 for 11–20, … then doubling after 200/400.
    public static func forHand(_ handNumber: Int) -> BlindLevel {
        let level = max(0, handNumber - 1) / handsPerLevel
        if level < schedule.count { return schedule[level] }
        var l = schedule[schedule.count - 1]
        for _ in 0..<min(level - schedule.count + 1, 40) {
            l = BlindLevel(small: l.small * 2, big: l.big * 2)
        }
        return l
    }

    /// Hands left at this level including `handNumber`.
    public static func handsLeft(atHand handNumber: Int) -> Int {
        handsPerLevel - (max(0, handNumber - 1) % handsPerLevel)
    }
}

/// The table's chips and betting state.
public struct BettingTable: Codable, Sendable, Hashable {
    public static let startingStack = 1000

    public var seats: [BettingSeat]
    /// Dealer button seat (nil before the first hand).
    public var dealer: Int?
    public var smallBlindSeat: Int?
    public var bigBlindSeat: Int?
    public var blinds = BlindLevel(small: 10, big: 20)
    /// Seat to act, nil between rounds or when nobody can act.
    public var actor: Int?
    /// The bet to match this round.
    public var currentBet = 0
    /// Size of the last full raise this round (the minimum raise increment).
    public var lastRaiseSize = 0
    /// 0 preflop, 1 flop, 2 turn, 3 river.
    public var street = 0

    public init(players: [PlayerID], startingStack: Int = BettingTable.startingStack) {
        seats = players.map { BettingSeat(id: $0, chips: startingStack) }
    }

    // MARK: Queries

    public func index(of player: PlayerID) -> Int? { seats.firstIndex { $0.id == player } }

    /// Seats dealt into the current hand (not out).
    public var inHand: [Int] { seats.indices.filter { seats[$0].status != .out } }
    /// Seats still contesting the pot.
    public var contenders: [Int] { seats.indices.filter { seats[$0].isContender } }
    /// Seats that can still bet.
    public var canAct: [Int] { seats.indices.filter { seats[$0].status == .active } }
    /// Total chips in the middle (including bets in front of players).
    public var potTotal: Int { seats.reduce(0) { $0 + $1.committed } }
    /// Seats that would be dealt into a new hand.
    public var playable: [Int] { seats.indices.filter { seats[$0].chips > 0 && !seats[$0].isGone } }
    /// Every chip at the table.
    public var totalChips: Int { seats.reduce(0) { $0 + $1.chips + $1.committed } }

    /// Seat indices in clockwise order starting after `seat`.
    func clockwise(after seat: Int) -> [Int] {
        let n = seats.count
        guard n > 0 else { return [] }
        return (1...n).map { (seat + $0) % n }
    }

    /// Whether `seat` still has to act this round.
    public func needsToAct(_ seat: Int) -> Bool {
        let s = seats[seat]
        guard s.status == .active, contenders.count > 1 else { return false }
        if s.bet < currentBet { return true }
        if s.hasActed { return false }
        // Alone with chips against all-in players and nothing to call: there is nobody to bet against.
        return canAct.count > 1
    }

    /// True when nobody needs to act (or only one contender remains).
    public var isRoundComplete: Bool { !seats.indices.contains(where: needsToAct) }

    /// The first seat after `seat` that needs to act.
    func nextActor(after seat: Int) -> Int? { clockwise(after: seat).first(where: needsToAct) }

    /// What `seat` may do now, or nil if it is not that seat's turn.
    public func legalActions(for seat: Int) -> LegalActions? {
        guard seats.indices.contains(seat), actor == seat, seats[seat].status == .active else { return nil }
        let s = seats[seat]
        let toCall = max(0, currentBet - s.bet)
        let maxTo = s.bet + s.chips
        let othersCanRespond = canAct.contains { $0 != seat }
        let canRaise = maxTo > currentBet && !s.hasActed && othersCanRespond
        let fullMin = currentBet + max(lastRaiseSize, blinds.big)
        return LegalActions(canCheck: toCall == 0, callAmount: min(toCall, s.chips), canRaise: canRaise,
                            minRaiseTo: min(fullMin, maxTo), maxRaiseTo: maxTo, currentBet: currentBet,
                            myBet: s.bet, stack: s.chips)
    }

    // MARK: Hand lifecycle

    /// Starts a hand: moves the button, posts antes (dead money: in the pot, but not part of anyone's bet) and
    /// blinds, and picks the first actor. Returns false (changing nothing) when fewer than two seats can play.
    @discardableResult
    public mutating func startHand(blinds: BlindLevel, ante: Int = 0) -> Bool {
        let players = playable
        guard players.count >= 2 else { return false }
        self.blinds = blinds
        for i in seats.indices {
            seats[i].bet = 0
            seats[i].committed = 0
            seats[i].hasActed = false
            seats[i].lastAction = nil
            seats[i].status = players.contains(i) ? .active : .out
        }
        let button: Int
        if let d = dealer { button = clockwise(after: d).first { players.contains($0) } ?? players[0] } else { button = players[0] }
        dealer = button
        let sb: Int, bb: Int
        if players.count == 2 {
            sb = button
            bb = players.first { $0 != button }!
        } else {
            sb = clockwise(after: button).first { players.contains($0) }!
            bb = clockwise(after: sb).first { players.contains($0) }!
        }
        smallBlindSeat = sb
        bigBlindSeat = bb
        street = 0
        currentBet = 0
        if ante > 0 {
            for seat in players {
                let paid = max(0, min(ante, seats[seat].chips))
                seats[seat].chips -= paid
                seats[seat].committed += paid
                if seats[seat].chips == 0 { seats[seat].status = .allIn }
                seats[seat].lastAction = "Ante \(paid)"
            }
        }
        post(sb, blinds.small, label: "Small blind")
        post(bb, blinds.big, label: "Big blind")
        currentBet = blinds.big
        lastRaiseSize = blinds.big
        actor = nextActor(after: bb)
        return true
    }

    private mutating func post(_ seat: Int, _ amount: Int, label: String) {
        let paid = put(seat, amount)
        seats[seat].lastAction = "\(label) \(paid)"
    }

    /// Moves up to `amount` chips from `seat`'s stack into its bet. Returns what was paid.
    @discardableResult
    private mutating func put(_ seat: Int, _ amount: Int) -> Int {
        let paid = max(0, min(amount, seats[seat].chips))
        seats[seat].chips -= paid
        seats[seat].bet += paid
        seats[seat].committed += paid
        if seats[seat].chips == 0 && seats[seat].status == .active { seats[seat].status = .allIn }
        return paid
    }

    /// Throws a friendly `GameError` if `seat` may not take `action` now.
    public func validate(_ action: BettingAction, by seat: Int) throws {
        guard seats.indices.contains(seat), seats[seat].status != .out else { throw GameError("You're not in this hand") }
        guard actor == seat, let legal = legalActions(for: seat) else { throw GameError.notYourTurn }
        switch action {
        case .fold:
            break
        case .check:
            guard legal.canCheck else { throw GameError("You can't check — it's \(legal.callAmount) to call") }
        case .call:
            guard !legal.canCheck else { throw GameError("Nothing to call — check instead") }
        case let .raise(to):
            guard legal.canRaise else {
                throw GameError(legal.maxRaiseTo <= legal.currentBet ? "You don't have enough chips to raise"
                                : "You can only call or fold now")
            }
            guard to <= legal.maxRaiseTo else { throw GameError("You only have \(legal.maxRaiseTo) chips") }
            guard to >= legal.minRaiseTo else {
                throw GameError(legal.isOpening ? "The minimum bet is \(legal.minRaiseTo)" : "The minimum raise is to \(legal.minRaiseTo)")
            }
        case .allIn:
            guard legal.stack > 0 else { throw GameError("You have no chips left") }
            // Going all-in for more than a call is a raise, which may be closed.
            if legal.maxRaiseTo > legal.currentBet && !legal.canRaise && legal.callAmount < legal.stack {
                throw GameError("You can only call or fold now")
            }
        }
    }

    /// Applies a validated action and moves the turn on. Throws (changing nothing) when illegal.
    public mutating func apply(_ action: BettingAction, by seat: Int) throws {
        try validate(action, by: seat)
        switch action {
        case .fold:
            seats[seat].status = .folded
            seats[seat].lastAction = "Fold"
        case .check:
            seats[seat].lastAction = "Check"
        case .call:
            let paid = put(seat, currentBet - seats[seat].bet)
            seats[seat].lastAction = seats[seat].status == .allIn ? "All-in \(seats[seat].bet)" : "Call \(paid)"
        case let .raise(to):
            raise(seat, to: to)
        case .allIn:
            let to = seats[seat].bet + seats[seat].chips
            if to <= currentBet {
                put(seat, seats[seat].chips)
                seats[seat].lastAction = "All-in \(seats[seat].bet)"
            } else {
                raise(seat, to: to)
            }
        }
        seats[seat].hasActed = true
        actor = nextActor(after: seat)
    }

    private mutating func raise(_ seat: Int, to: Int) {
        let opening = currentBet == 0
        let size = to - currentBet
        put(seat, to - seats[seat].bet)
        if size >= lastRaiseSize {
            lastRaiseSize = size
            // A full raise reopens the betting for everyone else.
            for i in seats.indices where i != seat && seats[i].status == .active { seats[i].hasActed = false }
        }
        currentBet = to
        if seats[seat].status == .allIn {
            seats[seat].lastAction = "All-in \(to)"
        } else {
            seats[seat].lastAction = opening ? "Bet \(to)" : "Raise to \(to)"
        }
    }

    /// Ends the betting round: bets move to the pot and the next street's first actor is chosen.
    /// The actor is nil when nobody can bet any more (all-in run-out).
    public mutating func startNextStreet() {
        for i in seats.indices {
            seats[i].bet = 0
            if seats[i].status == .active {
                seats[i].hasActed = false
                seats[i].lastAction = nil
            }
        }
        street += 1
        currentBet = 0
        lastRaiseSize = blinds.big
        actor = dealer.flatMap { nextActor(after: $0) } ?? seats.indices.first(where: needsToAct)
    }

    /// Clears the bets in front of players (the round is over) without changing who acts.
    public mutating func collectBets() {
        for i in seats.indices { seats[i].bet = 0 }
        actor = nil
    }

    /// Folds `seat` out of the hand (left the table) and fixes up the turn. Marks it gone for future hands.
    public mutating func removePlayer(_ seat: Int) {
        guard seats.indices.contains(seat) else { return }
        seats[seat].isGone = true
        if seats[seat].status == .active || seats[seat].status == .allIn {
            seats[seat].status = .folded
            seats[seat].lastAction = "Left"
        }
        if let a = actor, a == seat || !needsToAct(a) {
            actor = nextActor(after: a)
        }
        if isRoundComplete { actor = nil }
    }

    // MARK: Pots and payouts

    /// Main pot first, then side pots. Chips a contender cannot win back come back to them as their own pot.
    public func pots() -> [Pot] {
        let contenderSeats = contenders
        let levels = Set(contenderSeats.map { seats[$0].committed }).filter { $0 > 0 }.sorted()
        var pots: [Pot] = []
        var previous = 0
        for level in levels {
            let amount = seats.reduce(0) { $0 + max(0, min($1.committed, level) - previous) }
            let eligible = contenderSeats.filter { seats[$0].committed >= level }
            if let last = pots.last, last.eligible == eligible {
                pots[pots.count - 1].amount += amount
            } else {
                pots.append(Pot(amount: amount, eligible: eligible))
            }
            previous = level
        }
        // Dead money from folded seats above every contender's level.
        let leftover = seats.reduce(0) { $0 + max(0, $1.committed - previous) }
        if leftover > 0 {
            if pots.isEmpty {
                pots.append(Pot(amount: leftover, eligible: contenderSeats))
            } else {
                pots[pots.count - 1].amount += leftover
            }
        }
        return pots.filter { $0.amount > 0 }
    }

    /// Awards every pot. `winners` picks the best seats among a pot's eligible seats (several = split).
    /// Odd chips go one at a time to the winners closest to the dealer's left. Returns chips won per seat.
    @discardableResult
    public mutating func award(winners: ([Int]) -> Set<Int>) -> [Int: Int] {
        var won: [Int: Int] = [:]
        let order = dealer.map { clockwise(after: $0) } ?? Array(seats.indices)
        for pot in pots() {
            var best = winners(pot.eligible).filter { pot.eligible.contains($0) }
            if best.isEmpty { best = Set(pot.eligible) }
            let ordered = order.filter { best.contains($0) }
            guard !ordered.isEmpty else { continue }
            let share = pot.amount / ordered.count
            var remainder = pot.amount % ordered.count
            for seat in ordered {
                var amount = share
                if remainder > 0 { amount += 1; remainder -= 1 }
                won[seat, default: 0] += amount
            }
        }
        for (seat, amount) in won { seats[seat].chips += amount }
        for i in seats.indices {
            seats[i].bet = 0
            seats[i].committed = 0
        }
        actor = nil
        return won
    }

    /// Returns every chip put in this hand to its owner (a cancelled hand).
    public mutating func refundAll() {
        for i in seats.indices {
            seats[i].chips += seats[i].committed
            seats[i].bet = 0
            seats[i].committed = 0
        }
        actor = nil
    }

    /// After the pot is awarded: seats with no chips (or gone) are out. Returns the newly eliminated seats.
    @discardableResult
    public mutating func finishHand() -> [Int] {
        var eliminated: [Int] = []
        for i in seats.indices {
            if seats[i].isGone {
                seats[i].status = .out
            } else if seats[i].chips == 0 {
                if seats[i].status != .out { eliminated.append(i) }
                seats[i].status = .out
            } else {
                seats[i].status = .active
            }
            seats[i].hasActed = false
        }
        actor = nil
        return eliminated
    }
}
