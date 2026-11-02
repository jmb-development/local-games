import Foundation
import GameCore

// MARK: - Offers, picks and perk valuation (spec §2.4, §2.5, §5.1)

extension PerkDuel {
    /// Tier ticket weights for one offer (spec §2.4). `round` is the round just finished (1-based); `behind`
    /// (`d`) is the most wins of any other present fighter minus mine, clamped 0…4; `lead` is mine minus that.
    public static func tierWeights(round r: Int, behind d: Int, lead: Int, legendaryCapReached: Bool) -> [Int] {
        let d = d.clamped(0, 4)
        let common = max(140, 248 - 12 * (r - 1) - 16 * d)
        let uncommon = min(128, 104 + 4 * (r - 1))
        let rare = min(88, 36 + 6 * (r - 1) + 8 * d)
        let legendary = (r < 2 || lead > 0 || legendaryCapReached) ? 0 : min(36, 12 + 3 * (r - 2) + 6 * d)
        return [common, uncommon, rare, legendary]
    }

    /// One weighted draw: an index into `weights` (nil when all are 0). Walks in order with
    /// `rng.int(in: 0...total-1)`.
    static func weightedIndex(_ weights: [Int], rng: inout GameRNG) -> Int? {
        let total = weights.reduce(0, +)
        guard total > 0 else { return nil }
        var ticket = rng.int(in: 0...(total - 1))
        for (k, w) in weights.enumerated() {
            if ticket < w { return k }
            ticket -= w
        }
        return nil
    }

    /// Who is asking for an offer, and what the table looks like to them.
    struct OfferContext {
        var round: Int
        var presentPlayers: Int
        var owned: [Perk]
        var behind: Int
        var lead: Int
        var lastOffer: [Perk]
        var dryOffers: Int
        /// Held by anyone at the table, or drawn for an earlier seat in this break.
        var takenLegendaries: [Perk]
        /// Some rival needs only one more round win.
        var rivalOnMatchPoint: Bool

        var redeeming: Bool { owned.contains(.rainCheck) }
        var legendaryCapReached: Bool {
            owned.filter { $0.rarity == .legendary }.count >= (behind >= 2 ? 2 : 1)
        }
    }

    /// The context for fighter `i` right after a round.
    static func offerContext(_ state: State, _ i: Int, takenLegendaries: [Perk]) -> OfferContext {
        let me = state.fighters[i]
        let others = state.fighters.filter { $0.isPresent && $0.seat != me.seat }
        let best = others.map(\.wins).max() ?? 0
        return OfferContext(round: state.round, presentPlayers: state.fighters.filter(\.isPresent).count,
                            owned: me.perks, behind: (best - me.wins).clamped(0, 4), lead: me.wins - best,
                            lastOffer: me.lastOffer, dryOffers: me.dryOffers, takenLegendaries: takenLegendaries,
                            rivalOnMatchPoint: others.contains { $0.wins >= state.winsToTake - 1 })
    }

    /// May `p` be offered at all in this context (ignoring the other cards and `lastOffer`)?
    static func isEligible(_ p: Perk, _ c: OfferContext) -> Bool {
        let d = p.meta
        guard d.weight > 0, c.round >= d.minRound, c.presentPlayers >= d.minPlayers else { return false }
        var stacks = 0
        for q in c.owned {
            if q == p { stacks += 1 } else if d.conflicts(p, with: q, q.meta) { return false }
        }
        guard stacks < d.maxStacks else { return false }
        if d.rarity == .legendary {
            guard c.lead <= 0, !c.legendaryCapReached, !c.takenLegendaries.contains(p) else { return false }
        }
        if p == .rainCheck && (c.redeeming || c.rivalOnMatchPoint) { return false }
        return true
    }

