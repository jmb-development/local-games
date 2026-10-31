import Foundation
import GameCore
import Cards
import MentalPoker

// MARK: - Computer player
//
// A Hold'em bot is just another seat: the deck protocol runs through `autoActions` exactly like on a phone (its
// shuffle and lock rounds on a background queue in the app, see `prepare`), it reads its hole cards from its own
// `LocalState`, and it only ever sees the public view (stacks, bets, board, shown hands) and its private view.
//
// STRATEGY
// - Pre-flop: a starting-hand ranking (Chen formula as a percentile of all combos). Opening ranges widen with
//   position (fewer players left to act) and with fewer players at the table; facing a raise it continues with a
//   range that tightens with the raise size and 3-bets the top of it. With 12 big blinds or less it plays
//   push-or-fold. Big decisions (calling a large share of the stack, or an all-in) use Monte Carlo equity against
//   the raiser's likely range and the pot odds.
// - After the flop: Monte Carlo equity (bounded iterations, off the main actor) against each opponent's estimated
//   range: their pre-flop action narrows their starting hands, and each bet or raise they made after the flop makes
//   hands that missed the board less likely. Equity against the pot odds (plus implied odds for draws when stacks
//   are deep) decides fold / call; strong equity bets or raises, sized by strength and board texture (bigger on
//   wet boards). Flush and open-ended straight draws semi-bluff; missed hands sometimes bluff, mostly heads-up.
//   When a bet would leave less than a third of the pot behind it moves all in instead.
// - Personality: each bot draws a tightness and an aggression from its seed, so a table of bots plays differently.
// - Learning: a `HoldEmHabitTracker` counts every opponent's habits from the public views (VPIP, PFR, aggression,
//   folds to bets, c-bets and raises, bluffs shown at showdowns, by bet size), on top of what earlier matches taught
//   it about the people at the table (`known`, persisted by the app). Skilled bots exploit it: they bluff more into
//   players who fold a lot, value-bet thinner and bigger against players who don't, call down players who bluff
//   (especially at the bet sizes they bluff with) and give up more against raises from players who rarely raise.
//
// HOW SKILL SCALES (BotSkill.level, continuous)
// - equity accuracy: 120 to 700 Monte Carlo deals, plus estimation noise that fades to zero at expert;
// - range discipline: weak bots treat every opponent as holding random cards and play far too many hands;
// - calling: weak bots are calling stations (they call with much less than the pot odds ask for);
// - sizing: weak bots often bet a random amount; strong bots size by strength and texture;
// - mistakes: weak bots sometimes make a random (legal) move; bluffing becomes more frequent and better timed;
// - exploiting what it learned: none up to about medium, fully at expert (`BotSkill.exploitation`).

/// The computer player for Texas Hold'em. See the top of this file for its strategy.
public struct HoldEmBot: GameBot {
    public typealias Game = HoldEm

    /// Monte Carlo equity takes a few milliseconds: decide on a background task.
    public static var computesOffMainActor: Bool { true }

    /// How a bot likes to play, drawn from its seed. Both values are in -1...1.
    public struct Personality: Sendable, Hashable {
        /// Positive plays fewer hands, negative more.
        public var tightness: Double
        /// Positive bets, raises and bluffs more, negative calls and checks more.
        public var aggression: Double

        /// e.g. "tight-aggressive".
        public var style: String {
            (tightness >= 0 ? "tight" : "loose") + "-" + (aggression >= 0 ? "aggressive" : "passive")
        }
    }

    public let me: PlayerID
    public let skill: BotSkill
    public let personality: Personality
    private var rng: GameRNG
    private var memory = HandMemory()
    /// What this match showed about everyone at the table.
    private var tracker = HoldEmHabitTracker()
    /// What earlier matches taught it about people at the table (the app's stored habits).
    public let known: [PlayerID: HoldEmHabits]
    /// False: a bot that ignores `known` and exploits nothing (what every bot was before learning; tests compare).
    public let learns: Bool
    /// The last equity estimate (tests and tuning).
    private(set) var lastEquity: Double?

