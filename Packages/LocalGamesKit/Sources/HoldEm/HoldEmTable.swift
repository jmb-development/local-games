#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import Cards

/// The felt oval with every seat around it (this phone's seat at the bottom), bets in front of the seats and
/// the board plus pot in the middle.
struct PokerTableView: View {
    let view: HoldEm.PublicView
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        GeometryReader { geo in
            let felt = CGRect(origin: .zero, size: geo.size).insetBy(dx: 30, dy: 44)
            let seatRim = CGRect(origin: .zero, size: geo.size).insetBy(dx: 42, dy: 46)
            let spots = HoldEmPresentation.seatSpots(count: view.seats.count,
                                                     anchor: view.seats.firstIndex { $0.playerID == me })
            let center = CGPoint(x: felt.midX, y: felt.midY)
            ZStack {
                Ellipse()
                    .fill(Self.feltGradient)
                    .overlay { Ellipse().strokeBorder(Color(red: 0.36, green: 0.22, blue: 0.12), lineWidth: 10) }
                    .overlay { Ellipse().strokeBorder(Color.white.opacity(0.12), lineWidth: 1).padding(14) }
                    .frame(width: felt.width, height: felt.height)
                    .position(center)
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
                BoardView(cards: view.community, pot: view.pot, pots: view.pots, players: players,
                          cardSize: CardSize(width: min(62, max(36, (felt.width - 40) / 5.6))))
                    .position(center)
                ForEach(Array(view.seats.enumerated()), id: \.element.playerID) { index, seat in
                    let spot = spots.indices.contains(index) ? spots[index] : HoldEmPresentation.Spot(x: 0.5, y: 1)
                    let point = CGPoint(x: seatRim.minX + CGFloat(spot.x) * seatRim.width,
                                        y: seatRim.minY + CGFloat(spot.y) * seatRim.height)
                    if seat.betThisRound > 0 {
                        BetChip(amount: seat.betThisRound)
                            .position(x: point.x + (center.x - point.x) * 0.45, y: point.y + (center.y - point.y) * 0.45)
                            .transition(.scale.combined(with: .opacity))
                    }
                    PokerSeatView(seat: seat, player: player(seat.playerID), isMe: seat.playerID == me)
                        .position(point)
                }
            }
            .animation(.snappy, value: view.seats)
        }
        .frame(minHeight: 300)
    }

    private func player(_ id: PlayerID) -> PlayerInfo {
        players.first { $0.id == id } ?? PlayerInfo(id: id, name: "Player")
    }

    static let feltGradient = RadialGradient(colors: [Color(red: 0.11, green: 0.55, blue: 0.34),
                                                      Color(red: 0.04, green: 0.33, blue: 0.21)],
                                             center: .center, startRadius: 10, endRadius: 260)
}

/// One seat: avatar (glowing when acting), name, chips, the last action and the cards it holds.
struct PokerSeatView: View {
    let seat: HoldEm.SeatView
    let player: PlayerInfo
    let isMe: Bool

