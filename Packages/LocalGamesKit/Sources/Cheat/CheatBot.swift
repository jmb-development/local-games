import Foundation
import GameCore
import Cards

/// Computer player for Cheat.
///
/// It sees what a player at the table sees: its own hand, the card counts, each claim, who believed it and, after a
/// call, the revealed cards and who took the pile. From that it keeps card-counting memory:
/// - the cards it put on the pile itself (until someone picks the pile up),
/// - cards it knows are in an opponent's hand (the pile it watched them pick up, and the cards revealed in a call),
/// - how often each opponent was caught bluffing or proved honest.
///
/// Playing: it tells the truth when it holds the rank, now and then slips one extra card in, and bluffs with the
/// cards whose rank it will be asked for last. Calling: a claim is impossible when the cards it can account for
/// elsewhere plus the claim exceed four; otherwise it estimates the chance the claimant held that many (a
/// hypergeometric draw from the unknown cards) adjusted by the claimant's record, and calls above a threshold that
/// drops when the claimant is about to go out (calling someone's last cards costs nothing: if they were honest they
/// win anyway).
///
/// Learning: a `CheatHabitTracker` counts each opponent's called bluffs (by claim size) and how often they call,
/// on top of what earlier matches taught it about the people at the table (`known`, stored by the app). Skilled bots
/// (`BotSkill.exploitation`) lean their lie estimate toward a person's record at that claim size, and bluff more
/// boldly against tables that rarely call (less against ones that call a lot).
///
/// Strength (`BotSkill.level`, continuous): memory reliability (25% to 100% of facts remembered), how noisy the
/// suspicion estimate is, how often obviously impossible claims are noticed, how often it plays a clueless random
/// move instead of a considered one, and how quickly it reacts in the challenge window.
public struct CheatBot: GameBot {
    public typealias Game = Cheat

    public let me: PlayerID
    public let skill: BotSkill
    private var rng: GameRNG
    /// Personality: how much this bot likes to bluff (0.6 to 1.4 times the usual rate).
    let bluffiness: Double

    // Memory.
    private var lastHand: Set<Card>?
    private var lastPlaySeen = 0
    private var lastShowdownSeen = 0
    /// Cards certainly in the face-down pile (ones this bot played since the last pick-up).
    private(set) var pileKnown: Set<Card> = []
    /// Cards certainly in a player's hand (they haven't played since the bot learned it). A player who leaves takes
    /// theirs out of the game, which still means "not in the claimant's hand", so they are kept.
    private(set) var handKnown: [PlayerID: Set<Card>] = [:]
    /// Cards in a player's hand or in the pile (they played since the bot learned they held them).
    private(set) var fuzzy: [PlayerID: Set<Card>] = [:]
    /// What the bot knew was in the claimant's hand just before their current play.
    private var claimantKnown: Set<Card> = []
    private(set) var caughtLying: [PlayerID: Int] = [:]
    private(set) var provedHonest: [PlayerID: Int] = [:]
    /// The bot's call-or-believe decision for the open window (kept so later view changes don't re-roll it).
    private var plan: (play: Int, call: Bool, delay: TimeInterval)?
    /// What this match showed about everyone's bluffing and calling.
    private var tracker = CheatHabitTracker()
    /// What earlier matches taught it about people at the table.
    public let known: [PlayerID: CheatHabits]
    /// False: ignores `known` and exploits nothing (the bot before learning; tests compare).
    public let learns: Bool

    /// Chance of remembering any one fact. Even the expert forgets one in ten: with perfect memory two experts catch
    /// every bluff and a two-player game never ends.
    var recall: Double { skill.scaled(weakest: 0.25, strongest: 0.9) }
    /// Chance of a clueless move (random cards; random call or belief).
    var cluelessChance: Double { skill.scaled(weakest: 0.55, strongest: 0) }

    public init(me: PlayerID, skill: BotSkill, seed: UInt64, known: [PlayerID: CheatHabits] = [:], learns: Bool = true) {
        self.me = me
        self.skill = skill
        self.known = learns ? known : [:]
        self.learns = learns
        var rng = GameRNG(seed: seed)
        self.bluffiness = 0.6 + 0.8 * Double.random(in: 0..<1, using: &rng)
        self.rng = rng
    }