    public init(me: PlayerID, skill: BotSkill, seed: UInt64, known: [PlayerID: HoldEmHabits] = [:], learns: Bool = true) {
        self.me = me
        self.skill = skill
        self.known = learns ? known : [:]
        self.learns = learns
        var rng = GameRNG(seed: seed)
        personality = Personality(tightness: Double.random(in: -1...1, using: &rng),
                                  aggression: Double.random(in: -1...1, using: &rng))
        self.rng = rng
    }

    /// Moves the shuffle and lock rounds off the main actor (what the table view does on a phone). Headless runs
    /// (`wake == nil`) keep computing them inline so matches stay deterministic.
    public mutating func prepare(local: inout HoldEm.LocalState, wake: (@Sendable () -> Void)?) {
        guard let wake else { return }
        local.rounds.computeInBackground { wake() }
    }

    public mutating func act(_ ctx: BotContext<HoldEm>) -> BotDecision<HoldEm.Action> {
        let view = ctx.publicView
        guard !view.isOver else { return .wait }
        observe(view)
        // Sat out (the protocol timed out on this seat): sit back in for the next hand.
        if let seat = view.seat(me), seat.isSittingOut, seat.chips > 0 {
            guard ctx.lastRejection == nil else { return .wait }
            return .play(.sitIn, after: BotThinkTime.delay(BotThinkTime.obvious, using: &rng))
        }
        guard view.phase.isBetting, view.actor == me, let legal = ctx.privateView.legal else { return .wait }
        // Something unexpected was refused: take the move that is always legal.
        if ctx.lastRejection != nil {
            return .play(legal.canCheck ? .check : .fold, after: 0.3)
        }
        guard let cards = ctx.localState.holeCards(for: view.handID), cards.count == 2 else {
            return .play(legal.canCheck ? .check : .fold, after: BotThinkTime.delay(BotThinkTime.obvious, using: &rng))
        }
        let spot = Spot(view: view, legal: legal, me: me, hole: cards.map(\.index))
        let choice = decide(spot)
        if spot.street == 0 {
            switch choice.action {
            case .raise, .allIn: memory.myPreflopRaises += 1
            default: break
            }
        }
        return .play(choice.action, after: thinkTime(choice))
    }

    // MARK: - Observing the table

    /// What the bot saw opponents do this hand (it only sees the latest views, so it keeps notes).
    struct HandMemory: Sendable {
        var hand = -1
        /// Opponents dealt into this hand.
        var dealt: Set<PlayerID> = []
        /// Put chips in voluntarily before the flop (a call or a raise, not just a blind).
        var voluntary: Set<PlayerID> = []
        var preflopRaises: [PlayerID: Int] = [:]
        var postflopBets: [PlayerID: Int] = [:]
        var seen: [PlayerID: Set<String>] = [:]
        /// Raises this bot made before the flop.
        var myPreflopRaises = 0
    }

    /// An opponent's tendencies as this bot believes them: weak bots stick to the defaults and never adapt.
    struct Tendencies {
        /// Share of hands played voluntarily, and raised, before the flop.
        var vpip: Double, pfr: Double
        /// Share of after-flop bets made with a hand that missed (judged from showdowns).
        var bluffiness: Double
        /// Share of after-flop bets faced that were folded.
        var foldRate: Double
    }

    private mutating func observe(_ view: HoldEm.PublicView) {
        tracker.observe(view)
        if memory.hand != view.handNumber {
            memory = HandMemory(hand: view.handNumber)
        }
        guard view.phase.isBetting else { return }
        let street = view.community.count
        for seat in view.seats where seat.playerID != me {
            let id = seat.playerID
            if street == 0 && seat.status != .out { memory.dealt.insert(id) }
            guard let action = seat.lastAction else { continue }
            // A fold or an all-in stays on the seat for the rest of the hand: count it once.
            let once = action.hasPrefix("All-in") || action.hasPrefix("Fold") || action.hasPrefix("Left")
            guard memory.seen[id, default: []].insert(once ? action : "\(street)|\(action)").inserted else { continue }
            let aggressive = Self.isAggressive(action)
            if street == 0 {
                if aggressive { memory.preflopRaises[id, default: 0] += 1 }
                if aggressive || action.hasPrefix("Call") { memory.voluntary.insert(id) }
                continue
            }
            if aggressive { memory.postflopBets[id, default: 0] += 1 }
        }
    }

