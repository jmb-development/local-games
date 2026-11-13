import Foundation
import GameCore

// MARK: - Offers, picks and perk valuation (spec 5.2)

extension PerkDuel {
    /// Tier ticket weights [common, uncommon, rare, legendary] for one card (spec 5.2 table). `pickBreak` is 0
    /// for the starter pick and n for the break after round n; `behind` is how many round wins the picker trails
    /// the best rival by; `leading` is true for a player ahead of every rival.
    public static func tierWeights(pickBreak: Int, behind: Int, leading: Bool) -> [Int] {
        let rows = OfferTuning.base
        var w = rows[min(max(pickBreak, 0), rows.count - 1)]
        guard pickBreak > 0 else { return w }
        if leading {
            w[2] = Int(Double(w[2]) * OfferTuning.leaderRareFactor)
            w[3] = 0
            return w
        }
        let d = min(max(behind, 0), 3)
        let rare = OfferTuning.rarePerWinBehind * d
        let legendary = pickBreak >= 2 ? OfferTuning.legendaryPerWinBehind * d : 0
        w[2] += rare
        w[3] += legendary
        w[0] = max(min(w[0], OfferTuning.minCommon), w[0] - rare - legendary)
        return w
    }

    /// One weighted draw: an index into `weights` (nil when all are 0).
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
        /// 0 = the starter pick, n = after round n.
        var pickBreak: Int
        var owned: [Perk]
        /// Round wins behind the best rival (0 when level or ahead).
        var behind: Int
        /// Ahead of every rival.
        var leading: Bool
        var lastOffer: [Perk]
        var dryOffers: Int
        /// Held by anyone at the table, or drawn for an earlier seat in this break.
        var takenLegendaries: [Perk]
        /// Cards to deal.
        var cards: Int

