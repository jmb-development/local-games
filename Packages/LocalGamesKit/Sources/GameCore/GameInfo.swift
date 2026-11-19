import Foundation

public enum GameCategory: String, Codable, Sendable, CaseIterable, Hashable {
    case cards
    /// Turn-based strategy on a board (Chess, Tic-Tac-Toe).
    case board
    case party
    case socialDeduction
    case realtime
    case kids
    case solo

    public var title: String {
        switch self {
        case .cards: return "Cards"
        case .board: return "Board"
        case .party: return "Party"
        case .socialDeduction: return "Social Deduction"
        case .realtime: return "Real-time"
        case .kids: return "Kids"
        case .solo: return "Solo"
        }
    }

    /// SF Symbol name used by the catalog UI.
    public var symbol: String {
        switch self {
        case .cards: return "suit.spade.fill"
        case .board: return "rectangle.split.3x3.fill"
        case .party: return "party.popper.fill"
        case .socialDeduction: return "theatermasks.fill"
        case .realtime: return "bolt.fill"
        case .kids: return "face.smiling"
        case .solo: return "person.fill"
        }
    }
}

/// One line of a game's quick start: an SF Symbol and a short sentence a young child can follow.
public struct QuickStep: Hashable, Codable, Sendable {
    /// SF Symbol name shown beside the line, e.g. "hand.tap.fill".
    public var symbol: String
    /// One short, plain sentence, e.g. "Tap two cards to flip them over".
    public var text: String

    public init(symbol: String, text: String) {
        self.symbol = symbol
        self.text = text
    }
}

/// Static metadata describing a game. Shown in the catalog and used by the session layer.
public struct GameInfo: Hashable, Codable, Sendable, Identifiable {
    /// Stable identifier, lowercase-kebab, e.g. "crazy-eights". Sent over the wire to start a game.
    public var id: String
    public var title: String
    /// One short sentence shown under the title.
    public var tagline: String
    /// Rules summary shown in the "How to play" sheet. Plain text with blank lines between paragraphs.
    public var rules: String
    /// Three picture lines shown before `rules`: what you're trying to do, how you control it, how you win.
    /// Empty for games without one yet; the "How to play" sheet then shows only `rules`.
    public var quickStart: [QuickStep]
    /// SF Symbol name for the game's icon, e.g. "suit.club.fill". Shown on catalog cards and headers.
    public var symbol: String
    public var categories: [GameCategory]
    public var minPlayers: Int
    public var maxPlayers: Int
    public var minimumAge: Int
    public var estimatedMinutes: Int
    /// For real-time games: how many times per second the host delivers `.tick`. `nil` means event-driven
    /// (the host only ticks when the game returns `.scheduleTick`).
    public var tickRate: Double?
    /// When true the host may broadcast public/private views over the unreliable channel (lower latency,
    /// may drop). Only set this for real-time games whose views are full snapshots.
    public var sendsViewsUnreliably: Bool
    /// When true (and the game has a `tickRate`) joining phones send their actions over the unreliable channel,
    /// so one lost packet can't hold up every later input. Only for games whose **every** action is a
    /// latest-state input that is re-sent on a heartbeat and carries its own sequence number; one-shot actions
    /// (turns, card plays, pause) must stay reliable or taps would be silently lost.
    public var sendsActionsUnreliably: Bool
    /// Version of this game's wire format: its actions and public and private views. Phones only start a match
    /// when every human at the table speaks the same version, so a friend on an older build gets "needs to
    /// update" in the lobby instead of a match that won't start or freezes. Bump it whenever an older build would
    /// misread or fail to decode what this build sends (a field added, renamed or removed, a case added, a
    /// meaning changed). `WireShapeTests` fails when the encoded shape changes without a bump.
    public var wireVersion: Int
    /// Computer-opponent support, or `nil` when the game has no bots. Never set this by hand: `AnyGame` fills it
    /// in from the game's `BotPlayable` conformance (`BotPlayable.botSupport`).
    public var botSupport: BotSupport?

    public init(id: String, title: String, tagline: String, rules: String, quickStart: [QuickStep] = [],
                symbol: String, categories: [GameCategory], minPlayers: Int, maxPlayers: Int, minimumAge: Int = 7,
                estimatedMinutes: Int = 10, tickRate: Double? = nil, sendsViewsUnreliably: Bool = false,
                sendsActionsUnreliably: Bool = false, wireVersion: Int = 1) {
        precondition(minPlayers >= 1 && maxPlayers >= minPlayers)
        precondition(wireVersion >= 1)
        self.id = id
        self.title = title
        self.tagline = tagline
        self.rules = rules
        self.quickStart = quickStart
        self.symbol = symbol
        self.categories = categories
        self.minPlayers = minPlayers
        self.maxPlayers = maxPlayers
        self.minimumAge = minimumAge
        self.estimatedMinutes = estimatedMinutes
        self.tickRate = tickRate
        self.sendsViewsUnreliably = sendsViewsUnreliably
        self.sendsActionsUnreliably = sendsActionsUnreliably
        self.wireVersion = wireVersion
    }

    public var isSolo: Bool { maxPlayers == 1 }
    public var isRealtime: Bool { tickRate != nil }
    /// True when computer players can take seats in this game (see `BotPlayable`).
    public var supportsBots: Bool { botSupport != nil }
}
