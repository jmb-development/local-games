import Foundation

/// How long and how deep `ChessEngine` may think.
public struct SearchLimits: Sendable {
    /// Deepest iteration (plies). The search stops earlier when time or nodes run out.
    public var maxDepth: Int
    /// Wall-clock budget in seconds, or nil for none.
    public var maxTime: TimeInterval?
    /// Node budget, or nil for none. Useful for deterministic tests.
    public var maxNodes: Int?
    /// When true every root move gets a usable score (not just the best one), so a caller can pick a
    /// near-best move on purpose. Moves more than `rootMargin` centipawns worse than the best only get an
    /// upper bound (marked `isExact == false`). Costs some speed; the humanised player turns it on below full strength.
    public var scoreAllRootMoves: Bool
    /// See `scoreAllRootMoves`.
    public var rootMargin: Int
    /// Polled during the search; return true to stop early (the best move so far is returned).
    public var shouldStop: (@Sendable () -> Bool)?

    public init(maxDepth: Int = 64, maxTime: TimeInterval? = nil, maxNodes: Int? = nil,
                scoreAllRootMoves: Bool = false, rootMargin: Int = 400, shouldStop: (@Sendable () -> Bool)? = nil) {
        self.maxDepth = max(1, min(maxDepth, ChessEngine.maxPly - 8))
        self.maxTime = maxTime
        self.maxNodes = maxNodes
        self.scoreAllRootMoves = scoreAllRootMoves
        self.rootMargin = rootMargin
        self.shouldStop = shouldStop
    }

    /// Search to a fixed depth with no time limit.
    public static func depth(_ d: Int) -> SearchLimits { SearchLimits(maxDepth: d) }
    /// Search for at most `seconds`.
    public static func time(_ seconds: TimeInterval) -> SearchLimits { SearchLimits(maxTime: seconds) }
}

/// A root move and its score in centipawns from the mover's point of view.
public struct ScoredMove: Hashable, Sendable {
    public var move: Move
    /// Centipawns for the side to move. Mates are ±(`ChessEngine.mateScore` − plies).
    public var score: Int
    /// False when `score` is only an upper bound (the move was refuted without a full search).
    public var isExact: Bool

    public init(move: Move, score: Int, isExact: Bool) {
        self.move = move
        self.score = score
        self.isExact = isExact
    }
}

/// What a search found.
public struct SearchResult: Sendable {
    /// The move to play; nil only when the side to move has no legal move.
    public var bestMove: Move?
    /// Score of `bestMove` in centipawns for the side to move.
    public var score: Int
    /// Deepest fully completed iteration.
    public var depth: Int
    public var nodes: Int
    /// Seconds spent.
    public var elapsed: TimeInterval
    /// Expected line, starting with `bestMove`.
    public var principalVariation: [Move]
    /// Every legal root move, best first. Scores are exact for the best move; see `SearchLimits.scoreAllRootMoves`.
    public var rootMoves: [ScoredMove]

    /// Moves to mate (positive: the side to move mates; negative: it gets mated), or nil.
    public var mateIn: Int? { ChessEngine.mateDistance(score) }
}

/// A pure-Swift chess engine: iterative-deepening negamax alpha-beta with principal-variation search,
/// quiescence search, a Zobrist transposition table, MVV-LVA capture ordering, killer and history heuristics,
/// null-move pruning, late-move reductions and check extensions, over the PeSTO tapered evaluation.
///
/// Stateless and thread-safe: each call builds its own search tables. Call it off the main actor, e.g.
///
///     let result = await Task.detached { ChessEngine.bestMove(position: p, limits: .time(0.5)) }.value
///
/// `Task` cancellation of the calling task stops the search early (it then returns the best move so far).
public enum ChessEngine {
    /// Score of mate on the board. Mate in n plies scores `mateScore - n`.
    public static let mateScore = 30_000
    static let infinity = 32_000
    static let maxPly = 96

    /// Searches `position` within `limits`.
    public static func bestMove(position: Position, limits: SearchLimits = .time(0.5)) -> SearchResult {
        var searcher = Searcher(position: position, limits: limits)
        return searcher.run()
    }

