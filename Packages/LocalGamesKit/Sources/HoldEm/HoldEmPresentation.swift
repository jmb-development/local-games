import Foundation
import GameCore
import Cards

/// View logic that does not need SwiftUI, so it is unit tested on Linux.
public enum HoldEmPresentation {
    /// A point in the table's unit square (0...1, y down).
    public struct Spot: Hashable, Sendable {
        public var x: Double
        public var y: Double
    }

    /// Where each seat sits around the oval, rotated so `anchor` (this phone's seat) is at the bottom centre and
    /// play runs clockwise. Opponents sit on the upper arc only, leaving the middle row free for the board.
    public static func seatSpots(count: Int, anchor: Int?) -> [Spot] {
        guard count > 0 else { return [] }
        let me = anchor.map { (($0 % count) + count) % count } ?? 0
        var spots = Array(repeating: Spot(x: 0.5, y: 1), count: count)
        let others = count - 1
        for k in 1..<count {
            let seat = (me + k) % count
            let degrees = others == 1 ? 270.0 : 200.0 + 140.0 * Double(k - 1) / Double(others - 1)
            let radians = degrees * .pi / 180
            spots[seat] = Spot(x: 0.5 + 0.5 * cos(radians), y: 0.5 + 0.5 * sin(radians))
        }
        return spots
    }

    /// A quick-raise button.
    public struct RaiseOption: Hashable, Sendable {
        public var label: String
        public var amount: Int
    }

    /// Min, ½ pot, pot and all-in, clamped to what is legal and without duplicates.
    public static func quickRaises(_ legal: LegalActions, pot: Int) -> [RaiseOption] {
        guard legal.canRaise else { return [] }
        let low = legal.minRaiseTo, high = legal.maxRaiseTo
        func clamp(_ v: Int) -> Int { min(max(v, low), high) }
        let afterCall = pot + legal.callAmount
        let candidates = [
            RaiseOption(label: "Min", amount: low),
            RaiseOption(label: "½ Pot", amount: clamp(legal.currentBet + afterCall / 2)),
            RaiseOption(label: "Pot", amount: clamp(legal.currentBet + afterCall)),
            RaiseOption(label: "All-in", amount: high),
        ]
        var seen = Set<Int>()
        var out: [RaiseOption] = []
        for c in candidates.reversed() where seen.insert(c.amount).inserted { out.insert(c, at: 0) }
        return out
    }

    /// Snaps a slider value to the big-blind grid, keeping the exact minimum and all-in reachable.
    public static func snapRaise(_ value: Double, legal: LegalActions, bigBlind: Int) -> Int {
        let low = legal.minRaiseTo, high = legal.maxRaiseTo
        guard high > low else { return high }
        let step = Double(max(1, bigBlind))
        let v = min(max(value, Double(low)), Double(high))
        if v >= Double(high) - step / 2 { return high }
        let snapped = Int((v / step).rounded()) * Int(step)
        return min(max(snapped, low), high)
    }

    /// The action button text for a raise to `amount`.
    public static func raiseTitle(_ legal: LegalActions, amount: Int) -> String {
        if amount >= legal.maxRaiseTo { return "All-in \(amount)" }
        return legal.isOpening ? "Bet \(amount)" : "Raise to \(amount)"
    }

    /// Identifies the decision on screen: whose turn it is, in which betting round of which hand. A tapped action is
    /// "in flight" until this changes (the host applied it) — an unrelated update, such as another phone's deck
    /// message, leaves it unchanged.
    public static func decisionKey(_ view: HoldEm.PublicView) -> String {
        "\(view.handNumber)-\(view.phase.rawValue)-\(view.actor?.rawValue ?? "")"
    }

    /// "You have Two Pair, Kings and Tens" style description of my best hand so far.
    public static func myHandDescription(hole: [Card], board: [Card]) -> String? {
        guard hole.count == 2 else { return nil }
        return PokerHandEvaluator.evaluate(hole + board).name
    }

    /// The verification badge for a hand: text, SF Symbol and whether it is good news.
    public static func badge(_ status: HoldEm.VerificationStatus, cancelled: Bool,
                             name: (PlayerID) -> String) -> (text: String, symbol: String, isGood: Bool?) {
        switch status {
        case .verified: return ("Verified fair", "checkmark.seal.fill", true)
        case let .failed(culprits):
            let who = culprits.map(name)
            return (who.isEmpty ? "Verification failed" : "Verification failed: \(HoldEm.joinNames(who))",
                    "exclamationmark.triangle.fill", false)
        case let .incomplete(missing):
            return ("Not fully checked — \(HoldEm.joinNames(missing.map(name))) left", "questionmark.circle", nil)
        case .pending: return ("Checking the deal…", "hourglass", nil)
        case .skipped: return (cancelled ? "Hand cancelled" : "Not checked", "minus.circle", nil)
        }
    }
}
