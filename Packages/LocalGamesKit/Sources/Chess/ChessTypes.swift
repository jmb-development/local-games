import Foundation

/// The two sides. White moves first.
public enum PieceColor: Int, Codable, Sendable, Hashable, CaseIterable {
    case white = 0, black = 1

    /// The other side.
    public var opponent: PieceColor { self == .white ? .black : .white }
    /// "White" or "Black".
    public var name: String { self == .white ? "White" : "Black" }
}

/// The six kinds of chess piece.
public enum PieceKind: Int, Codable, Sendable, Hashable, CaseIterable {
    case pawn = 1, knight, bishop, rook, queen, king

    /// The pieces a pawn may promote to, strongest first.
    public static let promotionChoices: [PieceKind] = [.queen, .rook, .bishop, .knight]

    /// Lowercase name, e.g. "knight".
    public var name: String {
        switch self {
        case .pawn: return "pawn"
        case .knight: return "knight"
        case .bishop: return "bishop"
        case .rook: return "rook"
        case .queen: return "queen"
        case .king: return "king"
        }
    }

    /// The SAN / FEN letter in upper case ("N" for a knight); pawns use "P".
    public var letter: Character {
        switch self {
        case .pawn: return "P"
        case .knight: return "N"
        case .bishop: return "B"
        case .rook: return "R"
        case .queen: return "Q"
        case .king: return "K"
        }
    }

    /// Conventional material value in pawns (king 0), used for the captured-material balance.
    public var points: Int {
        switch self {
        case .pawn: return 1
        case .knight, .bishop: return 3
        case .rook: return 5
        case .queen: return 9
        case .king: return 0
        }
    }

    init?(letter: Character) {
        switch letter.uppercased() {
        case "P": self = .pawn
        case "N": self = .knight
        case "B": self = .bishop
        case "R": self = .rook
        case "Q": self = .queen
        case "K": self = .king
        default: return nil
        }
    }
}

/// A coloured piece.
public struct Piece: Hashable, Codable, Sendable {
    public var color: PieceColor
    public var kind: PieceKind

    public init(_ color: PieceColor, _ kind: PieceKind) {
        self.color = color
        self.kind = kind
    }

    /// Packed form used by `Position`: kind in the low three bits, colour in bit 3.
    var raw: UInt8 { UInt8(kind.rawValue) | UInt8(color.rawValue << 3) }

    init?(raw: UInt8) {
        guard raw != 0, let kind = PieceKind(rawValue: Int(raw & 7)) else { return nil }
        self.init(raw & 8 == 0 ? .white : .black, kind)
    }

    /// FEN letter: upper case for White, lower case for Black.
    public var fenCharacter: Character {
        color == .white ? kind.letter : Character(kind.letter.lowercased())
    }

    /// "white knight".
    public var name: String { "\(color.name.lowercased()) \(kind.name)" }
}

/// A board square, 0 = a1, 7 = h1, 56 = a8, 63 = h8. Encoded on the wire as its index.
public struct Square: Hashable, Sendable, Comparable, CustomStringConvertible, Codable {
    public let index: Int

    /// `index` must be in 0..<64.
    public init(_ index: Int) {
        precondition((0..<64).contains(index), "square out of range")
        self.index = index
    }

    /// `file` and `rank` are 0...7 (file 0 = a, rank 0 = the first rank).
    public init(file: Int, rank: Int) { self.init(rank * 8 + file) }

    /// Parses "e4". Returns nil for anything else.
    public init?(_ name: String) {
        let chars = Array(name)
        guard chars.count == 2, let f = chars[0].asciiValue, let r = chars[1].asciiValue,
              (97...104).contains(f), (49...56).contains(r) else { return nil }
        self.init(file: Int(f - 97), rank: Int(r - 49))
    }

    public var file: Int { index & 7 }
    public var rank: Int { index >> 3 }
    /// "e4".
    public var name: String { "\(Square.fileNames[file])\(rank + 1)" }
    public var description: String { name }
    /// True for dark squares (a1 is dark).
    public var isDark: Bool { (file + rank) % 2 == 0 }

    /// All 64 squares, a1 first.
    public static let all: [Square] = (0..<64).map { Square($0) }
    static let fileNames: [Character] = Array("abcdefgh")

    /// The 0x88 index used internally by `Position`.
    var x88: Int { (rank << 4) | file }
    init(x88: Int) { self.init(file: x88 & 7, rank: x88 >> 4) }

    public static func < (a: Square, b: Square) -> Bool { a.index < b.index }

    public init(from decoder: Decoder) throws {
        let i = try decoder.singleValueContainer().decode(Int.self)
        guard (0..<64).contains(i) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad square \(i)"))
        }
        self.init(i)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(index)
    }
}

/// A move as players and the wire see it: from, to and (for a pawn reaching the last rank) the promotion piece.
/// Encoded as UCI text, e.g. "e2e4" or "e7e8q". Castling is the king's two-square move ("e1g1").
public struct Move: Hashable, Sendable, Codable, CustomStringConvertible {
    public var from: Square
    public var to: Square
    public var promotion: PieceKind?

    public init(from: Square, to: Square, promotion: PieceKind? = nil) {
        self.from = from
        self.to = to
        self.promotion = promotion
    }

    /// Parses UCI text such as "g1f3" or "a7a8n".
    public init?(uci: String) {
        let chars = Array(uci)
        guard chars.count == 4 || chars.count == 5,
              let from = Square(String(chars[0...1])), let to = Square(String(chars[2...3])) else { return nil }
        var promo: PieceKind?
        if chars.count == 5 {
            guard let p = PieceKind(letter: chars[4]), PieceKind.promotionChoices.contains(p) else { return nil }
            promo = p
        }
        self.init(from: from, to: to, promotion: promo)
    }

    /// UCI text, e.g. "e7e8q".
    public var uci: String {
        from.name + to.name + (promotion.map { String($0.letter).lowercased() } ?? "")
    }

    public var description: String { uci }

    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let m = Move(uci: s) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad move \(s)"))
        }
        self = m
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(uci)
    }
}
