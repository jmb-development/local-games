import Foundation
import GameCore
import Cards

// MARK: - Poker maths for the computer player
//
// A small, allocation-free seven-card evaluator (orders hands exactly like `PokerHandEvaluator`, which the tests
// check), a starting-hand ranking (the Chen formula, turned into a percentile over all 1,326 two-card combos) and
// a Monte Carlo equity estimate against opponents drawn from rough ranges. Everything is pure and value-typed so
// it can run on a background task.

/// Poker odds for `HoldEmBot`. Cards are `Card.index` values (0...51: suit order * 13 + rank - 2).
enum HoldEmOdds {
    // MARK: Seven-card evaluator

    /// Up to seven cards as rank counts and per-suit rank masks (bit r = rank r, 0 = deuce ... 12 = ace).
    struct Hand: Equatable {
        var counts: UInt64 = 0            // 4 bits per rank
        var s0: UInt16 = 0, s1: UInt16 = 0, s2: UInt16 = 0, s3: UInt16 = 0
        var size = 0

        init() {}

        init<S: Sequence>(_ cards: S) where S.Element == Int {
            for c in cards { add(c) }
        }

        @inline(__always) mutating func add(_ card: Int) {
            let r = card % 13
            counts &+= 1 << UInt64(4 * r)
            let bit = UInt16(1) << UInt16(r)
            switch card / 13 {
            case 0: s0 |= bit
            case 1: s1 |= bit
            case 2: s2 |= bit
            default: s3 |= bit
            }
            size += 1
        }

        @inline(__always) func adding(_ a: Int, _ b: Int) -> Hand {
            var h = self
            h.add(a)
            h.add(b)
            return h
        }

        @inline(__always) func count(_ rank: Int) -> Int { Int((counts >> UInt64(4 * rank)) & 0xF) }
        var ranks: UInt16 { s0 | s1 | s2 | s3 }
    }

    /// Hand categories in `score` (bits 20 and up).
    enum Category: Int, Comparable {
        case highCard, pair, twoPair, trips, straight, flush, fullHouse, quads, straightFlush
        static func < (a: Category, b: Category) -> Bool { a.rawValue < b.rawValue }
    }

    /// A number that orders hands like `PokerHand` (higher is better, equal means a split). Category in bits 20+,
    /// then up to five ranks, four bits each, most significant first.
    static func score(_ h: Hand) -> Int {
        // Flushes (only one suit can hold five of seven cards).
        for suit in [h.s0, h.s1, h.s2, h.s3] where suit.nonzeroBitCount >= 5 {
            if let high = straightHigh(suit) { return pack(.straightFlush, [high]) }
            return pack(.flush, top(suit, 5))
        }
        var quad = -1, trip1 = -1, trip2 = -1, pair1 = -1, pair2 = -1
        var r = 12
        while r >= 0 {
            let n = h.count(r)
            if n >= 4 && quad < 0 {
                quad = r
            } else if n >= 3 {
                if trip1 < 0 { trip1 = r } else if trip2 < 0 { trip2 = r }
            } else if n == 2 {
                if pair1 < 0 { pair1 = r } else if pair2 < 0 { pair2 = r }
            }
            r -= 1
        }
        let all = h.ranks
        if quad >= 0 { return pack(.quads, [quad] + top(all & ~bit(quad), 1)) }
        if trip1 >= 0, max(trip2, pair1) >= 0 { return pack(.fullHouse, [trip1, max(trip2, pair1)]) }
        if let high = straightHigh(all) { return pack(.straight, [high]) }
        if trip1 >= 0 { return pack(.trips, [trip1] + top(all & ~bit(trip1), 2)) }
        if pair2 >= 0 { return pack(.twoPair, [pair1, pair2] + top(all & ~bit(pair1) & ~bit(pair2), 1)) }
        if pair1 >= 0 { return pack(.pair, [pair1] + top(all & ~bit(pair1), 3)) }
        return pack(.highCard, top(all, 5))
    }

    static func category(of score: Int) -> Category { Category(rawValue: score >> 20) ?? .highCard }

    @inline(__always) static func bit(_ r: Int) -> UInt16 { UInt16(1) << UInt16(r) }

    /// The highest rank of a five-in-a-row in `mask` (3 = the wheel, five-high), or nil.
    static func straightHigh(_ mask: UInt16) -> Int? {
        var high = 12
        while high >= 4 {
            let run: UInt16 = 0b11111 << UInt16(high - 4)
            if mask & run == run { return high }
            high -= 1
        }
        let wheel: UInt16 = bit(12) | 0b1111
        return mask & wheel == wheel ? 3 : nil
    }