    public mutating func act(_ context: BotContext<Cheat>) -> BotDecision<Cheat.Action> {
        let view = context.publicView, mine = context.privateView
        observe(view, mine)
        switch view.phase {
        case .playing:
            guard mine.isMyPlay, !mine.hand.isEmpty else { return .wait }
            let cards = context.lastRejection == nil ? choosePlay(view, hand: mine.hand) : [mine.hand[0]]
            let delay = BotThinkTime.delay(using: &rng, weight: min(1, Double(mine.hand.count) / 14))
            return .play(.play(cards), after: delay)
        case .challengeWindow:
            guard mine.canCall, let last = view.lastPlay else { return .wait }
            if plan?.play != last.number {
                let call = shouldCall(view, hand: mine.hand)
                plan = (last.number, call.call, reactionDelay(call: call.call, certain: call.certain))
            }
            guard let plan else { return .wait }
            if plan.call { return .play(.callCheat, after: plan.delay) }
            return mine.canPass ? .play(.pass, after: plan.delay) : .wait
        case .showdown, .finished:
            return .wait
        }
    }

    // MARK: - Playing

    /// The cards to put down for the current rank.
    mutating func choosePlay(_ view: Cheat.PublicView, hand: [Card]) -> [Card] {
        let rank = view.currentRank
        let truthful = hand.filter { $0.rank == rank }
        let others = hand.filter { $0.rank != rank }
        if others.isEmpty { return Array(truthful.prefix(Cheat.maxCardsPerPlay)) }   // all true, maybe the last cards

        if skill.blunders(&rng, weakest: cluelessChance, strongest: 0) {
            // A clueless player: one or two cards, as often a random one as the right one.
            if !truthful.isEmpty, Double.random(in: 0..<1, using: &rng) < 0.5 { return truthful }
            let count = min(hand.count, Double.random(in: 0..<1, using: &rng) < 0.3 ? 2 : 1)
            return Array(rng.shuffled(hand).prefix(count))
        }

        let spare = sparest(others, view: view)
        let pile = view.pileCount
        let bold = boldness(view)
        if !truthful.isEmpty {
            // Slip one extra card in now and then, when it is cheap to be caught and wouldn't be our last card.
            var play = Array(truthful.prefix(Cheat.maxCardsPerPlay))
            let slip = 0.22 * bluffiness * skill.level * (pile <= 6 ? 1 : 0.4) * bold
            if play.count < 3, hand.count - play.count >= 2, Double.random(in: 0..<1, using: &rng) < slip,
               let extra = spare.first {
                play.append(extra)
            }
            return play
        }
        // No card of the rank: bluff with the cards we'll be asked for last.
        var count = 1
        if hand.count >= 9, pile <= 5, Double.random(in: 0..<1, using: &rng) < 0.18 * bluffiness * skill.level * bold { count = 2 }
        return Array(spare.prefix(count))
    }

    /// `cards` ordered from least needed to most needed: a card is needed sooner when the bot's own turns reach its
    /// rank sooner (the rank goes up by one every turn, and the bot plays every `n`-th turn).
    func sparest(_ cards: [Card], view: Cheat.PublicView) -> [Card] {
        let seats = view.seats.map(\.id)
        let n = max(1, seats.count)
        func turnsUntil(_ rank: Rank) -> Int {
            let d = (Self.index(rank) - Self.index(view.currentRank) + 13) % 13
            for j in 1...13 where (j * n) % 13 == d { return j }
            return 13
        }
        // Ranks held in quantity are easier to unload honestly later, so single odd cards go first.
        var counts: [Rank: Int] = [:]
        for c in cards { counts[c.rank, default: 0] += 1 }
        return cards.sorted { a, b in
            let ka = turnsUntil(a.rank) * 4 - (counts[a.rank] ?? 0)
            let kb = turnsUntil(b.rank) * 4 - (counts[b.rank] ?? 0)
            return ka != kb ? ka > kb : a < b
        }
    }

