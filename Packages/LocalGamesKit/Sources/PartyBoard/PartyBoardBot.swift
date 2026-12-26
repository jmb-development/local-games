import Foundation
import GameCore
import RealtimeKit

/// Computer player for Placemat Party. It plays from its own views only, like a phone:
///
/// - **Turns:** uses an item when it gets it nearer a golden spoon it can pay for, or spoils a rival's turn, then
///   rolls. At a fork it goes for the spoon when it can afford one (or nearly), otherwise for what it would land on.
///   It buys spoons, shops for what it is short of, and pays the thief when there is something worth stealing.
/// - **Minigames:** see `PartyBoardBot+Minigames.swift`. Reaction time, aim and tap speed scale with `skill`.
///
/// Weaker players let good moves go by. Decisions are keyed (one roll per turn, one answer per question) and sent
/// once. Real-time game: `act` runs once per host tick.
public struct PartyBoardBot: GameBot {
    public typealias Game = PartyBoard

    public let me: PlayerID
    public let skill: BotSkill
    var rng: GameRNG

    /// The board decision being "thought about".
    var plan: Plan?
    /// Key of the last board decision sent.
    var sentKey: String?
    /// The turn (round and player) for which Butterfingers has been thought about.
    var butterKey: String?
    /// The duel being fought: which, when the word was seen, and how long after it to tap.
    var drawKey: String?
    var drawSeen: TimeInterval?
    var drawAfter = 0.0
    /// When it will jump before the word, if it is going to.
    var jumpAt: TimeInterval?
    /// Memory for the current minigame.
    var mini = MiniMemory()

    struct Plan: Sendable {
        var key: String
        var dueAt: TimeInterval
        var action: PartyBoard.Action
    }

    public init(me: PlayerID, skill: BotSkill, seed: UInt64) {
        self.me = me
        self.skill = skill
        self.rng = GameRNG(seed: seed)
    }

    public mutating func act(_ ctx: BotContext<PartyBoard>) -> BotDecision<PartyBoard.Action> {
        let v = ctx.publicView
        guard let mine = v.seat(me) else { return .wait }
        switch v.phase {
        case .roll:
            guard v.turn == me else { return butter(v, mine, now: ctx.now) }
            return decide("turn-\(v.round)-\(v.usedItem)", now: ctx.now, range: BotThinkTime.obvious) { bot in
                v.usedItem ? .roll : bot.chooseItem(v, mine) ?? .roll
            }
        case .ask:
            guard v.turn == me, let ask = v.ask, !ask.options.isEmpty else { return .wait }
            return decide("ask-\(ask.seq)", now: ctx.now, range: BotThinkTime.turn) { bot in
                .pick(bot.choose(ask, v, mine), ask: ask.seq)
            }
        case .duel:
            return drawBot(v, now: ctx.now)
        case .miniPlay:
            return playMinigame(ctx)
        case .opening, .rolling, .moving, .event, .miniIntro, .miniResults, .rush, .finale, .finished:
            return .wait
        }
    }

    /// A duel: taps a moment after the word, and now and then jumps before it when it isn't much good.
    mutating func drawBot(_ v: PartyBoard.PublicView, now: TimeInterval) -> BotDecision<PartyBoard.Action> {
        guard let duel = v.duel, duel.has(me), !duel.done.contains(me) else { return .wait }
        let key = "duel-\(v.round)-\(duel.challenger)"
        guard sentKey != key else { return .wait }
        if !duel.isLive {
            // Thought about once, when they face up.
            if drawKey != key {
                drawKey = key
                drawSeen = nil
                jumpAt = skill.blunders(&rng, weakest: 0.16, strongest: 0.02) ? now + PartyBoard.duelSettle + Double.random(in: 0.3...1.4, using: &rng) : nil
            }
            guard let jumpAt, now >= jumpAt else { return .wait }
            sentKey = key
            return .play(.draw(nil))
        }
        if drawSeen == nil {
            drawSeen = now
            drawAfter = min(max(MiniMath.gaussian(&rng, mean: skill.scaled(weakest: 0.72, strongest: 0.3), sd: skill.scaled(weakest: 0.14, strongest: 0.05)), 0.18), 1.6)
        }
        guard let seen = drawSeen, now - seen >= drawAfter else { return .wait }
        sentKey = key
        return .play(.draw(Int(drawAfter * 1000)))
    }

