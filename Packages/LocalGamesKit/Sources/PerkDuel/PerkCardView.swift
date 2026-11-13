#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Colours for perk rarity and kind (Warm Kitchen: rarity climbs through ink, terracotta and butter rather than
/// new hues; the kind disc uses the brand accents). No emojis anywhere.
enum PerkStyle {
    /// Trade-off downsides.
    static let downside = AppTheme.Accent.tomato

    static func rarityColor(_ r: PerkDuel.Rarity) -> Color {
        switch r {
        case .common: return AppTheme.Ink.tertiary
        case .uncommon: return AppTheme.Ink.secondary
        case .rare: return AppTheme.Accent.terracotta
        case .legendary: return legendaryEdge
        }
    }

    /// Legendary borders and chip outlines: deep ochre in light mode (butter on cream is about 1.7:1), butter in dark.
    static let legendaryEdge = DuelPalette.legendary.color

    /// Border width (hairline for common).
    static func borderWidth(_ r: PerkDuel.Rarity) -> CGFloat {
        switch r {
        case .common: return AppTheme.Stroke.hairline
        case .uncommon: return 1.5
        case .rare: return 2
        case .legendary: return 3
        }
    }

    /// Background wash opacity in the rarity colour (legendary cards sit on a warm butter wash).
    static func wash(_ r: PerkDuel.Rarity) -> Double {
        switch r {
        case .rare: return 0.06
        case .legendary: return 0.16
        default: return 0
        }
    }

    /// The kind disc's fill and symbol colour.
    static func kindColor(_ k: PerkDuel.PerkKind) -> Color {
        switch k {
        case .stat: return AppTheme.Accent.duckEgg
        case .behaviour: return AppTheme.Accent.sage
        case .tradeoff: return AppTheme.Accent.tomato
        }
    }

    static func kindSymbolColor(_ k: PerkDuel.PerkKind) -> Color {
        switch k {
        case .stat: return AppTheme.Label.onDuckEgg
        case .behaviour: return AppTheme.Label.onSage
        case .tradeoff: return AppTheme.Label.onTomato
        }
    }
}

/// The rarity word: plain ink tiers for common and uncommon, terracotta for rare, an ink-on-butter badge for
/// legendary.
struct RarityTag: View {
    let rarity: PerkDuel.Rarity

    var body: some View {
        if rarity == .legendary {
            Text(rarity.label)
                .textRole(.badge)
                .foregroundStyle(AppTheme.Label.onButter)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(AppTheme.Accent.butter, in: .capsule)
        } else {
            Text(rarity.label)
                .textRole(.badge)
                .foregroundStyle(rarity == .common ? AppTheme.Ink.secondary : PerkStyle.rarityColor(rarity))
        }
    }
}

/// One perk as a big tappable crockery card: kind disc, title, rarity, stack level, blurb and (for trade-offs)
/// the downside in tomato. The border climbs with rarity; the chosen card gets my colour's outline.
struct PerkCard: View {
    let perk: PerkDuel.Perk
    let isChosen: Bool
    let tint: Color
    /// Copies already held (shows the stack level when `maxStacks` > 1).
    var held: Int = 0
    /// Smaller cards for a five-card Rain Check break.
    var compact = false
    /// A tall tile (landscape, cards side by side): symbol and rarity on top, then title, blurb and downside.
    var vertical = false

    private var corner: CGFloat { compact ? AppTheme.Radius.small : AppTheme.Radius.tile }

    var body: some View {
        if vertical { tile } else { row }
    }

