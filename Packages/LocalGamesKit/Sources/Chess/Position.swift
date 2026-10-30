import Foundation

/// A chess position with full FIDE move legality: castling (every condition), en passant, promotion, check,
/// plus the clocks and position history needed for the fifty-move rule and repetitions.
///
/// Internally a 0x88 mailbox (128 bytes, square = rank * 16 + file) with incremental Zobrist hashing and
/// incremental piece-square scores, so the same type serves the rules and the search in `ChessEngine`.
/// Moves are made and unmade in place; copying a `Position` is cheap (copy-on-write arrays).
///
///     var p = Position()
///     p.play(Move(uci: "e2e4")!)
///     p.legalMoves().count   // 20
///     p.fen                  // "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
public struct Position: Sendable {
    /// The standard starting position.
    public static let startFEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

    // MARK: Stored state

    /// 0x88 board: 0 = empty, otherwise `Piece.raw`.
    var board: [UInt8]
    /// 0 = White to move, 1 = Black.
    var stm: Int
    /// Castling rights bits: 1 = White king side, 2 = White queen side, 4 = Black king side, 8 = Black queen side.
    var castling: Int
    /// The 0x88 square a pawn may capture onto en passant, or -1. Only set when an enemy pawn stands ready to
    /// capture, so it matches the FIDE definition of "the same position" for repetitions.
    var epSquare: Int
    /// Plies since the last capture or pawn move.
    public internal(set) var halfmoveClock: Int
    /// Starts at 1 and increases after Black's move.
    public internal(set) var fullmoveNumber: Int
    var kingSq: [Int]
    /// Zobrist key of the position.
    public internal(set) var hashKey: UInt64
    /// Middlegame and endgame piece-square sums (material included), White minus Black.
    var mgScore: Int32
    var egScore: Int32
    /// Game phase: knights and bishops 1, rooks 2, queens 4 (24 = all pieces on).
    var phase: Int
    /// Piece counts by `Piece.raw`.
    var counts: [Int]
    /// Keys of the positions before each move made (oldest first), for repetition detection.
    var hashHistory: [UInt64]
    var undoStack: [Undo]

    struct Undo {
        var castling: Int
        var epSquare: Int
        var halfmoveClock: Int
        var hashKey: UInt64
        var mgScore: Int32
        var egScore: Int32
        var phase: Int
    }

    // MARK: Creating

    /// The starting position.
    public init() {
        // The start FEN is a constant that always parses.
        try! self.init(fen: Position.startFEN)
    }

