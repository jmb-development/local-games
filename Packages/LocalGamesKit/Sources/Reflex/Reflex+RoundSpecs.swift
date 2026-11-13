import Foundation
import GameCore

/// The six micro-games and the per-round specs the generators produce.
extension Reflex {
    // MARK: - Micro-games

    /// The six micro-games. A match plays five different ones in a random order.
    public enum MicroGame: String, Codable, Sendable, Hashable, CaseIterable {
        case greenLight, oddOneOut, quickMath, colourWord, tapFrenzy, simon

        public var title: String {
            switch self {
            case .greenLight: return "Green Light"
            case .oddOneOut: return "Odd One Out"
            case .quickMath: return "Quick Math"
            case .colourWord: return "Color Word"
            case .tapFrenzy: return "Tap Frenzy"
            case .simon: return "Simon"
            }
        }

        /// SF Symbol for the intro card and header.
        public var symbol: String {
            switch self {
            case .greenLight: return "light.beacon.max.fill"
            case .oddOneOut: return "magnifyingglass"
            case .quickMath: return "plus.forwardslash.minus"
            case .colourWord: return "paintpalette.fill"
            case .tapFrenzy: return "hand.tap.fill"
            case .simon: return "square.grid.2x2.fill"
            }
        }

        /// One-sentence instructions for the intro card.
        public var howTo: String {
            switch self {
            case .greenLight: return "Wait for the light to turn green, then tap as fast as you can. Tap on red and you're out."
            case .oddOneOut: return "One picture is different. Find it and tap it. A wrong tap knocks you out."
            case .quickMath: return "Solve the sum and tap the right answer. One wrong tap and you're out."
            case .colourWord: return "Tap the color of the ink, not the color the word says."
            case .tapFrenzy: return "Tap the big button as fast as you can for 5 seconds. Most taps wins."
            case .simon: return "Watch the colors flash, then tap them back in the same order."
            }
        }

        /// `PlayerPalette` index used to theme this micro-game's screens.
        public var paletteIndex: Int {
            switch self {
            case .greenLight: return 2
            case .oddOneOut: return 4
            case .quickMath: return 1
            case .colourWord: return 7
            case .tapFrenzy: return 5
            case .simon: return 6
            }
        }

        /// The round timer once the round is live: 8 s, 5 s for Tap Frenzy, 15 s for Simon.
        public var playSeconds: TimeInterval {
            switch self {
            case .tapFrenzy: return 5
            case .simon: return 15
            default: return 8
            }
        }
    }

    // MARK: - Round specs

    public enum MathOperator: String, Codable, Sendable, Hashable, CaseIterable {
        case plus = "+", minus = "−", times = "×"

        public func apply(_ a: Int, _ b: Int) -> Int {
            switch self {
            case .plus: return a + b
            case .minus: return a - b
            case .times: return a * b
            }
        }
    }

    /// Quick Math as the host knows it.
    public struct MathProblem: Codable, Sendable, Hashable {
        public var left: Int
        public var op: MathOperator
        public var right: Int
        /// Four distinct answers; exactly one equals `answer`.
        public var options: [Int]

        public var answer: Int { op.apply(left, right) }
        public var question: String { "\(left) \(op.rawValue) \(right)" }
        public var correctIndex: Int? { options.firstIndex(of: answer) }
    }

    /// Odd One Out: a 5 × 5 grid of `common` with `odd` at `oddIndex`.
    public struct OddOneOutGrid: Codable, Sendable, Hashable {
        public var common: String
        public var odd: String
        public var oddIndex: Int

        /// The 25 cells, row-major.
        public var cells: [String] { (0..<Reflex.gridCellCount).map { $0 == oddIndex ? odd : common } }
    }

    /// Color Word: the name of color `word` printed in color `ink`. Values are `PlayerPalette` indices.
    public struct ColourWordCard: Codable, Sendable, Hashable {
        public var word: Int
        public var ink: Int
        /// Four distinct colors to tap; contains `ink` (the answer) and `word` (the trap).
        public var options: [Int]

        public var correctIndex: Int? { options.firstIndex(of: ink) }
    }

    /// Everything about one round, including the host's secrets (Green Light's wait, the maths answer).
    /// Never sent as is — `publicView` turns it into a `Challenge`.
    public enum RoundSpec: Codable, Sendable, Hashable {
        case greenLight(wait: TimeInterval)
        case oddOneOut(OddOneOutGrid)
        case quickMath(MathProblem)
        case colourWord(ColourWordCard)
        case tapFrenzy
        case simon(sequence: [Int])

        public var game: MicroGame {
            switch self {
            case .greenLight: return .greenLight
            case .oddOneOut: return .oddOneOut
            case .quickMath: return .quickMath
            case .colourWord: return .colourWord
            case .tapFrenzy: return .tapFrenzy
            case .simon: return .simon
            }
        }
    }

    /// The current round as players see it. Sent only once the round has left its intro.
    public enum Challenge: Codable, Sendable, Hashable {
        /// Whether the light is green is `PublicView.isLive`; the red-light wait is never sent.
        case greenLight
        case oddOneOut(OddOneOutGrid)
        /// `answerIndex` is only filled in after the play phase.
        case quickMath(question: String, options: [Int], answerIndex: Int?)
        case colourWord(ColourWordCard)
        case tapFrenzy
        /// Pad indices (0..<4). Clients animate the flashes from `Reflex.simonLeadIn`/`simonStep`/`simonFlash`.
        case simon(sequence: [Int])
    }
}
