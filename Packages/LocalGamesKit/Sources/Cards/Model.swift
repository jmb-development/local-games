import Foundation

// MARK: - Suit

/// One of the four French suits.
///
/// Declaration order (clubs < diamonds < hearts < spades, i.e. bridge order) is the tie-break order used by
/// `Card`'s `Comparable` conformance. Encodes as its case name (`"hearts"`).
public enum Suit: String, CaseIterable, Codable, Comparable, Hashable, Sendable, CustomStringConvertible {
    case clubs, diamonds, hearts, spades

    /// Unicode suit symbol: "♣", "♦", "♥" or "♠".
    public var symbol: String {
        switch self {
        case .clubs: return "\u{2663}"
        case .diamonds: return "\u{2666}"
        case .hearts: return "\u{2665}"
        case .spades: return "\u{2660}"
        }
    }

    /// `symbol` followed by U+FE0E (text presentation selector) so it renders as a plain glyph that takes the
    /// foreground colour instead of as an emoji. Use this in `Text`.
    public var textSymbol: String { symbol + "\u{FE0E}" }

    /// Single upper-case letter used in card codes: "C", "D", "H" or "S".
    public var letter: String {
        switch self {
        case .clubs: return "C"
        case .diamonds: return "D"
        case .hearts: return "H"
        case .spades: return "S"
        }
    }

    /// Plural display name: "Clubs", "Diamonds", "Hearts", "Spades".
    public var name: String {
        switch self {
        case .clubs: return "Clubs"
        case .diamonds: return "Diamonds"
        case .hearts: return "Hearts"
        case .spades: return "Spades"
        }
    }

    /// Singular display name: "Club", "Diamond", "Heart", "Spade".
    public var singularName: String { String(name.dropLast()) }

    /// True for diamonds and hearts.
    public var isRed: Bool { self == .diamonds || self == .hearts }

    /// True for clubs and spades.
    public var isBlack: Bool { !isRed }

    /// 0...3 in declaration order (clubs = 0, spades = 3).
    public var index: Int {
        switch self {
        case .clubs: return 0
        case .diamonds: return 1
        case .hearts: return 2
        case .spades: return 3
        }
    }

    /// Suits ordered so colours alternate (♠ ♥ ♣ ♦). The default order of `sortedBySuit()`.
    public static let displayOrder: [Suit] = [.spades, .hearts, .clubs, .diamonds]

    /// Parses a suit leniently (case-insensitive): a letter ("S"), a symbol in any presentation ("♠", "♤", "♠️"),
    /// or a name ("spades", "Spade"). Returns nil for anything else.
    public init?(_ string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if let suit = Suit.fromCode(trimmed) {
            self = suit
            return
        }
        let lower = trimmed.lowercased()
        guard let suit = Suit.allCases.first(where: {
            $0.rawValue == lower || $0.singularName.lowercased() == lower
        }) else { return nil }
        self = suit
    }

    /// Strict single-token parse used by card codes: a letter (any case) or a suit symbol
    /// (optionally followed by a variation selector).
    static func fromCode(_ token: String) -> Suit? {
        let scalars = token.unicodeScalars.filter { $0 != "\u{FE0E}" && $0 != "\u{FE0F}" }
        guard scalars.count == 1, let scalar = scalars.first else { return nil }
        switch scalar {
        case "C", "c", "\u{2663}", "\u{2667}": return .clubs
        case "D", "d", "\u{2666}", "\u{2662}": return .diamonds
        case "H", "h", "\u{2665}", "\u{2661}": return .hearts
        case "S", "s", "\u{2660}", "\u{2664}": return .spades
        default: return nil
        }
    }

    /// Orders suits by `index` (clubs < diamonds < hearts < spades).
    public static func < (lhs: Suit, rhs: Suit) -> Bool { lhs.index < rhs.index }

    /// The suit symbol, e.g. "♠".
    public var description: String { symbol }
}

// MARK: - Rank

/// Card rank. Aces are high (`rawValue` 14); use `sortedByRank(aceLow:)` where aces should sort low.
/// Encodes as its integer `rawValue` (2...14).
public enum Rank: Int, CaseIterable, Codable, Comparable, Hashable, Sendable, CustomStringConvertible {
    case two = 2, three, four, five, six, seven, eight, nine, ten, jack, queen, king, ace

    /// Short label used on card faces and in codes: "2"..."10", "J", "Q", "K", "A".
    public var short: String {
        switch self {
        case .jack: return "J"
        case .queen: return "Q"
        case .king: return "K"
        case .ace: return "A"
        default: return String(rawValue)
        }
    }

    /// Display name: "Two"..."Ten", "Jack", "Queen", "King", "Ace".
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

    /// Plural display name: "Twos", "Sixes", "Kings", "Aces"…
    public var pluralName: String { self == .six ? "Sixes" : name + "s" }

    /// True for jack, queen and king.
    public var isFace: Bool { self == .jack || self == .queen || self == .king }