    /// Parses Forsyth-Edwards Notation. The clocks are optional; missing ones default to 0 and 1.
    public init(fen: String) throws {
        let fields = fen.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard fields.count >= 2 else { throw FENError("FEN needs at least a board and a side to move") }
        board = Array(repeating: 0, count: 128)
        stm = 0
        castling = 0
        epSquare = -1
        halfmoveClock = 0
        fullmoveNumber = 1
        kingSq = [-1, -1]
        hashKey = 0
        mgScore = 0
        egScore = 0
        phase = 0
        counts = Array(repeating: 0, count: 16)
        hashHistory = []
        undoStack = []

        let ranks = fields[0].split(separator: "/", omittingEmptySubsequences: false)
        guard ranks.count == 8 else { throw FENError("FEN board needs 8 ranks") }
        for (i, rankText) in ranks.enumerated() {
            let rank = 7 - i
            var file = 0
            for ch in rankText {
                if let n = ch.wholeNumberValue, (1...8).contains(n) {
                    file += n
                } else if let kind = PieceKind(letter: ch) {
                    guard file < 8 else { throw FENError("Rank \(rank + 1) is too long") }
                    let piece = Piece(ch.isUppercase ? .white : .black, kind)
                    let sq = (rank << 4) | file
                    if kind == .king {
                        guard kingSq[piece.color.rawValue] == -1 else { throw FENError("Two \(piece.color.name) kings") }
                        kingSq[piece.color.rawValue] = sq
                    }
                    if kind == .pawn && (rank == 0 || rank == 7) { throw FENError("Pawn on the back rank") }
                    put(piece.raw, sq)
                    file += 1
                } else {
                    throw FENError("Unexpected '\(ch)' in FEN board")
                }
            }
            guard file == 8 else { throw FENError("Rank \(rank + 1) has \(file) squares") }
        }
        guard kingSq[0] >= 0, kingSq[1] >= 0 else { throw FENError("Each side needs a king") }

        switch fields[1] {
        case "w": stm = 0
        case "b": stm = 1; hashKey ^= Zobrist.side
        default: throw FENError("Side to move must be w or b")
        }

        if fields.count > 2, fields[2] != "-" {
            for ch in fields[2] {
                switch ch {
                case "K": if board[4] == Piece(.white, .king).raw && board[7] == Piece(.white, .rook).raw { castling |= 1 }
                case "Q": if board[4] == Piece(.white, .king).raw && board[0] == Piece(.white, .rook).raw { castling |= 2 }
                case "k": if board[0x74] == Piece(.black, .king).raw && board[0x77] == Piece(.black, .rook).raw { castling |= 4 }
                case "q": if board[0x74] == Piece(.black, .king).raw && board[0x70] == Piece(.black, .rook).raw { castling |= 8 }
                default: throw FENError("Bad castling field")
                }
            }
        }
        hashKey ^= Zobrist.castling[castling]

        if fields.count > 3, fields[3] != "-" {
            guard let sq = Square(fields[3]), sq.rank == (stm == 0 ? 5 : 2) else { throw FENError("Bad en passant square") }
            setEnPassant(sq.x88)
        }
        if fields.count > 4 {
            guard let h = Int(fields[4]), h >= 0 else { throw FENError("Bad halfmove clock") }
            halfmoveClock = h
        }
        if fields.count > 5 {
            guard let f = Int(fields[5]), f >= 1 else { throw FENError("Bad fullmove number") }
            fullmoveNumber = f
        }
        if isAttacked(kingSq[stm ^ 1], by: stm) { throw FENError("The side not to move is in check") }
    }

    /// Forsyth-Edwards Notation for this position.
    public var fen: String {
        var s = ""
        for rank in stride(from: 7, through: 0, by: -1) {
            var empty = 0
            for file in 0..<8 {
                if let p = Piece(raw: board[(rank << 4) | file]) {
                    if empty > 0 { s += String(empty); empty = 0 }
                    s.append(p.fenCharacter)
                } else {
                    empty += 1
                }
            }
            if empty > 0 { s += String(empty) }
            if rank > 0 { s += "/" }
        }
        s += stm == 0 ? " w " : " b "
        var c = ""
        if castling & 1 != 0 { c += "K" }
        if castling & 2 != 0 { c += "Q" }
        if castling & 4 != 0 { c += "k" }
        if castling & 8 != 0 { c += "q" }
        s += c.isEmpty ? "-" : c
        s += " " + (epSquare >= 0 ? Square(x88: epSquare).name : "-")
        s += " \(halfmoveClock) \(fullmoveNumber)"
        return s
    }

    // MARK: Queries

    /// Whose move it is.
    public var sideToMove: PieceColor { stm == 0 ? .white : .black }

    /// The piece on `square`, if any.
    public func piece(at square: Square) -> Piece? { Piece(raw: board[square.x88]) }

    /// Where `color`'s king stands.
    public func kingSquare(of color: PieceColor) -> Square { Square(x88: kingSq[color.rawValue]) }

    /// The en passant target square, if a capture there is available.
    public var enPassantSquare: Square? { epSquare >= 0 ? Square(x88: epSquare) : nil }

    /// True when the side to move is in check.
    public var isInCheck: Bool { isAttacked(kingSq[stm], by: stm ^ 1) }

    /// Every legal move for the side to move.
    public func legalMoves() -> [Move] {
        var copy = self
        var packed: [Int] = []
        packed.reserveCapacity(64)
        copy.generateLegal(into: &packed)
        return packed.map(PM.move)
    }

    /// Legal moves starting on `square`.
    public func legalMoves(from square: Square) -> [Move] {
        legalMoves().filter { $0.from == square }
    }

    /// True when `move` is legal here.
    public func isLegal(_ move: Move) -> Bool { packed(move) != nil }

    /// True when the side to move has no legal move and is in check.
    public var isCheckmate: Bool { isInCheck && !hasLegalMove }