    private var kindDisc: some View {
        let size: CGFloat = compact ? 34 : 44
        return Image(systemName: perk.symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(PerkStyle.kindSymbolColor(perk.kind))
            .frame(width: size, height: size)
            .background(PerkStyle.kindColor(perk.kind), in: .circle)
            .glazeFinish(Circle())
            .overlay { Circle().strokeBorder(AppTheme.Shadow.warm.opacity(0.22), lineWidth: AppTheme.Stroke.hairline) }
            .elevation(.contact)
            .accessibilityHidden(true)
    }

    private var kindChip: some View {
        Text(perk.kind.label)
            .textRole(.badge)
            .foregroundStyle(AppTheme.Ink.primary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(AppTheme.Surface.oat, in: .capsule)
    }

    @ViewBuilder private var downside: some View {
        if let downside = perk.downside {
            Label {
                Text(downside)
            } icon: {
                Image(systemName: "minus.circle.fill")
            }
            .font((compact ? Font.caption2 : Font.footnote).weight(.semibold))
            .foregroundStyle(PerkStyle.downside)
            .minimumScaleFactor(0.8)
        }
    }

    private var tile: some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 6) {
            HStack(alignment: .top, spacing: 6) {
                kindDisc
                Spacer(minLength: 2)
                VStack(alignment: .trailing, spacing: 4) {
                    RarityTag(rarity: perk.rarity)
                    kindChip
                }
                if isChosen {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(tint)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            Text(perk.title)
                .font((compact ? Font.footnote : Font.headline).weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            if held > 0 && perk.maxStacks > 1 {
                StackLevel(held: held, maxStacks: perk.maxStacks, tint: tint)
            }
            Text(perk.blurb)
                .font(compact ? .caption2 : .footnote)
                .foregroundStyle(AppTheme.Ink.secondary)
                .minimumScaleFactor(0.8)
            downside
            Spacer(minLength: 0)
        }
        .padding(compact ? AppTheme.Spacing.xs : AppTheme.Spacing.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(PerkCardChrome(rarity: perk.rarity, isChosen: isChosen, tint: tint, corner: corner))
    }

    private var row: some View {
        HStack(spacing: compact ? 10 : 14) {
            kindDisc
            VStack(alignment: .leading, spacing: compact ? 2 : 3) {
                HStack(spacing: 6) {
                    Text(perk.title)
                        .font((compact ? Font.subheadline : Font.headline).weight(.bold))
                        .fontDesign(.rounded)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .lineLimit(1)
                    kindChip
                    Spacer(minLength: 4)
                    RarityTag(rarity: perk.rarity)
                }
                if held > 0 && perk.maxStacks > 1 {
                    StackLevel(held: held, maxStacks: perk.maxStacks, tint: tint)
                }
                Text(perk.blurb)
                    .font(compact ? .footnote : .subheadline)
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                downside
                    .fixedSize(horizontal: false, vertical: true)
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
        .modifier(PerkCardChrome(rarity: perk.rarity, isChosen: isChosen, tint: tint, corner: corner))
    }
}

/// A perk card's crockery: raised cream surface, rarity wash and border (rare and legendary also carry a 4 pt
/// rim band along the bottom, like a game card's colour band), the chosen outline in my colour, and the set-down
/// feel when chosen.
private struct PerkCardChrome: ViewModifier {
    let rarity: PerkDuel.Rarity
    let isChosen: Bool
    let tint: Color
    let corner: CGFloat

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: corner, style: .continuous) }

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(AppTheme.Surface.raised)
                    if PerkStyle.wash(rarity) > 0 {
                        // The wash stays butter for legendary (warm cream in light mode, a glow in dark).
                        shape.fill((rarity == .legendary ? AppTheme.Accent.butter : PerkStyle.rarityColor(rarity))
                            .opacity(PerkStyle.wash(rarity)))
                    }
                    if rarity >= .rare {
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            Rectangle()
                                .fill(rarity == .legendary ? AppTheme.Accent.butter : PerkStyle.rarityColor(rarity))
                                .frame(height: 4)
                        }
                    }
                }
                .clipShape(shape)
            }
            .glazeFinish(shape)
            .overlay { shape.strokeBorder(rarity == .common ? AppTheme.Line.hairline : PerkStyle.rarityColor(rarity),
                                          lineWidth: PerkStyle.borderWidth(rarity)) }
            .selectionOutline(isChosen ? tint : nil, radius: corner)
            .elevation(isChosen ? .lifted : .resting)
            .contentShape(.rect(cornerRadius: corner))
            .scaleEffect(isChosen ? 1.02 : 1)
            .animation(AppTheme.Motion.setDown, value: isChosen)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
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
                        Capsule().strokeBorder(k == held ? tint : AppTheme.Ink.secondary.opacity(k < held ? 0 : 1),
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
