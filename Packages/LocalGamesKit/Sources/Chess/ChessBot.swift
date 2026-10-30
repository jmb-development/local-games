import Foundation
import GameCore

/// The computer opponent: `ChessEngine` behind the humanised move choice of `ChessSkill`, run off the main actor.
///
/// It sees only what a player sees. The position comes from the public view: the bot replays the SAN move list
/// from the start position, so it knows the full repetition history (the FEN alone would not), and falls back to
/// the FEN if the replay ever disagrees.
///
/// How `BotSkill.level` scales the play (see `settings(for:nodeScale:)`):
/// - level 0 searches one ply (plus captures), picks among moves with a 300-centipawn softmax and plays a
///   random legal move one time in five, so it hangs pieces and misses mates, like a beginner;
/// - level 0.5 searches four plies with a 75-centipawn softmax: sensible moves, an occasional inaccuracy;
/// - level 1 searches as deep as about 3 million nodes (around a second on an iPhone, capped at 1.2 s) and
///   plays the best move, varying only between equal moves in the first few moves of the game.
///
/// Draws: it accepts an offer when its evaluation is clearly worse (150 centipawns or more down) or the game has
/// gone long and is level; it offers one itself in long, level endgames. It resigns only at level 0.8 and
/// above, after four moves in a row at least 10 points down with no forced mate against it (it lets the
/// opponent deliver a mate).
public struct ChessBot: GameBot {
    public typealias Game = Chess

    public let me: PlayerID
    public let skill: BotSkill
    /// Multiplies the node budget. 1 in the app; tests pass a small value so debug builds stay quick.
    public let nodeScale: Double
    private var rng: GameRNG

    // Memory between moves. Discarded with the rest of a stale off-main computation, which is harmless.
    private var replayedSAN: [String] = []
    private var replayed = Position()
    /// Own consecutive moves played clearly lost (for resigning) and dead level (for offering a draw).
    private var losingStreak = 0
    private var levelStreak = 0
    private var lastOfferPly = -100

    /// Search runs for up to about a second, far beyond the 2 ms budget for the main actor.
    public static var computesOffMainActor: Bool { true }

    /// A bot for seat `me`. `nodeScale` shrinks or grows the search budget (tests).
    public init(me: PlayerID, skill: BotSkill, seed: UInt64, nodeScale: Double = 1) {
        self.me = me
        self.skill = skill
        self.nodeScale = nodeScale.isFinite ? max(0.0001, nodeScale) : 1
        self.rng = GameRNG(seed: seed)
    }

    // MARK: Tuning

    /// The level at and above which the bot may resign a hopeless game.
    static let resignLevel = 0.8
    /// Accept a draw when the bot's own score is at or below this (centipawns).
    static let acceptWhenBehind = -150
    /// Never think (computation included) for longer than this, in seconds.
    static let maxThink: TimeInterval = 3

    /// Engine settings for a skill level: `ChessSkill` for depth, softmax temperature and random moves, plus a
    /// node budget (15 thousand at level 0 up to 3 million at level 1) and a wall-clock cap (0.2 to 1.2 s) so
    /// a slow device never thinks too long.
    public static func settings(for level: Double, nodeScale: Double = 1) -> ChessSkill {
        var s = ChessSkill(level)
        let nodes = 15_000 * pow(200, s.skill) * nodeScale
        s.maxNodes = max(500, Int(nodes))
        s.maxTime = 0.2 + 1.0 * s.skill
        return s
    }

    // MARK: Deciding