    /// True when the side to move has no legal move but is not in check.
    public var isStalemate: Bool { !isInCheck && !hasLegalMove }

    /// True when the side to move has at least one legal move.
    public var hasLegalMove: Bool {
        var copy = self
        var packed: [Int] = []
        copy.generatePseudo(into: &packed, capturesOnly: false)
        for m in packed {
            copy.make(m)
            let ok = !copy.isAttacked(copy.kingSq[copy.stm ^ 1], by: copy.stm)
            copy.unmake(m)
            if ok { return true }
        }
        return false
    }

    /// Neither side can ever checkmate: bare kings, a single minor piece, or only bishops all on one colour.
    public var hasInsufficientMaterial: Bool {
        for c in 0..<2 {
            let base = UInt8(c << 3)
            if counts[Int(base | 1)] > 0 || counts[Int(base | 4)] > 0 || counts[Int(base | 5)] > 0 { return false }
        }
        let knights = counts[2] + counts[10]
        let bishops = counts[3] + counts[11]
        if knights + bishops <= 1 { return true }
        if knights > 0 { return false }
        // Only bishops: dead if they all stand on squares of one colour.
        var colours = Set<Int>()
        for sq in 0..<128 where sq & 0x88 == 0 && board[sq] & 7 == 3 {
            colours.insert(((sq >> 4) + (sq & 7)) & 1)
        }
        return colours.count <= 1
    }

    /// How many times the current position has occurred, counting now (1 = first time). Positions are equal when
    /// the same side is to move with the same pieces, castling rights and en passant possibility.
    public var repetitionCount: Int {
        var n = 1
        let limit = min(halfmoveClock, hashHistory.count)
        var i = 2
        while i <= limit {
            if hashHistory[hashHistory.count - i] == hashKey { n += 1 }
            i += 2
        }
        return n
    }

    /// Pieces of `color` that are not pawns or the king (used to avoid null-move pruning in pawn endings).
    func hasNonPawnMaterial(_ color: Int) -> Bool {
        let b = color << 3
        return counts[b | 2] + counts[b | 3] + counts[b | 4] + counts[b | 5] > 0
    }

    // MARK: Playing

    /// Plays `move` if it is legal and returns true; otherwise leaves the position unchanged and returns false.
    @discardableResult
    public mutating func play(_ move: Move) -> Bool {
        guard let m = packed(move) else { return false }
        make(m)
        // The rules layer never unmakes, so drop undo records it will not need (history is kept for repetitions).
        undoStack.removeAll(keepingCapacity: true)
        return true
    }

    /// The internal move matching `move`, if it is legal.
    func packed(_ move: Move) -> Int? {
        var copy = self
        var list: [Int] = []
        copy.generateLegal(into: &list)
        let from = move.from.x88, to = move.to.x88
        return list.first { m in
            PM.from(m) == from && PM.to(m) == to && PM.promo(m) == (move.promotion?.rawValue ?? 0)
        }
    }

    /// Counts leaf nodes of the legal move tree to `depth` (the standard move-generator check).
    public func perft(_ depth: Int) -> Int {
        var copy = self
        copy.undoStack.reserveCapacity(depth + 1)
        return copy.perftRecursive(depth)
    }

    private mutating func perftRecursive(_ depth: Int) -> Int {
        var list: [Int] = []
        list.reserveCapacity(64)
        generateLegal(into: &list)
        if depth <= 1 { return depth == 1 ? list.count : 1 }
        var total = 0
        for m in list {
            make(m)
            total += perftRecursive(depth - 1)
            unmake(m)
        }
        return total
    }

    // MARK: Board edits (hash and scores kept in step)

    @inline(__always)
    mutating func put(_ piece: UInt8, _ sq: Int) {
        board[sq] = piece
        let i = Int(piece) << 7 | sq
        hashKey ^= Zobrist.pieces[i]
        mgScore &+= EvalTables.mg[i]
        egScore &+= EvalTables.eg[i]
        phase += EvalTables.phaseInc[Int(piece & 7)]
        counts[Int(piece)] += 1
    }

    @inline(__always)
    mutating func remove(_ sq: Int) {
        let piece = board[sq]
        board[sq] = 0
        let i = Int(piece) << 7 | sq
        hashKey ^= Zobrist.pieces[i]
        mgScore &-= EvalTables.mg[i]
        egScore &-= EvalTables.eg[i]
        phase -= EvalTables.phaseInc[Int(piece & 7)]
        counts[Int(piece)] -= 1
    }