    var body: some View {
        VStack(spacing: 2) {
            PlayerAvatarView(player: player, size: 40, isHighlighted: seat.isActor)
                .overlay(alignment: .bottomTrailing) {
                    if seat.isDealer { DealerButton().offset(x: 7, y: 5) }
                }
                .overlay(alignment: .topLeading) { blindTag }
            Text(isMe ? "You" : player.name)
                .font(.caption.weight(.bold))
                .fontDesign(.rounded)
                .lineLimit(1)
            Text(chipText)
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .contentTransition(.numericText(value: Double(seat.chips)))
            cards
            if let action = seat.lastAction, seat.revealedHand == nil {
                Text(action)
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color(player: player).opacity(0.25), in: .capsule)
                    .transition(.opacity)
            }
        }
        .frame(width: 78)
        .padding(.vertical, 5)
        .glassEffect(seat.isActor ? Glass.regular.tint(Color(player: player).opacity(0.45)) : Glass.regular,
                     in: .rect(cornerRadius: 16))
        .opacity(seat.status == .folded || seat.status == .out ? 0.45 : 1)
        .scaleEffect(seat.isActor ? 1.06 : 1)
        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: seat.isActor)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(accessibilityText))
    }

    @ViewBuilder private var cards: some View {
        if let hand = seat.revealedHand {
            HStack(spacing: 2) {
                ForEach(hand, id: \.self) { CardView(card: $0, size: .small) }
            }
            .transition(.scale.combined(with: .opacity))
        } else if seat.hasCards && !isMe {
            HStack(spacing: -22) {
                CardBackView(size: .small)
                CardBackView(size: .small).rotationEffect(.degrees(8))
            }
            .scaleEffect(0.7)
            .frame(height: 40)
        }
    }

    @ViewBuilder private var blindTag: some View {
        if seat.isSmallBlind || seat.isBigBlind {
            Text(seat.isBigBlind ? "BB" : "SB")
                .font(.system(size: 9, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Color(paletteIndex: seat.isBigBlind ? 4 : 1), in: .capsule)
                .offset(x: -8, y: -4)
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
        var parts = [isMe ? "You" : player.name, chipText == "\(seat.chips)" ? "\(seat.chips) chips" : chipText]
        if seat.isDealer { parts.append("dealer") }
        if seat.isActor { parts.append("to act") }
        if seat.status == .folded { parts.append("folded") }
        if let action = seat.lastAction { parts.append(action) }
        if let hand = seat.handName { parts.append(hand) }
        return parts.joined(separator: ", ")
    }
}

/// The five community card slots and the pot.
struct BoardView: View {
    let cards: [Card]
    let pot: Int
    let pots: [HoldEm.PotView]
    let players: [PlayerInfo]
    let cardSize: CardSize

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(0..<5, id: \.self) { i in
                    if i < cards.count {
                        CardView(card: cards[i], size: cardSize)
                            .id(cards[i])
                            .transition(.asymmetric(insertion: .scale(scale: 0.6).combined(with: .opacity),
                                                    removal: .opacity))
                    } else {
                        CardSlotView(size: cardSize)
                    }
                }
            }
            if pot > 0 {
                VStack(spacing: 2) {
                    Label("Pot \(pot)", systemImage: "circle.circle.fill")
                        .font(.subheadline.weight(.heavy))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(pot)))
                    if pots.count > 1 {
                        Text(potsText)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .glassEffect(Glass.regular.tint(Color.black.opacity(0.25)), in: .capsule)
                .transition(.opacity)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(cards.isEmpty ? "No community cards yet. Pot \(pot)"
                                 : "Board: \(cards.map(\.name).joined(separator: ", ")). Pot \(pot)"))
    }

    private var potsText: String {
        pots.enumerated().map { i, p in "\(i == 0 ? "Main" : "Side \(i)") \(p.amount)" }.joined(separator: " · ")
    }
}

/// Chips a seat has bet this round.
struct BetChip: View {
    let amount: Int

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "circle.circle.fill")
                .foregroundStyle(Color(paletteIndex: 3))
            Text("\(amount)")
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(amount)))
        }
        .font(.caption.weight(.heavy))
        .fontDesign(.rounded)
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.black.opacity(0.45), in: .capsule)
        .accessibilityLabel(Text("Bet \(amount)"))
    }
}

/// The dealer button.
struct DealerButton: View {
    var body: some View {
        Text("D")
            .font(.system(size: 10, weight: .black, design: .rounded))
            .foregroundStyle(.black)
            .frame(width: 18, height: 18)
            .background(Color.white, in: .circle)
            .overlay { Circle().strokeBorder(Color.black.opacity(0.3), lineWidth: 1) }
            .accessibilityLabel(Text("Dealer"))
    }
}
#endif
