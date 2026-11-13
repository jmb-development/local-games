#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import Cards

/// The table: a home game on the kitchen table. Every opponent has a placemat along the far edge with their stakes
/// pushed out in front of it; the community cards are laid on a chopping board in the middle; under it the deck
/// lies on its side by the pot, a mixing bowl that fills as bets are swept in (side pots on saucers beside it);
/// my bet sits along the near edge, over my own placemat (the hand row under the table, `MyHandRow`). A mug of tea
/// and a plate of biscuits frame the near corners. Everything is placed by `HoldEmPresentation.tableLayout`, which
/// sizes the board from the room left over, from an iPhone SE up to a Pro Max. Before the first hand the board's
/// place holds the table settings, written on a recipe card. The cloth and the wood are drawn behind the whole
/// lower screen by `HoldEmTableView` (`KitchenTableBackdrop`), so my placemat and the buttons sit on it too.
struct PokerTableView: View {
    let view: HoldEm.PublicView
    let players: [PlayerInfo]
    let me: PlayerID
    var isHost = false
    /// When the current turn's clock started on this phone (drives the actor's placemat band).
    var timerStart = Date()
    /// Opens the table settings (the card on the table before the first hand is a button for it).
    var onSettings: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let layout = HoldEmPresentation.tableLayout(width: w, height: h, count: view.seats.count,
                                                        anchor: view.seats.firstIndex { $0.playerID == me })
            let pot = CGPoint(x: layout.potCenter.x, y: layout.potCenter.y)
            let deck = CGPoint(x: layout.deckCenter.x, y: layout.deckCenter.y)
            let winning = HoldEmPresentation.winningCards(seats: view.seats, board: view.community)
            ZStack {
                // The near corners: tea on the left, biscuits on the right, both whole and on the cloth (half off
                // the edge they read as clipped by the screen). The mug's drawing (handle to cup rim) spans x 3...50
                // of its 52 pt frame, so a frame from 6 puts it at 9...56; the plate spans 2...64 of 66, so a frame
                // ending 4 pt in puts it at w - 68...w - 6. Both stay clear of the deck (its left edge is at
                // w / 2 - 83, at least 98 pt in on the narrowest phone, w = 363) and of my bet at the near middle;
                // the pot label may run over the plate when there are side pots (it is drawn on top: decoration).
                MugProp()
                    .frame(width: 52, height: 46)
                    .position(x: 6 + 26, y: h - 40)
                BiscuitPlateProp()
                    .frame(width: 66, height: 46)
                    .position(x: w - 4 - 33, y: h - 38)

                if showsSettings {
                    let area = layout.boardArea
                    Button { onSettings?() } label: {
                        TableSettingsCard(settings: view.tableSettings, isHost: isHost)
                    }
                    .buttonStyle(.pressable)
                    .disabled(onSettings == nil)
                    .accessibilityHint(Text("Shows the table settings"))
                    .frame(maxWidth: min(340, area.maxX - area.minX), maxHeight: max(0, area.maxY - area.minY))
                    .position(x: (area.minX + area.maxX) / 2, y: (area.minY + area.maxY) / 2)
                    .transition(.opacity)
                } else {
                    let board = layout.boardBox
                    BoardView(cards: view.community, cardSize: CardSize(width: layout.boardCardWidth),
                              highlight: winning, showsResult: showsResult,
                              fromDeck: (0..<5).map { i in
                                  let c = layout.boardCardCenter(i)
                                  return CGSize(width: deck.x - c.x, height: deck.y - c.y)
                              })
                        .frame(width: board.maxX - board.minX, height: board.maxY - board.minY)
                        .position(x: layout.boardCenter.x, y: layout.boardCenter.y)
                        .transition(.opacity)
                }

                DeckView()
                    .position(deck)
                let fill = HoldEmPresentation.potFill(HoldEmPresentation.collected(pot: view.pot, seats: view.seats))
                // Piece by piece as the bets are swept in, and out again when the pot goes to the winner.
                PotBowlView(level: Double(fill))
                    .animation(reduceMotion ? AppTheme.Motion.reduced : .easeInOut(duration: 0.7), value: fill)
                    .position(pot)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(potAccessibility))
                // From the bowl's right to the table's edge (over the biscuit plate if it must: that is decoration).
                let labelLeft = pot.x + HoldEmPresentation.bowlWidth / 2 + 6
                PotLabel(pot: view.pot, pots: view.pots)
                    .equatable()
                    .frame(width: max(0, w - 10 - labelLeft), height: HoldEmPresentation.potRowHeight, alignment: .leading)
                    .position(x: (labelLeft + w - 10) / 2, y: pot.y)