    /// The `n` highest ranks set in `mask`, highest first.
    static func top(_ mask: UInt16, _ n: Int) -> [Int] {
        var out: [Int] = []
        out.reserveCapacity(n)
        var r = 12
        while r >= 0 && out.count < n {
            if mask & bit(r) != 0 { out.append(r) }
            r -= 1
        }
        return out
    }

    static func pack(_ category: Category, _ ranks: [Int]) -> Int {
        var v = category.rawValue
        for i in 0..<5 { v = (v << 4) | (i < ranks.count ? ranks[i] + 1 : 0) }
        return v
    }

    // MARK: Draws and board texture

    /// Four cards to a flush, counting at least one hole card.
    static func hasFlushDraw(hole: [Int], board: [Int]) -> Bool {
        let all = hole + board
        for suit in 0..<4 {
            let n = all.filter { $0 / 13 == suit }.count
            if n == 4 && hole.contains(where: { $0 / 13 == suit }) { return true }
        }
        return false
    }

    /// Four ranks of a five-card run with both ends open (or any gutshot when `gutshots`), using a hole card.
    static func hasStraightDraw(hole: [Int], board: [Int], gutshots: Bool = false) -> Bool {
        let mask = Hand(hole + board).ranks, boardMask = Hand(board).ranks
        guard straightHigh(mask) == nil else { return false }
        var outs = 0
        for r in 0..<13 where mask & bit(r) == 0 {
            let with = mask | bit(r)
            if straightHigh(with) != nil && straightHigh(boardMask | bit(r)) == nil { outs += 1 }
        }
        return outs >= 2 || (gutshots && outs == 1)
    }

    /// 0 (dry, e.g. K-7-2 rainbow) to 1 (wet: suited, connected, paired).
    static func wetness(_ board: [Int]) -> Double {
        guard board.count >= 3 else { return 0 }
        var w = 0.0
        let maxSuit = (0..<4).map { s in board.filter { $0 / 13 == s }.count }.max() ?? 0
        if maxSuit >= 3 { w += 0.45 } else if maxSuit == 2 { w += 0.2 }
        let ranks = Set(board.map { $0 % 13 })
        if ranks.count < board.count { w += 0.15 }
        let sorted = ranks.sorted()
        var connected = 0
        for (a, b) in zip(sorted, sorted.dropFirst()) where b - a <= 2 { connected += 1 }
        w += 0.2 * Double(min(connected, 2))
        return min(1, w)
    }

    // MARK: Starting hands

    /// 0...168: pairs on the diagonal, suited above it (hi*13+lo), offsuit below (lo*13+hi).
    static func startingClass(_ a: Int, _ b: Int) -> Int {
        let ra = a % 13, rb = b % 13
        let hi = max(ra, rb), lo = min(ra, rb)
        if hi == lo { return hi * 13 + hi }
        return a / 13 == b / 13 ? hi * 13 + lo : lo * 13 + hi
    }

    /// The Chen formula score (unrounded) of a starting-hand class.
    static func chen(_ cls: Int) -> Double {
        let x = cls / 13, y = cls % 13
        let hi = max(x, y), lo = min(x, y)
        let suited = x > y
        func points(_ r: Int) -> Double {
            switch r {
            case 12: return 10
            case 11: return 8
            case 10: return 7
            case 9: return 6
            default: return Double(r + 2) / 2
            }
        }
        if hi == lo { return max(5, points(hi) * 2) }
        var s = points(hi)
        if suited { s += 2 }
        let gap = hi - lo - 1
        switch gap {
        case 0: break
        case 1: s -= 1
        case 2: s -= 2
        case 3: s -= 4
        default: s -= 5
        }
        if gap <= 1 && hi < 10 { s += 1 }
        // Tie-break inside a Chen score by the low card (so A5 ranks above A2).
        return s + Double(lo) * 0.01
    }

    /// Starting-hand strength as a percentile over all 1,326 combos: about 1 for aces, about 0 for seven-deuce.
    static let preflopStrength: [Double] = {
        let combos = (0..<169).map { c -> Int in
            let x = c / 13, y = c % 13
            return x == y ? 6 : x > y ? 4 : 12
        }
        let order = (0..<169).sorted { chen($0) < chen($1) }
        var strength = [Double](repeating: 0, count: 169)
        var below = 0
        for c in order {
            strength[c] = (Double(below) + Double(combos[c]) / 2) / 1326
            below += combos[c]
        }
        return strength
    }()

    static func strength(_ a: Int, _ b: Int) -> Double { preflopStrength[startingClass(a, b)] }

    // MARK: Equity

