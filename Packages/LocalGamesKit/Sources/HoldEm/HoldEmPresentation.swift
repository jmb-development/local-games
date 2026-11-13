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

    /// The smallest raise, half the pot, the pot and all-in (labelled "small", "half pot", "pot-size", "all-in"),
    /// clamped to what is legal and without duplicates.
    public static func quickRaises(_ legal: LegalActions, pot: Int) -> [RaiseOption] {
        guard legal.canRaise else { return [] }
        let low = legal.minRaiseTo, high = legal.maxRaiseTo
        func clamp(_ v: Int) -> Int { min(max(v, low), high) }
        let afterCall = pot + legal.callAmount
        let candidates = [
            RaiseOption(label: "small", amount: low),
            RaiseOption(label: "half pot", amount: clamp(legal.currentBet + afterCall / 2)),
            RaiseOption(label: "pot-size", amount: clamp(legal.currentBet + afterCall)),
            RaiseOption(label: "all-in", amount: high),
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

    /// Whether tapping a raise of `amount` asks "are you sure?" first: only moving all in does.
    public static func needsConfirmation(_ amount: Int, legal: LegalActions) -> Bool {
        amount >= legal.maxRaiseTo
    }

    /// The big number on a quick-raise chip: the amount the bet goes to (the row's "Raise to" says the rest).
    public static func quickRaiseCaption(_ option: RaiseOption, legal: LegalActions) -> String {
        "\(option.amount)"
    }

    /// The word in front of the quick-raise chips.
    public static func quickRaiseLead(_ legal: LegalActions) -> String {
        legal.isOpening ? "Bet" : "Raise to"
    }

    /// An action chosen ahead of my turn ("Check/Fold", "Check"), played the moment my turn comes.
    public enum PreAction: String, Hashable, Sendable, CaseIterable {
        /// Check if nothing is owed, otherwise fold.
        case checkFold
        /// Check if nothing is owed; cancelled (nothing sent) if someone bets.
        case check

        public var title: String {
            switch self {
            case .checkFold: return "Check/Fold"
            case .check: return "Check"
            }
        }
    }

    /// A pre-action as chosen: it belongs to the hand and the betting round (street) it was picked in, so a
    /// choice made preflop never plays on the flop before the player has seen the new cards.
    public struct PreActionChoice: Hashable, Sendable {
        public var action: PreAction
        public var hand: Int
        public var phase: HoldEm.Phase

        public init(action: PreAction, hand: Int, phase: HoldEm.Phase) {
            self.action = action
            self.hand = hand
            self.phase = phase
        }

        /// True while the table is still in the betting round this was chosen in.
        public func applies(handNumber: Int, phase: HoldEm.Phase) -> Bool {
            hand == handNumber && self.phase == phase && phase.isBetting
        }

        /// True while `view` is still in the betting round this was chosen in.
        public func applies(to view: HoldEm.PublicView) -> Bool {
            applies(handNumber: view.handNumber, phase: view.phase)
        }
    }

    /// What a pre-selected action sends now that it is my turn (nil: cancelled, let me decide).
    public static func resolve(_ pre: PreAction, legal: LegalActions) -> HoldEm.Action? {
        switch pre {
        case .checkFold: return legal.canCheck ? .check : .fold
        case .check: return legal.canCheck ? .check : nil
        }
    }

    /// "You have Two Pair, Kings and Tens" style description of my best hand so far.
    public static func myHandDescription(hole: [Card], board: [Card]) -> String? {
        guard hole.count == 2 else { return nil }
        return PokerHandEvaluator.evaluate(hole + board).name
    }

    /// A short, readable hint about my hand for the hand row: "Pocket Sevens" or "Ace-King suited" before the flop,
    /// then the made hand ("Pair of Sevens"), plus a flush or open-ended straight draw while cards are still to come.
    public static func handHint(hole: [Card], board: [Card]) -> String? {
        guard hole.count == 2 else { return nil }
        if board.isEmpty {
            let pair = hole.sorted(by: >)
            if pair[0].rank == pair[1].rank { return "Pocket \(pair[0].rank.pluralName)" }
            return "\(pair[0].rank.name)-\(pair[1].rank.name)" + (pair[0].suit == pair[1].suit ? " suited" : "")
        }
        let hand = PokerHandEvaluator.evaluate(hole + board)
        guard board.count < 5, hand.category <= .pair else { return hand.name }
        let draws = [hasFlushDraw(hole: hole, board: board) ? "flush draw" : nil,
                     hasOpenEndedDraw(hole: hole, board: board) ? "straight draw" : nil].compactMap { $0 }
        return draws.isEmpty ? hand.name : hand.name + " + " + draws.joined(separator: " + ")
    }

    /// Four cards of one suit, at least one of them mine.
    static func hasFlushDraw(hole: [Card], board: [Card]) -> Bool {
        let all = hole + board
        return Suit.allCases.contains { suit in
            all.filter { $0.suit == suit }.count == 4 && hole.contains { $0.suit == suit }
        }
    }

    /// Four ranks in a row that a card at either end would complete (ace low counts), using at least one of mine.
    static func hasOpenEndedDraw(hole: [Card], board: [Card]) -> Bool {
        func values(_ cards: [Card]) -> Set<Int> {
            Set(cards.flatMap { $0.rank == .ace ? [14, 1] : [$0.rank.rawValue] })
        }
        let all = values(hole + board), mine = values(hole)
        // Runs low...low+3 where both low-1 and low+4 are real ranks (so A-2-3-4 and J-Q-K-A are not open-ended).
        return (2...10).contains { low in
            let run = Set(low...(low + 3))
            return run.isSubset(of: all) && !run.isDisjoint(with: mine)
        }
    }

    /// A hand name short enough for a seat's badge: "Two Pair, Kings and Tens" → "Two Pair",
    /// "Three of a Kind, Sevens" → "Three Sevens", "High Card, Ace" → "Ace high"; short names stay as they are.
    public static func shortHandName(_ name: String) -> String {
        guard let comma = name.range(of: ", ") else { return name }
        let head = String(name[..<comma.lowerBound]), tail = String(name[comma.upperBound...])
        switch head {
        case "High Card": return "\(tail) high"
        case "Three of a Kind": return "Three \(tail)"
        case "Four of a Kind": return "Four \(tail)"
        default: return head
        }
    }

    /// The cards that make up every winner's hand at a showdown (their hole cards and the board cards they use),
    /// for highlighting. Empty when nobody showed (everyone else folded).
    public static func winningCards(seats: [HoldEm.SeatView], board: [Card]) -> Set<Card> {
        var out = Set<Card>()
        for seat in seats where (seat.won ?? 0) > 0 {
            guard let hole = seat.revealedHand, hole.count == 2 else { continue }
            out.formUnion(PokerHandEvaluator.evaluate(hole + board).cards)
        }
        return out
    }

    /// A one-line result for the turn banner: "You win 340", "Ben wins 340", "Split pot".
    public static func resultBanner(_ record: HoldEm.HandRecord, me: PlayerID, name: (PlayerID) -> String) -> String {
        let winners = record.lines.filter { $0.won > 0 }
        guard let first = winners.first else { return "Everyone gets their chips back" }
        if winners.count > 1 {
            let total = winners.reduce(0) { $0 + $1.won }
            return winners.contains { $0.playerID == me } ? "You split \(total)" : "Split pot · \(total)"
        }
        return first.playerID == me ? "You win \(first.won)" : "\(name(first.playerID)) wins \(first.won)"
    }

    // MARK: Table layout

    /// A point on the table, in points (y down).
    public struct Point: Hashable, Sendable {
        public var x: Double
        public var y: Double
    }

    /// A rectangle on the table, in points (y down).
    public struct Box: Hashable, Sendable {
        public var minX: Double
        public var minY: Double
        public var maxX: Double
        public var maxY: Double

        public init(center: Point, width: Double, height: Double) {
            minX = center.x - width / 2
            maxX = center.x + width / 2
            minY = center.y - height / 2
            maxY = center.y + height / 2
        }

        public func intersects(_ other: Box) -> Bool {
            minX < other.maxX && other.minX < maxX && minY < other.maxY && other.minY < maxY
        }
    }

    /// Where everything sits on the felt. Opponents sit in one gentle arc along the top (clockwise from my left);
    /// my own seat is not drawn on the felt (it is the hand row under the table), so the board and pot get the
    /// rest of the height and no seat can ever cover a community card.
    public struct TableLayout: Hashable, Sendable {
        /// Width and height of an opponent's seat.
        public var seatWidth: Double
        public var seatHeight: Double
        /// Centre of each seat, by index into the seats; nil for my own seat.
        public var seatCenters: [Point?]
        /// Where each seat's bet (and winnings) sits; mine is just above the bottom edge.
        public var betPoints: [Point]
        /// Centre of the board (the five card slots with the pot underneath).
        public var boardCenter: Point
        /// Width of one community card.
        public var boardCardWidth: Double
        /// Top of the felt (the seats sit on its rim).
        public var feltTop: Double
        /// All the room between the opponents' bets and my bet lane (the board sits in the middle of it). The
        /// table-settings card uses it before the first hand.
        public var boardArea: Box

        /// The area a seat may draw in, including its action badge above the top edge.
        public func seatBox(_ index: Int) -> Box? {
            guard seatCenters.indices.contains(index), let c = seatCenters[index] else { return nil }
            var box = Box(center: c, width: seatWidth, height: seatHeight)
            box.minY -= HoldEmPresentation.seatBadgeAllowance
            return box
        }

        /// The board's five cards and the pot pill under them.
        public var boardBox: Box {
            Box(center: boardCenter, width: boardCardWidth * 5 + HoldEmPresentation.boardCardSpacing * 4,
                height: HoldEmPresentation.boardHeight(cardWidth: boardCardWidth))
        }
    }

    /// Height of an opponent's seat (avatar or cards, name, chips).
    public static let seatHeight = 92.0
    /// Room above a seat for its action badge ("Raise 80", the hand name at a showdown, "thinking").
    public static let seatBadgeAllowance = 10.0
    /// Height kept for the bet chips between the seats and the board, and between the board and the bottom edge.
    public static let chipLane = 26.0
    /// Height of the pot pill under the board, and the gap above it.
    public static let potHeight = 30.0
    public static let boardGap = 8.0
    public static let boardCardSpacing = 4.0

    /// Height of the board (cards, gap, pot) for a card width.
    public static func boardHeight(cardWidth: Double) -> Double {
        (cardWidth * 1.4).rounded() + boardGap + potHeight
    }

    /// Lays out a table of `count` seats in `width` × `height` points, with `anchor` (my seat) under the table.
    public static func tableLayout(width: Double, height: Double, count: Int, anchor: Int?) -> TableLayout {
        let width = max(width.isFinite ? width : 0, 120), height = max(height.isFinite ? height : 0, 160)
        let me = count > 0 ? anchor.map { (($0 % count) + count) % count } : nil
        // Clockwise from my left: the player after me is the leftmost seat on screen.
        let start = me.map { $0 + 1 } ?? 0
        let others = count > 0 ? (0..<count).map { (start + $0) % count }.filter { $0 != me } : []
        let margin = 4.0
        let slot = (width - 2 * margin) / Double(max(others.count, 1))
        let seatWidth = min(84, max(54, slot - 4))
        // The outer seats sit a little lower, like around a real table, when there is height to spare.
        let drop = others.count >= 3 ? min(20, max(0, (height - 280) * 0.3)) : 0
        var centers = [Point?](repeating: nil, count: count)
        let top = seatBadgeAllowance + 2
        for (k, seat) in others.enumerated() {
            let t = others.count == 1 ? 0 : Double(k) / Double(others.count - 1) * 2 - 1
            centers[seat] = Point(x: margin + slot * (Double(k) + 0.5), y: top + seatHeight / 2 + drop * t * t)
        }
        // The board fills what is left between the bets under the seats and my bet lane at the bottom.
        let seatsBottom = others.isEmpty ? 0 : top + seatHeight + drop
        let boardTop = seatsBottom + chipLane
        let boardBottom = height - chipLane
        let available = max(0, boardBottom - boardTop)
        let byWidth = (width - 32 - boardCardSpacing * 4) / 5
        let byHeight = (available - boardGap - potHeight) / 1.4
        let cardWidth = max(26, min(64, byWidth, byHeight))
        let boardCenter = Point(x: width / 2, y: boardTop + max(available, boardHeight(cardWidth: cardWidth)) / 2)
        var bets = [Point](repeating: Point(x: width / 2, y: height - chipLane / 2), count: count)
        for (i, c) in centers.enumerated() {
            guard let c else { continue }
            bets[i] = Point(x: c.x + (boardCenter.x - c.x) * 0.15, y: c.y + seatHeight / 2 + chipLane / 2)
        }
        let areaHeight = max(available, boardHeight(cardWidth: cardWidth))
        return TableLayout(seatWidth: seatWidth, seatHeight: seatHeight, seatCenters: centers, betPoints: bets,
                           boardCenter: boardCenter, boardCardWidth: cardWidth,
                           feltTop: others.isEmpty ? 4 : top + seatHeight * 0.45,
                           boardArea: Box(center: boardCenter, width: max(0, width - 24), height: areaHeight))
    }

    // MARK: Chips

    /// Chip values, largest first. Each has its own glaze on the table (`HoldEmLook.chipGlaze`).
    public static let chipValues = [1000, 100, 25, 5, 1]

    /// The chips drawn for `amount`, bottom to top: the stack grows with the amount (1 chip under 16, up to
    /// 5 from about 1,000), and each chip takes the value of the next coin in the amount's change, largest at the
    /// bottom, so bigger amounts show the more valuable glazes. Empty for nothing.
    public static func chipStack(_ amount: Int) -> [Int] {
        guard amount > 0 else { return [] }
        let count = min(5, max(1, Int((log(Double(amount)) / log(4)).rounded(.down))))
        var change: [Int] = []
        var left = amount
        for value in chipValues {
            while left >= value && change.count < 64 {
                change.append(value)
                left -= value
            }
        }
        if change.isEmpty { change = [1] }
        return (0..<count).map { change[min($0, change.count - 1)] }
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