    public mutating func act(_ context: BotContext<Chess>) -> BotDecision<Chess.Action> {
        let view = context.publicView
        guard view.outcome == nil, let myColor = context.privateView.color, view.color(of: me) == myColor else {
            return .wait
        }
        let myTurn = view.currentPlayer == me
        let offerFromOpponent = view.drawOfferBy.map { $0 != me } ?? false
        guard myTurn || offerFromOpponent else { return .wait }

        let position = currentPosition(view)
        let plies = view.sanMoves.count

        // A rejection means our picture of the game is off somehow: play any legal move from the FEN, no extras.
        if context.lastRejection != nil {
            guard myTurn else { return .wait }
            let fenPosition = ChessPresentation.position(view)
            guard let move = fenPosition.legalMoves().randomElement(using: &rng) else { return .wait }
            return .play(.move(move), after: BotThinkTime.delay(BotThinkTime.obvious, using: &rng))
        }

        // The opponent offered a draw while it is their move: answer it, nothing else to do.
        if !myTurn {
            let search = ChessEngine.bestMove(position: position, limits: Self.settings(for: skill.level, nodeScale: nodeScale)
                .limits())
            let myScore = -search.score
            let answer: Chess.Action = acceptsDraw(myScore: myScore, plies: plies, position: position)
                ? .acceptDraw : .declineDraw
            return .play(answer, after: BotThinkTime.delay(0.8...2.2, using: &rng))
        }

        var settings = Self.settings(for: skill.level, nodeScale: nodeScale)
        // Vary the opening a little at every level: choose between near-equal moves early on.
        if plies < 8 { settings.temperature = max(settings.temperature, 12) }
        let choice = ChessEngine.humanisedMove(position: position, settings: settings, using: &rng)
        guard let move = choice.move else { return .wait }
        let myScore = choice.search.score

        if offerFromOpponent {
            if acceptsDraw(myScore: myScore, plies: plies, position: position) {
                return .play(.acceptDraw, after: BotThinkTime.delay(0.8...2.2, using: &rng))
            }
        }

        // Resign a hopeless game (strong levels only; never when a mate is coming, so the opponent gets it).
        let hopeless = myScore <= -1000 && choice.search.mateIn == nil
        losingStreak = hopeless ? losingStreak + 1 : 0
        if skill.level >= Self.resignLevel, losingStreak >= 4 {
            return .play(.resign, after: BotThinkTime.delay(1.2...2.4, using: &rng))
        }

        // Offer a draw in a long, dead-level game.
        levelStreak = abs(myScore) <= 15 ? levelStreak + 1 : 0
        let offers = skill.level >= 0.3 && plies >= 80 && levelStreak >= 6 && plies - lastOfferPly >= 20
            && !offerFromOpponent && view.drawOfferBy == nil && view.canOfferDraw[me] == true

        var actions: [Chess.Action] = []
        if offerFromOpponent { actions.append(.declineDraw) }
        if offers {
            actions.append(.offerDraw)
            lastOfferPly = plies
        }
        actions.append(.move(move))
        let delay = thinkDelay(position: position, choice: choice, move: move, lastMove: view.lastMove,
                              lastWasCapture: view.sanMoves.last?.contains("x") ?? false, plies: plies)
        return BotDecision(actions: actions, delay: delay)
    }

    /// Accept when clearly worse, or when a long game is level (the side ahead by a pawn or more plays on).
    private func acceptsDraw(myScore: Int, plies: Int, position: Position) -> Bool {
        if myScore <= Self.acceptWhenBehind { return true }
        if position.hasInsufficientMaterial { return true }
        return plies >= 60 && abs(myScore) <= 25
    }

    /// Human-feeling pause: quick for forced moves and plain recaptures, a little quick in the opening, longer
    /// when several moves look about equally good. Stronger levels ponder a bit longer. At most 3 s.
    private mutating func thinkDelay(position: Position, choice: HumanisedChoice, move: Move, lastMove: Move?,
                                     lastWasCapture: Bool, plies: Int) -> TimeInterval {
        let roots = choice.search.rootMoves
        if roots.count == 1 { return BotThinkTime.delay(BotThinkTime.obvious, using: &rng) }
        // "They took, I take back" with the engine's top move is near-instant for a person.
        if let lastMove, lastWasCapture, lastMove.to == move.to, position.piece(at: move.to) != nil,
           roots.first?.move.to == move.to {
            return BotThinkTime.delay(BotThinkTime.obvious, using: &rng)
        }
        if plies < 6 { return BotThinkTime.delay(0.4...1.1, using: &rng) }
        let best = roots.first?.score ?? 0
        let close = roots.filter { $0.isExact && $0.score >= best - 40 }.count
        let options = min(1, Double(max(0, close - 1)) / 5)
        let busy = min(1, Double(roots.count) / 40)
        let weight = 0.25 + 0.5 * options + 0.25 * busy
        let upper = 1.4 + 1.2 * skill.level
        return min(Self.maxThink, BotThinkTime.delay(0.6...upper, using: &rng, weight: weight))
    }

    // MARK: Position

    /// The position in `view` with its repetition history, by replaying the move list (incrementally when
    /// only the newest move is new). Falls back to the FEN if the replay disagrees with it.
    private mutating func currentPosition(_ view: Chess.PublicView) -> Position {
        let san = view.sanMoves
        if replayedSAN.count == san.count, replayedSAN == san, replayed.fen == view.fen { return replayed }
        var p: Position
        var start: Int
        if replayedSAN.count < san.count, Array(san.prefix(replayedSAN.count)) == replayedSAN {
            p = replayed
            start = replayedSAN.count
        } else {
            p = Position()
            start = 0
        }
        var ok = true
        while start < san.count {
            let move: Move?
            if start == san.count - 1, let last = view.lastMove, p.isLegal(last) {
                move = last
            } else {
                move = p.move(fromSAN: san[start])
            }
            guard let move, p.play(move) else { ok = false; break }
            start += 1
        }
        if !ok || p.fen != view.fen {
            p = ChessPresentation.position(view)
        }
        replayed = p
        replayedSAN = san
        return p
    }
}

extension Chess: BotPlayable {
    public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> ChessBot {
        ChessBot(me: me, skill: skill, seed: seed)
    }
}