    /// Full moves to mate for a score, signed like the score; nil when it is not a mate score.
    public static func mateDistance(_ score: Int) -> Int? {
        guard abs(score) >= mateScore - maxPly else { return nil }
        let plies = mateScore - abs(score)
        let moves = (plies + 1) / 2
        return score > 0 ? moves : -moves
    }
}

// MARK: - Search

private struct TTEntry {
    var key: UInt64 = 0
    var move: Int32 = 0
    var score: Int16 = 0
    var depth: Int8 = -1
    var bound: UInt8 = 0
}

private enum Bound {
    static let exact: UInt8 = 1
    static let lower: UInt8 = 2
    static let upper: UInt8 = 3
}

struct Searcher {
    var pos: Position
    let limits: SearchLimits
    private var tt: [TTEntry]
    private let ttMask: Int
    private var killers: [Int]
    private var history: [Int32]
    private var moveLists: [[Int]]
    private var scoreLists: [[Int]]
    private var nodes = 0
    private var stopped = false
    private var canStop = false
    private let start: UInt64
    private let deadline: UInt64?
    private var pvTable: [[Int]]

    init(position: Position, limits: SearchLimits) {
        pos = position
        pos.undoStack.removeAll()
        pos.undoStack.reserveCapacity(ChessEngine.maxPly + 8)
        self.limits = limits
        let bits = 18
        tt = Array(repeating: TTEntry(), count: 1 << bits)
        ttMask = (1 << bits) - 1
        killers = Array(repeating: 0, count: 2 * (ChessEngine.maxPly + 1))
        history = Array(repeating: 0, count: 16 * 128)
        moveLists = Array(repeating: [], count: ChessEngine.maxPly + 1)
        scoreLists = Array(repeating: [], count: ChessEngine.maxPly + 1)
        for i in 0...ChessEngine.maxPly {
            moveLists[i].reserveCapacity(64)
            scoreLists[i].reserveCapacity(64)
        }
        pvTable = Array(repeating: [], count: ChessEngine.maxPly + 1)
        let now = DispatchTime.now().uptimeNanoseconds
        start = now
        deadline = limits.maxTime.map { now + UInt64(max(0, $0) * 1e9) }
    }

    private var elapsed: TimeInterval { Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9 }

    // MARK: Iterative deepening

    mutating func run() -> SearchResult {
        var root: [Int] = []
        pos.generateLegal(into: &root)
        guard !root.isEmpty else {
            let score = pos.isInCheck ? -ChessEngine.mateScore : 0
            return SearchResult(bestMove: nil, score: score, depth: 0, nodes: 0, elapsed: elapsed,
                                principalVariation: [], rootMoves: [])
        }
        // Order the first iteration by a cheap capture-first heuristic.
        var rootScores = root.map { m in PM.isQuiet(m) ? 0 : 1000 + mvvLva(m) }
        sortRoot(&root, &rootScores)

        var best = SearchResult(bestMove: PM.move(root[0]), score: 0, depth: 0, nodes: 0, elapsed: 0,
                                principalVariation: [PM.move(root[0])],
                                rootMoves: root.map { ScoredMove(move: PM.move($0), score: 0, isExact: false) })
        var depth = 1
        while depth <= limits.maxDepth {
            var scores = Array(repeating: -ChessEngine.infinity, count: root.count)
            var exact = Array(repeating: false, count: root.count)
            let completed = searchRoot(depth: depth, moves: root, scores: &scores, exact: &exact)
            if !completed && depth > 1 {
                // Keep a partial iteration only when it found something better than the last full one.
                if let i = scores.indices.max(by: { scores[$0] < scores[$1] }), exact[i], scores[i] > best.score,
                   i != 0 {
                    best.bestMove = PM.move(root[i])
                    best.score = scores[i]
                    best.principalVariation = [PM.move(root[i])]
                }
                break
            }
            sortRoot(&root, &scores, &exact)
            best = SearchResult(bestMove: PM.move(root[0]), score: scores[0], depth: depth, nodes: nodes,
                                elapsed: elapsed, principalVariation: pvTable[0].map(PM.move),
                                rootMoves: zip(root, zip(scores, exact)).map {
                                    ScoredMove(move: PM.move($0.0), score: $0.1.0, isExact: $0.1.1)
                                })
            if best.principalVariation.first != best.bestMove { best.principalVariation = [PM.move(root[0])] }
            canStop = true
            if root.count == 1 && limits.maxTime != nil { break }
            // A forced mate found within this depth will not improve.
            if abs(scores[0]) >= ChessEngine.mateScore - depth { break }
            if let maxTime = limits.maxTime, elapsed > maxTime * 0.55 { break }
            depth += 1
        }
        best.nodes = nodes
        best.elapsed = elapsed
        return best
    }