    /// Records `sq` as the en passant target, but only when an enemy pawn could capture onto it.
    @inline(__always)
    private mutating func setEnPassant(_ sq: Int) {
        // The pawn that just moved stands one rank beyond `sq` (from the mover's view); stm is the capturer.
        let pawnSq = stm == 0 ? sq - 16 : sq + 16
        let capturer = UInt8(stm << 3) | 1
        let left = pawnSq - 1, right = pawnSq + 1
        if (left & 0x88 == 0 && board[left] == capturer) || (right & 0x88 == 0 && board[right] == capturer) {
            epSquare = sq
            hashKey ^= Zobrist.epFile[sq & 7]
        }
    }

    /// Castling-rights mask per 0x88 square: moving from or to a square clears the matching rights.
    static let castleMask: [Int] = {
        var m = Array(repeating: 15, count: 128)
        m[0x00] = 15 & ~2; m[0x04] = 15 & ~3; m[0x07] = 15 & ~1
        m[0x70] = 15 & ~8; m[0x74] = 15 & ~12; m[0x77] = 15 & ~4
        return m
    }()

    // MARK: Make / unmake

    mutating func make(_ m: Int) {
        undoStack.append(Undo(castling: castling, epSquare: epSquare, halfmoveClock: halfmoveClock, hashKey: hashKey,
                              mgScore: mgScore, egScore: egScore, phase: phase))
        hashHistory.append(hashKey)
        let from = PM.from(m), to = PM.to(m), piece = UInt8(PM.piece(m)), flag = PM.flag(m)
        let captured = PM.captured(m)

        if epSquare >= 0 { hashKey ^= Zobrist.epFile[epSquare & 7]; epSquare = -1 }

        if flag == PM.enPassant {
            remove(stm == 0 ? to - 16 : to + 16)
        } else if captured != 0 {
            remove(to)
        }
        remove(from)
        let promo = PM.promo(m)
        put(promo != 0 ? UInt8(promo) | UInt8(stm << 3) : piece, to)

        if flag == PM.castle {
            switch to {
            case 0x06: let r = board[0x07]; remove(0x07); put(r, 0x05)
            case 0x02: let r = board[0x00]; remove(0x00); put(r, 0x03)
            case 0x76: let r = board[0x77]; remove(0x77); put(r, 0x75)
            default: let r = board[0x70]; remove(0x70); put(r, 0x73)
            }
        }
        if piece & 7 == 6 { kingSq[stm] = to }

        let newCastling = castling & Position.castleMask[from] & Position.castleMask[to]
        if newCastling != castling {
            hashKey ^= Zobrist.castling[castling] ^ Zobrist.castling[newCastling]
            castling = newCastling
        }

        halfmoveClock = (piece & 7 == 1 || captured != 0) ? 0 : halfmoveClock + 1
        if stm == 1 { fullmoveNumber += 1 }
        stm ^= 1
        hashKey ^= Zobrist.side
        if flag == PM.doublePush { setEnPassant(stm == 1 ? from + 16 : from - 16) }
    }

    mutating func unmake(_ m: Int) {
        stm ^= 1
        if stm == 1 { fullmoveNumber -= 1 }
        let u = undoStack.removeLast()
        hashHistory.removeLast()
        let from = PM.from(m), to = PM.to(m), piece = UInt8(PM.piece(m)), flag = PM.flag(m)
        let captured = UInt8(PM.captured(m))
        let promo = PM.promo(m)

        board[from] = piece
        if promo != 0 {
            counts[promo | (stm << 3)] -= 1
            counts[Int(piece)] += 1
        }
        if flag == PM.enPassant {
            board[to] = 0
            board[stm == 0 ? to - 16 : to + 16] = captured
            counts[Int(captured)] += 1
        } else {
            board[to] = captured
            if captured != 0 { counts[Int(captured)] += 1 }
        }
        if flag == PM.castle {
            switch to {
            case 0x06: board[0x07] = board[0x05]; board[0x05] = 0
            case 0x02: board[0x00] = board[0x03]; board[0x03] = 0
            case 0x76: board[0x77] = board[0x75]; board[0x75] = 0
            default: board[0x70] = board[0x73]; board[0x73] = 0
            }
        }
        if piece & 7 == 6 { kingSq[stm] = from }

        castling = u.castling
        epSquare = u.epSquare
        halfmoveClock = u.halfmoveClock
        hashKey = u.hashKey
        mgScore = u.mgScore
        egScore = u.egScore
        phase = u.phase
    }

