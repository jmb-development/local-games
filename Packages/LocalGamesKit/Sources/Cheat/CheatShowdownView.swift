#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import Cards

/// Someone called Cheat: the table dims and a cream card is set down over it. On it, who claimed what; the
/// challenged cards, which turn over one by one, each stamped true or false; then the verdict in serif ("Bluff" in
/// tomato, "Truth" in sage) and who takes the pile. Haptics only for me: a heavy knock when I take the pile,
/// success when the reveal proves me right.
struct ShowdownOverlay: View {
    let showdown: Cheat.Showdown
    /// The rank that was claimed.
    let claimed: Rank
    /// Who made the play being judged.
    let player: PlayerInfo?
    let me: PlayerID
    let myColorIndex: Int
    let names: [PlayerID: String]
    /// The table's size, so the cards and the card fit an SE.
    let room: CGSize

    @State private var revealed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var caught: Bool { showdown.liar != nil }
    private var verdictColor: Color { caught ? CheatLook.bluff : CheatLook.truth }
    /// Seconds between one card turning and the next.
    private static let stagger = 0.18
    /// A beat of suspense before the first card turns.
    private static let suspense = 0.3

    /// The revealed cards' width: up to medium, smaller when the table is short (the card's other rows take about
    /// 190 pt) or narrow (four cards and their gaps across the card's inner width).
    private var cardSize: CardSize {
        let n = CGFloat(Swift.max(1, showdown.revealed.count))
        let byHeight = (room.height - 190) / CardSize.aspectRatio
        let byWidth = (Swift.min(380, room.width) - 2 * AppTheme.Spacing.l - 2 * AppTheme.Spacing.s - (n - 1) * 10) / n
        return CardSize(width: Swift.min(62, Swift.max(36, Swift.min(byHeight, byWidth))).rounded(.down))
    }

    var body: some View {
        ZStack {
            // The table dims under the card (warm, never black).
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AppTheme.Shadow.warm.opacity(0.32))
                .accessibilityHidden(true)
            panel
            if caught && showdown.caller == me {
                ConfettiView(count: 40, seed: UInt64(showdown.pileSize),
                             colors: [Color(paletteIndex: myColorIndex), AppTheme.Accent.butter, KitchenPalette.chalk.color])
                    .allowsHitTesting(false)
            }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(Int(Self.suspense * 1000)))
            revealed = true
        }
        .sensoryFeedback(trigger: revealed) { _, isRevealed in
            guard isRevealed else { return nil }
            if showdown.takesPile == me { return .impact(weight: .heavy) }
            if showdown.caller == me || player?.id == me { return .success }
            return nil
        }
    }

    private var panel: some View {
        VStack(spacing: AppTheme.Spacing.s) {
            HStack(spacing: AppTheme.Spacing.xs) {
                if let player {
                    PlayerAvatarView(player: player, size: 24)
                }
                Text(claimText)
                    .font(.subheadline.weight(.semibold))
                    .fontDesign(.rounded)
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            HStack(spacing: 10) {
                ForEach(showdown.revealed.indices, id: \.self) { i in
                    let card = showdown.revealed[i]
                    RevealedCard(card: card, isHonest: card.rank == claimed, isRevealed: revealed,
                                 delay: Double(i) * Self.stagger, size: cardSize)
                }
            }
            .padding(.vertical, AppTheme.Spacing.xxs)

            Text(CheatText.verdictTitle(showdown))
                .textRole(.displayLarge)
                .foregroundStyle(verdictColor)
                .scaleEffect(revealed || reduceMotion ? 1 : 0.7)
                .opacity(revealed ? 1 : 0)
                .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion)
                            .delay(verdictDelay), value: revealed)

            Text(CheatText.verdictDetail(showdown, player: player?.id, me: me, names: names))
                .font(.headline)
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(revealed ? 1 : 0)
                .animation(.easeOut(duration: 0.3).delay(verdictDelay + 0.1), value: revealed)
        }
        .padding(.horizontal, AppTheme.Spacing.l)
        .padding(.vertical, AppTheme.Spacing.m)
        .frame(maxWidth: 380)
        .cardSurface(radius: AppTheme.Radius.sheet, raised: true, elevation: .lifted)
        // The verdict's colour as a thin band along the card's top edge, once it is known.
        .overlay(alignment: .top) {
            Capsule()
                .fill(verdictColor)
                .frame(width: 56, height: 4)
                .padding(.top, AppTheme.Spacing.xs)
                .opacity(revealed ? 1 : 0)
                .animation(.easeOut(duration: 0.25).delay(verdictDelay), value: revealed)
        }
        .padding(.horizontal, AppTheme.Spacing.s)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var claimText: String { "Claimed " + CheatText.claim(count: showdown.revealed.count, rank: claimed) }

    /// The verdict lands just after the last card has turned.
    private var verdictDelay: Double {
        Double(Swift.max(0, showdown.revealed.count - 1)) * Self.stagger + 0.35
    }
}

/// One challenged card: turns over (after `delay`) and is then stamped with a check (it is the claimed rank) or a
/// cross (a bluff); a bluff card also dips a little, a true one sits up.
struct RevealedCard: View {
    let card: Card
    /// True when the card really is the claimed rank.
    let isHonest: Bool
    let isRevealed: Bool
    let delay: Double
    let size: CardSize

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        CardFlipView(card: card, isFaceUp: isRevealed, size: size, delay: delay)
            .overlay(alignment: .topTrailing) {
                Image(systemName: isHonest ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.system(size: Swift.max(18, size.width * 0.36), weight: .bold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(KitchenPalette.chalk.color, isHonest ? CheatLook.truth : CheatLook.bluff)
                    .shadow(color: AppTheme.Shadow.warm.opacity(0.3), radius: 2, x: 0, y: 1)
                    .offset(x: 8, y: -8)
                    .scaleEffect(isRevealed ? 1 : 0.2)
                    .opacity(isRevealed ? 1 : 0)
                    .animation(AppTheme.Motion.resolved(AppTheme.Motion.hop, reduceMotion: reduceMotion)
                                .delay(delay + 0.3), value: isRevealed)
            }
            .offset(y: isRevealed && !reduceMotion ? (isHonest ? -3 : 3) : 0)
            .animation(AppTheme.Motion.setDown.delay(delay + 0.3), value: isRevealed)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(isRevealed ? card.name + (isHonest ? ", true" : ", a bluff") : "Face-down card"))
    }
}
#endif
