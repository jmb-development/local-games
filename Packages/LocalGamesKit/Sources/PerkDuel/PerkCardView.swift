#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Colours for perk rarity and kind (spec §2.6). No emojis anywhere.
enum PerkStyle {
    static let uncommon = Color(red: 0x3F / 255, green: 0xA3 / 255, blue: 0x4D / 255)
    static let rare = Color(red: 0x2F / 255, green: 0x7D / 255, blue: 0xE1 / 255)
    static let legendary = Color(red: 0xE3 / 255, green: 0xA2 / 255, blue: 0x1A / 255)
    /// Trade-off downsides.
    static let downside = Color(red: 0.92, green: 0.33, blue: 0.16)

    static func rarityColor(_ r: PerkDuel.Rarity) -> Color {
        switch r {
        case .common: return Color.secondary
        case .uncommon: return uncommon
        case .rare: return rare
        case .legendary: return legendary
        }
    }

    /// Border width (0 = no border).
    static func borderWidth(_ r: PerkDuel.Rarity) -> CGFloat {
        switch r {
        case .common: return 0
        case .uncommon: return 2
        case .rare: return 2.5
        case .legendary: return 3
        }
    }

    /// Background wash opacity in the rarity colour.
    static func wash(_ r: PerkDuel.Rarity) -> Double {
        switch r {
        case .rare: return 0.08
        case .legendary: return 0.10
        default: return 0
        }
    }

    static func kindColor(_ k: PerkDuel.PerkKind) -> Color {
        switch k {
        case .stat: return .orange
        case .behaviour: return .purple
        case .tradeoff: return .teal
        }
    }
}

/// One perk as a big tappable card: kind disc, title with kind chip, rarity label, stack level, blurb and (for
/// trade-offs) the downside in red-orange. The border and wash show the rarity.
struct PerkCard: View {
    let perk: PerkDuel.Perk
    let isChosen: Bool
    let tint: Color
    /// Copies already held (shows the stack level when `maxStacks` > 1).
    var held: Int = 0
    /// Smaller cards for a five-card Rain Check break.
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var corner: CGFloat { compact ? 16 : 20 }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: corner, style: .continuous) }

    var body: some View {
        let rarity = perk.rarity
        HStack(spacing: compact ? 10 : 14) {
            Image(systemName: perk.symbol)
                .font(.system(size: compact ? 21 : 28, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: compact ? 42 : 56, height: compact ? 42 : 56)
                .background(Circle().fill(PerkStyle.kindColor(perk.kind)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: compact ? 2 : 3) {
                HStack(spacing: 6) {
                    Text(perk.title)
                        .font((compact ? Font.subheadline : Font.headline).weight(.heavy))
                        .fontDesign(.rounded)
                        .lineLimit(1)
                    Text(perk.kind.label)
                        .font(.caption2.weight(.black))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(PerkStyle.kindColor(perk.kind).opacity(0.18)))
                    Spacer(minLength: 4)
                    Text(rarity.label)
                        .font(.caption2.weight(.black))
                        .foregroundStyle(PerkStyle.rarityColor(rarity))
                }
                if held > 0 && perk.maxStacks > 1 {
                    StackLevel(held: held, maxStacks: perk.maxStacks, tint: tint)
                }
                Text(perk.blurb)
                    .font(compact ? .footnote : .subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let downside = perk.downside {
                    Label {
                        Text(downside)
                    } icon: {
                        Image(systemName: "minus.circle.fill")
                    }
                    .font((compact ? Font.footnote : Font.subheadline).weight(.semibold))
                    .foregroundStyle(PerkStyle.downside)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            if isChosen {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(tint)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(compact ? 9 : 12)
        .frame(maxWidth: .infinity, minHeight: compact ? 68 : 84, alignment: .leading)
        .background {
            ZStack {
                shape.fill(Color.primary.opacity(0.06))
                if PerkStyle.wash(rarity) > 0 { shape.fill(PerkStyle.rarityColor(rarity).opacity(PerkStyle.wash(rarity))) }
            }
        }
        .overlay { rarityBorder(rarity) }
        .overlay {
            if isChosen { shape.strokeBorder(tint, lineWidth: 3) }
        }
        .contentShape(.rect(cornerRadius: corner))
        .scaleEffect(isChosen ? 1.02 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isChosen)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private func rarityBorder(_ rarity: PerkDuel.Rarity) -> some View {
        let width = PerkStyle.borderWidth(rarity)
        if rarity == .legendary && !reduceMotion {
            // A slow sweep of light round the amber border.
            TimelineView(.animation) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let degrees = t.truncatingRemainder(dividingBy: 4) / 4 * 360
                shape.strokeBorder(
                    AngularGradient(gradient: Gradient(colors: [PerkStyle.legendary, PerkStyle.legendary.opacity(0.55),
                                                                Color.white, PerkStyle.legendary]),
                                    center: .center, angle: .degrees(degrees)),
                    lineWidth: width)
            }
            .allowsHitTesting(false)
        } else if width > 0 {
            shape.strokeBorder(PerkStyle.rarityColor(rarity), lineWidth: width)
        }
    }
}

/// A row of small capsules: the stacks held filled, the next one outlined in the player tint.
struct StackLevel: View {
    let held: Int
    let maxStacks: Int
    let tint: Color

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<maxStacks, id: \.self) { k in
                Capsule()
                    .fill(k < held ? tint : Color.clear)
                    .overlay {
                        Capsule().strokeBorder(k == held ? tint : Color.secondary.opacity(k < held ? 0 : 0.35),
                                               lineWidth: 1.5)
                    }
                    .frame(width: 14, height: 5)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Level \(min(held + 1, maxStacks)) of \(maxStacks)"))
    }
}
#endif