    private func sortRoot(_ moves: inout [Int], _ scores: inout [Int]) {
        var exact = Array(repeating: true, count: moves.count)
        sortRoot(&moves, &scores, &exact)
    }

    private func sortRoot(_ moves: inout [Int], _ scores: inout [Int], _ exact: inout [Bool]) {
        let order = moves.indices.sorted { a, b in
            scores[a] != scores[b] ? scores[a] > scores[b] : a < b
        }
        moves = order.map { moves[$0] }
        scores = order.map { scores[$0] }
        exact = order.map { exact[$0] }
    }

    /// Returns false when the iteration was interrupted.
    private mutating func searchRoot(depth: Int, moves: [Int], scores: inout [Int], exact: inout [Bool]) -> Bool {
        var alpha = -ChessEngine.infinity
        let beta = ChessEngine.infinity
        var bestScore = -ChessEngine.infinity
        for (i, m) in moves.enumerated() {
            pos.make(m)
            var score: Int
            if i == 0 {
                score = -negamax(depth - 1, -beta, -alpha, ply: 1, allowNull: true)
            } else {
                // Score-all mode searches every move with a window opened `rootMargin` below the best.
                let low = limits.scoreAllRootMoves ? max(-ChessEngine.infinity, bestScore - limits.rootMargin) : alpha
                if limits.scoreAllRootMoves {
                    score = -negamax(depth - 1, -beta, -low, ply: 1, allowNull: true)
                } else {
                    score = -negamax(depth - 1, -low - 1, -low, ply: 1, allowNull: true)
                    if score > low && !stopped {
                        score = -negamax(depth - 1, -beta, -low, ply: 1, allowNull: true)
                    }
                }
                exact[i] = score > low
            }
            pos.unmake(m)
            if stopped { return false }
            if i == 0 { exact[i] = true }
            scores[i] = score
            if score > bestScore {
                bestScore = score
                pvTable[0] = [m] + pvTable[1]
            }
            if score > alpha { alpha = score }
        }
        return true
    }

    // MARK: Negamax

    private mutating func checkStop() {
        guard canStop else { return }
        if let maxNodes = limits.maxNodes, nodes >= maxNodes { stopped = true; return }
        guard nodes & 2047 == 0 else { return }
        if let deadline, DispatchTime.now().uptimeNanoseconds >= deadline { stopped = true; return }
        if Task.isCancelled { stopped = true; return }
        if let shouldStop = limits.shouldStop, shouldStop() { stopped = true }
    }

