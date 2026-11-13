import Foundation
import GameCore
import Cards
import MentalPoker

extension HoldEm {
    /// Where the tournament is.
    public enum Phase: String, Codable, Sendable, Hashable {
        /// Between hands: the host deals (or it auto-deals after a few seconds).
        case waiting
        /// The deck protocol: commitments, then every phone encrypts + shuffles, then locks.
        case shuffling
        /// Hole cards are being dealt (key shares travelling).
        case dealing
        case preflop, flop, turn, river
        /// Hands still in are being revealed.
        case showdown
        /// The pot has been awarded; summary on screen for a few seconds.
        case handComplete
        /// Every phone publishes its keys so anyone can audit the deal.
        case verifying
        /// The tournament is over.
        case gameOver

        public var isBetting: Bool { [.preflop, .flop, .turn, .river].contains(self) }

        public var title: String {
            switch self {
            case .waiting: return "Next hand"
            case .shuffling: return "Shuffling"
            case .dealing: return "Dealing"
            case .preflop: return "Pre-flop"
            case .flop: return "Flop"
            case .turn: return "Turn"
            case .river: return "River"
            case .showdown: return "Showdown"
            case .handComplete: return "Hand over"
            case .verifying: return "Verifying"
            case .gameOver: return "Game over"
            }
        }
    }

    /// Configuration for the cryptography. Tests switch to `.fast` / `.test` (a 128-bit test group).
    /// Internal on purpose: the insecure test group can never be selected from the app.
    enum Configuration: Sendable, Hashable {
        /// The 1024-bit production group.
        case standard
        /// The 128-bit test group (tests only).
        case fast
        /// Same as `.fast`.
        case test

        var group: MentalPokerGroup {
            switch self {
            case .standard: return .oakley1024
            case .fast, .test: return .testing128
            }
        }
    }

    /// Outcome of auditing a finished hand.
    public enum VerificationStatus: Codable, Sendable, Hashable {
        /// Keys published; waiting for phones to finish checking.
        case pending
        /// Every check passed.
        case verified
        /// Someone cheated (or a check failed). `culprits` may be empty when nobody can be blamed.
        case failed(culprits: [PlayerID])
        /// Could not be checked fully (someone left before publishing keys).
        case incomplete(missing: [PlayerID])
        /// Not checked (hand cancelled).
        case skipped
    }

    /// A player's line in a hand summary.
    public struct ResultLine: Codable, Sendable, Hashable, Identifiable {
        public var playerID: PlayerID
        /// Chips won from the pot (0 for a loser).
        public var won: Int
        /// Hole cards shown at showdown.
        public var cards: [Card]?
        /// e.g. "Two Pair, Kings and Tens".
        public var handName: String?
        public var id: PlayerID { playerID }
    }

    /// One hand in the history.
    public struct HandRecord: Codable, Sendable, Hashable, Identifiable {
        public var handNumber: Int
        public var handID: String
        /// e.g. "Ava wins 340 with a Flush".
        public var summary: String
        public var board: [Card]
        public var lines: [ResultLine]
        public var cancelled: Bool
        public var verification: VerificationStatus
        public var id: String { handID }
    }

    /// One seat at the table, as everyone sees it.
    public struct SeatView: Codable, Sendable, Equatable, Identifiable {
        public var playerID: PlayerID
        public var chips: Int
        public var betThisRound: Int
        public var status: SeatStatus
        public var isDealer: Bool
        public var isSmallBlind: Bool
        public var isBigBlind: Bool
        public var isActor: Bool
        /// Holds (face-down) cards this hand.
        public var hasCards: Bool
        public var isGone: Bool
        public var lastAction: String?
        /// Hole cards revealed at showdown only.
        public var revealedHand: [Card]?
        public var handName: String?
        /// Chips won this hand (after the pot is awarded).
        public var won: Int?
        /// Hand number this player was knocked out in.
        public var eliminatedInHand: Int?
        /// Sat out because their phone stopped responding; they can send `.sitIn` to rejoin from the next hand.
        public var isSittingOut: Bool
        /// Rebuys this player has left (nil when the table has none).
        public var rebuysLeft: Int? = nil
        public var id: PlayerID { playerID }
    }

    /// A pot as shown on the table.
    public struct PotView: Codable, Sendable, Equatable {
        public var amount: Int
        public var eligible: [PlayerID]
    }

    /// A countdown the view animates locally (the host's tick does the real work).
    public struct TimerView: Codable, Sendable, Equatable {
        public var label: String
        public var seconds: Double
    }
}