    /// What the bot believes about one opponent still in the hand.
    struct Range: Sendable, Equatable {
        /// Hands below this preflop strength are played only `looseness` of the time.
        var minStrength: Double = 0
        /// Chance a hand below `minStrength` is in the range anyway.
        var looseness: Double = 1
        /// Bets and raises after the flop: such hands usually connect with the board.
        var postflopAggression = 0
        /// Chance a hand that did not connect bets anyway (a bluff).
        var bluffiness = 0.35

        static let any = Range()
    }

    /// Chance of winning the pot (split pots counted by share) with `hole` on `board` against `ranges`, from
    /// `iterations` random deals. `hole` and `board` are `Card.index` values.
    static func equity<R: RandomNumberGenerator>(hole: [Int], board: [Int], ranges: [Range], iterations: Int,
                                                 using rng: inout R) -> Double {
        guard hole.count == 2, !ranges.isEmpty, iterations > 0 else { return ranges.isEmpty ? 1 : 0 }
        let known = Set(hole + board)
        var deck = (0..<52).filter { !known.contains($0) }
        let n = deck.count
        let boardHand = Hand(board)
        let missing = 5 - board.count
        let boardRanks = boardHand.ranks
        let boardScore = score(boardHand)
        var total = 0.0
        var opp = [(Int, Int)](repeating: (0, 0), count: ranges.count)
        for _ in 0..<iterations {
            var i = 0
            for (k, range) in ranges.enumerated() {
                var tries = 0
                while true {
                    let j1 = Int.random(in: i..<n, using: &rng)
                    deck.swapAt(i, j1)
                    let j2 = Int.random(in: (i + 1)..<n, using: &rng)
                    deck.swapAt(i + 1, j2)
                    let a = deck[i], b = deck[i + 1]
                    tries += 1
                    if tries >= 12 || accepts(range, a, b, boardHand: boardHand, boardRanks: boardRanks,
                                              boardScore: boardScore, board: board, using: &rng) {
                        opp[k] = (a, b)
                        break
                    }
                }
                i += 2
            }
            var full = boardHand
            for _ in 0..<missing {
                let j = Int.random(in: i..<n, using: &rng)
                deck.swapAt(i, j)
                full.add(deck[i])
                i += 1
            }
            let mine = score(full.adding(hole[0], hole[1]))
            var best = 0, tied = 0
            for (a, b) in opp {
                let s = score(full.adding(a, b))
                if s > best { best = s; tied = 1 } else if s == best { tied += 1 }
            }
            if mine > best {
                total += 1
            } else if mine == best {
                total += 1 / Double(tied + 1)
            }
        }
        return total / Double(iterations)
    }

    private static func accepts<R: RandomNumberGenerator>(_ range: Range, _ a: Int, _ b: Int, boardHand: Hand,
                                                         boardRanks: UInt16, boardScore: Int, board: [Int],
                                                         using rng: inout R) -> Bool {
        if range.minStrength > 0, strength(a, b) < range.minStrength {
            guard Double.random(in: 0..<1, using: &rng) < range.looseness else { return false }
        }
        guard range.postflopAggression > 0, board.count >= 3 else { return true }
        // One bet usually means some pair or a draw; more (a raise, a second barrel) means top pair or better.
        let needed = min(2, range.postflopAggression)
        if madeLevel(a, b, boardHand: boardHand, boardRanks: boardRanks, boardScore: boardScore, board: board) >= needed {
            return true
        }
        var p = range.bluffiness
        for _ in 1..<range.postflopAggression { p *= 0.5 }
        return Double.random(in: 0..<1, using: &rng) < p
    }

    /// How well hole cards `a`, `b` connect with the board: 0 nothing, 1 a weak pair or a draw, 2 top pair, an
    /// overpair or better.
    static func madeLevel(_ a: Int, _ b: Int, boardHand: Hand, boardRanks: UInt16, boardScore: Int, board: [Int]) -> Int {
        let ra = a % 13, rb = b % 13
        let topBoard = 15 - boardRanks.leadingZeroBitCount            // highest rank on the board
        let boardCategory = category(of: boardScore)
        let mine = category(of: score(boardHand.adding(a, b)))
        if mine >= .trips && mine > boardCategory { return 2 }
        if mine == .twoPair && boardCategory == .highCard { return 2 }  // both hole cards paired the board
        if ra == rb { return ra > topBoard ? 2 : 1 }
        if ra == topBoard || rb == topBoard { return 2 }
        if boardRanks & (bit(ra) | bit(rb)) != 0 { return 1 }
        if board.count < 5 && (hasFlushDraw(hole: [a, b], board: board) || hasStraightDraw(hole: [a, b], board: board)) {
            return 1
        }
        return 0
    }
}