    static func index(_ rank: Rank) -> Int { rank == .ace ? 0 : rank.rawValue - 1 }

    // MARK: - Calling

    /// Whether to call Cheat on the open play, and whether the bot is certain it is a lie.
    mutating func shouldCall(_ view: Cheat.PublicView, hand: [Card]) -> (call: Bool, certain: Bool) {
        guard let last = view.lastPlay else { return (false, false) }
        let claimant = last.player, rank = last.rank, n = last.count
        let left = view.seats.first { $0.id == claimant }?.cards ?? 0

        if skill.blunders(&rng, weakest: cluelessChance, strongest: 0) {
            return (Double.random(in: 0..<1, using: &rng) < (left == 0 ? 0.6 : 0.25), false)
        }

        // Cards of the claimed rank we know are not in the claimant's hand.
        var accounted = hand.filter { $0.rank == rank }.count + pileKnown.filter { $0.rank == rank }.count
        for (player, cards) in handKnown where player != claimant { accounted += cards.filter { $0.rank == rank }.count }
        for (player, cards) in fuzzy where player != claimant { accounted += cards.filter { $0.rank == rank }.count }
        if accounted + n > 4 {
            let noticed = Double.random(in: 0..<1, using: &rng) < skill.scaled(weakest: 0.35, strongest: 1)
            if noticed { return (true, true) }
        }

        // Their last cards: if they told the truth they win whether or not we call, so calling can only help.
        if left == 0 { return (true, false) }

        let pLie = lieProbability(view, last: last, accounted: accounted)
        let noise = Double.random(in: -1...1, using: &rng) * skill.scaled(weakest: 0.3, strongest: 0.03)
        let estimate = pLie + noise

        // Calling right hands the pile to one opponent; calling wrong hands it to us. With more players the first
        // matters less to us, so be pickier.
        var threshold = view.seats.count <= 2 ? 0.5 : 0.62
        if left <= 2 { threshold -= 0.15 }
        else if left <= 4 { threshold -= 0.06 }
        if view.pileCount >= 14 { threshold += 0.08 }     // a big pile makes a wrong call expensive
        return (estimate > threshold, false)
    }

