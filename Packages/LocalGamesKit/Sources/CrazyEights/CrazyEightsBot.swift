import Foundation
import GameCore
import Cards

/// Computer player for Crazy Eights.
///
/// It only looks at what a player at the table sees: its own hand and the public counts, top card and suit.
/// From the public views it remembers the cards played since the last reshuffle, which suits each opponent could not
/// follow (they drew instead of playing) and which suit they named with an 8. It prefers the card (and, for an 8,
/// the suit) that the next player is least likely to match, more so when they are close to going out, while
/// keeping a suit it can follow itself and saving its 8s for when nothing else fits.
///
/// Strength (`BotSkill.level`, continuous):
/// - the chance of simply playing a random legal card falls from 80% at level 0 to none at level 1, and the chance
///   of drawing although a card fits from 20% to none;
/// - how much it weighs the chance that the next player can't match what it leaves (counting the unseen cards and
///   remembering the suits each player was missing) rises from nothing to fully;
/// - how reliably it notices opponents' missing suits rises from 10% to 100%;
/// - how hard it holds on to 8s as escape cards (instead of spending them early) rises from not at all to fully.
public struct CrazyEightsBot: GameBot {
    public typealias Game = CrazyEights

    public let me: PlayerID
    public let skill: BotSkill
    private var rng: GameRNG

    /// Suits each opponent apparently does not hold (they drew when that suit was asked for).
    private(set) var voids: [PlayerID: Set<Suit>] = [:]
    /// The suit each opponent last named with an 8 (they probably hold it).
    private(set) var named: [PlayerID: Suit] = [:]
    /// Cards played onto the discard pile since the last reshuffle (they can't be in anyone's hand).
    private(set) var seen: Set<Card> = []
    /// The public view the bot last looked at, for spotting what changed.
    private var lastView: CrazyEights.PublicView?

    /// Chance of a random legal move instead of a considered one: 80% at level 0, 68% at `.easy`, none at `.expert`.
    var randomMoveChance: Double { skill.scaled(weakest: 0.8, strongest: 0) }
    /// Chance of noticing (and remembering) an opponent's missing suit.
    var memory: Double { skill.scaled(weakest: 0.1, strongest: 1) }
    /// How much an 8 is worth keeping (0 at level 0: spends them like any card).
    var eightValue: Double { skill.scaled(weakest: 0, strongest: 2.5) }

    public init(me: PlayerID, skill: BotSkill, seed: UInt64) {
        self.me = me
        self.skill = skill
        self.rng = GameRNG(seed: seed)
    }

    public mutating func act(_ context: BotContext<CrazyEights>) -> BotDecision<CrazyEights.Action> {
        let view = context.publicView
        observe(view)
        guard !view.isOver, view.currentPlayer == me else { return .wait }
        let mine = context.privateView

        guard let action = choose(view, mine, rejected: context.lastRejection != nil) else { return .wait }
        let options = mine.playable.count + (mine.canDraw ? 1 : 0)
        let delay = options <= 1
            ? BotThinkTime.delay(BotThinkTime.obvious, using: &rng)
            : BotThinkTime.delay(using: &rng, weight: min(1, Double(options) / 6))
        return .play(action, after: delay)
    }

    // MARK: - Choosing

    /// The move to make, or nil when there is nothing legal (never while it is the bot's turn).
    mutating func choose(_ view: CrazyEights.PublicView, _ mine: CrazyEights.PrivateView,
                         rejected: Bool) -> CrazyEights.Action? {
        let playable = mine.playable
        guard !playable.isEmpty else {
            if mine.canDraw { return .draw }
            if mine.canPass { return .pass }
            return nil
        }
        // After a rejection something is off with our reading of the table: fall back to the simplest legal move.
        if rejected {
            if mine.canPass { return .pass }
            if mine.canDraw { return .draw }
        }
        // A beginner's slip: drawing although a card would fit.
        if mine.canDraw, skill.blunders(&rng, weakest: 0.2, strongest: 0) { return .draw }
        if skill.blunders(&rng, weakest: randomMoveChance, strongest: 0) {
            let card = rng.element(of: playable)!
            return .play(card, declaredSuit: card.rank == .eight ? rng.element(of: Suit.allCases)! : nil)
        }
        var best: (card: Card, suit: Suit?, score: Double)?
        for card in playable {
            let suits: [Suit?] = card.rank == .eight ? Suit.allCases.map { $0 } : [nil]
            for declared in suits {
                // A pinch of noise so equal choices vary from game to game.
                let s = score(card, declared: declared, hand: mine.hand, view: view) + Double.random(in: 0..<0.05, using: &rng)
                if best == nil || s > best!.score { best = (card, declared, s) }
            }
        }
        guard let best else { return nil }
        return .play(best.card, declaredSuit: best.suit)
    }