                ForEach(Array(view.seats.enumerated()), id: \.element.playerID) { index, seat in
                    let bet = layout.betPoints.indices.contains(index) ? layout.betPoints[index] : layout.potCenter
                    let betPoint = CGPoint(x: bet.x, y: bet.y)
                    let center = layout.seatCenters.indices.contains(index) ? layout.seatCenters[index] : nil
                    // From the pot to the seat's bet lane, and from the seat (or from my placemat, below) to it.
                    let toPot = CGSize(width: pot.x - betPoint.x, height: pot.y - betPoint.y)
                    let fromSeat = center.map { CGSize(width: $0.x - betPoint.x, height: $0.y - betPoint.y) }
                        ?? CGSize(width: 0, height: 60)
                    if let won = seat.won, won > 0, showsResult {
                        // The pot pushed to the winner: the stakes slide out of the bowl and settle in front of them.
                        BetChip(amount: won, isWinnings: true)
                            .equatable()
                            .position(betPoint)
                            .transition(.laidDown(from: toPot, tilt: 0, reduceMotion: reduceMotion))
                    } else if seat.betThisRound > 0 {
                        // Pushed out from the seat; swept into the bowl when the betting round ends.
                        BetChip(amount: seat.betThisRound)
                            .equatable()
                            .position(betPoint)
                            .transition(reduceMotion ? AnyTransition.opacity
                                        : AnyTransition.asymmetric(
                                            insertion: .laidDown(from: CGSize(width: fromSeat.width * 0.5, height: fromSeat.height * 0.5),
                                                                 tilt: 0, reduceMotion: false),
                                            removal: .offset(toPot).combined(with: .scale(scale: 0.6)).combined(with: .opacity)))
                    }
                    if let center {
                        PokerSeatView(seat: seat, player: player(seat.playerID), width: layout.seatWidth,
                                      height: layout.seatHeight, highlight: winning, showsResult: showsResult,
                                      dealFrom: CGSize(width: deck.x - center.x, height: deck.y - center.y),
                                      dealDelay: Double(index) * 0.06,
                                      turnClock: seat.isActor ? view.timer.map { TurnClock(start: timerStart, seconds: $0.seconds) } : nil)
                            .equatable()
                            .position(x: center.x, y: center.y)
                    }
                }
            }
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: view.seats)
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: view.phase)
        }
    }

    /// The hand's result is on the table (winning hand highlighted, winnings moving to the winners).
    private var showsResult: Bool { view.phase == .handComplete || view.phase == .verifying }

    /// Before the first hand the board's place shows the table settings, so everyone sees what they are playing.
    private var showsSettings: Bool { view.phase == .waiting && view.handNumber == 0 && !view.isOver }

    private var potAccessibility: String {
        guard view.pot > 0 else { return "The pot is empty" }
        guard view.pots.count > 1 else { return "Pot \(view.pot)" }
        let parts = view.pots.enumerated().map { i, p in "\(i == 0 ? "main pot" : "side pot \(i)") \(p.amount)" }
        return "Pot \(view.pot): " + parts.joined(separator: ", ")
    }

    private func player(_ id: PlayerID) -> PlayerInfo {
        players.first { $0.id == id } ?? PlayerInfo(id: id, name: "Player")
    }
}

/// A turn's clock as this phone saw it start.
struct TurnClock: Equatable {
    let start: Date
    let seconds: Double
}

/// The pot's label beside the bowl ("Pot 340", with the main pot under it when there are side pots), then a
/// saucer for each side pot with its amount in the well. When the row is too narrow (an SE with two or more side
/// pots) the side pots' amounts move onto the label's second line and the saucers stay as plain saucers, then go.
struct PotLabel: View, Equatable {
    let pot: Int
    let pots: [HoldEm.PotView]

    var body: some View {
        if pot > 0 {
            ViewThatFits(in: .horizontal) {
                row(numbered: true)
                row(numbered: false)
                tag(listsSides: true)
            }
            .transition(.scale(scale: 0.85).combined(with: .opacity))
        }
    }

    private var sides: [Int] { pots.dropFirst().map(\.amount) }