    static func isAggressive(_ lastAction: String) -> Bool {
        lastAction.hasPrefix("Raise") || lastAction.hasPrefix("Bet") || lastAction.hasPrefix("All-in")
    }

    /// Everything known about `id`: earlier matches (faded like a finished match) plus this one.
    func habits(_ id: PlayerID) -> HoldEmHabits {
        let live = tracker.habits[id] ?? HoldEmHabits()
        guard let earlier = known[id] else { return live }
        return HabitLearning.merged(earlier, match: live)
    }

    /// What this bot believes about `id`: a default player at first, then (for disciplined bots) what it observed.
    func tendencies(_ id: PlayerID) -> Tendencies {
        let h = habits(id)
        let d = discipline
        func blend(_ estimate: Double, prior: Double) -> Double { prior + (estimate - prior) * d }
        return Tendencies(vpip: blend(h.playsHands, prior: HoldEmHabits.Prior.vpip),
                          pfr: blend(h.raisesHands, prior: HoldEmHabits.Prior.pfr),
                          bluffiness: blend(h.bluffiness, prior: HoldEmHabits.Prior.bluffs),
                          foldRate: blend(h.foldsToBets, prior: HoldEmHabits.Prior.foldToBet))
    }

    /// How much this bot bends its play to exploit what it learned (0 for weak bots and non-learning ones).
    var exploitation: Double { learns ? skill.exploitation : 0 }

    /// How carefully the bot reads ranges and tendencies (0 = treats every hand as random).
    private var discipline: Double { skill.scaled(weakest: 0.0, strongest: 1.0) }

    // MARK: - The decision

    /// Everything the decision needs, read from the views.
    struct Spot {
        var hole: [Int]
        var board: [Int]
        var legal: LegalActions
        var bigBlind: Int
        var pot: Int
        /// Opponents still contesting the pot.
        var opponents: [HoldEm.SeatView]
        /// Opponents who still act after me in this betting round.
        var behind: Int
        /// Players dealt into the hand.
        var dealtIn: Int
        /// The smaller of my stack and the biggest opponent's (bets this round included).
        var effectiveStack: Int
        /// I have the button (last to act after the flop).
        var amDealer: Bool

        init(view: HoldEm.PublicView, legal: LegalActions, me: PlayerID, hole: [Int]) {
            self.hole = hole
            board = view.community.map(\.index)
            self.legal = legal
            bigBlind = max(1, view.blinds.big)
            pot = view.pot
            opponents = view.seats.filter { $0.playerID != me && ($0.status == .active || $0.status == .allIn) }
            dealtIn = view.seats.filter { $0.status != .out }.count
            let mine = legal.stack + legal.myBet
            effectiveStack = min(mine, opponents.map { $0.chips + $0.betThisRound }.max() ?? mine)
            // The betting round ends with the big blind pre-flop and with the dealer after the flop.
            let seats = view.seats
            amDealer = view.seat(me)?.isDealer ?? false
            let anchor = board.isEmpty ? seats.firstIndex(where: \.isBigBlind) : seats.firstIndex(where: \.isDealer)
            var behind = 0
            if let m = seats.firstIndex(where: { $0.playerID == me }), let anchor, anchor != m {
                for k in 1..<seats.count {
                    let i = (m + k) % seats.count
                    if seats[i].status == .active { behind += 1 }
                    if i == anchor { break }
                }
            }
            self.behind = behind
        }

        var toCall: Int { legal.callAmount }
        var street: Int { board.count }
        var potOdds: Double { toCall > 0 ? Double(toCall) / Double(pot + toCall) : 0 }
        var effectiveBigBlinds: Double { Double(effectiveStack) / Double(bigBlind) }
    }

    /// What the bot chose and how hard it was (for the think time).
    struct Choice {
        var action: HoldEm.Action
        /// 0 (obvious) ... 1 (a close call).
        var difficulty: Double
        /// Calling or moving all in for most of the stack: take a little longer.
        var bigDecision = false
    }

    /// How much the personality matters: a lot for weak bots, a little for experts.
    private var personalityWeight: Double { skill.scaled(weakest: 1, strongest: 0.4) }
    private var tightness: Double { personality.tightness * 0.25 * personalityWeight }
    private var aggression: Double { 1 + personality.aggression * 0.4 * personalityWeight }