    /// Passes the move (search only: null-move pruning).
    mutating func makeNull() {
        undoStack.append(Undo(castling: castling, epSquare: epSquare, halfmoveClock: halfmoveClock, hashKey: hashKey,
                              mgScore: mgScore, egScore: egScore, phase: phase))
        hashHistory.append(hashKey)
        if epSquare >= 0 { hashKey ^= Zobrist.epFile[epSquare & 7]; epSquare = -1 }
        stm ^= 1
        hashKey ^= Zobrist.side
        // Repetition checks never look back across a null move.
        halfmoveClock = 0
    }

    mutating func unmakeNull() {
        stm ^= 1
        let u = undoStack.removeLast()
        hashHistory.removeLast()
        epSquare = u.epSquare
        halfmoveClock = u.halfmoveClock
        hashKey = u.hashKey
    }

    // MARK: Attacks

    static let knightOffsets = [33, 31, 18, 14, -33, -31, -18, -14]
    static let kingOffsets = [1, -1, 16, -16, 15, 17, -15, -17]
    static let rookDirs = [1, -1, 16, -16]
    static let bishopDirs = [15, 17, -15, -17]

    /// True when `sq` (0x88) is attacked by any piece of `color` (0 White, 1 Black).
    func isAttacked(_ sq: Int, by color: Int) -> Bool {
        let c = UInt8(color << 3)
        // Pawns: a White pawn on x attacks x+15 and x+17.
        let pawn = c | 1
        if color == 0 {
            let a = sq - 15, b = sq - 17
            if a >= 0 && a & 0x88 == 0 && board[a] == pawn { return true }
            if b >= 0 && b & 0x88 == 0 && board[b] == pawn { return true }
        } else {
            let a = sq + 15, b = sq + 17
            if a < 128 && a & 0x88 == 0 && board[a] == pawn { return true }
            if b < 128 && b & 0x88 == 0 && board[b] == pawn { return true }
        }
        let knight = c | 2
        for o in Position.knightOffsets {
            let t = sq + o
            if t & 0x88 == 0 && t >= 0 && board[t] == knight { return true }
        }
        let king = c | 6
        for o in Position.kingOffsets {
            let t = sq + o
            if t & 0x88 == 0 && t >= 0 && board[t] == king { return true }
        }
        let rook = c | 4, bishop = c | 3, queen = c | 5
        for d in Position.rookDirs {
            var t = sq + d
            while t & 0x88 == 0 && t >= 0 {
                let p = board[t]
                if p != 0 {
                    if p == rook || p == queen { return true }
                    break
                }
                t += d
            }
        }
        for d in Position.bishopDirs {
            var t = sq + d
            while t & 0x88 == 0 && t >= 0 {
                let p = board[t]
                if p != 0 {
                    if p == bishop || p == queen { return true }
                    break
                }
                t += d
            }
        }
        return false
    }

    // MARK: Move generation

