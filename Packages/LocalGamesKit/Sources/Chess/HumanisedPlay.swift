import Foundation

/// How a computer opponent of a given strength thinks and chooses, derived from a skill in 0...1.
///
/// Low skill searches shallowly, picks among good-looking moves at random (a softmax over the root scores with a
/// high temperature) and now and then plays a random legal move. Full skill searches as deep as the time
/// budget allows and always plays the best move.
public struct ChessSkill: Hashable, Sendable {
    /// 0 (beginner) ... 1 (full strength).
    public let skill: Double
    /// Deepest iteration.
    public let maxDepth: Int
    /// Thinking time in seconds.
    public var maxTime: TimeInterval
    /// Node budget, or nil for none. A node budget makes the strength (and a seeded game) independent of the
    /// device's speed; `maxTime` then only caps slow devices. Nil by default.
    public var maxNodes: Int?
    /// Softmax temperature in centipawns: 0 always plays the best move; 100 makes a move one pawn worse
    /// e (about 2.7) times less likely than the best.
    public var temperature: Double
    /// Chance of ignoring the search and playing a random legal move.
    public let blunderChance: Double

    /// The settings for `skill` (clamped to 0...1).
    public init(_ skill: Double) {
        let s = skill.isFinite ? min(max(skill, 0), 1) : 0.5
        self.skill = s
        maxDepth = s >= 0.95 ? 64 : 1 + Int(s * 7)
        maxTime = 0.1 + 0.35 * s
        let weakness = 1 - s
        temperature = s >= 0.95 ? 0 : 300 * weakness * weakness
        blunderChance = s < 0.5 ? 0.2 * (1 - s / 0.5) : 0
    }

    /// Search limits for this skill. Every root move is scored when the temperature is above zero.
    public func limits(shouldStop: (@Sendable () -> Bool)? = nil) -> SearchLimits {
        SearchLimits(maxDepth: maxDepth, maxTime: maxTime, maxNodes: maxNodes, scoreAllRootMoves: temperature > 0,
                     rootMargin: max(200, Int(temperature * 4)), shouldStop: shouldStop)
    }
}

/// The move a humanised player chose and why.
public struct HumanisedChoice: Sendable {
    /// The move to play; nil only when there is no legal move.
    public var move: Move?
    /// The search behind it.
    public var search: SearchResult
    /// True when the move was a deliberate random blunder rather than a softmax pick.
    public var wasRandom: Bool
}

public extension ChessEngine {
    /// Chooses a move like a player of `skill` (0...1): searches with `ChessSkill(skill).limits`, then picks
    /// among the root moves by softmax over their scores with the skill's temperature, with an occasional random
    /// move at low skill. Pass a seeded generator (for example `GameRNG`) for reproducible play.
    ///
    ///     var rng = GameRNG(seed: 7)
    ///     let choice = ChessEngine.humanisedMove(position: p, skill: 0.4, using: &rng)
    static func humanisedMove<R: RandomNumberGenerator>(position: Position, skill: Double, using rng: inout R,
                                                        shouldStop: (@Sendable () -> Bool)? = nil) -> HumanisedChoice {
        humanisedMove(position: position, settings: ChessSkill(skill), using: &rng, shouldStop: shouldStop)
    }

    /// `humanisedMove(position:skill:using:shouldStop:)` with explicit settings (e.g. a node budget or a
    /// different temperature).
    static func humanisedMove<R: RandomNumberGenerator>(position: Position, settings: ChessSkill, using rng: inout R,
                                                        shouldStop: (@Sendable () -> Bool)? = nil) -> HumanisedChoice {
        let result = bestMove(position: position, limits: settings.limits(shouldStop: shouldStop))
        guard let best = result.bestMove else { return HumanisedChoice(move: nil, search: result, wasRandom: false) }
        if settings.blunderChance > 0, Double.random(in: 0..<1, using: &rng) < settings.blunderChance,
           let random = result.rootMoves.randomElement(using: &rng) {
            return HumanisedChoice(move: random.move, search: result, wasRandom: true)
        }
        let move = pickSoftmax(result.rootMoves, temperature: settings.temperature, using: &rng) ?? best
        return HumanisedChoice(move: move, search: result, wasRandom: false)
    }

    /// Picks a root move with probability proportional to exp((score − best) / temperature).
    /// Temperature 0 (or a single move) returns the first, best move. Mate scores are capped at ±2000 so a
    /// weak player can still overlook a mate now and then.
    static func pickSoftmax<R: RandomNumberGenerator>(_ moves: [ScoredMove], temperature: Double,
                                                      using rng: inout R) -> Move? {
        guard let first = moves.first else { return nil }
        guard temperature > 0, moves.count > 1 else { return first.move }
        let capped = moves.map { Double(min(max($0.score, -2000), 2000)) }
        let top = capped.max() ?? 0
        let weights = capped.map { exp(($0 - top) / temperature) }
        let total = weights.reduce(0, +)
        var r = Double.random(in: 0..<total, using: &rng)
        for (i, w) in weights.enumerated() {
            if r < w { return moves[i].move }
            r -= w
        }
        return first.move
    }
}
