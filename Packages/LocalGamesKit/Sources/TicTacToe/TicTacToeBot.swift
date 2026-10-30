import Foundation
import GameCore

/// Reference computer player: perfect minimax play, with deliberate slips whose chance falls as skill rises.
/// At `BotSkill.expert` it never slips, so it never loses. Copy its shape for other games' bots.
public struct TicTacToeBot: GameBot {
    public typealias Game = TicTacToe

    public let me: PlayerID
    public let skill: BotSkill
    private var rng: GameRNG

    /// Chance of a random move instead of a best one: 85% at level 0, about 72% at `.easy`, none at `.expert`.
    public var slipChance: Double { skill.scaled(weakest: Self.slipAtLevelZero, strongest: 0) }
    static let slipAtLevelZero = 0.85

    public init(me: PlayerID, skill: BotSkill, seed: UInt64) {
        self.me = me
        self.skill = skill
        self.rng = GameRNG(seed: seed)
    }

    public mutating func act(_ context: BotContext<TicTacToe>) -> BotDecision<TicTacToe.Action> {
        let view = context.publicView
        guard view.currentPlayer == me, let mark = context.privateView.mark else { return .wait }
        let empty = view.board.indices.filter { view.board[$0] == nil }
        guard !empty.isEmpty else { return .wait }
        let cell: Int
        if empty.count == 1 {
            cell = empty[0]
        } else if skill.blunders(&rng, weakest: Self.slipAtLevelZero, strongest: 0) {
            cell = rng.element(of: empty)!
        } else {
            cell = rng.element(of: Self.bestMoves(view.board, for: mark))!
        }
        // Busier boards take a little longer to "think" about; the last cell is obvious.
        let delay = empty.count == 1
            ? BotThinkTime.delay(BotThinkTime.obvious, using: &rng)
            : BotThinkTime.delay(using: &rng, weight: Double(empty.count) / 9)
        return .play(.place(cell), after: delay)
    }

    /// Every cell whose minimax value is the best available for `mark` (faster wins and slower losses score
    /// higher). Empty only for a full board.
    public static func bestMoves(_ board: [TicTacToe.Mark?], for mark: TicTacToe.Mark) -> [Int] {
        var b = board
        var memo: [Int: Int] = [:]
        var best = Int.min
        var moves: [Int] = []
        for cell in b.indices where b[cell] == nil {
            b[cell] = mark
            let score = -negamax(&b, toMove: other(mark), memo: &memo)
            b[cell] = nil
            if score > best {
                best = score
                moves = [cell]
            } else if score == best {
                moves.append(cell)
            }
        }
        return moves
    }

    /// Score from the point of view of `toMove`: a win is worth more the more cells are still empty, so the
    /// value depends only on the board and can be memoized (at most 3^9 positions).
    private static func negamax(_ b: inout [TicTacToe.Mark?], toMove: TicTacToe.Mark, memo: inout [Int: Int]) -> Int {
        let key = b.reduce(0) { $0 * 3 + ($1 == nil ? 0 : $1 == .x ? 1 : 2) }
        if let known = memo[key] { return known }
        let empties = b.reduce(0) { $0 + ($1 == nil ? 1 : 0) }
        let score: Int
        if TicTacToe.winningLine(b) != nil {
            score = -(1 + empties)            // the previous mover just won
        } else if empties == 0 {
            score = 0
        } else {
            var best = Int.min
            for cell in b.indices where b[cell] == nil {
                b[cell] = toMove
                best = max(best, -negamax(&b, toMove: other(toMove), memo: &memo))
                b[cell] = nil
            }
            score = best
        }
        memo[key] = score
        return score
    }

    private static func other(_ m: TicTacToe.Mark) -> TicTacToe.Mark { m == .x ? .o : .x }
}

extension TicTacToe: BotPlayable {
    public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> TicTacToeBot {
        TicTacToeBot(me: me, skill: skill, seed: seed)
    }
}