    /// How good playing `card` (naming `declared` for an 8) looks. Higher is better.
    func score(_ card: Card, declared: Suit?, hand: [Card], view: CrazyEights.PublicView) -> Double {
        var rest = hand
        if let i = rest.firstIndex(of: card) { rest.remove(at: i) }
        if rest.isEmpty { return 1000 }                       // going out wins
        let suit = declared ?? card.suit
        let restNonEights = rest.filter { $0.rank != .eight }
        var s = 0.0

        // Above all: leave the next player something they probably can't match, so they have to draw.
        if let next = nextPlayer(after: me, in: view), let count = view.cardCount(of: next) {
            let stuck = chanceStuck(next, holding: count, suit: suit, rank: card.rank, hand: rest)
            let urgency = count <= 1 ? 2.0 : count == 2 ? 1.5 : 1.0
            s += 3.0 * stuck * urgency * skill.level
            if named[next] == suit { s -= 1.0 * urgency }
        }

        // Being able to follow the suit we leave behind next time round.
        let follow = restNonEights.filter { $0.suit == suit }.count
        s += 0.3 * Double(follow)
        // Cards of the same rank give a way to switch suits later.
        if card.rank != .eight { s += 0.2 * Double(restNonEights.filter { $0.rank == card.rank }.count) }
        // Shed cards from suits we are short in: they are the hardest to get rid of later.
        if card.rank != .eight {
            let sameSuit = hand.filter { $0.suit == card.suit && $0.rank != .eight }.count
            s += sameSuit <= 1 ? 0.3 : 0
        }

        if card.rank == .eight {
            // Keep 8s for when nothing else works, unless the hand is nearly done.
            let keep = rest.count <= 1 ? 0.3 : 1.0
            s -= eightValue * keep
        }
        return s
    }

    /// The chance `player`, holding `count` unknown cards, has nothing that matches `suit` or `rank` (nor an 8):
    /// a hypergeometric draw from the cards the bot hasn't seen (not in its hand, not played since the last
    /// reshuffle), minus the suits the player is known to lack.
    func chanceStuck(_ player: PlayerID, holding count: Int, suit: Suit, rank: Rank, hand: [Card]) -> Double {
        let mine = Set(hand)
        let unseen = Card.all.filter { !mine.contains($0) && !seen.contains($0) }
        let void = voids[player]?.contains(suit) == true
        let matching = unseen.filter { $0.rank == .eight || $0.rank == rank || (!void && $0.suit == suit) }.count
        let pool = unseen.count - (void ? unseen.filter { $0.suit == suit && $0.rank != .eight && $0.rank != rank }.count : 0)
        guard pool > 0, count > 0 else { return 0 }
        // P(none of `matching` among `count` draws from `pool`).
        var p = 1.0
        for i in 0..<min(count, pool) {
            let left = Double(pool - i)
            p *= max(0, left - Double(matching)) / left
        }
        return p
    }

    /// The next seat after `player` still in the game.
    func nextPlayer(after player: PlayerID, in view: CrazyEights.PublicView) -> PlayerID? {
        guard let i = view.seats.firstIndex(of: player), view.seats.count > 1 else { return nil }
        return view.seats[(i + 1) % view.seats.count]
    }

    // MARK: - Memory

    /// Learns from what changed since the last view: who drew (and so lacked the suit) and who played what.
    mutating func observe(_ view: CrazyEights.PublicView) {
        defer { lastView = view }
        if let old = lastView, view.discardCount < old.discardCount { seen = [] }    // the discards were reshuffled
        if let top = view.topCard { seen.insert(top) }
        guard let old = lastView, old.moveNumber != view.moveNumber else { return }
        guard let actor = view.lastActor, actor != me,
              let before = old.cardCount(of: actor), let after = view.cardCount(of: actor) else { return }
        if after > before, old.currentPlayer == actor, !old.currentPlayerHasDrawn, let suit = old.currentSuit {
            // They drew instead of playing: probably nothing in that suit.
            if Double.random(in: 0..<1, using: &rng) < memory { voids[actor, default: []].insert(suit) }
        } else if after < before, let top = view.topCard {
            // They played a card: they did hold that suit after all.
            voids[actor]?.remove(top.suit)
            if top.rank == .eight, let suit = view.currentSuit {
                if Double.random(in: 0..<1, using: &rng) < memory { named[actor] = suit }
                voids[actor]?.remove(suit)
            } else if named[actor] == top.suit {
                named[actor] = nil
            }
        }
        // Reshuffles and new cards change what everyone holds; old guesses about short hands fade.
        if view.drawPileCount > old.drawPileCount + 1 { voids = [:] }
    }
}

extension CrazyEights: BotPlayable {
    public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> CrazyEightsBot {
        CrazyEightsBot(me: me, skill: skill, seed: seed)
    }

    /// Two opponents by default (shorter rounds, so the person plays more often). Crazy Eights is mostly luck
    /// (expert beats easy only about 3 games in 4), so adaptive difficulty moves at half speed.
    public static var botSupport: BotSupport {
        BotSupport.standard(for: info, defaultOpponents: 2, adaptiveGain: 0.5)
            ?? BotSupport(opponents: 1...1, defaultOpponents: 1)
    }
}
