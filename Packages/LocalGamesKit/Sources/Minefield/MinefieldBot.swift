import Foundation
import GameCore

/// Computer player for Minefield.
///
/// **Planting.** Weak players scatter mines at random. Stronger ones guard the treasure with a ring of mines
/// (so the sweepers who get close pay for it) and build a decoy cluster elsewhere, so a patch of high numbers
/// doesn't simply give the treasure away.
///
/// **Sweeping.** Uses `MinefieldSolver` (certain safes and mines, estimated mine chances, treasure candidates
/// from the sparkles) and digs the tile with the best value: the chance it is the treasure times what the
/// treasure is worth, minus the chance it is a mine times what a hit costs, plus how well it would narrow down
/// the treasure. Lower skill adds noise to those estimates, sometimes ignores the sparkles and sometimes digs at
/// random. Like a person, it first points at the tile (the Planter sees it), then digs.
public struct MinefieldBot: GameBot {
    public typealias Game = Minefield

    public let me: PlayerID
    public let skill: BotSkill
    private var rng: GameRNG
    /// The tile chosen for the current move (`planMoves` is the view's move token it was chosen at).
    private var planMoves: Int?
    private var planTile: Int?
    private var planDelay: TimeInterval = 1
    /// The round whose plan was already sent.
    private var plantedRound: Int?

    public init(me: PlayerID, skill: BotSkill, seed: UInt64) {
        self.me = me
        self.skill = skill
        self.rng = GameRNG(seed: seed)
    }

    public mutating func act(_ context: BotContext<Minefield>) -> BotDecision<Minefield.Action> {
        let view = context.publicView
        switch view.phase {
        case .planting:
            guard context.privateView.role == .planter, plantedRound != view.round else { return .wait }
            let board = Minefield.Board(columns: view.columns, rows: view.rows, mines: view.mineCount, lives: 0)
            let plan = Self.plan(board: board, skill: skill, rng: &rng)
            plantedRound = view.round
            return .play(.submitPlan(mines: plan.mines, treasure: plan.treasure),
                         after: BotThinkTime.delay(2...6, using: &rng))

        case .sweeping:
            guard view.currentSweeper == me else { return .wait }
            if planMoves != view.moves || planTile.map({ !view.tiles.indices.contains($0) || !view.tiles[$0].isHidden }) ?? true {
                guard let tile = chooseDig(view) else { return .wait }
                planMoves = view.moves
                planTile = tile
                planDelay = BotThinkTime.delay(using: &rng, weight: 0.6)
            }
            guard let tile = planTile else { return .wait }
            if view.pointer(of: me) == tile || context.lastRejection != nil {
                return .play(.dig(tile), after: BotThinkTime.delay(BotThinkTime.obvious, using: &rng))
            }
            return .play(.point(tile), after: planDelay)

        case .roundOver:
            guard !view.ready.contains(me) else { return .wait }
            return .play(.ready, after: BotThinkTime.delay(1.5...3.5, using: &rng))

        case .finished:
            return .wait
        }
    }

    // MARK: Sweeping

    /// The tile this bot digs next, or `nil` when nothing is hidden.
    mutating func chooseDig(_ view: Minefield.PublicView) -> Int? {
        let hidden = view.tiles.indices.filter { view.tiles[$0].isHidden }
        guard !hidden.isEmpty else { return nil }
        if skill.blunders(&rng, weakest: 0.45, strongest: 0) {
            return rng.element(of: hidden)
        }
        let solver = MinefieldSolver(view)
        let noise = skill.scaled(weakest: 0.35, strongest: 0)
        let readsSparkles = Double.random(in: 0..<1, using: &rng) < skill.scaled(weakest: 0.2, strongest: 1)
        let value = Double(view.treasureValue)
        let lives = view.livesLeft(me) ?? 1
        let hitCost = Double(Minefield.Scoring.mineHit) + (lives <= 1 ? value : 3)
        var best: [Int] = []
        var bestScore = -Double.infinity
        for t in hidden {
            var p = solver.mineChance[t] ?? 0.5
            if noise > 0 { p = min(1, max(0, p + Double.random(in: -noise...noise, using: &rng))) }
            let treasure = readsSparkles ? (solver.treasureChance[t] ?? 0) : 1 / Double(hidden.count)
            let info = readsSparkles ? solver.split(by: t) : 0
            let score = treasure * value - p * hitCost + 1.2 * info * (1 - p)
            if score > bestScore + 1e-9 {
                bestScore = score
                best = [t]
            } else if abs(score - bestScore) <= 1e-9 {
                best.append(t)
            }
        }
        return rng.element(of: best)
    }

    // MARK: Planting

    /// A full plan for `board`: `board.mines` distinct mines and a treasure on a mine-free tile.
    static func plan(board: Minefield.Board, skill: BotSkill, rng: inout GameRNG) -> (mines: [Int], treasure: Int) {
        let all = Array(0..<board.count)
        let treasure = rng.element(of: all)!
        var mines: Set<Int> = []
        func add(_ tiles: [Int]) {
            for t in tiles where mines.count < board.mines && t != treasure { mines.insert(t) }
        }
        if !skill.blunders(&rng, weakest: 0.8, strongest: 0) {
            // Guard the treasure: most of its neighbours at full strength, but never all of them (a sparkle
            // has to be possible somewhere, or sweepers could only guess).
            let around = rng.shuffled(board.neighbours(of: treasure))
            let guards = min(around.count - 1, skill.scaled(weakest: 1, strongest: 5))
            add(Array(around.prefix(max(0, guards))))
            // A decoy: a similar cluster well away from the treasure.
            if skill.level >= 0.35 {
                let far = all.filter { board.distance($0, treasure) >= 3 }
                if let decoy = rng.element(of: far) {
                    let ring = rng.shuffled(board.neighbours(of: decoy) + [decoy])
                    add(Array(ring.prefix(max(2, guards - 1))))
                }
            }
        }
        let rest = rng.shuffled(all.filter { $0 != treasure && !mines.contains($0) })
        for t in rest where mines.count < board.mines { mines.insert(t) }
        return (mines.sorted(), treasure)
    }
}

extension Minefield: BotPlayable {
    public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> MinefieldBot {
        MinefieldBot(me: me, skill: skill, seed: seed)
    }

    /// Two computer opponents by default: one plants while the other sweeps alongside you. Some luck in the
    /// field, so the adaptive level moves a little slower.
    public static var botSupport: BotSupport {
        BotSupport.standard(for: info, defaultOpponents: 2, adaptiveGain: 0.7)
            ?? BotSupport(opponents: 1...5, defaultOpponents: 2)
    }
}