    /// The chance the claimant's play contains a card that isn't the claimed rank.
    ///
    /// Bayesian: how many cards of the rank the claimant held (k) follows a hypergeometric draw from the cards the
    /// bot can't place, plus any it knows they hold. An honest player with k cards plays all k; a player with none
    /// must bluff (usually one card); some slip one extra card in; and players caught lying a lot are treated as
    /// partly random. The claim size n is weighed against all of these. Weaker bots blend in a naive "bigger claims
    /// are fishier" rule.
    func lieProbability(_ view: Cheat.PublicView, last: Cheat.LastPlay, accounted: Int) -> Double {
        let n = min(max(last.count, 1), Cheat.maxCardsPerPlay)
        let naive = [0.12, 0.3, 0.55, 0.8][n - 1]
        let claimant = last.player
        let left = view.seats.first { $0.id == claimant }?.cards ?? 0
        let before = left + n
        let knownInHand = claimantKnown.filter { $0.rank == last.rank }.count
        let liesSeen = caughtLying[claimant] ?? 0, truthsSeen = provedHonest[claimant] ?? 0
        let habit = (Double(liesSeen) + 1) / (Double(liesSeen + truthsSeen) + 4)

        // Cards whose owner the bot doesn't know: everything in other hands and the pile, minus what it knows.
        let otherCards = view.seats.filter { $0.id != me }.map(\.cards).reduce(0, +) + n
        let knownElsewhere = handKnown.filter { $0.key != claimant }.values.map(\.count).reduce(0, +)
            + fuzzy.filter { $0.key != claimant }.values.map(\.count).reduce(0, +)
        let pool = max(1, otherCards + max(0, view.pileCount - n) - pileKnown.count - knownElsewhere - claimantKnown.count)
        let unknownOfRank = max(0, 4 - accounted - knownInHand)
        let slots = max(0, before - claimantKnown.count)
        var held = [Double](repeating: 0, count: 5)              // P(k = 0...4)
        for extra in 0...4 where knownInHand + extra <= 4 {
            held[knownInHand + extra] = Self.exactly(extra, successes: unknownOfRank, draws: slots, population: pool)
        }

        let slip = min(0.4, max(0.04, 0.06 + 0.5 * (habit - 0.25)))
        let chaos = min(0.6, max(0, (habit - 0.35) * 1.3))
        let bluffSize = [0.8, 0.17, 0.03, 0.0][n - 1]            // cards played when holding none
        let randomSize = [0.7, 0.3, 0.0, 0.0][n - 1]
        var honest = held[n] * (1 - slip)
        for k in stride(from: n + 1, through: 4, by: 1) { honest += held[k] * 0.1 }
        var lie = held[0] * bluffSize
        if n >= 2 { lie += held[n - 1] * slip }
        if n >= 3 { lie += held[n - 2] * slip * 0.3 }
        honest = (1 - chaos) * honest + chaos * randomSize * 0.02
        lie = (1 - chaos) * lie + chaos * randomSize
        let model = honest + lie > 0 ? lie / (honest + lie) : 0.5

        let blend = skill.level
        let estimate = blend * model + (1 - blend) * naive

        // What this player's called claims of this size turned out to be, in earlier matches and this one.
        let e = exploitation
        guard e > 0 else { return estimate }
        let h = habits(claimant)
        let sure = HabitLearning.confidence(h.lies(claiming: n).trials + 0.5 * h.liesAll.trials, halfAt: 5)
        let weight = 0.75 * e * sure
        return (1 - weight) * estimate + weight * h.lieRate(claiming: n)
    }

    // MARK: - What it learned

    /// How much this bot bends its play to what it learned (0 for weak bots and non-learning ones).
    var exploitation: Double { learns ? skill.exploitation : 0 }

    /// Everything known about `id`: earlier matches (faded like a finished match) plus this one.
    func habits(_ id: PlayerID) -> CheatHabits {
        let live = tracker.habits[id] ?? CheatHabits()
        guard let earlier = known[id] else { return live }
        return HabitLearning.merged(earlier, match: live)
    }

    /// Multiplier for its optional bluffs: above 1 when the most suspicious opponent still rarely calls, below 1
    /// when someone calls a lot. Exactly 1 for bots that don't exploit.
    func boldness(_ view: Cheat.PublicView) -> Double {
        let e = exploitation
        guard e > 0 else { return 1 }
        let prior = CheatHabits.Prior.calls
        var highest = 0.0
        for seat in view.seats where seat.id != me {
            let h = habits(seat.id)
            let sure = HabitLearning.confidence(h.calls.trials, halfAt: 8)
            highest = max(highest, prior + sure * (h.callRate - prior))
        }
        return 1 + e * min(0.9, max(-0.6, (prior - highest) * 3))
    }

    /// P(X = x) for X ~ Hypergeometric(population, successes, draws).
    static func exactly(_ x: Int, successes: Int, draws: Int, population: Int) -> Double {
        let draws = min(draws, population), successes = min(successes, population)
        guard x >= 0, x <= draws, x <= successes, draws - x <= population - successes else { return 0 }
        return exp(logChoose(successes, x) + logChoose(population - successes, draws - x) - logChoose(population, draws))
    }

    static func logChoose(_ n: Int, _ k: Int) -> Double {
        guard k >= 0, k <= n else { return -.infinity }
        return lgamma(Double(n + 1)) - lgamma(Double(k + 1)) - lgamma(Double(n - k + 1))
    }

    /// P(X ≥ need) for X ~ Hypergeometric(population, successes, draws).
    static func atLeast(_ need: Int, successes: Int, draws: Int, population: Int) -> Double {
        guard need > 0 else { return 1 }
        let draws = min(draws, population), successes = min(successes, population)
        guard need <= min(draws, successes) else { return 0 }
        let total = logChoose(population, draws)
        var p = 0.0
        for x in need...min(draws, successes) {
            p += exp(logChoose(successes, x) + logChoose(population - successes, draws - x) - total)
        }
        return min(1, max(0, p))
    }

