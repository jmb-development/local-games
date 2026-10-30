import Foundation

// MARK: - Suit

/// One of the four French suits. Ordered clubs < diamonds < hearts < spades (bridge order), which is the
/// tie-break used by `Card`'s `Comparable` conformance. Encodes as its lowercase name, e.g. `"hearts"`.
public enum Suit: String, CaseIterable, Codable, Sendable, Hashable, Comparable, CustomStringConvertible {
    /// The four suits, in bridge order.
    case clubs, diamonds, hearts, spades

    /// The suit glyph: "♣", "♦", "♥" or "♠".
    public var symbol: String {
        switch self {
        case .clubs: return "♣"
        case .diamonds: return "♦"
        case .hearts: return "♥"
        case .spades: return "♠"
        }
    }

    /// The single upper-case letter used in card codes: "C", "D", "H" or "S".
    public var letter: String {
        switch self {
        case .clubs: return "C"
        case .diamonds: return "D"
        case .hearts: return "H"
        case .spades: return "S"
        }
    }

    /// Plural display name, e.g. "Hearts".
    public var name: String {
        switch self {
        case .clubs: return "Clubs"
        case .diamonds: return "Diamonds"
        case .hearts: return "Hearts"
        case .spades: return "Spades"
        }
    }

    /// SF Symbol name for this suit (e.g. `"suit.heart.fill"`), handy for suit pickers in game UIs.
    public var systemImageName: String {
        switch self {
        case .clubs: return "suit.club.fill"
        case .diamonds: return "suit.diamond.fill"
        case .hearts: return "suit.heart.fill"
        case .spades: return "suit.spade.fill"
        }
    }

    /// True for hearts and diamonds.
    public var isRed: Bool { self == .hearts || self == .diamonds }

    /// True for clubs and spades.
    public var isBlack: Bool { !isRed }

    /// Suit order used for display sorting: alternates black/red (♠ ♥ ♣ ♦) so neighbouring groups contrast.
    public static let displayOrder: [Suit] = [.spades, .hearts, .clubs, .diamonds]

    /// Parses a suit letter (`C D H S`, any case) or glyph (`♣♦♥♠`, outlined variants too).
    public init?(code: String) {
        // Drop emoji/text variation selectors so "♠\u{FE0F}" parses like "♠".
        let scalars = code.unicodeScalars.filter { $0 != "\u{FE0E}" && $0 != "\u{FE0F}" }
        switch String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces).uppercased() {
        case "C", "♣", "♧": self = .clubs
        case "D", "♦", "♢": self = .diamonds
        case "H", "♥", "♡": self = .hearts
        case "S", "♠", "♤": self = .spades
        default: return nil
        }
    }

    /// Position in bridge order (clubs = 0 … spades = 3).
    public var order: Int {
        switch self {
        case .clubs: return 0
        case .diamonds: return 1
        case .hearts: return 2
        case .spades: return 3
        }
    }

    /// Compares suits in bridge order.
    public static func < (lhs: Suit, rhs: Suit) -> Bool { lhs.order < rhs.order }

    /// The suit glyph, e.g. "♠".
    public var description: String { symbol }
}

// MARK: - Rank

/// Card rank with aces high: `two` = 2 … `ten` = 10, `jack` = 11, `queen` = 12, `king` = 13, `ace` = 14.
/// Encodes as its integer raw value.
public enum Rank: Int, CaseIterable, Codable, Sendable, Hashable, Comparable, CustomStringConvertible {
    /// The thirteen ranks; raw value is the pip value with J = 11, Q = 12, K = 13, A = 14.
    case two = 2, three, four, five, six, seven, eight, nine, ten, jack, queen, king, ace

    /// Index label: "2" … "10", "J", "Q", "K", "A".
    public var short: String {
        switch self {
        case .jack: return "J"
        case .queen: return "Q"
        case .king: return "K"
        case .ace: return "A"
        default: return String(rawValue)
        }
    }

    /// Display name, e.g. "Two", "Jack", "Ace".
    public var name: String {
        switch self {
        case .two: return "Two"
        case .three: return "Three"
        case .four: return "Four"
        case .five: return "Five"
        case .six: return "Six"
        case .seven: return "Seven"
        case .eight: return "Eight"
        case .nine: return "Nine"
        case .ten: return "Ten"
        case .jack: return "Jack"
        case .queen: return "Queen"
        case .king: return "King"
        case .ace: return "Ace"
        }
    }

    /// Plural display name, e.g. "Sixes", "Kings".
    public var pluralName: String { self == .six ? "Sixes" : name + "s" }

    /// True for jack, queen and king.
    public var isFace: Bool { self == .jack || self == .queen || self == .king }