    mutating func decide(_ s: Spot) -> Choice {
        // Weak bots sometimes just do something (always legal).
        if skill.blunders(&rng, weakest: 0.22, strongest: 0) { return randomChoice(s) }
        return s.street == 0 ? preflop(s) : postflop(s)
    }

    private mutating func randomChoice(_ s: Spot) -> Choice {
        let roll = Double.random(in: 0..<1, using: &rng)
        if roll < 0.7 || (!s.legal.canRaise && roll < 0.85) {
            return Choice(action: s.legal.canCheck ? .check : .call, difficulty: 0.3)
        }
        if roll < 0.85, s.legal.canRaise {
            let target = s.legal.minRaiseTo + Int(Double(s.pot) * Double.random(in: 0...0.6, using: &rng))
            return Choice(action: raise(to: target, s), difficulty: 0.4)
        }
        return Choice(action: s.legal.canCheck ? .check : .fold, difficulty: 0.2)
    }

    // MARK: Pre-flop

    private mutating func preflop(_ s: Spot) -> Choice {
        let legal = s.legal, bb = s.bigBlind
        // Weak bots misjudge their cards a little.
        let noise = Double.random(in: -1...1, using: &rng) * skill.scaled(weakest: 0.18, strongest: 0)
        let strength = HoldEmOdds.strength(s.hole[0], s.hole[1]) + noise
        // Weak bots play far too many hands.
        let widen = skill.scaled(weakest: 2.2, strongest: 1.0) * (1 - tightness)
        func inTop(_ fraction: Double) -> Bool { 1 - strength <= min(0.97, fraction * widen) }
        // Weak bots limp and call with almost anything but raise far less often than they play.
        func inRaisingTop(_ fraction: Double) -> Bool { 1 - strength <= min(0.97, fraction * (1 + (widen - 1) * 0.25)) }
        let headsUp = s.dealtIn == 2
        let effBB = s.effectiveBigBlinds
        let shortStack = skill.scaled(weakest: 5.0, strongest: 12.0)

        if legal.currentBet <= bb {
            // Unopened (or limped) pot.
            let limpers = s.opponents.filter { $0.betThisRound >= bb && !$0.isBigBlind }.count
            if effBB <= shortStack && legal.canRaise {
                let push = min(0.85, (0.12 + 0.6 * pow(max(0, 1 - effBB / 12), 1.2)) * (headsUp ? 2.2 : 1)
                               * (s.behind <= 1 ? 1.3 : 1) / Double(1 + limpers))
                if inRaisingTop(push) { return Choice(action: .allIn, difficulty: 0.6, bigDecision: true) }
                if legal.canCheck { return Choice(action: .check, difficulty: 0) }
                if legal.callAmount * 2 <= bb, inTop(push * 1.8) { return Choice(action: .call, difficulty: 0.3) }
                return Choice(action: .fold, difficulty: 0)
            }
            let open: Double
            if legal.canCheck {
                open = 0.14                                      // big blind with the option
            } else if s.behind <= 1 {
                open = headsUp ? 0.72 : 0.48                     // small blind (or the button heads-up)
            } else {
                open = max(0.12, 0.62 * pow(0.72, Double(s.behind - 1)))
            }
            // Weak bots are passive: they limp far more than they raise.
            let raiseFraction = open * (limpers > 0 ? 0.6 : 1) * (0.85 + 0.15 * aggression)
                * skill.scaled(weakest: 0.35, strongest: 1.0)
            if legal.canRaise, inRaisingTop(raiseFraction) {
                let size = (headsUp ? 2.3 : 2.6) + Double(limpers) + (legal.canCheck ? 1 : 0)
                return Choice(action: raise(to: sized(Double(bb) * size, s), s), difficulty: 0.3)
            }
            if legal.canCheck { return Choice(action: .check, difficulty: 0) }
            // Limp: completing the small blind cheaply, over-limping, and (mostly weak bots) calling stations.
            let limp = (legal.callAmount * 2 <= bb ? 0.55 : limpers > 0 ? open * 1.1 : 0)
                + skill.scaled(weakest: 0.35, strongest: 0)
            if inTop(limp) { return Choice(action: .call, difficulty: 0.25) }
            return Choice(action: .fold, difficulty: 0)
        }

        return facingRaise(s, strength: strength)
    }