    /// Plans `make()` once per `key` after a think delay, then sends it once when due.
    mutating func decide(_ key: String, now: TimeInterval, range: ClosedRange<TimeInterval>,
                         _ make: (inout PartyBoardBot) -> PartyBoard.Action) -> BotDecision<PartyBoard.Action> {
        guard sentKey != key else { return .wait }
        if plan?.key != key {
            let delay = BotThinkTime.delay(range, using: &rng)
            let action = make(&self)
            plan = Plan(key: key, dueAt: now + delay, action: action)
        }
        guard let p = plan, now >= p.dueAt else { return .wait }
        sentKey = key
        plan = nil
        return .play(p.action)
    }

    // MARK: - Items

    /// The item to use before rolling, if any helps.
    mutating func chooseItem(_ v: PartyBoard.PublicView, _ mine: PartyBoard.SeatView) -> PartyBoard.Action? {
        guard !mine.items.isEmpty, !skill.blunders(&rng, weakest: 0.6, strongest: 0.05) else { return nil }
        let map = BoardMap.named(v.map)
        let hops = v.hopsToSpoon(from: mine.space) ?? 99
        let rich = mine.crumbs >= PartyBoard.spoonPrice
        let has = { (item: Item) in mine.items.contains(item) }
        if rich {
            if hops <= PartyBoard.dieSides, has(.cup) { return .use(.cup, on: nil, number: hops) }
            if hops > 5, has(.doubleDice) { return .use(.doubleDice, on: nil, number: nil) }
        }
        if has(.trap), map[mine.space].kind != .start, !v.traps.contains(where: { $0.space == mine.space }) {
            return .use(.trap, on: nil, number: nil)
        }
        // Someone standing much nearer the spoon, when it is worth being there soon.
        if has(.swap), mine.crumbs + 6 >= PartyBoard.spoonPrice || mine.items.count == PartyBoard.maxItems {
            let hops = v.hopsToSpoon(from: mine.space) ?? 0
            let near = v.seats.filter { $0.id != me }.map { ($0.id, v.hopsToSpoon(from: $0.space) ?? 99) }.min { $0.1 < $1.1 }
            if let near, near.1 + 4 <= hops { return .use(.swap, on: near.0, number: nil) }
        }
        // Full hands: something has to go before the next lunch bag.
        if mine.items.count == PartyBoard.maxItems, has(.doubleDice) { return .use(.doubleDice, on: nil, number: nil) }
        return nil
    }

    /// Butterfingers for a rival about to reach a spoon they can pay for.
    mutating func butter(_ v: PartyBoard.PublicView, _ mine: PartyBoard.SeatView, now: TimeInterval) -> BotDecision<PartyBoard.Action> {
        guard mine.items.contains(.butter), let turn = v.turn, let rival = v.seat(turn), !rival.buttered else { return .wait }
        let key = "\(v.round)-\(turn)"
        guard butterKey != key else { return .wait }
        butterKey = key
        guard rival.crumbs >= PartyBoard.spoonPrice, (v.hopsToSpoon(from: rival.space) ?? 99) <= 2 * PartyBoard.dieSides,
              !skill.blunders(&rng, weakest: 0.7, strongest: 0.1) else { return .wait }
        return .play(.use(.butter, on: turn, number: nil))
    }

    // MARK: - Choices