    /// Seconds before calling or believing, inside the six-second window: sharper players react faster to a sure
    /// lie, and a hard decision takes longer than an easy one.
    mutating func reactionDelay(call: Bool, certain: Bool) -> TimeInterval {
        let window = Double(Cheat.challengeSeconds)
        let base: ClosedRange<Double>
        if certain {
            let start = skill.scaled(weakest: 1.6, strongest: 0.7)
            base = start...(start + 1.1)
        } else if call {
            base = 1.4...3.6
        } else {
            base = 1.0...3.8
        }
        return min(window - 1.2, Double.random(in: base, using: &rng))
    }

    // MARK: - Memory

    /// Updates the card-counting memory from what changed since the last views.
    mutating func observe(_ view: Cheat.PublicView, _ mine: Cheat.PrivateView) {
        let hand = Set(mine.hand)
        defer { lastHand = hand }
        tracker.observe(view)

        // Cards that left my hand went face down onto the pile.
        if let before = lastHand {
            // (Sorted: Set order differs between launches, and every `remember()` draws from the RNG.)
            for card in before.subtracting(hand).sorted() where remember() { pileKnown.insert(card) }
        }

        // A new play by someone else: what we knew of their hand may now be in the pile.
        if let last = view.lastPlay, last.number > lastPlaySeen {
            lastPlaySeen = last.number
            fade()
            if last.player != me {
                claimantKnown = handKnown[last.player] ?? []
                fuzzy[last.player, default: []].formUnion(handKnown[last.player] ?? [])
                handKnown[last.player] = []
            } else {
                claimantKnown = []
            }
        }

        // A call: the pile (with the revealed cards) went to one player.
        if let showdown = view.phase.showdown, let last = view.lastPlay, last.number > lastShowdownSeen {
            lastShowdownSeen = last.number
            if let liar = showdown.liar { caughtLying[liar, default: 0] += 1 } else { provedHonest[last.player, default: 0] += 1 }
            if showdown.takesPile != me {
                var learned: Set<Card> = []
                for card in pileKnown.union(showdown.revealed).sorted() where remember() { learned.insert(card) }
                handKnown[showdown.takesPile, default: []].formUnion(learned)
            }
            pileKnown = []
            fuzzy = [:]
        }
    }

    /// Memories fade a little with every play (people lose track of old pick-ups).
    private mutating func fade() {
        let forget = skill.scaled(weakest: 0.1, strongest: 0.02)
        func thin(_ cards: Set<Card>, _ rng: inout GameRNG) -> Set<Card> {
            Set(cards.sorted().filter { _ in Double.random(in: 0..<1, using: &rng) >= forget })
        }
        pileKnown = thin(pileKnown, &rng)
        for key in handKnown.keys.sorted(by: { $0.rawValue < $1.rawValue }) { handKnown[key] = thin(handKnown[key] ?? [], &rng) }
        for key in fuzzy.keys.sorted(by: { $0.rawValue < $1.rawValue }) { fuzzy[key] = thin(fuzzy[key] ?? [], &rng) }
    }

    private mutating func remember() -> Bool {
        recall >= 1 || Double.random(in: 0..<1, using: &rng) < recall
    }
}

extension Cheat: BotPlayable {
    public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> CheatBot {
        makeBot(me: me, players: players, skill: skill, seed: seed, habits: [:])
    }

    /// At least three computer opponents. With two or three players nearly every forced bluff can be deduced and
    /// called, the pile keeps changing hands, and many games were still going after an hour of play in bot-only
    /// runs at every skill; four-player tables finished every time (usually in 5 to 20 minutes). A LAN lobby can
    /// still seat any number of computer players.
    public static var botSupport: BotSupport {
        BotSupport(opponents: 3...(info.maxPlayers - 1), defaultOpponents: 3)
    }
}