    /// Appends pseudo-legal moves (may leave the king in check). `capturesOnly` keeps captures and promotions.
    func generatePseudo(into list: inout [Int], capturesOnly: Bool) {
        let us = stm
        let them = us ^ 1
        let usBits = UInt8(us << 3)
        for sq in 0..<128 {
            if sq & 0x88 != 0 { continue }
            let p = board[sq]
            if p == 0 || (p & 8) != usBits { continue }
            let pi = Int(p)
            switch p & 7 {
            case 1:
                let dir = us == 0 ? 16 : -16
                let startRank = us == 0 ? 1 : 6
                let lastRank = us == 0 ? 7 : 0
                let one = sq + dir
                if one & 0x88 == 0 && board[one] == 0 {
                    if one >> 4 == lastRank {
                        for k in [5, 4, 3, 2] { list.append(PM.make(sq, one, pi, 0, k, 0)) }
                    } else if !capturesOnly {
                        list.append(PM.make(sq, one, pi, 0, 0, 0))
                        let two = one + dir
                        if sq >> 4 == startRank && board[two] == 0 {
                            list.append(PM.make(sq, two, pi, 0, 0, PM.doublePush))
                        }
                    }
                }
                for side in [dir - 1, dir + 1] {
                    let t = sq + side
                    if t & 0x88 != 0 || t < 0 { continue }
                    let q = board[t]
                    if q != 0 && (q & 8) != usBits {
                        if t >> 4 == lastRank {
                            for k in [5, 4, 3, 2] { list.append(PM.make(sq, t, pi, Int(q), k, 0)) }
                        } else {
                            list.append(PM.make(sq, t, pi, Int(q), 0, 0))
                        }
                    } else if t == epSquare {
                        list.append(PM.make(sq, t, pi, (them << 3) | 1, 0, PM.enPassant))
                    }
                }
            case 2:
                for o in Position.knightOffsets { addStep(sq, sq + o, pi, usBits, capturesOnly, &list) }
            case 3:
                addSlides(sq, Position.bishopDirs, pi, usBits, capturesOnly, &list)
            case 4:
                addSlides(sq, Position.rookDirs, pi, usBits, capturesOnly, &list)
            case 5:
                addSlides(sq, Position.rookDirs, pi, usBits, capturesOnly, &list)
                addSlides(sq, Position.bishopDirs, pi, usBits, capturesOnly, &list)
            default:
                for o in Position.kingOffsets { addStep(sq, sq + o, pi, usBits, capturesOnly, &list) }
                if !capturesOnly { addCastles(sq, pi, &list) }
            }
        }
    }

    @inline(__always)
    private func addStep(_ from: Int, _ to: Int, _ piece: Int, _ usBits: UInt8, _ capturesOnly: Bool, _ list: inout [Int]) {
        if to & 0x88 != 0 || to < 0 { return }
        let q = board[to]
        if q == 0 {
            if !capturesOnly { list.append(PM.make(from, to, piece, 0, 0, 0)) }
        } else if (q & 8) != usBits {
            list.append(PM.make(from, to, piece, Int(q), 0, 0))
        }
    }

    @inline(__always)
    private func addSlides(_ from: Int, _ dirs: [Int], _ piece: Int, _ usBits: UInt8, _ capturesOnly: Bool,
                           _ list: inout [Int]) {
        for d in dirs {
            var t = from + d
            while t & 0x88 == 0 && t >= 0 {
                let q = board[t]
                if q == 0 {
                    if !capturesOnly { list.append(PM.make(from, t, piece, 0, 0, 0)) }
                } else {
                    if (q & 8) != usBits { list.append(PM.make(from, t, piece, Int(q), 0, 0)) }
                    break
                }
                t += d
            }
        }
    }

    private func addCastles(_ king: Int, _ piece: Int, _ list: inout [Int]) {
        let them = stm ^ 1
        if stm == 0 {
            guard king == 0x04, castling & 3 != 0, !isAttacked(0x04, by: them) else { return }
            if castling & 1 != 0, board[0x05] == 0, board[0x06] == 0,
               !isAttacked(0x05, by: them), !isAttacked(0x06, by: them) {
                list.append(PM.make(0x04, 0x06, piece, 0, 0, PM.castle))
            }
            if castling & 2 != 0, board[0x03] == 0, board[0x02] == 0, board[0x01] == 0,
               !isAttacked(0x03, by: them), !isAttacked(0x02, by: them) {
                list.append(PM.make(0x04, 0x02, piece, 0, 0, PM.castle))
            }
        } else {
            guard king == 0x74, castling & 12 != 0, !isAttacked(0x74, by: them) else { return }
            if castling & 4 != 0, board[0x75] == 0, board[0x76] == 0,
               !isAttacked(0x75, by: them), !isAttacked(0x76, by: them) {
                list.append(PM.make(0x74, 0x76, piece, 0, 0, PM.castle))
            }
            if castling & 8 != 0, board[0x73] == 0, board[0x72] == 0, board[0x71] == 0,
               !isAttacked(0x73, by: them), !isAttacked(0x72, by: them) {
                list.append(PM.make(0x74, 0x72, piece, 0, 0, PM.castle))
            }
        }
    }