    /// Index into the ask's options, or nil to pick nothing.
    mutating func choose(_ ask: PartyBoard.Ask, _ v: PartyBoard.PublicView, _ mine: PartyBoard.SeatView) -> Int? {
        switch ask.kind {
        case .spoon:
            return 0
        case .fork:
            if skill.blunders(&rng, weakest: 0.5, strongest: 0) { return rng.int(in: 0...(ask.options.count - 1)) }
            return ask.options.indices.max { value(ask.options[$0], v, mine) < value(ask.options[$1], v, mine) }
        case .shop:
            // Saving up: don't spend the crumbs the next spoon needs when it is close.
            let spare = mine.crumbs - PartyBoard.spoonPrice
            let close = (v.hopsToSpoon(from: mine.space) ?? 99) <= PartyBoard.dieSides + 4
            if skill.blunders(&rng, weakest: 0.5, strongest: 0) { return rng.int(in: 0...(ask.options.count - 1)) }
            let wanted: [Item] = [.cup, .doubleDice, .mitt, .trap, .butter, .swap]
            return ask.options.indices
                .filter { i in
                    guard let item = ask.options[i].item, let price = ask.options[i].price, price <= mine.crumbs else { return false }
                    return !mine.items.contains(item) && (price <= spare || !close && spare < -4)
                }
                .min { wanted.firstIndex(of: ask.options[$0].item!)! < wanted.firstIndex(of: ask.options[$1].item!)! }
        case .thief:
            if skill.blunders(&rng, weakest: 0.5, strongest: 0.05) { return nil }
            func open(_ i: Int) -> PartyBoard.SeatView? {
                ask.options[i].player.flatMap { v.seat($0) }.flatMap { $0.items.contains(.mitt) ? nil : $0 }
            }
            let spoons = ask.options.indices.filter { ask.options[$0].spoon == true && open($0) != nil }
            if let best = spoons.max(by: { open($0)!.spoons < open($1)!.spoons }) { return best }
            return ask.options.indices.filter { ask.options[$0].spoon != true && (open($0)?.crumbs ?? 0) >= PartyBoard.theftTake.lowerBound }
                .max { open($0)!.crumbs < open($1)!.crumbs }
        case .duel:
            if skill.blunders(&rng, weakest: 0.6, strongest: 0) { return rng.int(in: 0...(ask.options.count - 1)) }
            func crumbs(_ i: Int) -> Int { ask.options[i].player.flatMap { v.seat($0)?.crumbs } ?? 0 }
            return ask.options.indices.max { crumbs($0) < crumbs($1) }
        }
    }

    /// Rough worth in crumbs of going `option`'s way with the steps left.
    func value(_ option: PartyBoard.Ask.Option, _ v: PartyBoard.PublicView, _ mine: PartyBoard.SeatView) -> Double {
        let map = BoardMap.named(v.map), shut = map.isShut(round: v.round)
        guard let to = option.to, let exit = map.exit(from: mine.space, to: to) else { return 0 }
        let hops = Double(v.hopsToSpoon(from: mine.space, by: exit) ?? 40)
        let rich = mine.crumbs + 4 >= PartyBoard.spoonPrice
        var worth = -hops * (rich ? 2 : 0.3)
        // Looking under a pot is worth a share of the spoon that may be there.
        if mine.crumbs >= PartyBoard.spoonPrice, hops <= Double(v.stepsLeft) { worth += v.isSearching ? 40 / Double(max(v.goals.count, 1)) : 40 }
        // Where the steps left end, taking the first way at any later fork.
        var at = to
        for step in 0..<max(1, v.stepsLeft) {
            if step > 0 { at = map.ways(from: at, shut: shut)[0].to }
            if v.traps.contains(where: { $0.space == at && $0.owner != me }) { worth -= Double(PartyBoard.trapCrumbs) }
        }
        switch map[at].kind {
        case .crumbs, .fortune: worth += 3
        case .bag: worth += 4
        case .start: worth += 5
        case .duel: worth += 1
        case .spill: worth -= 3
        case .trick: worth -= 1
        }
        // Enough for a rival's spoon, and the thief lives that way.
        if mine.crumbs >= PartyBoard.spoonTheftFee, v.seats.contains(where: { $0.id != me && $0.spoons > 0 && !$0.items.contains(.mitt) }),
           let den = map.thieves.compactMap({ map.hops(from: mine.space, by: exit, to: $0.space, shut: shut) }).min() {
            worth += 24 - 2 * Double(den)
        }
        if v.trickSet, map[at].isRisky { worth -= 8 }
        return worth
    }
}

extension PartyBoard: BotPlayable {
    public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> PartyBoardBot {
        PartyBoardBot(me: me, skill: skill, seed: seed)
    }

    /// Board games with luck: slower adaptive steps; three opponents by default.
    public static var botSupport: BotSupport {
        BotSupport(opponents: 1...5, defaultOpponents: 3, adaptiveGain: 0.5)
    }
}