    /// Facing a raise before the flop: equity against the likely ranges of the players in the pot (the raiser's
    /// is as wide as how often they raise, narrower for re-raises and big sizes, wider for short-stack shoves),
    /// compared with the pot odds.
    private mutating func facingRaise(_ s: Spot, strength: Double) -> Choice {
        let legal = s.legal, bb = Double(s.bigBlind)
        let raiseBB = Double(legal.currentBet) / bb
        var ranges: [HoldEmOdds.Range] = []
        var yetToAct = 0
        for seat in s.opponents {
            let t = tendencies(seat.playerID)
            let raises = memory.preflopRaises[seat.playerID] ?? 0
            if raises > 0 || seat.betThisRound > s.bigBlind {
                var width = t.pfr * (raises >= 2 ? 0.4 : 1)
                if raiseBB > 4, seat.status != .allIn { width *= (4 / raiseBB).squareRoot() }
                let stackBB = Double(seat.chips + seat.betThisRound) / bb
                if seat.status == .allIn, stackBB <= 15 { width = max(width, 0.15 + 0.5 * (1 - stackBB / 15)) }
                ranges.append(range(minStrength: 1 - min(0.9, max(0.03, width)), postflopBets: 0))
            } else if memory.voluntary.contains(seat.playerID) {
                ranges.append(range(minStrength: 1 - min(0.9, max(0.1, t.vpip)), postflopBets: 0))
            } else {
                yetToAct += 1                                    // most likely folds
            }
        }
        if ranges.isEmpty { ranges = [range(minStrength: 0.5, postflopBets: 0)] }
        let equity = estimate(s, ranges: ranges, iterations: skill.scaled(weakest: 80, strongest: 350))
        let ranks = s.hole.map { $0 % 13 }
        let speculative = ranks[0] == ranks[1] || (s.hole[0] / 13 == s.hole[1] / 13 && abs(ranks[0] - ranks[1]) <= 2)
        let deep = s.effectiveBigBlinds > 25 && Double(legal.callAmount) < 0.1 * Double(legal.stack)
        let shallow = legal.callIsAllIn || Double(legal.callAmount) >= 0.3 * Double(legal.stack)
            || legal.currentBet * 3 >= s.effectiveStack
        // Heads-up the button acts last after the flop; multiway, being last to act now is close enough.
        let inPosition = s.opponents.count == 1 ? s.amDealer : s.behind == 0
        var needed = requiredEquity(s) + 0.025 * Double(yetToAct) * discipline
        if !inPosition && !shallow { needed += 0.03 * discipline }
        if speculative && deep { needed -= 0.04 * discipline }
        // Raising takes real equity (weak bots are passive callers, not maniacs), more so after raising already.
        let reraise = (memory.myPreflopRaises > 0 ? 0.08 : 0) + skill.scaled(weakest: 0.15, strongest: 0)
        let raiseAt = max(needed, s.potOdds) + (shallow ? 0.08 : 0.22) / aggression + reraise
        if legal.canRaise, equity >= raiseAt {
            if shallow { return Choice(action: .allIn, difficulty: closeness(equity, raiseAt), bigDecision: true) }
            let target = Double(legal.currentBet) * (inPosition ? 3 : 3.5)
            return Choice(action: raise(to: sized(target, s), s), difficulty: 0.5)
        }
        // An occasional light 3-bet with a playable hand.
        if legal.canRaise, !shallow, inPosition, ranges.count == 1, strength > 0.55, equity >= needed,
           Double.random(in: 0..<1, using: &rng) < 0.12 * aggression * discipline {
            let target = Double(legal.currentBet) * (inPosition ? 3 : 3.5)
            return Choice(action: raise(to: sized(target, s), s), difficulty: 0.6)
        }
        if equity >= needed {
            return Choice(action: .call, difficulty: closeness(equity, needed), bigDecision: shallow)
        }
        return Choice(action: .fold, difficulty: closeness(equity, needed) * 0.7, bigDecision: shallow)
    }

    // MARK: After the flop