    /// The cards for one offer, display-ordered (rarity descending, then draw order). Pure apart from `rng`.
    static func drawOffer(_ c: OfferContext, rng: inout GameRNG) -> [Perk] {
        let size = c.redeeming ? 5 : Tuning.offerSize
        let pool = allPerks.filter { isEligible($0, c) }
        let tiers = tierWeights(round: c.round, behind: c.behind, lead: c.lead,
                                legendaryCapReached: c.legendaryCapReached)

        let byTier = Rarity.allCases.map { t in pool.filter { $0.rarity == t } }
        func candidates(_ tier: Rarity, _ cards: [Perk], allowLast: Bool) -> [Perk] {
            if tier == .legendary && cards.contains(where: { $0.rarity == .legendary }) { return [] }
            let cardMetas = cards.map(\.meta)
            return byTier[tier.rawValue].filter { p in
                guard !cards.contains(p), allowLast || !c.lastOffer.contains(p) else { return false }
                let m = p.meta
                for (k, q) in cards.enumerated() where m.conflicts(p, with: q, cardMetas[k]) { return false }
                return true
            }
        }
        func pick(_ list: [Perk]) -> Perk? {
            guard let k = weightedIndex(list.map(\.meta.weight), rng: &rng) else { return nil }
            return list[k]
        }
        /// One card: roll a tier among those with candidates (pity limits the roll), then a perk inside it.
        func draw(_ cards: [Perk], slot: Int, allowLast: Bool) -> Perk? {
            let lists = Rarity.allCases.map { candidates($0, cards, allowLast: allowLast) }
            var weights = Rarity.allCases.map { lists[$0.rawValue].isEmpty ? 0 : tiers[$0.rawValue] }
            if slot == 2 && c.dryOffers >= 3 {
                let pity = weights.enumerated().map { $0.offset >= Rarity.rare.rawValue ? $0.element : 0 }
                if pity.reduce(0, +) > 0 { weights = pity }
            }
            guard let t = weightedIndex(weights, rng: &rng) else { return nil }
            return pick(lists[t])
        }

        var cards: [Perk] = []
        for slot in 0..<size {
            guard let p = draw(cards, slot: slot, allowLast: false) ?? draw(cards, slot: slot, allowLast: true) else { break }
            cards.append(p)
        }
        // Behaviour guarantee: swap the lowest-rarity card (the later one on ties) for a behaviour.
        if !cards.isEmpty && !cards.contains(where: { $0.kind == .behaviour }) {
            let k = cards.indices.min { a, b in
                cards[a].rarity != cards[b].rarity ? cards[a].rarity < cards[b].rarity : a > b
            }!
            var rest = cards
            rest.remove(at: k)
            let behaviours = { (tier: Rarity, allowLast: Bool) in
                candidates(tier, rest, allowLast: allowLast).filter { $0.kind == .behaviour }
            }
            var replacement = pick(behaviours(cards[k].rarity, false))
            if replacement == nil {
                let weights = Rarity.allCases.map { behaviours($0, false).isEmpty ? 0 : tiers[$0.rawValue] }
                if let t = weightedIndex(weights, rng: &rng) { replacement = pick(behaviours(Rarity(rawValue: t)!, false)) }
            }
            if replacement == nil { replacement = pick(Rarity.allCases.flatMap { behaviours($0, true) }) }
            if let r = replacement { cards[k] = r }
        }
        return cards.enumerated().sorted { a, b in
            a.element.rarity != b.element.rarity ? a.element.rarity > b.element.rarity : a.offset < b.offset
        }.map(\.element)
    }

    /// Every perk in id order (cached: `allCases` builds a new array each time).
    static let allPerks: [Perk] = Perk.allCases

    /// Deals offers to everyone who lost the round (seat order). True when someone has cards.
    @discardableResult
    static func makeOffers(_ state: inout State) -> Bool {
        var anyPicker = false
        var taken: [Perk] = []
        for f in state.fighters where f.isPresent {
            for p in f.perks where p.rarity == .legendary && !taken.contains(p) { taken.append(p) }
            if let b = f.borrowed, b.rarity == .legendary, !taken.contains(b) { taken.append(b) }
        }
        for i in state.fighters.indices where state.fighters[i].isPresent {
            state.fighters[i].lastPick = nil
            state.fighters[i].offer = []
            state.fighters[i].picksLeft = 0
            state.fighters[i].redeeming = false
            guard state.fighters[i].id != state.lastRoundWinner else { continue }
            let c = offerContext(state, i, takenLegendaries: taken)
            let offer = drawOffer(c, rng: &state.rng)
            var f = state.fighters[i]
            f.offer = offer
            f.lastOffer = offer
            f.redeeming = c.redeeming
            f.picksLeft = offer.isEmpty ? 0 : min(c.redeeming ? 2 : 1, offer.count)
            f.dryOffers = offer.contains { $0.rarity >= .rare } ? 0 : f.dryOffers + 1
            state.fighters[i] = f
            for p in offer where p.rarity == .legendary && !taken.contains(p) { taken.append(p) }
            if !offer.isEmpty { anyPicker = true }
        }
        return anyPicker
    }

    /// Adds a perk to a fighter. Closes their offer after the last pick (and spends a redeemed Rain Check).
    static func take(_ perk: Perk, fighter i: Int, in state: inout State, effects: inout [GameEffect]) {
        var f = state.fighters[i]
        if f.redeeming, f.picksLeft <= 1, let k = f.perks.firstIndex(of: .rainCheck) { f.perks.remove(at: k) }
        f.perks.append(perk)
        f.lastPick = perk
        f.picksLeft = max(0, f.picksLeft - 1)
        f.offer.removeAll { $0 == perk }
        if f.picksLeft == 0 { f.offer = [] }
        state.fighters[i] = f
        if perk.rarity == .legendary { effects.append(.announce("\(name(f.id, in: state)) took \(perk.title)")) }
        for p in perkPackages { p.onPick(&state, i, perk) }
    }

