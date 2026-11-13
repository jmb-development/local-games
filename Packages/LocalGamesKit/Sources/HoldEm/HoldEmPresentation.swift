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

    /// A seat's last action for its badge, without the amount (the amount lies with the stakes in front of the
    /// seat): "Raise to 80" → "Raise", "All-in 480" → "All-in", "Call 20" → "Call". Blinds have no badge (the jar
    /// lid says it); anything else stays as it is.
    public static func shortAction(_ action: String?) -> String? {
        guard let action else { return nil }
        if action.hasPrefix("Small blind") || action.hasPrefix("Big blind") { return nil }
        var words = action.split(separator: " ").map(String.init)
        if words.count > 1, let last = words.last, Int(last) != nil { words.removeLast() }
        if words.count > 1, words.last == "to" { words.removeLast() }
        return words.joined(separator: " ")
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

    /// The hand so far, written large under the status line while I have nothing to press (folded, out, or
    /// waiting through the deal): the street, the pot and how many players are still in. Display only.
    public struct HandSoFar: Hashable, Sendable {
        /// "Pre-flop", "Flop", "Turn", "River", "Showdown", "Hand over"…
        public var street: String
        /// Everything in the middle; once the pot has been pushed to the winners, what they won.
        public var pot: Int
        /// Players still in the hand (active or all-in).
        public var stillIn: Int
    }

    /// The hand so far, or nil when no hand is under way (before the first hand, between hands, game over).
    public static func handSoFar(_ view: HoldEm.PublicView) -> HandSoFar? {
        guard view.handNumber > 0, !view.isOver, view.phase != .waiting, view.phase != .gameOver else { return nil }
        let won = view.seats.compactMap(\.won).reduce(0, +)
        let stillIn = view.seats.filter { $0.status == .active || $0.status == .allIn }.count
        return HandSoFar(street: view.phase.title, pot: view.pot > 0 ? view.pot : won, stillIn: stillIn)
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

    /// Where everything sits on the kitchen table. Opponents' placemats sit in one gentle arc along the far edge
    /// (clockwise from my left), each with its bet in a lane under it; the chopping board with the community cards
    /// sits in the middle with the pot row under it (the deck on its side, the pot bowl, its label and the
    /// side-pot saucers); my bet has a lane along the near edge. My own placemat is not drawn here (it is the hand
    /// row under the table), so no seat can ever cover a community card.
    ///
    /// The sums, for the largest table (six seats, five opponents):
    ///
    /// iPhone SE, 375 x 667 pt: the table gets about 363 x 250 (667 - 20 status bar - 44 navigation bar - 122
    /// header - 227 hand row and actions - 6 padding; 375 - 2 x 6 wide).
    ///   Seats: badge 10 + 2, placemats 82 tall -> bottom at 94. Bet lane 22 -> 116. My bet lane 228...250.
    ///   Board and pot row share 116...228 = 112: board 1.4w + 14, gap 4, pot row 38 -> w = (112 - 56) / 1.4 = 40.
    ///   By width: (363 - 24 margin - 22 board padding - 16 card gaps) / 5 = 60, so 40 pt cards. The board is
    ///   238 x 70 (116...186), the pot row 190...228, my bet 228...250. Placemats are (363 - 8) / 5 - 4 = 67 wide.
    ///
    /// iPhone 15/16, 393 x 852 pt: the table gets about 381 x 360 (852 - 59 - 44 - 122 - 227 - 34 home bar - 6).
    ///   Outer placemats drop min(20, (360 - 280) x 0.3) = 20 -> seats bottom 114, bets 114...136.
    ///   Room 136...338 = 202; by width (381 - 62) / 5 = 63.8, by height (202 - 56) / 1.4 = 104 -> 63 pt cards.
    ///   Board 353 x 102; the 58 pt to spare gives a 21 pt gap over the pot row and 20 pt above and below.
    ///   Placemats are (381 - 8) / 5 - 4 = 70.6 wide.
    public struct TableLayout: Hashable, Sendable {
        /// Width and height of an opponent's placemat.
        public var seatWidth: Double
        public var seatHeight: Double
        /// Centre of each seat, by index into the seats; nil for my own seat.
        public var seatCenters: [Point?]
        /// Where each seat's bet (and winnings) sits; mine is in the lane along the near edge.
        public var betPoints: [Point]
        /// Centre of the chopping board that holds the five community cards.
        public var boardCenter: Point
        /// Width of one community card.
        public var boardCardWidth: Double
        /// Centre of the pot bowl (the pot row under the board: deck, bowl, label and side-pot saucers).
        public var potCenter: Point
        /// Centre of the deck, lying on its side at the left of the bowl. Cards are dealt from here.
        public var deckCenter: Point
        /// All the room between the opponents' bets and the pot row. The table settings card lies here before
        /// the first hand.
        public var boardArea: Box

        /// The area a seat may draw in, including its action badge above the top edge.
        public func seatBox(_ index: Int) -> Box? {
            guard seatCenters.indices.contains(index), let c = seatCenters[index] else { return nil }
            var box = Box(center: c, width: seatWidth, height: seatHeight)
            box.minY -= HoldEmPresentation.seatBadgeAllowance
            return box
        }

        /// The chopping board with the five cards on it.
        public var boardBox: Box {
            Box(center: boardCenter, width: HoldEmPresentation.boardWidth(cardWidth: boardCardWidth),
                height: HoldEmPresentation.boardHeight(cardWidth: boardCardWidth))
        }

        /// The pot row's band, the table's full width (the label and saucers grow to the right of the bowl).
        public func potRowBox(width: Double) -> Box {
            Box(center: Point(x: width / 2, y: potCenter.y), width: width, height: HoldEmPresentation.potRowHeight)
        }

        /// Centre of community card `index` (0...4) on the board.
        public func boardCardCenter(_ index: Int) -> Point {
            let board = boardBox
            return Point(x: board.minX + HoldEmPresentation.boardPadLeading + boardCardWidth / 2
                            + Double(index) * (boardCardWidth + HoldEmPresentation.boardCardSpacing),
                         y: board.minY + HoldEmPresentation.boardPadTop + (boardCardWidth * 1.4).rounded() / 2)
        }
    }

    /// Height of an opponent's placemat (avatar or cards, name, stack).
    public static let seatHeight = 82.0
    /// Room above a seat for its action badge ("Raise 80", the hand name at a showdown, "thinking").
    public static let seatBadgeAllowance = 10.0
    /// Height kept for the bet chips under the seats, and for my bet along the near edge.
    public static let chipLane = 22.0
    /// Height of the pot row (deck, bowl, label, saucers) and its smallest gap under the board.
    public static let potRowHeight = 38.0
    public static let potGap = 4.0
    /// Width of the pot bowl, and of the deck lying on its side.
    public static let bowlWidth = 62.0
    public static let deckWidth = 42.0
    /// Gap between community cards, and the chopping board's border round them (the trailing end is wider: it has
    /// the hanging hole; the bottom includes the board's front edge).
    public static let boardCardSpacing = 4.0
    public static let boardPadLeading = 8.0
    public static let boardPadTrailing = 14.0
    public static let boardPadTop = 6.0
    public static let boardPadBottom = 8.0

    /// Width of the chopping board for a card width.
    public static func boardWidth(cardWidth: Double) -> Double {
        cardWidth * 5 + boardCardSpacing * 4 + boardPadLeading + boardPadTrailing
    }

    /// Height of the chopping board for a card width.
    public static func boardHeight(cardWidth: Double) -> Double {
        (cardWidth * 1.4).rounded() + boardPadTop + boardPadBottom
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
        // The outer seats sit a little lower, like chairs round a real table, when there is height to spare.
        let drop = others.count >= 3 ? min(20, max(0, (height - 280) * 0.3)) : 0
        var centers = [Point?](repeating: nil, count: count)
        let top = seatBadgeAllowance + 2
        for (k, seat) in others.enumerated() {
            let t = others.count == 1 ? 0 : Double(k) / Double(others.count - 1) * 2 - 1
            centers[seat] = Point(x: margin + slot * (Double(k) + 0.5), y: top + seatHeight / 2 + drop * t * t)
        }
        // The board and the pot row fill what is left between the bets under the seats and my bet lane.
        let seatsBottom = others.isEmpty ? 0 : top + seatHeight + drop
        let regionTop = seatsBottom + chipLane
        let regionBottom = height - chipLane
        let region = max(0, regionBottom - regionTop)
        let byWidth = (width - 24 - boardPadLeading - boardPadTrailing - boardCardSpacing * 4) / 5
        let byHeight = (region - potGap - potRowHeight - boardPadTop - boardPadBottom) / 1.4
        let cardWidth = max(26, min(64, byWidth, byHeight)).rounded(.down)
        let boardH = boardHeight(cardWidth: cardWidth)
        // Room to spare: a little more air over the pot row, the rest split above and below.
        let extra = max(0, region - boardH - potGap - potRowHeight)
        let gap = potGap + min(extra * 0.3, 20)
        let topPad = max(0, (extra - (gap - potGap)) / 2)
        let boardCenter = Point(x: width / 2, y: regionTop + topPad + boardH / 2)
        let potCenter = Point(x: width / 2, y: boardCenter.y + boardH / 2 + gap + potRowHeight / 2)
        let deckCenter = Point(x: width / 2 - bowlWidth / 2 - 10 - deckWidth / 2, y: potCenter.y)
        var bets = [Point](repeating: Point(x: width / 2, y: height - chipLane / 2), count: count)
        for (i, c) in centers.enumerated() {
            guard let c else { continue }
            bets[i] = Point(x: c.x + (boardCenter.x - c.x) * 0.15, y: c.y + seatHeight / 2 + chipLane / 2)
        }
        let areaTop = regionTop, areaBottom = potCenter.y - potRowHeight / 2 - potGap
        let area = Box(center: Point(x: width / 2, y: (areaTop + areaBottom) / 2), width: max(0, width - 24),
                       height: max(0, areaBottom - areaTop))
        return TableLayout(seatWidth: seatWidth, seatHeight: seatHeight, seatCenters: centers, betPoints: bets,
                           boardCenter: boardCenter, boardCardWidth: cardWidth, potCenter: potCenter,
                           deckCenter: deckCenter, boardArea: area)
    }

    // MARK: Stakes (the chips)

    /// The kitchen things played for, one per chip value, told apart by colour and by shape or marking, never by
    /// colour alone: a cream sewing button (four holes), a blue bottle cap (crimped edge), a round biscuit (pricked
    /// holes, thicker) and a square of chocolate (square, scored).
    public enum Stake: Int, CaseIterable, Sendable {
        case button = 5
        case cap = 25
        case biscuit = 100
        case chocolate = 500

        /// The stake for a chip value.
        public init(value: Int) {
            switch value {
            case 500...: self = .chocolate
            case 100...: self = .biscuit
            case 25...: self = .cap
            default: self = .button
            }
        }

        /// What is drawn on a stake besides its colour.
        public enum Marking: Sendable, CaseIterable { case fourHoles, crimpedEdge, prickedHoles, scoredSquare }

        /// What is drawn on its face (the cue that is not colour).
        public var marking: Marking {
            switch self {
            case .button: return .fourHoles
            case .cap: return .crimpedEdge
            case .biscuit: return .prickedHoles
            case .chocolate: return .scoredSquare
            }
        }

        /// Square pieces stack as rounded squares, the rest as discs.
        public var isSquare: Bool { self == .chocolate }

        /// Thickness as a share of the width: the biscuit and chocolate are fatter than a button or a cap.
        public var thickness: Double {
            switch self {
            case .button: return 0.13
            case .cap: return 0.16
            case .biscuit, .chocolate: return 0.21
            }
        }
    }

    /// Chip values, largest first. Each is its own stake on the table (`Stake`).
    public static let chipValues = Stake.allCases.map(\.rawValue).sorted(by: >)

    /// The chips drawn for `amount`, bottom to top: the stack grows with the amount (1 piece under 16, up to
    /// 5 from about 1,000), and each piece takes the value of the next coin in the amount's change, largest at the
    /// bottom, so bigger amounts show the more valuable stakes. Empty for nothing.
    public static func chipStack(_ amount: Int) -> [Int] {
        guard amount > 0 else { return [] }
        let count = min(5, max(1, Int((log(Double(amount)) / log(4)).rounded(.down))))
        return change(amount, pieces: count)
    }

    /// The stack on the raise slider's thumb: it grows from one piece at the minimum to six at all-in as the slider
    /// is pushed, in the stakes of `amount`.
    public static func sliderStack(amount: Int, fraction: Double) -> [Int] {
        let f = fraction.isFinite ? min(max(fraction, 0), 1) : 0
        return change(max(amount, 1), pieces: 1 + Int((f * 5).rounded()))
    }

    /// The first `pieces` coins of `amount`'s change, largest first (repeating the smallest when short).
    static func change(_ amount: Int, pieces: Int) -> [Int] {
        var change: [Int] = []
        var left = amount
        for value in chipValues {
            while left >= value && change.count < 64 {
                change.append(value)
                left -= value
            }
        }
        if change.isEmpty { change = [chipValues.last ?? 5] }
        return (0..<max(1, pieces)).map { change[min($0, change.count - 1)] }
    }

    /// How many stakes lie in the pot bowl for `amount` already collected: none when empty, then one more piece
    /// each time the pot grows by about 60%, up to 18 (a full bowl) from about 20,000.
    public static func potFill(_ amount: Int) -> Int {
        guard amount > 0 else { return 0 }
        let n = (log(max(1, Double(amount) / 5)) / log(1.6)).rounded()
        return min(18, max(1, Int(n)))
    }

    /// Chips already in the pot, not counting the bets still in front of the players this round.
    public static func collected(pot: Int, seats: [HoldEm.SeatView]) -> Int {
        max(0, pot - seats.reduce(0) { $0 + $1.betThisRound })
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