    /// Appends only legal moves.
    mutating func generateLegal(into list: inout [Int]) {
        var pseudo: [Int] = []
        pseudo.reserveCapacity(64)
        generatePseudo(into: &pseudo, capturesOnly: false)
        for m in pseudo {
            make(m)
            if !isAttacked(kingSq[stm ^ 1], by: stm) { list.append(m) }
            unmake(m)
        }
    }
}

/// A FEN string could not be parsed.
public struct FENError: Error, Hashable, Sendable, CustomStringConvertible {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

// MARK: - Codable

extension Position: Codable {
    private enum CodingKeys: String, CodingKey { case fen, history }

    /// Encoded as FEN plus the keys of earlier positions since the last pawn move or capture (enough for
    /// repetition detection). Keys are hex strings so no JSON layer can round them.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(fen, forKey: .fen)
        let keep = hashHistory.suffix(halfmoveClock)
        try c.encode(keep.map { String($0, radix: 16) }, forKey: .history)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fen = try c.decode(String.self, forKey: .fen)
        do { try self.init(fen: fen) } catch {
            throw DecodingError.dataCorruptedError(forKey: .fen, in: c, debugDescription: "\(error)")
        }
        let hex = try c.decodeIfPresent([String].self, forKey: .history) ?? []
        hashHistory = try hex.map {
            guard let v = UInt64($0, radix: 16) else {
                throw DecodingError.dataCorruptedError(forKey: .history, in: c, debugDescription: "bad key")
            }
            return v
        }
    }
}

extension Position: Equatable {
    /// Same FEN and same repetition history.
    public static func == (a: Position, b: Position) -> Bool {
        a.hashKey == b.hashKey && a.fen == b.fen && a.hashHistory.suffix(a.halfmoveClock) == b.hashHistory.suffix(b.halfmoveClock)
    }
}

// MARK: - Packed moves

/// Internal move encoding (an `Int`): from (7 bits) | to (7) | moving piece (4) | captured piece (4) |
/// promotion kind (3) | flag (2).
enum PM {
    static let doublePush = 1
    static let enPassant = 2
    static let castle = 3

    @inline(__always)
    static func make(_ from: Int, _ to: Int, _ piece: Int, _ captured: Int, _ promo: Int, _ flag: Int) -> Int {
        from | (to << 7) | (piece << 14) | (captured << 18) | (promo << 22) | (flag << 25)
    }
    @inline(__always) static func from(_ m: Int) -> Int { m & 0x7F }
    @inline(__always) static func to(_ m: Int) -> Int { (m >> 7) & 0x7F }
    @inline(__always) static func piece(_ m: Int) -> Int { (m >> 14) & 0xF }
    @inline(__always) static func captured(_ m: Int) -> Int { (m >> 18) & 0xF }
    @inline(__always) static func promo(_ m: Int) -> Int { (m >> 22) & 0x7 }
    @inline(__always) static func flag(_ m: Int) -> Int { (m >> 25) & 0x3 }
    @inline(__always) static func isQuiet(_ m: Int) -> Bool { m & (0xF << 18 | 0x7 << 22) == 0 }

    static func move(_ m: Int) -> Move {
        Move(from: Square(x88: from(m)), to: Square(x88: to(m)), promotion: PieceKind(rawValue: promo(m)))
    }
}

// MARK: - Zobrist keys

enum Zobrist {
    /// Indexed by `Piece.raw << 7 | x88 square`.
    static let pieces: [UInt64] = (0..<(16 * 128)).map { key(1000 + $0) }
    static let side: UInt64 = key(1)
    /// Indexed by the castling-rights bits; built so that rights combine by XOR.
    static let castling: [UInt64] = (0..<16).map { bits in
        (0..<4).reduce(UInt64(0)) { acc, b in bits & (1 << b) != 0 ? acc ^ key(10 + b) : acc }
    }
    static let epFile: [UInt64] = (0..<8).map { key(20 + $0) }

    /// SplitMix64 of a fixed seed: keys must be identical on every phone (hashes are stored in game state).
    private static func key(_ n: Int) -> UInt64 {
        var z = 0x5EED_C4E5_5000_0001 &+ UInt64(n) &* 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