    private mutating func postflop(_ s: Spot) -> Choice {
        let legal = s.legal
        var foldRate = 0.0
        let ranges = s.opponents.map { seat -> HoldEmOdds.Range in
            let t = tendencies(seat.playerID)
            foldRate += t.foldRate / Double(s.opponents.count)
            let raises = memory.preflopRaises[seat.playerID] ?? 0
            let minStrength: Double
            if raises > 0 {
                minStrength = 1 - t.pfr * (raises >= 2 ? 0.4 : 1)
            } else if memory.voluntary.contains(seat.playerID) {
                minStrength = 1 - t.vpip
            } else {
                minStrength = 0                                  // checked the big blind, or limped from the small
            }
            var r = range(minStrength: min(0.95, max(0, minStrength)), postflopBets: memory.postflopBets[seat.playerID] ?? 0)
            r.bluffiness = min(0.85, max(0.1, t.bluffiness))
            return r
        }
        let equity = estimate(s, ranges: ranges, iterations: skill.scaled(weakest: 120, strongest: 700))
        let k = Double(max(1, s.opponents.count))
        let read = exploitRead(s)
        // Bet thinner against players who rarely fold, and bluff them less.
        let stubborn = min(1, max(0, (0.4 - foldRate) / 0.4))
        // Weak bots only bet what they think is a strong hand (and then call a lot).
        let value = 0.5 / k.squareRoot() + 0.12 - 0.06 * stubborn + skill.scaled(weakest: 0.1, strongest: 0.0)
            - 0.08 * read.station
        let strong = value + 0.18
        let wet = HoldEmOdds.wetness(s.board)
        let draw = s.street < 5 && (HoldEmOdds.hasFlushDraw(hole: s.hole, board: s.board)
                                    || HoldEmOdds.hasStraightDraw(hole: s.hole, board: s.board))
        let bluffRate = skill.scaled(weakest: 0.04, strongest: 0.14) * aggression * min(1.6, max(0.3, foldRate / 0.4))
            * (1 + 3 * read.folder)
        let headsUp = s.opponents.count == 1
        let pot = Double(s.pot)
        // Bluffs and semi-bluffs only while they don't put the whole stack at risk.
        let roomToBluff = Double(legal.stack) >= pot * 1.2
        let valueSize = 1 + 0.25 * stubborn + 0.3 * read.station

        if legal.canCheck {
            if legal.canRaise, equity >= strong {
                // Occasionally slow-play a monster on a dry board.
                if wet < 0.3, Double.random(in: 0..<1, using: &rng) < 0.12 * (1 - aggression / 2) {
                    return Choice(action: .check, difficulty: 0.4)
                }
                return Choice(action: bet(pot * (0.7 + 0.3 * wet) * valueSize, s), difficulty: 0.4)
            }
            if legal.canRaise, equity >= value, Double.random(in: 0..<1, using: &rng) < 0.8 {
                return Choice(action: bet(pot * (0.45 + 0.25 * wet) * valueSize, s), difficulty: closeness(equity, value))
            }
            if legal.canRaise, draw, roomToBluff, Double.random(in: 0..<1, using: &rng) < 0.35 * aggression * (headsUp ? 1 : 0.5) {
                return Choice(action: bet(pot * 0.55, s), difficulty: 0.5)
            }
            // A continuation bet as the pre-flop raiser, more often into players who give up on the flop.
            if legal.canRaise, roomToBluff, headsUp, s.street == 3, memory.myPreflopRaises > 0, read.cbetFolder > 0,
               Double.random(in: 0..<1, using: &rng) < 0.7 * read.cbetFolder {
                return Choice(action: bet(pot * 0.5, s), difficulty: 0.5)
            }
            let lastToAct = s.behind == 0
            // Against players who fold to bets a lot, middling hands bet too (they'd only win by checking down).
            if legal.canRaise, roomToBluff, equity < 0.3 + 0.3 * read.folder,
               Double.random(in: 0..<1, using: &rng) < bluffRate * (headsUp ? 1 : 0.35) * (lastToAct ? 1.5 : 1) {
                return Choice(action: bet(pot * 0.6, s), difficulty: 0.6)
            }
            return Choice(action: .check, difficulty: equity < 0.2 ? 0 : 0.3)
        }

        // Facing a bet: call down players who bluff at this size, give more credit to those who rarely bet.
        let needed = requiredEquity(s) - (draw && s.effectiveStack > 4 * legal.callAmount ? 0.06 : 0)
            - read.callDown
        if legal.canRaise, equity >= max(strong + 0.05, needed + 0.25) {
            let raiseBy = max(Double(legal.minRaiseTo - legal.currentBet), (pot + Double(legal.callAmount)) * (0.65 + 0.35 * wet))
            return Choice(action: raise(to: sized(Double(legal.currentBet) + raiseBy, s), s), difficulty: 0.5,
                          bigDecision: legal.maxRaiseTo <= legal.currentBet * 3)
        }
        if legal.canRaise, draw, headsUp, s.street == 3, roomToBluff,
           Double.random(in: 0..<1, using: &rng) < 0.12 * aggression {
            let target = Double(legal.currentBet) * 2.8
            return Choice(action: raise(to: sized(target, s), s), difficulty: 0.6)
        }
        // A bluff raise against a bettor who gives up when raised.
        if legal.canRaise, headsUp, roomToBluff, read.raiseFolder > 0,
           Double.random(in: 0..<1, using: &rng) < 0.6 * read.raiseFolder {
            let target = Double(legal.currentBet) * 2.8
            return Choice(action: raise(to: sized(target, s), s), difficulty: 0.6)
        }
        let big = legal.callIsAllIn || Double(legal.callAmount) >= 0.4 * Double(legal.stack)
        if equity >= needed {
            return Choice(action: .call, difficulty: closeness(equity, needed), bigDecision: big)
        }
        return Choice(action: .fold, difficulty: closeness(equity, needed), bigDecision: big)
    }

