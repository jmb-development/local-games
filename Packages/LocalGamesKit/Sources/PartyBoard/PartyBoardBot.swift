import Foundation
import GameCore
import RealtimeKit

/// Computer player for Placemat Party. It plays from its own views only, like a phone:
///
/// - **Board:** rolls after a human-feeling pause; at forks it scores each branch by the spaces it would pass
///   and land on (its recipe, its crumbs, the Tip Jar) and weaker bots often just pick one; at a standoff it
///   challenges the richest rival.
/// - **Bake-offs:** strong bots bid just enough to beat the richest rival when a spoon is worth it (and go
///   all-in at the Grand Bake-off); weaker bots bid a random slice of their crumbs.
/// - **Minigames:** see `PartyBoardBot+Minigames.swift`. Reaction time, aim, timing spread and tap speed all
///   scale with `skill`.
///
/// Decisions are keyed (one roll per turn, one bid per bake-off…) and sent once, so a bot never repeats an action
/// the host already took. Real-time game: `act` runs once per host tick.
public struct PartyBoardBot: GameBot {
    public typealias Game = PartyBoard

    public let me: PlayerID
    public let skill: BotSkill
    var rng: GameRNG

    /// The board decision being "thought about".
    var plan: Plan?
    /// Key of the last board decision sent.
    var sentKey: String?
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
        switch v.phase {
        case .roll:
            guard v.turn == me else { return .wait }
            return decide("roll-\(v.round)-\(v.rollSeq)", now: ctx.now, range: BotThinkTime.obvious) { _ in .roll }
        case .fork:
            guard v.turn == me, let options = v.forkOptions, !options.isEmpty else { return .wait }
            return decide("fork-\(v.pathSeq)", now: ctx.now, range: BotThinkTime.turn) { bot in
                .path(bot.chooseFork(options, ctx))
            }
        case .duel:
            guard v.turn == me else { return .wait }
            let rivals = v.seats.filter { $0.id != me }
            guard !rivals.isEmpty else { return .wait }
            return decide("duel-\(v.pathSeq)-\(v.rollSeq)", now: ctx.now, range: BotThinkTime.turn) { bot in
                if bot.skill.blunders(&bot.rng, weakest: 0.6, strongest: 0) {
                    return .duel(bot.rng.element(of: rivals)!.id)
                }
                let richest = rivals.max { $0.crumbs == $1.crumbs ? $0.id > $1.id : $0.crumbs < $1.crumbs }!
                return .duel(richest.id)
            }
        case .bakeOff:
            guard ctx.privateView.myBid == nil, v.seat(me) != nil else { return .wait }
            return decide("bid-\(v.round)", now: ctx.now, range: 1.0...3.0) { bot in .bid(bot.chooseBid(ctx)) }
        case .miniPlay:
            return playMinigame(ctx)
        case .moving, .event, .miniIntro, .miniResults, .bakeResults, .awards, .finished:
            return .wait
        }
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

    // MARK: - Board choices

    /// Index into `options`: the branch whose spaces look best for me (weak bots often pick at random).
    mutating func chooseFork(_ options: [Int], _ ctx: BotContext<PartyBoard>) -> Int {
        if skill.blunders(&rng, weakest: 0.65, strongest: 0) { return rng.int(in: 0...(options.count - 1)) }
        let v = ctx.publicView
        let steps = max(1, (v.die ?? 1) - max(0, v.path.count - 1))
        let from = v.path.last ?? (v.seat(me)?.space ?? 0)
        var best = 0
        var bestScore = -Double.infinity
        for (i, first) in options.enumerated() {
            let s = branchValue(from: from, first: first, steps: steps, ctx)
            if s > bestScore { bestScore = s; best = i }
        }
        return best
    }

    /// Rough worth (in crumbs) of walking `steps` spaces starting with `first`.
    func branchValue(from: Int, first: Int, steps: Int, _ ctx: BotContext<PartyBoard>) -> Double {
        var crumbs = ctx.privateView.crumbs
        var need = Set(ctx.privateView.recipe.filter { !ctx.privateView.collected.contains($0) })
        var value = -Double(Board.toll(from: from, to: first))
        crumbs -= Board.toll(from: from, to: first)
        var pos = first
        for step in 1...steps {
            let space = Board.space(pos)
            let landing = step == steps
            if space.kind == .start { value += Double(PartyBoard.startBonus) }
            if let ing = space.ingredient, need.contains(ing) {
                if landing { value += 9; need.remove(ing) } else if crumbs >= PartyBoard.passBuyPrice {
                    value += 6
                    crumbs -= PartyBoard.passBuyPrice
                    need.remove(ing)
                }
            } else if landing {
                switch space.kind {
                case .crumbs: value += 3
                case .sugarCube: value += 5
                case .sugarBowl: value += 2
                case .spill: value -= 3
                case .ingredient: value += 2
                case .fortune: value += 2
                case .tipJar: value += Double(ctx.publicView.jar)
                case .duel: value += 1
                case .toaster: value += 2
                case .lazySusan, .start: break
                }
            }
            if landing { break }
            pos = space.next[0]
        }
        // Progress on the loop is worth a little (more laps, more napkin bonuses).
        return value + Double(steps) * 0.1
    }

    /// Crumbs to bid in a bake-off.
    mutating func chooseBid(_ ctx: BotContext<PartyBoard>) -> Int {
        let mine = ctx.privateView.crumbs
        guard mine > 0 else { return 0 }
        if skill.blunders(&rng, weakest: 0.75, strongest: 0.05) {
            return min(mine, Int((Double(mine) * Double.random(in: 0.1...0.6, using: &rng)).rounded()))
        }
        let v = ctx.publicView
        let richest = v.seats.filter { $0.id != me }.map(\.crumbs).max() ?? 0
        let grand = v.bake?.isGrand ?? false
        if grand { return mine }   // crumbs are worth little after the last bake-off: all in
        let worth = 20 * (v.bake?.stake ?? 1)
        if richest + 1 <= min(mine, worth) { return richest + 1 }
        return min(mine, Int(Double(worth) * 0.75))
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
