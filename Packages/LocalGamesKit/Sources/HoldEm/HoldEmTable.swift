#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import Cards

/// The table: a woven cloth on a wooden kitchen table, with every opponent in an arc along the top, their bets
/// under them and the board plus pot below. My own seat is the hand row under the table (see `MyHandRow`), so
/// nothing on the cloth can cover a community card or a revealed hand. Everything is placed by
/// `HoldEmPresentation.tableLayout`, which sizes the board from the room left over, from an iPhone SE up to a Pro
/// Max. Before the first hand the board's place shows the table settings.
struct PokerTableView: View {
    let view: HoldEm.PublicView
    let players: [PlayerInfo]
    let me: PlayerID
    var isHost = false
    /// Opens the table settings (the card on the cloth before the first hand is a button for it).
    var onSettings: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let layout = HoldEmPresentation.tableLayout(width: geo.size.width, height: geo.size.height,
                                                        count: view.seats.count,
                                                        anchor: view.seats.firstIndex { $0.playerID == me })
            let board = CGPoint(x: layout.boardCenter.x, y: layout.boardCenter.y)
            let winning = HoldEmPresentation.winningCards(seats: view.seats, board: view.community)
            // The table starts a little above the cloth, so the opponents sit at its far edge like chairs pulled up.
            let tableTop = max(0, layout.feltTop - 16)
            let tableHeight = max(0, geo.size.height - tableTop)
            ZStack {
                KitchenTableTop()
                    .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
                    .frame(width: geo.size.width + 12, height: tableHeight)
                    .position(x: geo.size.width / 2, y: tableTop + tableHeight / 2)
                TableCloth()
                    .frame(width: max(0, geo.size.width - 8), height: max(0, tableHeight - 14))
                    .compositingGroup()
                    .shadow(color: AppTheme.Shadow.warm.opacity(0.4), radius: 5, y: 3)
                    .position(x: geo.size.width / 2, y: tableTop + tableHeight / 2)
                if showsSettings {
                    let area = layout.boardArea
                    Button { onSettings?() } label: {
                        TableSettingsCard(settings: view.tableSettings, isHost: isHost)
                    }
                    .buttonStyle(.pressable)
                    .disabled(onSettings == nil)
                    .accessibilityHint(Text("Shows the table settings"))
                        .frame(maxWidth: min(360, area.maxX - area.minX), maxHeight: max(0, area.maxY - area.minY - 8))
                        .position(x: (area.minX + area.maxX) / 2, y: (area.minY + area.maxY) / 2)
                        .transition(.opacity)
                } else {
                    BoardView(cards: view.community, pot: view.pot, pots: view.pots,
                              cardSize: CardSize(width: layout.boardCardWidth),
                              highlight: winning, showsResult: showsResult)
                        .position(board)
                        .transition(.opacity)
                }
                ForEach(Array(view.seats.enumerated()), id: \.element.playerID) { index, seat in
                    let bet = layout.betPoints.indices.contains(index) ? layout.betPoints[index] : layout.boardCenter
                    let betPoint = CGPoint(x: bet.x, y: bet.y)
                    // Toward the pot: bets slide in when a round ends, winnings slide out of it at the end. The
                    // spring's one small overshoot is the chips' weight settling.
                    let toPot = CGSize(width: board.x - betPoint.x, height: board.y - betPoint.y)
                    if let won = seat.won, won > 0, showsResult {
                        BetChip(amount: won, isWinnings: true)
                            .position(betPoint)
                            .transition(reduceMotion ? AnyTransition.opacity
                                        : AnyTransition.asymmetric(insertion: .offset(toPot).combined(with: .opacity),
                                                                   removal: .opacity))
                    } else if seat.betThisRound > 0 {
                        BetChip(amount: seat.betThisRound)
                            .position(betPoint)
                            .transition(reduceMotion ? AnyTransition.opacity
                                        : AnyTransition.asymmetric(insertion: .offset(y: -10).combined(with: .opacity),
                                                      removal: .offset(toPot).combined(with: .scale(scale: 0.7))
                                                          .combined(with: .opacity)))
                    }
                    if let center = layout.seatCenters.indices.contains(index) ? layout.seatCenters[index] : nil {
                        PokerSeatView(seat: seat, player: player(seat.playerID), width: layout.seatWidth,
                                      height: layout.seatHeight, highlight: winning, showsResult: showsResult,
                                      dealFrom: CGSize(width: board.x - center.x, height: board.y - center.y))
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

    private func player(_ id: PlayerID) -> PlayerInfo {
        players.first { $0.id == id } ?? PlayerInfo(id: id, name: "Player")
    }
}

/// One opponent on a cream crockery plate: avatar (with their colour mark) and their face-down cards (or their
/// revealed cards at a showdown), name and chips, with a badge on the top edge for their last action, the hand
/// they showed, or a "thinking" indicator on their turn. Their turn: raised, a butter glow and a 2 pt outline in
/// their deep colour. It always fills the same `width` x `height`, so nothing moves when its text changes.
struct PokerSeatView: View {
    let seat: HoldEm.SeatView
    let player: PlayerInfo
    let width: Double
    let height: Double
    let highlight: Set<Card>
    let showsResult: Bool
    /// From the seat to the board: face-down cards fly in from there when they are dealt.
    let dealFrom: CGSize

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isWinner: Bool { showsResult && (seat.won ?? 0) > 0 }
    private var revealedCardSize: CardSize { CardSize(width: min(31, (width - 10) / 2)) }
    private var deep: Color { Color(buttonPaletteIndex: player.colorIndex) }
    private static let radius = AppTheme.Radius.tile

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                if let hand = seat.revealedHand {
                    HStack(spacing: 2) {
                        ForEach(hand, id: \.self) { card in
                            HighlightedCard(card: card, size: revealedCardSize, isHighlighted: highlight.contains(card),
                                            isDimmed: showsResult && !highlight.isEmpty && !highlight.contains(card))
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        PlayerAvatarView(player: player, size: 18).offset(x: 6, y: 4)
                    }
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
                } else {
                    HStack(spacing: -12) {
                        PlayerAvatarView(player: player, size: 34, isHighlighted: seat.isActor)
                            .playerMark(colorIndex: player.colorIndex, avatarSize: 34)
                            .zIndex(1)
                        if seat.hasCards {
                            ZStack {
                                CardBackView(size: CardSize(width: 20)).rotationEffect(.degrees(-6))
                                CardBackView(size: CardSize(width: 20)).rotationEffect(.degrees(8)).offset(x: 6)
                            }
                            .frame(width: 30)
                            .transition(reduceMotion ? AnyTransition.opacity
                                        : AnyTransition.offset(dealFrom).combined(with: .opacity))
                        }
                    }
                    // Top corners: the blind tag left, the dealer button right (the bottom corners hold the
                    // computer badge and the colour mark).
                    .overlay(alignment: .topTrailing) {
                        if seat.isDealer { DealerButton().offset(x: 6, y: -4) }
                    }
                    .overlay(alignment: .topLeading) { blindTag }
                }
            }
            .frame(height: 44)
            Text(player.name)
                .font(.caption.weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(height: 15)
            Text(chipText)
                .font(.caption2.weight(.semibold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(AppTheme.Ink.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .contentTransition(.numericText(value: Double(seat.chips)))
                .frame(height: 14)
        }
        .padding(.horizontal, 4)
        .frame(width: width, height: height)
        .cardSurface(radius: Self.radius, raised: seat.isActor || isWinner, elevation: .contact)
        // Current turn: the avatar's butter ring plus the player's deep outline, so the turn never depends on
        // colour alone (the outline, the "thinking" badge and the line up top all say it).
        .selectionOutline(outline, radius: Self.radius)
        .overlay(alignment: .top) { badge.offset(y: -HoldEmPresentation.seatBadgeAllowance) }
        .opacity(seat.status == .folded || seat.status == .out ? 0.5 : 1)
        .scaleEffect(seat.isActor || isWinner ? 1.05 : 1)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: seat.isActor)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(accessibilityText))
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
            Text(text)
                .font(.caption2.weight(.bold))
                .fontDesign(.rounded)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 6)
                .frame(minHeight: 18)
                // The seat is a fixed size on the cloth: past this size the badge would only be cut off.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(isWinner ? AppTheme.Label.onButter : AppTheme.Ink.primary)
                .background(isWinner ? AppTheme.Accent.butter : AppTheme.Surface.raised, in: .capsule)
                .overlay { Capsule().strokeBorder(AppTheme.Line.hairline, lineWidth: isWinner ? 0 : AppTheme.Stroke.hairline) }
                .transition(.opacity)
        }
    }

    private var outline: Color? {
        if seat.isActor { return deep }
        return isWinner ? AppTheme.Accent.butter : nil
    }

    private var badgeText: String? {
        if seat.revealedHand != nil, let name = seat.handName { return HoldEmPresentation.shortHandName(name) }
        return seat.lastAction
    }

    @ViewBuilder private var blindTag: some View {
        if seat.isSmallBlind || seat.isBigBlind {
            BlindTag(isBig: seat.isBigBlind).offset(x: -6, y: -4)
        }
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
struct HighlightedCard: View {
    let card: Card
    let size: CardSize
    let isHighlighted: Bool
    let isDimmed: Bool

    var body: some View {
        CardView(card: card, size: size)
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

/// The five community card places and the pot under them.
struct BoardView: View {
    let cards: [Card]
    let pot: Int
    let pots: [HoldEm.PotView]
    let cardSize: CardSize
    /// Cards in a winning hand (lifted and outlined while the result is up; the others dim).
    let highlight: Set<Card>
    let showsResult: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: HoldEmPresentation.boardGap) {
            HStack(spacing: HoldEmPresentation.boardCardSpacing) {
                ForEach(0..<5, id: \.self) { i in
                    if i < cards.count {
                        HighlightedCard(card: cards[i], size: cardSize,
                                        isHighlighted: showsResult && highlight.contains(cards[i]),
                                        isDimmed: showsResult && !highlight.isEmpty && !highlight.contains(cards[i]))
                            .id(cards[i])
                            // Dealt onto the cloth: a short drop from above that settles (Motion.setDown).
                            .transition(reduceMotion ? AnyTransition.opacity
                                        : AnyTransition.asymmetric(insertion: .scale(scale: 0.85).combined(with: .opacity)
                                                                       .combined(with: .offset(y: -14)),
                                                                   removal: .opacity))
                    } else {
                        ClothCardSlot(size: cardSize)
                    }
                }
            }
            ZStack {
                if pot > 0 {
                    HStack(spacing: 6) {
                        ChipStackView(amount: pot, width: 18)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Pot \(pot)")
                                .font(.subheadline.weight(.heavy))
                                .monospacedDigit()
                                .contentTransition(.numericText(value: Double(pot)))
                            if pots.count > 1 {
                                Text(potsText)
                                    .font(.caption2.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(AppTheme.Ink.secondary)
                            }
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    }
                    .fontDesign(.rounded)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .padding(.leading, 6)
                    .padding(.trailing, 12)
                    .frame(height: HoldEmPresentation.potHeight)
                    .hudSolid(in: Capsule())
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .frame(height: HoldEmPresentation.potHeight)
        }
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: cards)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: pot)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(cards.isEmpty ? "No community cards yet. Pot \(pot)"
                                 : "Board: \(cards.map(\.name).joined(separator: ", ")). Pot \(pot)"))
    }

    private var potsText: String {
        pots.enumerated().map { i, p in "\(i == 0 ? "Main" : "Side \(i)") \(p.amount)" }.joined(separator: " · ")
    }
}
#endif
