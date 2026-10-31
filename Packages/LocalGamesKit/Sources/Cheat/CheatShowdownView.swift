#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import Cards

/// Shown while someone has called Cheat: the challenged cards flip face up one by one, each marked true or
/// false, under a big BLUFF! / TRUTH! verdict and a line saying who takes the pile.
struct ShowdownOverlay: View {
    let showdown: Cheat.Showdown
    /// The rank that was claimed.
    let claimed: Rank
    /// Who made the play being judged.
    let player: PlayerID?
    let me: PlayerID
    let names: [PlayerID: String]
    @State private var flipped = false

    private var caught: Bool { showdown.liar != nil }
    private var verdictColor: Color { Color(paletteIndex: caught ? 0 : 2) }

    var body: some View {
        ZStack {
            if caught && showdown.caller == me {
                ConfettiView(count: 70, seed: UInt64(showdown.pileSize))
            }
            panel
        }
        .task {
            // A beat of suspense before the cards turn over.
            try? await Task.sleep(for: .milliseconds(250))
            flipped = true
        }
        .sensoryFeedback(trigger: flipped) { _, isFlipped in
            guard isFlipped else { return nil }
            if showdown.takesPile == me { return .error }
            if showdown.caller == me || player == me { return .success }
            return nil
        }
    }

    private var panel: some View {
        VStack(spacing: 14) {
            Text(CheatText.verdictTitle(showdown))
                .font(.system(size: 46, weight: .black, design: .rounded))
                .foregroundStyle(verdictColor)
                .scaleEffect(flipped ? 1 : 0.4)
                .opacity(flipped ? 1 : 0)
                .animation(.spring(response: 0.45, dampingFraction: 0.55).delay(revealDelay), value: flipped)

            Text(claimText)
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                ForEach(showdown.revealed.indices, id: \.self) { i in
                    let card = showdown.revealed[i]
                    FlipCardView(card: card, isFaceUp: flipped, isHonest: card.rank == claimed)
                        .animation(.spring(response: 0.55, dampingFraction: 0.75).delay(Double(i) * 0.18),
                                   value: flipped)
                }
            }
            .padding(.vertical, 6)

            Text(CheatText.verdictDetail(showdown, player: player, me: me, names: names))
                .font(.headline)
                .fontDesign(.rounded)
                .multilineTextAlignment(.center)
                .opacity(flipped ? 1 : 0)
                .animation(.easeOut(duration: 0.3).delay(revealDelay), value: flipped)
        }
        .padding(22)
        .frame(maxWidth: 380)
        .glassEffect(.regular.tint(verdictColor.opacity(0.18)), in: .rect(cornerRadius: 32))
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var claimText: String { "Claimed " + CheatText.claim(count: showdown.revealed.count, rank: claimed) }

    /// The verdict lands just after the last card has turned.
    private var revealDelay: Double { Double(showdown.revealed.count) * 0.18 + 0.2 }
}

/// A card that turns from its back to its face around the vertical axis, with a check or cross symbol once face up.
struct FlipCardView: View {
    let card: Card
    let isFaceUp: Bool
    /// True when the card really is the claimed rank.
    let isHonest: Bool
    var size: CardSize = .medium

    var body: some View {
        ZStack {
            CardBackView(size: size)
                .rotation3DEffect(.degrees(isFaceUp ? 180 : 0), axis: (x: 0, y: 1, z: 0))
                .opacity(isFaceUp ? 0 : 1)
            CardView(card: card, size: size)
                .rotation3DEffect(.degrees(isFaceUp ? 0 : -180), axis: (x: 0, y: 1, z: 0))
                .opacity(isFaceUp ? 1 : 0)
        }
        .overlay(alignment: .topTrailing) {
            Image(systemName: isHonest ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.title2)
                .symbolRenderingMode(.palette)
                .foregroundStyle(Color.white, Color(paletteIndex: isHonest ? 2 : 0))
                .offset(x: 8, y: -8)
                .scaleEffect(isFaceUp ? 1 : 0.2)
                .opacity(isFaceUp ? 1 : 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spokenLabel))
    }

    private var spokenLabel: String {
        guard isFaceUp else { return "Face-down card" }
        return card.name + (isHonest ? ", true" : ", a bluff")
    }
}
#endif