    // MARK: Exploiting what it learned

    /// How the bot bends its after-flop play to the opponents' habits, already scaled by `exploitation` and by how
    /// sure the read is (0 = play its normal game).
    struct ExploitRead {
        /// 0...1: the opponents fold to bets far more than usual (bluff them more).
        var folder = 0.0
        /// 0...1: they fold to flop continuation bets a lot.
        var cbetFolder = 0.0
        /// 0...1: they bet, then fold when raised, a lot (heads-up bluff raises).
        var raiseFolder = 0.0
        /// 0...1: they rarely fold (value-bet thinner and bigger).
        var station = 0.0
        /// Equity to knock off (or, negative, add to) the price of a call against the player who bet.
        var callDown = 0.0
    }

    func exploitRead(_ s: Spot) -> ExploitRead {
        let e = exploitation
        guard e > 0, !s.opponents.isEmpty else { return ExploitRead() }
        var read = ExploitRead()
        let n = Double(s.opponents.count)
        for seat in s.opponents {
            let h = habits(seat.playerID)
            let sure = HabitLearning.confidence(h.foldToBet.trials, halfAt: 8)
            read.folder += e * sure * min(1, max(0, (h.foldsToBets - 0.45) / 0.35)) / n
            read.station += e * sure * min(1, max(0, (0.35 - h.foldsToBets) / 0.3)) / n
            let cbetSure = HabitLearning.confidence(h.foldToCBet.trials, halfAt: 5)
            read.cbetFolder += e * cbetSure * min(1, max(0, (h.foldsToCBets - 0.45) / 0.4)) / n
            let raiseSure = HabitLearning.confidence(h.foldToRaise.trials, halfAt: 5)
            read.raiseFolder += e * raiseSure * min(1, max(0, (h.foldsToRaises - 0.55) / 0.35)) / n
        }
        // Several opponents: everyone has to fold for a bluff to work.
        if s.opponents.count > 1 { read.folder *= 0.5; read.cbetFolder = 0; read.raiseFolder = 0 }
        if s.toCall > 0, let bettor = s.opponents.max(by: { $0.betThisRound < $1.betThisRound }), bettor.betThisRound > 0 {
            let h = habits(bettor.playerID)
            let before = Double(max(1, s.pot - bettor.betThisRound))
            let bluff = h.bluffiness(forBet: Double(bettor.betThisRound) / before)
            let sure = HabitLearning.confidence(h.bluffs.trials, halfAt: 4)
            var shift = sure * 0.45 * (bluff - HoldEmHabits.Prior.bluffs)
            // A player who almost never bets or raises without being made to has it when they do.
            let aggressionSure = HabitLearning.confidence(h.aggression.trials, halfAt: 8)
            shift -= aggressionSure * 0.3 * max(0, 0.35 - h.aggressiveShare)
            read.callDown = e * min(0.15, max(-0.08, shift))
        }
        return read
    }