        var farBehind: Bool { behind >= OfferTuning.farBehind }
        var legendaryCapReached: Bool {
            owned.filter { $0.rarity == .legendary }.count >= (farBehind ? 2 : 1)
        }
    }

    /// The context for fighter `i` in the break after `state.round` (0 = the starter pick).
    static func offerContext(_ state: State, _ i: Int, takenLegendaries: [Perk], tied: Bool) -> OfferContext {
        let me = state.fighters[i]
        let others = state.fighters.filter { $0.isPresent && $0.seat != me.seat }
        let best = others.map(\.wins).max() ?? 0
        let behind = max(0, best - me.wins)
        let far = behind >= OfferTuning.farBehind && !tied && state.round > 0
        return OfferContext(pickBreak: state.round, owned: me.perks, behind: behind,
                            leading: !others.isEmpty && me.wins > best, lastOffer: me.lastOffer, dryOffers: me.dryOffers,
                            takenLegendaries: takenLegendaries,
                            cards: far ? OfferTuning.cardsWhenFarBehind : OfferTuning.cards)
    }

    /// May `p` be offered at all in this context (ignoring the other cards and `lastOffer`)?
    static func isEligible(_ p: Perk, _ c: OfferContext) -> Bool {
        let d = p.def
        guard d.weight > 0, d.maxStacks > 0 else { return false }
        guard c.owned.filter({ $0 == p }).count < d.maxStacks else { return false }
        if d.rarity == .legendary {
            guard !c.leading, !c.legendaryCapReached, !c.takenLegendaries.contains(p) else { return false }
        }
        return true
    }

    /// The cards for one offer, display-ordered (rarity descending, then draw order). Pure apart from `rng`.
    static func drawOffer(_ c: OfferContext, rng: inout GameRNG) -> [Perk] {
        let pool = allPerks.filter { isEligible($0, c) }
        let tiers = tierWeights(pickBreak: c.pickBreak, behind: c.behind, leading: c.leading)
        let byTier = Rarity.allCases.map { t in pool.filter { $0.rarity == t } }

        func candidates(_ tier: Rarity, _ cards: [Perk], allowLast: Bool) -> [Perk] {
            if tier == .legendary && cards.contains(where: { $0.rarity == .legendary }) { return [] }
            return byTier[tier.rawValue].filter { !cards.contains($0) && (allowLast || !c.lastOffer.contains($0)) }
        }
        func pick(_ list: [Perk]) -> Perk? {
            guard let k = weightedIndex(list.map(\.def.weight), rng: &rng) else { return nil }
            return list[k]
        }
        /// One card: roll a tier among those with candidates (pity limits the roll), then a perk inside it.
        func draw(_ cards: [Perk], slot: Int, allowLast: Bool) -> Perk? {
            let lists = Rarity.allCases.map { candidates($0, cards, allowLast: allowLast) }
            var weights = Rarity.allCases.map { lists[$0.rawValue].isEmpty ? 0 : tiers[$0.rawValue] }
            if slot == 2 && c.pickBreak > 0 && c.dryOffers >= OfferTuning.pityAfterDryOffers {
                // Pity: the third card is rare or better when the tiers allow one at all.
                let pity = Rarity.allCases.map { $0 >= .rare && !lists[$0.rawValue].isEmpty ? tiers[$0.rawValue] : 0 }
                if pity.reduce(0, +) > 0 { weights = pity }
            }
            guard let t = weightedIndex(weights, rng: &rng) else { return nil }
            return pick(lists[t])
        }

        var cards: [Perk] = []
        for slot in 0..<c.cards {
            guard let p = draw(cards, slot: slot, allowLast: false) ?? draw(cards, slot: slot, allowLast: true) else { break }
            cards.append(p)
        }
        // Guarantee: one card of every offer is not a plain stat card. Swap the lowest-rarity card (the later
        // one on ties) for a trick or a trade-off of a tier this offer may hold.
        if !cards.isEmpty && !cards.contains(where: { $0.kind != .stat }) {
            let k = cards.indices.min { a, b in
                cards[a].rarity != cards[b].rarity ? cards[a].rarity < cards[b].rarity : a > b
            }!
            var rest = cards
            rest.remove(at: k)
            let tricks = { (tier: Rarity, allowLast: Bool) in
                candidates(tier, rest, allowLast: allowLast).filter { $0.kind != .stat }
            }
            var replacement = pick(tricks(cards[k].rarity, false))
            if replacement == nil {
                let weights = Rarity.allCases.map { tricks($0, false).isEmpty ? 0 : tiers[$0.rawValue] }
                if let t = weightedIndex(weights, rng: &rng) { replacement = pick(tricks(Rarity(rawValue: t)!, false)) }
            }
            if replacement == nil {
                replacement = pick(Rarity.allCases.filter { tiers[$0.rawValue] > 0 }.flatMap { tricks($0, true) })
            }
            if let r = replacement { cards[k] = r }
        }
        return cards.enumerated().sorted { a, b in
            a.element.rarity != b.element.rarity ? a.element.rarity > b.element.rarity : a.offset < b.offset
        }.map(\.element)
    }

    /// Deals offers (seat order): to everyone for the starter pick and after a tied round, else to everyone who
    /// did not win the round. A player two or more round wins behind gets four cards and picks two. True when
    /// someone has cards.
    @discardableResult
    static func makeOffers(_ state: inout State) -> Bool {
        var anyPicker = false
        var taken: [Perk] = []
        for f in state.fighters where f.isPresent {
            for p in f.perks where p.rarity == .legendary && !taken.contains(p) { taken.append(p) }
        }
        let tied = state.round > 0 && state.lastRoundWinner == nil
        for i in state.fighters.indices where state.fighters[i].isPresent {
            state.fighters[i].lastPick = nil
            state.fighters[i].offer = []
            state.fighters[i].picksLeft = 0
            guard state.round == 0 || state.fighters[i].id != state.lastRoundWinner else { continue }
            let c = offerContext(state, i, takenLegendaries: taken, tied: tied)
            let offer = drawOffer(c, rng: &state.rng)
            var f = state.fighters[i]
            f.offer = offer
            f.lastOffer = offer
            f.picksLeft = offer.isEmpty ? 0 : min(c.cards > OfferTuning.cards ? 2 : 1, offer.count)
            if state.round > 0 { f.dryOffers = offer.contains { $0.rarity >= .rare } ? 0 : f.dryOffers + 1 }
            state.fighters[i] = f
            for p in offer where p.rarity == .legendary && !taken.contains(p) { taken.append(p) }
            if !offer.isEmpty { anyPicker = true }
        }
        return anyPicker
    }

    /// Adds a perk to a fighter and closes their offer after the last pick.
    static func take(_ perk: Perk, fighter i: Int, in state: inout State, effects: inout [GameEffect]) {
        var f = state.fighters[i]
        f.perks.append(perk)
        f.lastPick = perk
        f.picksLeft = max(0, f.picksLeft - 1)
        f.offer.removeAll { $0 == perk }
        // A second copy of a legendary, or a card now past its stack limit, cannot be the second pick.
        let held = f.perks
        f.offer.removeAll { p in held.filter { $0 == p }.count >= p.maxStacks }
        if perk.rarity == .legendary { f.offer.removeAll { $0.rarity == .legendary } }
        if f.picksLeft == 0 || f.offer.isEmpty {
            f.offer = []
            f.picksLeft = 0
        }
        state.fighters[i] = f
        if perk.rarity == .legendary { effects.append(.announce("\(name(f.id, in: state)) took \(perk.title)")) }
        for p in perkPackages { p.onPick(&state, i, perk) }
    }

    /// The pick timer ran out: everyone still choosing takes the best remaining cards.
    static func autoPick(_ state: inout State, effects: inout [GameEffect]) {
        for i in state.fighters.indices where state.fighters[i].isPresent && state.fighters[i].isPicking {
            while state.fighters[i].isPicking {
                let f = state.fighters[i]
                guard let perk = bestPerk(in: f.offer, owned: f.perks, context: valueContext(state, i)) else {
                    state.fighters[i].offer = []
                    state.fighters[i].picksLeft = 0
                    break
                }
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
        /// 0...1 (auto-pick uses 0.5).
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
        return c
    }

    /// How much a player holding `owned` would like `perk` (no randomness): its base value, less for copies
    /// already held, more when its tags go with the build, less when they clash.
    public static func perkValue(_ perk: Perk, owned: [Perk], context: ValueContext = ValueContext()) -> Double {
        let d = perk.def
        let stacks = Double(owned.filter { $0 == perk }.count)
        var likes = 0.0, dislikes = 0.0
        for q in owned {
            let qd = q.def
            if qd.tags.rawValue & d.likes.rawValue != 0 { likes += 0.5 }
            if d.tags.rawValue & qd.likes.rawValue != 0 { likes += 0.5 }
            if qd.tags.rawValue & d.dislikes.rawValue != 0 { dislikes += 1.5 }
        }
        return d.botValue - 1.2 * stacks + min(2, likes) - min(3, dislikes)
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