    private func row(numbered: Bool) -> some View {
        HStack(spacing: 4) {
            tag(listsSides: !numbered)
            ForEach(Array(sides.prefix(3).enumerated()), id: \.offset) { _, amount in
                SaucerShape()
                    .frame(width: numbered ? 40 : 24, height: numbered ? 24 : 16)
                    .overlay {
                        if numbered {
                            Text("\(amount)")
                                .font(.caption2.weight(.heavy))
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .foregroundStyle(HoldEmLook.ink.color)
                                .padding(.horizontal, 5)
                                .offset(y: -1)
                        }
                    }
            }
        }
        .fixedSize()
    }

    private func tag(listsSides: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Pot \(pot)")
                .font(.subheadline.weight(.heavy))
                .contentTransition(.numericText(value: Double(pot)))
            if pots.count > 1, let main = pots.first {
                Text(listsSides ? "Main \(main.amount) · Side " + sides.map(String.init).joined(separator: ", ")
                                : "Main \(main.amount)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(HoldEmLook.inkSecondary.color)
            }
        }
        .fontDesign(.rounded)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .foregroundStyle(HoldEmLook.ink.color)
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .background(KitchenPalette.chalk.color, in: RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
                .strokeBorder(HoldEmLook.placematWeave.mixed(with: KitchenPalette.contact, amount: 0.15).color.opacity(0.8), lineWidth: 0.8)
        }
        .shadow(color: HoldEmLook.contact.color.opacity(0.18), radius: 1.5, y: 1)
        .accessibilityHidden(true)
    }
}

/// One opponent's placemat: cream woven cotton with a hem band in their colour, their avatar (with their colour
/// mark) and face-down cards (or their cards turned over at a showdown), name and a small stack of their stakes
/// with the count. Jar lids on the corners mark the dealer and the blinds; a badge on the top edge says their last
/// action, the hand they showed, or "thinking" on their turn. Their turn: the mat is lifted, the band is thicker and
/// runs down like a clock if the table has a turn timer, and the avatar glows. It always fills the same `width` x
/// `height`, so nothing moves when its text changes.
struct PokerSeatView: View, Equatable {
    let seat: HoldEm.SeatView
    let player: PlayerInfo
    let width: Double
    let height: Double
    let highlight: Set<Card>
    let showsResult: Bool
    /// From the seat to the deck: face-down cards are dealt from there.
    let dealFrom: CGSize
    /// Seats are dealt one after another, round the table.
    let dealDelay: Double
    /// The turn's clock while it is their turn on a timed table.
    let turnClock: TurnClock?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func == (a: PokerSeatView, b: PokerSeatView) -> Bool {
        a.seat == b.seat && a.player == b.player && a.width == b.width && a.height == b.height
            && a.highlight == b.highlight && a.showsResult == b.showsResult && a.dealFrom == b.dealFrom
            && a.dealDelay == b.dealDelay && a.turnClock == b.turnClock
    }

    private var isWinner: Bool { showsResult && (seat.won ?? 0) > 0 }
    private var isLifted: Bool { seat.isActor || isWinner }
    private var revealedCardSize: CardSize { CardSize(width: min(30, (width - 14) / 2)) }
    private var deep: Color { Color(buttonPaletteIndex: player.colorIndex) }
    private static let radius: CGFloat = 12