    /// The next rank in the cycle 2, 3, …, K, A, 2 (wraps from ace to two).
    public var next: Rank { self == .ace ? .two : Rank(rawValue: rawValue + 1)! }

    /// The previous rank in the cycle (wraps from two to ace).
    public var previous: Rank { self == .two ? .ace : Rank(rawValue: rawValue - 1)! }

    /// Parses a rank leniently (case-insensitive): a short label ("10", "T", "q") or a name ("Queen").
    public init?(_ string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if let rank = Rank.fromCode(trimmed) {
            self = rank
            return
        }
        let lower = trimmed.lowercased()
        guard let rank = Rank.allCases.first(where: { $0.name.lowercased() == lower }) else { return nil }
        self = rank
    }

    /// Strict short-code parse used by card codes: "2"..."10", "T", "J", "Q", "K", "A" (any case).
    static func fromCode(_ token: String) -> Rank? {
        switch token.uppercased() {
        case "T", "10": return .ten
        case "J": return .jack
        case "Q": return .queen
        case "K": return .king
        case "A": return .ace
        default:
            guard token.count == 1, let value = Int(token), (2...9).contains(value) else { return nil }
            return Rank(rawValue: value)
        }
    }

    /// Orders ranks by `rawValue` (two lowest, ace highest).
    public static func < (lhs: Rank, rhs: Rank) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The short label, e.g. "Q".
    public var description: String { short }
}

// MARK: - Card

/// A standard playing card. Value type; two cards with the same rank and suit are equal.
///
/// - `id` / `code`: compact code such as "AS", "10H", "7C".
/// - `description`: "A♠", "10♥".
/// - Ordering: by rank, then by suit (clubs < diamonds < hearts < spades).
/// - Codable: encodes as its `code` string (e.g. `"AS"`), so `[Card]` encodes as `["AS","10H"]`.
public struct Card: Hashable, Comparable, Identifiable, Codable, Sendable, CustomStringConvertible {
    /// The card's rank.
    public let rank: Rank
    /// The card's suit.
    public let suit: Suit

    /// Creates a card.
    public init(rank: Rank, suit: Suit) {
        self.rank = rank
        self.suit = suit
    }

    /// Parses a card code: a rank ("2"..."10", "T", "J", "Q", "K", "A", any case) followed by a suit letter
    /// ("C", "D", "H", "S", any case) or symbol ("♣♦♥♠"). Accepts "AS", "10H", "Th", "qd", "A♠", "10♥".
    /// Surrounding whitespace is ignored. Returns nil for anything else.
    public init?(_ string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, let last = trimmed.last,
              let suit = Suit.fromCode(String(last)),
              let rank = Rank.fromCode(String(trimmed.dropLast())) else { return nil }
        self.init(rank: rank, suit: suit)
    }

    /// Creates the card at `index` in `Card.all` (0..<52); nil if out of range.
    public init?(index: Int) {
        guard (0..<52).contains(index) else { return nil }
        self.init(rank: Rank(rawValue: index % 13 + 2)!, suit: Suit.allCases[index / 13])
    }

    /// Position in `Card.all` (0..<52): `suit.index * 13 + rank.rawValue - 2`. Stable; handy for mapping cards
    /// to integers (e.g. mental-poker plaintexts).
    public var index: Int { suit.index * 13 + rank.rawValue - 2 }

    /// Compact code: rank short label + suit letter, e.g. "AS", "10H".
    public var code: String { rank.short + suit.letter }

    /// Stable identity, equal to `code` ("AS", "10H").
    public var id: String { code }

    /// Rank + suit symbol, e.g. "A♠", "10♥".
    public var description: String { rank.short + suit.symbol }

    /// Spoken/display name, e.g. "Ace of Spades".
    public var name: String { "\(rank.name) of \(suit.name)" }

    /// True for diamonds and hearts.
    public var isRed: Bool { suit.isRed }

    /// All 52 cards in `index` order: clubs 2…A, diamonds 2…A, hearts 2…A, spades 2…A.
    public static let all: [Card] = Suit.allCases.flatMap { suit in
        Rank.allCases.map { Card(rank: $0, suit: suit) }
    }

    /// Parses a list of card codes separated by whitespace and/or commas, e.g. "AS KD 10h, 2c".
    /// Returns nil if any token is not a valid card. An empty string gives `[]`.
    public static func parseList(_ string: String) -> [Card]? {
        var result: [Card] = []
        let tokens = string.split(whereSeparator: { $0 == "," || $0.isWhitespace })
        for token in tokens {
            guard let card = Card(String(token)) else { return nil }
            result.append(card)
        }
        return result
    }

    /// Orders by rank, then suit.
    public static func < (lhs: Card, rhs: Card) -> Bool {
        lhs.rank != rhs.rank ? lhs.rank < rhs.rank : lhs.suit < rhs.suit
    }

    /// Decodes from a code string such as `"AS"`.
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let string = try container.decode(String.self)
        guard let card = Card(string) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid card code \"\(string)\"")
        }
        self = card
    }

    /// Encodes as its `code` string, e.g. `"AS"`.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(code)
    }
}