    /// The pick timer ran out: everyone still choosing takes the best remaining cards.
    static func autoPick(_ state: inout State, effects: inout [GameEffect]) {
        for i in state.fighters.indices where state.fighters[i].isPresent && state.fighters[i].isPicking {
            while state.fighters[i].isPicking {
                let f = state.fighters[i]
                guard let perk = bestPerk(in: f.offer, owned: f.perks, context: valueContext(state, i)) else { break }
                take(perk, fighter: i, in: &state, effects: &effects)
            }
        }
    }

    // MARK: Valuation (bots and auto-pick)

    /// What the valuation knows about the table (public information only).
    public struct ValueContext: Sendable {
        public var players: Int = 2
        public var myWins: Int = 0
        /// Most wins of any rival.
        public var bestRivalWins: Int = 0
        public var winsToTake: Int = 5
        /// The rivals' perk lists.
        public var rivalPerks: [[Perk]] = []
        /// Perks of the rival(s) with the most wins.
        public var leaderPerks: [Perk] = []
        /// 0…1 (auto-pick uses 0.5).
        public var skill: Double = 0.5

        public init() {}
    }

    static func valueContext(_ state: State, _ i: Int) -> ValueContext {
        var c = ValueContext()
        let rivals = state.fighters.filter { $0.isPresent && $0.seat != i }
        c.players = rivals.count + 1
        c.myWins = state.fighters[i].wins
        c.bestRivalWins = rivals.map(\.wins).max() ?? 0
        c.winsToTake = state.winsToTake
        c.rivalPerks = rivals.map(\.perks)
        c.leaderPerks = rivals.filter { $0.wins == c.bestRivalWins }.flatMap(\.perks)
        return c
    }

    /// How much a player holding `owned` would like `perk` (no randomness), spec §5.1.
    public static func perkValue(_ perk: Perk, owned: [Perk], context: ValueContext = ValueContext()) -> Double {
        let d = perk.meta
        let stacks = Double(owned.filter { $0 == perk }.count)
        var likes = 0.0, dislikes = 0.0
        for q in owned {
            let qd = q.meta
            if qd.tags.rawValue & d.likes.rawValue != 0 { likes += 0.5 }
            if d.tags.rawValue & qd.likes.rawValue != 0 { likes += 0.5 }
            if qd.tags.rawValue & d.dislikes.rawValue != 0 { dislikes += 1.5 }
        }
        return contextValue(perk, base: d.botValue, context: context) - 1.2 * stacks + min(2, likes) - min(3, dislikes)
    }

    /// The bot value after the table context (the only per-perk switch).
    static func contextValue(_ perk: Perk, base: Double, context c: ValueContext) -> Double {
        let rivalHas = { (set: [Perk]) in c.rivalPerks.reduce(0) { n, perks in n + perks.filter(set.contains).count } }
        switch perk {
        case .tasteTest: return c.players <= 2 ? 5 : (c.players == 3 ? 4.25 : 3.5)
        case .cleanPlate: return c.players >= 4 ? 5 : 4
        case .saladTongs: return c.players <= 2 ? 2 : 5
        case .twoSpoons: return c.players >= 3 ? 7 : 6
        case .ironStomach:
            let status = c.rivalPerks.reduce(0) { n, perks in n + perks.filter { $0.tags.contains(.status) }.count }
            return 2 + 1.5 * Double(status)
        case .paringKnife:
            return 2 + 2 * Double(rivalHas([.soapBubble, .paperPlate, .panParry, .coasterCover, .lazySusan]))
        case .paperPlate:
            let big = c.rivalPerks.reduce(0) { n, perks in n + perks.filter { !$0.tags.isDisjoint(with: [.burst, .bigShot]) }.count }
            let volume = c.rivalPerks.reduce(0) { n, perks in n + perks.filter { $0.tags.contains(.volume) }.count }
            return base + (big > volume ? 2 : (volume > big ? -2 : 0))
        case .sourGrapes: return c.myWins > c.bestRivalWins ? 1 : base
        case .rainCheck: return c.bestRivalWins >= c.winsToTake - 1 ? 0 : base
        case .copycatCook:
            if c.myWins > c.bestRivalWins { return 0 }
            return min(9, 6 + 0.5 * Double(c.leaderPerks.filter { $0.kind == .behaviour }.count))
        case .kitchenTimer: return 5 + 3 * c.skill
        case .wasteNot: return 4 + 2 * c.skill
        case .castIronPan: return 6 - 2 * c.skill
        case .pinballPeas: return c.skill < 0.75 ? min(base, 1) : base
        case .greasedPan: return min(base, 1)
        default: return base
        }
    }

    /// The perk an auto-pick (or a perfectly calm computer player) takes from `offer` (ties: the lower id).
    public static func bestPerk(in offer: [Perk], owned: [Perk], context: ValueContext = ValueContext()) -> Perk? {
        var best: (Perk, Double)?
        for perk in offer.sorted() {
            let v = perkValue(perk, owned: owned, context: context)
            if best == nil || v > best!.1 { best = (perk, v) }
        }
        return best?.0
    }
}