    private mutating func negamax(_ depthIn: Int, _ alphaIn: Int, _ beta: Int, ply: Int, allowNull: Bool) -> Int {
        pvTable[ply].removeAll(keepingCapacity: true)
        var alpha = alphaIn
        var depth = depthIn

        // Draws: fifty-move rule, repetition (twofold inside the search), dead material.
        if pos.halfmoveClock >= 100 || pos.repetitionCount > 1 || pos.hasInsufficientMaterialFast { return 0 }
        if ply >= ChessEngine.maxPly - 1 { return pos.evaluate() }

        // Mate-distance pruning.
        let mateAlpha = max(alpha, -ChessEngine.mateScore + ply)
        let mateBeta = min(beta, ChessEngine.mateScore - ply - 1)
        if mateAlpha >= mateBeta { return mateAlpha }

        let inCheck = pos.isInCheck
        if inCheck { depth += 1 }
        if depth <= 0 { return quiescence(alpha, beta, ply: ply) }

        nodes += 1
        checkStop()
        if stopped { return 0 }

        let pvNode = beta - alpha > 1
        let key = pos.hashKey
        let slot = Int(truncatingIfNeeded: key) & ttMask
        var ttMove = 0
        let entry = tt[slot]
        if entry.key == key {
            ttMove = Int(entry.move)
            if !pvNode && Int(entry.depth) >= depth {
                let s = fromTT(Int(entry.score), ply)
                switch entry.bound {
                case Bound.exact: return s
                case Bound.lower where s >= beta: return s
                case Bound.upper where s <= alpha: return s
                default: break
                }
            }
        }

        // Null-move pruning: if passing still fails high, a real move will too.
        if allowNull && !pvNode && !inCheck && depth >= 3 && pos.hasNonPawnMaterial(pos.stm)
            && pos.evaluate() >= beta {
            let r = 2 + depth / 6
            pos.makeNull()
            let score = -negamax(depth - 1 - r, -beta, -beta + 1, ply: ply + 1, allowNull: false)
            pos.unmakeNull()
            if stopped { return 0 }
            if score >= beta && score < ChessEngine.mateScore - ChessEngine.maxPly { return beta }
        }

        moveLists[ply].removeAll(keepingCapacity: true)
        pos.generatePseudo(into: &moveLists[ply], capturesOnly: false)
        scoreMoves(ply: ply, ttMove: ttMove)

        var bestScore = -ChessEngine.infinity
        var bestMove = 0
        var legal = 0
        let count = moveLists[ply].count
        for i in 0..<count {
            let m = pickNext(ply: ply, from: i)
            pos.make(m)
            if pos.isAttacked(pos.kingSq[pos.stm ^ 1], by: pos.stm) {
                pos.unmake(m)
                continue
            }
            legal += 1
            let quiet = PM.isQuiet(m)
            var score: Int
            if legal == 1 {
                score = -negamax(depth - 1, -beta, -alpha, ply: ply + 1, allowNull: true)
            } else {
                // Late-move reductions for quiet moves ordered late.
                var reduction = 0
                if depth >= 3 && legal > 3 && quiet && !inCheck && !isKiller(m, ply) {
                    reduction = legal > 8 ? 2 : 1
                    if pvNode { reduction -= 1 }
                    if pos.isInCheck { reduction = 0 }
                }
                score = -negamax(depth - 1 - reduction, -alpha - 1, -alpha, ply: ply + 1, allowNull: true)
                if score > alpha && reduction > 0 && !stopped {
                    score = -negamax(depth - 1, -alpha - 1, -alpha, ply: ply + 1, allowNull: true)
                }
                if score > alpha && score < beta && !stopped {
                    score = -negamax(depth - 1, -beta, -alpha, ply: ply + 1, allowNull: true)
                }
            }
            pos.unmake(m)
            if stopped { return 0 }

            if score > bestScore {
                bestScore = score
                bestMove = m
                if score > alpha {
                    alpha = score
                    pvTable[ply] = [m] + pvTable[ply + 1]
                    if score >= beta {
                        if quiet {
                            if killers[ply * 2] != m {
                                killers[ply * 2 + 1] = killers[ply * 2]
                                killers[ply * 2] = m
                            }
                            let h = PM.piece(m) << 7 | PM.to(m)
                            history[h] = min(history[h] + Int32(depth * depth), 1_000_000)
                        }
                        break
                    }
                }
            }
        }

        if legal == 0 { return inCheck ? -ChessEngine.mateScore + ply : 0 }

        let bound = bestScore >= beta ? Bound.lower : (bestScore > alphaIn ? Bound.exact : Bound.upper)
        if entry.key != key || depth >= Int(entry.depth) || bound == Bound.exact {
            tt[slot] = TTEntry(key: key, move: Int32(truncatingIfNeeded: bestMove), score: Int16(toTT(bestScore, ply)),
                               depth: Int8(min(depth, 127)), bound: bound)
        }
        return bestScore
    }