    var body: some View {
        VStack(spacing: 1) {
            ZStack {
                if let hand = seat.revealedHand {
                    // The showdown: their cards turn over where they lay.
                    HStack(spacing: 2) {
                        ForEach(Array(hand.enumerated()), id: \.element) { i, card in
                            HighlightedCard(card: card, size: revealedCardSize, isHighlighted: highlight.contains(card),
                                            isDimmed: showsResult && !highlight.isEmpty && !highlight.contains(card),
                                            flipDelay: Double(i) * 0.12)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        PlayerAvatarView(player: player, size: 18).offset(x: 7, y: 4)
                    }
                } else {
                    HStack(spacing: -12) {
                        PlayerAvatarView(player: player, size: 32, isHighlighted: seat.isActor)
                            .playerMark(colorIndex: player.colorIndex, avatarSize: 32)
                            .zIndex(1)
                        if seat.hasCards {
                            ZStack {
                                CardBackView(size: CardSize(width: 19)).rotationEffect(.degrees(-6))
                                CardBackView(size: CardSize(width: 19)).rotationEffect(.degrees(8)).offset(x: 6)
                            }
                            .frame(width: 30)
                            .transition(AnyTransition.laidDown(from: dealFrom, tilt: -20, reduceMotion: reduceMotion)
                                .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion)
                                    .delay(reduceMotion ? 0 : dealDelay)))
                        }
                    }
                }
            }
            .frame(height: 40)
            Text(player.name)
                .font(.caption.weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(HoldEmLook.ink.color)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(height: 14)
            HStack(spacing: 3) {
                if seat.chips > 0 && seat.status != .out && !seat.isGone {
                    StakeStackView(amount: seat.chips, width: 10)
                        .equatable()
                }
                Text(chipText)
                    .font(.caption2.weight(.bold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(seat.status == .allIn ? KitchenPalette.tomato.mixed(with: HoldEmLook.ink, amount: 0.25).color
                                     : HoldEmLook.ink.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentTransition(.numericText(value: Double(seat.chips)))
            }
            .frame(height: 15)
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 5)
        .frame(width: width, height: height)
        .background { mat }
        // A winner also gets the butter outline; whose turn it is never rests on colour alone (the lifted mat,
        // the thick band, the "thinking" badge and the line up top all say it).
        .selectionOutline(isWinner ? AppTheme.Accent.butter : nil, radius: Self.radius)
        .overlay(alignment: .top) { badge.offset(y: -HoldEmPresentation.seatBadgeAllowance) }
        // The jar lids sit on the top corners, over the badge's ends, so the dealer and the blinds always show.
        .overlay(alignment: .topTrailing) {
            if seat.isDealer { JarLidView(kind: .dealer, diameter: 19).offset(x: 8, y: -8) }
        }
        .overlay(alignment: .topLeading) {
            if seat.isBigBlind { JarLidView(kind: .bigBlind, diameter: 19).offset(x: -8, y: -8) }
            else if seat.isSmallBlind { JarLidView(kind: .smallBlind, diameter: 19).offset(x: -8, y: -8) }
        }
        .opacity(seat.status == .folded || seat.status == .out || seat.isGone || seat.isSittingOut ? 0.5 : 1)
        .shadow(color: HoldEmLook.contact.color.opacity(isLifted ? 0.22 : 0), radius: 8, y: 6)
        .scaleEffect(isLifted ? 1.05 : 1)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: isLifted)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(accessibilityText))
    }

    /// The placemat; on a timed turn its band runs down (redrawn four times a second, on this one seat only).
    @ViewBuilder private var mat: some View {
        if let clock = turnClock, clock.seconds > 0 {
            TimelineView(.periodic(from: clock.start, by: 0.25)) { timeline in
                let left = max(0, clock.seconds - timeline.date.timeIntervalSince(clock.start))
                PlacematBackground(band: deep, bandWidth: 4, drain: left / clock.seconds, radius: Self.radius)
                    .animation(.linear(duration: 0.25), value: left)
            }
        } else {
            PlacematBackground(band: deep, bandWidth: seat.isActor ? 4 : 2.5, radius: Self.radius)
        }
    }

    /// The thinking dots on their turn, the hand name at a showdown, otherwise their last action.
    @ViewBuilder private var badge: some View {
        if seat.isActor {
            Image(systemName: "ellipsis")
                .font(.caption.weight(.heavy))
                .symbolEffect(.variableColor.iterative, options: .repeating, isActive: !reduceMotion)
                .frame(width: 30, height: 18)
                .background(deep, in: .capsule)
                .foregroundStyle(Color.readableLabel(onButtonPaletteIndex: player.colorIndex))
                .accessibilityLabel(Text("thinking"))
                .transition(.scale.combined(with: .opacity))
        } else if let text = badgeText {
            let allIn = seat.status == .allIn && seat.revealedHand == nil
            Text(text)
                .font(.caption2.weight(.bold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 6)
                .frame(minHeight: 18)
                // The seat is a fixed size on the table: past this size the badge would only be cut off.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(isWinner ? AppTheme.Label.onButter : allIn ? AppTheme.Label.onTomato : HoldEmLook.ink.color)
                .background(isWinner ? AppTheme.Accent.butter : allIn ? AppTheme.Accent.tomato : KitchenPalette.chalk.color,
                            in: .capsule)
                .overlay {
                    Capsule().strokeBorder(HoldEmLook.placematWeave.mixed(with: KitchenPalette.contact, amount: 0.15).color,
                                           lineWidth: isWinner || allIn ? 0 : 0.8)
                }
                .shadow(color: HoldEmLook.contact.color.opacity(0.15), radius: 1, y: 1)
                // Offered the mat's width: a long hand name scales down rather than running into the next mat.
                .frame(maxWidth: max(30, width - 6))
                .id(text)
                // An all-in lands like a stamp; anything else just fades in.
                .transition(allIn && !reduceMotion ? AnyTransition.scale(scale: 1.35).combined(with: .opacity) : .opacity)
        }
    }

    /// The hand name at a showdown, otherwise the last action without its amount (that lies with the stakes).
    private var badgeText: String? {
        if seat.revealedHand != nil, let name = seat.handName { return HoldEmPresentation.shortHandName(name) }
        return HoldEmPresentation.shortAction(seat.lastAction)
    }

    private var chipText: String {
        if seat.isSittingOut { return "Sitting out" }
        if seat.isGone { return "Left" }
        if seat.status == .out { return seat.eliminatedInHand.map { "Out (hand \($0))" } ?? "Out" }
        if seat.status == .allIn { return "All-in" }
        return "\(seat.chips)"
    }

    private var accessibilityText: String {
        var parts = [player.name, chipText == "\(seat.chips)" ? "\(seat.chips) chips" : chipText]
        if seat.isDealer { parts.append("dealer") }
        if seat.isSmallBlind { parts.append("small blind") }
        if seat.isBigBlind { parts.append("big blind") }
        if seat.isActor { parts.append("to act") }
        if seat.status == .folded { parts.append("folded") }
        if let action = seat.lastAction { parts.append(action) }
        if let cards = seat.revealedHand { parts.append("shows " + cards.map(\.name).joined(separator: " and ")) }
        if let hand = seat.handName { parts.append(hand) }
        if let won = seat.won, won > 0 { parts.append("wins \(won)") }
        if let left = seat.rebuysLeft { parts.append(left == 1 ? "1 rebuy left" : "\(left) rebuys left") }
        return parts.joined(separator: ", ")
    }
}

/// A face-up card that can be lifted with a butter outline (part of a winning hand) or dimmed (not part of it).
/// With `flipDelay` it appears face down and turns over after that many seconds (a showdown reveal).
struct HighlightedCard: View {
    let card: Card
    let size: CardSize
    let isHighlighted: Bool
    let isDimmed: Bool
    var flipDelay: Double? = nil

    @State private var turned = false

    var body: some View {
        Group {
            if let flipDelay {
                CardFlipView(card: card, isFaceUp: turned, size: size, delay: flipDelay)
                    .onAppear { turned = true }
            } else {
                CardView(card: card, size: size)
            }
        }
        .overlay {
            if isHighlighted {
                RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
                    .strokeBorder(AppTheme.Accent.butter, lineWidth: max(2, size.width / 22))
                    .shadow(color: AppTheme.Accent.butter.opacity(0.6), radius: 4)
            }
        }
        .offset(y: isHighlighted ? -max(2, size.height * 0.06) : 0)
        .opacity(isDimmed ? 0.55 : 1)
        .animation(AppTheme.Motion.setDown, value: isHighlighted)
        .animation(.easeOut(duration: 0.3), value: isDimmed)
    }
}

/// The chopping board with the community cards laid on it. A card comes off the deck and is set down in its place
/// (a short slide, a small tilt that settles); the flop's three go down one after another.
struct BoardView: View {
    let cards: [Card]
    let cardSize: CardSize
    /// Cards in a winning hand (lifted and outlined while the result is up; the others dim).
    let highlight: Set<Card>
    let showsResult: Bool
    /// From each of the five places to the deck.
    let fromDeck: [CGSize]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            ChoppingBoard(cardWidth: cardSize.width)
            HStack(spacing: HoldEmPresentation.boardCardSpacing) {
                ForEach(0..<5, id: \.self) { i in
                    ZStack {
                        if i < cards.count {
                            HighlightedCard(card: cards[i], size: cardSize,
                                            isHighlighted: showsResult && highlight.contains(cards[i]),
                                            isDimmed: showsResult && !highlight.isEmpty && !highlight.contains(cards[i]))
                                .id(cards[i])
                                .transition(.asymmetric(
                                    insertion: AnyTransition.laidDown(from: fromDeck.indices.contains(i) ? fromDeck[i] : .zero,
                                                                      tilt: i % 2 == 0 ? -7 : 6, reduceMotion: reduceMotion)
                                        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion)
                                            .delay(reduceMotion || i >= 3 ? 0 : Double(i) * 0.14)),
                                    removal: .opacity))
                        }
                    }
                    .frame(width: cardSize.width, height: cardSize.height)
                }
            }
            .padding(.leading, HoldEmPresentation.boardPadLeading)
            .padding(.top, HoldEmPresentation.boardPadTop)
        }
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: cards)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(cards.isEmpty ? "No community cards yet"
                                 : "Board: \(cards.map(\.name).joined(separator: ", "))"))
    }
}
#endif