    // MARK: Helpers

    /// An opponent's range as this bot imagines it: weak bots barely narrow ranges at all.
    private func range(minStrength: Double, postflopBets: Int) -> HoldEmOdds.Range {
        HoldEmOdds.Range(minStrength: minStrength * discipline, looseness: 0.2,
                                postflopAggression: discipline >= 0.3 ? postflopBets : 0,
                                bluffiness: 0.35)
    }

    /// Monte Carlo equity, blurred for weak bots.
    private mutating func estimate(_ s: Spot, ranges: [HoldEmOdds.Range], iterations: Int) -> Double {
        let raw = HoldEmOdds.equity(hole: s.hole, board: s.board, ranges: ranges, iterations: max(20, iterations),
                                    using: &rng)
        let noise = (Double.random(in: -1...1, using: &rng) + Double.random(in: -1...1, using: &rng)) / 2
        let estimate = min(1, max(0, raw + noise * skill.scaled(weakest: 0.2, strongest: 0)))
        lastEquity = estimate
        return estimate
    }

    /// The equity a call needs: the pot odds for a strong bot, much less for a weak "calling station".
    private func requiredEquity(_ s: Spot) -> Double {
        s.potOdds * skill.scaled(weakest: 0.45, strongest: 1) * (1 - 0.08 * (aggression - 1))
    }

    private func closeness(_ equity: Double, _ threshold: Double) -> Double {
        max(0, 1 - abs(equity - threshold) * 5)
    }

    /// A bet of about `amount` chips (`legal.currentBet` is 0 when this is called with `canCheck`).
    private mutating func bet(_ amount: Double, _ s: Spot) -> HoldEm.Action {
        raise(to: sized(Double(s.legal.currentBet) + amount, s), s)
    }

    /// A chosen size, rounded like a person would; weak bots often pick a random size instead.
    private mutating func sized(_ target: Double, _ s: Spot) -> Int {
        var t = target
        if skill.blunders(&rng, weakest: 0.5, strongest: 0) {
            t = Double(s.legal.minRaiseTo) + Double.random(in: 0...1.2, using: &rng) * Double(max(s.pot, s.bigBlind))
        }
        let step = t > Double(10 * s.bigBlind) ? max(5, s.bigBlind / 2) : 5
        return Int((t / Double(step)).rounded()) * step
    }

    /// A legal raise to about `target`. Moves all in when that is the size, or when it would leave less than a
    /// third of the pot behind. When raising is not allowed it calls (or checks).
    private func raise(to target: Int, _ s: Spot) -> HoldEm.Action {
        let legal = s.legal
        guard legal.canRaise else { return legal.canCheck ? .check : .call }
        let to = max(legal.minRaiseTo, min(legal.maxRaiseTo, target))
        if to >= legal.maxRaiseTo || (legal.maxRaiseTo - to) * 3 < s.pot + (to - legal.myBet) { return .allIn }
        return .raise(to: to)
    }

    private mutating func thinkTime(_ choice: Choice) -> TimeInterval {
        if choice.bigDecision {
            return BotThinkTime.delay(1.0...2.8, using: &rng, weight: 0.4 + choice.difficulty / 2)
        }
        if choice.difficulty < 0.05 {
            return BotThinkTime.delay(BotThinkTime.obvious, using: &rng)
        }
        return BotThinkTime.delay(using: &rng, weight: choice.difficulty)
    }
}

extension HoldEm: BotPlayable {
    public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> HoldEmBot {
        makeBot(me: me, players: players, skill: skill, seed: seed, habits: [:])
    }

    /// Short freeze-outs are often decided by a few all-in pots, so one result says little about the player:
    /// adaptive difficulty moves at half speed.
    public static var botSupport: BotSupport {
        BotSupport.standard(for: info, adaptiveGain: 0.5) ?? BotSupport(opponents: 1...1, defaultOpponents: 1)
    }
}