    private mutating func quiescence(_ alphaIn: Int, _ beta: Int, ply: Int) -> Int {
        nodes += 1
        checkStop()
        if stopped { return 0 }
        var alpha = alphaIn
        let standPat = pos.evaluate()
        if ply >= ChessEngine.maxPly - 1 { return standPat }
        if standPat >= beta { return standPat }
        if standPat > alpha { alpha = standPat }

        moveLists[ply].removeAll(keepingCapacity: true)
        pos.generatePseudo(into: &moveLists[ply], capturesOnly: true)
        scoreMoves(ply: ply, ttMove: 0)
        var best = standPat
        let count = moveLists[ply].count
        for i in 0..<count {
            let m = pickNext(ply: ply, from: i)
            // Delta pruning: even winning this piece cannot lift the score to alpha.
            let gain = Int(EvalTables.egValue[PM.captured(m) & 7]) + (PM.promo(m) != 0 ? 900 : 0)
            if standPat + gain + 200 < alpha && PM.promo(m) == 0 { continue }
            pos.make(m)
            if pos.isAttacked(pos.kingSq[pos.stm ^ 1], by: pos.stm) {
                pos.unmake(m)
                continue
            }
            let score = -quiescence(-beta, -alpha, ply: ply + 1)
            pos.unmake(m)
            if stopped { return 0 }
            if score > best {
                best = score
                if score > alpha {
                    alpha = score
                    if score >= beta { break }
                }
            }
        }
        return best
    }

    // MARK: Move ordering

    @inline(__always)
    private func mvvLva(_ m: Int) -> Int {
        let victim = PM.captured(m) & 7
        let attacker = PM.piece(m) & 7
        return victim * 10 - attacker + (PM.promo(m) == 5 ? 80 : 0)
    }

    @inline(__always)
    private func isKiller(_ m: Int, _ ply: Int) -> Bool {
        killers[ply * 2] == m || killers[ply * 2 + 1] == m
    }

    private mutating func scoreMoves(ply: Int, ttMove: Int) {
        scoreLists[ply].removeAll(keepingCapacity: true)
        for m in moveLists[ply] {
            let s: Int
            if m == ttMove {
                s = 10_000_000
            } else if !PM.isQuiet(m) {
                s = 5_000_000 + mvvLva(m) * 1000
            } else if killers[ply * 2] == m {
                s = 4_000_000
            } else if killers[ply * 2 + 1] == m {
                s = 3_900_000
            } else {
                s = Int(history[PM.piece(m) << 7 | PM.to(m)])
            }
            scoreLists[ply].append(s)
        }
    }

    /// Selection sort step: swaps the best remaining move into `index` and returns it.
    @inline(__always)
    private mutating func pickNext(ply: Int, from index: Int) -> Int {
        var bestIndex = index
        var bestScore = scoreLists[ply][index]
        let n = scoreLists[ply].count
        var j = index + 1
        while j < n {
            let s = scoreLists[ply][j]
            if s > bestScore { bestScore = s; bestIndex = j }
            j += 1
        }
        if bestIndex != index {
            moveLists[ply].swapAt(index, bestIndex)
            scoreLists[ply].swapAt(index, bestIndex)
        }
        return moveLists[ply][index]
    }

    // MARK: Mate scores in the table are stored relative to the node.

    private func toTT(_ s: Int, _ ply: Int) -> Int {
        if s >= ChessEngine.mateScore - ChessEngine.maxPly { return s + ply }
        if s <= -ChessEngine.mateScore + ChessEngine.maxPly { return s - ply }
        return s
    }

    private func fromTT(_ s: Int, _ ply: Int) -> Int {
        if s >= ChessEngine.mateScore - ChessEngine.maxPly { return s - ply }
        if s <= -ChessEngine.mateScore + ChessEngine.maxPly { return s + ply }
        return s
    }
}

extension Position {
    /// `hasInsufficientMaterial` without the bishop-colour scan: only bare kings or a single minor piece.
    var hasInsufficientMaterialFast: Bool {
        let pawnsAndMajors = counts[1] + counts[4] + counts[5] + counts[9] + counts[12] + counts[13]
        if pawnsAndMajors > 0 { return false }
        return counts[2] + counts[3] + counts[10] + counts[11] <= 1
    }
}