    /// The next rank up, wrapping ace → two (useful for "announce the next rank" games like Cheat).
    public var next: Rank { Rank(rawValue: rawValue + 1) ?? .two }

    /// The next rank down, wrapping two → ace.
    public var previous: Rank { Rank(rawValue: rawValue - 1) ?? .ace }

    /// Parses "2"…"10", "T" (ten), "J", "Q", "K", "A" in any case.
    public init?(short: String) {
        let s = short.trimmingCharacters(in: .whitespaces).uppercased()
        switch s {
        case "T": self = .ten
        case "J": self = .jack
        case "Q": self = .queen
        case "K": self = .king
        case "A": self = .ace
        default:
            guard let value = Int(s), (2...10).contains(value), String(value) == s else { return nil }
            self.init(rawValue: value)
        }
    }

    /// Compares by raw value (aces high).
    public static func < (lhs: Rank, rhs: Rank) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The short label, e.g. "Q".
    public var description: String { short }
}

// MARK: - Card

/// A standard playing card. Ordered by rank, then suit. Identified and encoded by its compact code
/// ("AS", "10H", "2C"), so `[Card]` encodes as `["AS","10H"]` on the wire.
public struct Card: Hashable, Codable, Comparable, Identifiable, Sendable, LosslessStringConvertible {
    /// The card's rank.
    public let rank: Rank
    /// The card's suit.
    public let suit: Suit

    /// Creates a card from a rank and a suit.
    public init(rank: Rank, suit: Suit) {
        self.rank = rank
        self.suit = suit
    }

    /// Shorthand for `init(rank:suit:)`, e.g. `Card(.ace, .spades)`.
    public init(_ rank: Rank, _ suit: Suit) {
        self.init(rank: rank, suit: suit)
    }

    /// Parses a card code: rank ("2"…"10", "T", "J", "Q", "K", "A") followed by a suit letter or glyph,
    /// case-insensitive and ignoring surrounding whitespace. Accepts "AS", "10H", "Th", "qc", "A♠".
    /// Whitespace inside the code ("A S") is rejected.
    public init?(_ string: String) {
        let s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count >= 2, s.count <= 3, !s.contains(where: \.isWhitespace), let last = s.last,
              let suit = Suit(code: String(last)),
              let rank = Rank(short: String(s.dropLast())) else { return nil }
        self.init(rank: rank, suit: suit)
    }

    /// Compact code, e.g. "AS", "10H". Round-trips through `init?(_:)`.
    public var code: String { rank.short + suit.letter }

    /// Stable identity: the compact code, e.g. "AS".
    public var id: String { code }

    /// Display form with the suit glyph, e.g. "A♠", "10♥".
    public var description: String { rank.short + suit.symbol }

    /// Spoken name for accessibility, e.g. "Ace of Spades".
    public var name: String { "\(rank.name) of \(suit.name)" }

    /// True for hearts and diamonds.
    public var isRed: Bool { suit.isRed }

    /// Position 0..<52 in `Card.all` (suit-major: 2♣ = 0 … A♣ = 12, 2♦ = 13 … A♠ = 51).
    /// Useful for mapping cards to numbers (e.g. mental-poker plaintexts).
    public var index: Int { suit.order * 13 + (rank.rawValue - 2) }

    /// The card at `index` in `Card.all`, or nil if out of range.
    public init?(index: Int) {
        guard (0..<52).contains(index), let rank = Rank(rawValue: index % 13 + 2) else { return nil }
        self.init(rank: rank, suit: Suit.allCases[index / 13])
    }

    /// All 52 cards in `index` order (clubs 2…A, diamonds, hearts, spades).
    public static let all: [Card] = Suit.allCases.flatMap { suit in Rank.allCases.map { Card(rank: $0, suit: suit) } }

    /// Parses a whitespace- or comma-separated list such as "AS KD 10h" (any Unicode whitespace, including
    /// "\r\n" line breaks and non-breaking spaces). Returns nil if any token is invalid.
    public static func list(_ string: String) -> [Card]? {
        let tokens = string.split { $0.isWhitespace || $0 == "," }
        var cards: [Card] = []
        for token in tokens {
            guard let card = Card(String(token)) else { return nil }
            cards.append(card)
        }
        return cards
    }

    /// Orders by rank, then by suit.
    public static func < (lhs: Card, rhs: Card) -> Bool {
        lhs.rank != rhs.rank ? lhs.rank < rhs.rank : lhs.suit < rhs.suit
    }

    /// Decodes from the compact code string ("AS").
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let code = try container.decode(String.self)
        guard let card = Card(code) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid card code \"\(code)\"")
        }
        self = card
    }

    /// Encodes as the compact code string ("AS").
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(code)
    }
}
